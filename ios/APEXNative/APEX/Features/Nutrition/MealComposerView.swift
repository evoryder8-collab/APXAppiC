import SwiftUI

enum MealYesterdayCopy {
    static func items(
        date: Date, slot: String, ownerID: UUID?, meals: [LoggedMeal], entries: [LoggedFoodEntry], foods: [String: Food] = [:]
    ) -> [MealComposerItem] {
        guard let ownerID, let previous = Calendar.current.date(byAdding: .day, value: -1, to: date) else { return [] }
        let candidates = meals.filter { $0.userID == ownerID && $0.localDate == previous.apexDateKey && MealBlocks.kind(for: $0) == slot }
            .sorted { $0.loggedAt == $1.loggedAt ? $0.id.uuidString > $1.id.uuidString : $0.loggedAt > $1.loggedAt }
        for meal in candidates {
            let rows = entries.filter { $0.userID == ownerID && $0.mealID == meal.id }.sorted { $0.sortOrder < $1.sortOrder }
            if !rows.isEmpty {
                return rows.map { MealComposerItem(repeating: $0, foods: foods) }
            }
        }
        return []
    }
}

enum MealComposerCompactLayout {
    static let unitControlWidth: CGFloat = 72
    static let controlHeight: CGFloat = 40
}

enum MealComposerCommitIntent: Equatable {
    case unavailable
    case save
    case confirmRemoval
}

enum MealComposerCommitPolicy {
    static func intent(itemCount: Int, existingMealID: UUID?) -> MealComposerCommitIntent {
        if itemCount > 0 { return .save }
        return existingMealID == nil ? .unavailable : .confirmRemoval
    }
}

struct MealComposerRequest: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    let mealSlot: String
    let displayName: String
    let existingMeal: LoggedMeal?
    let suggestedFinishedAt: Date?
    /// Foods a new meal opens with. Nothing is logged until the person saves.
    var startingItems: [MealComposerItem] = []
    /// The box of the plan those foods come out of.
    var box: MealPlan.BoxRef?

    static func create(
        date: Date,
        slot: String,
        name: String? = nil,
        finishedAt: Date? = nil,
        startingItems: [MealComposerItem] = []
    ) -> MealComposerRequest {
        MealComposerRequest(
            date: date,
            mealSlot: slot,
            displayName: name ?? slot.replacingOccurrences(of: "_", with: " ").capitalized,
            existingMeal: nil,
            suggestedFinishedAt: finishedAt,
            startingItems: startingItems
        )
    }

    /// A meal the person usually eats, to change before it is logged.
    static func usual(_ suggestion: UsualMeal.Suggestion, date: Date) -> MealComposerRequest {
        var request = create(date: date, slot: suggestion.blockKind, name: suggestion.name, startingItems: suggestion.items)
        request.box = suggestion.planned?.box
        return request
    }

    static func edit(_ meal: LoggedMeal) -> MealComposerRequest {
        MealComposerRequest(
            date: ISO8601DateFormatter.apexDateOnly.date(from: meal.localDate) ?? .now,
            mealSlot: MealBlocks.kind(for: meal),
            displayName: meal.displayName,
            existingMeal: meal,
            suggestedFinishedAt: nil
        )
    }

    /// The app's own meal name reads in the person's language, and stays stored as it is until they write another.
    @MainActor
    func shownName(_ stored: String, in language: LanguageState) -> String {
        stored == displayName ? language.text(displayName) : stored
    }

    @MainActor
    func storedName(_ shown: String, in language: LanguageState) -> String {
        shown == language.text(displayName) ? displayName : shown
    }

    /// The Return key types a line into the name, also over a marked word. It keeps the name. Pasted lines become one.
    static func oneLine(_ typed: String, after name: String) -> String {
        let lines = typed.split(separator: "\n", omittingEmptySubsequences: false)
        let isReturn = lines.count == 2 && name.hasPrefix(lines[0]) && name.hasSuffix(lines[1])
        return isReturn ? name : lines.joined(separator: " ")
    }
}

private enum MealComposerDensity: String, CaseIterable {
    case compact
    case expanded
}

enum MealComposerHydration {
    static func itemWaterML(_ item: MealComposerItem) -> Double {
        max(0, item.waterML)
    }

    static func totalWaterML(in items: [MealComposerItem]) -> Double {
        items.reduce(0) { total, item in total + itemWaterML(item) }
    }

    static func displayedItemWaterML(_ item: MealComposerItem) -> Int {
        Int(itemWaterML(item).rounded())
    }

    static func displayedTotalWaterML(in items: [MealComposerItem]) -> Int {
        items.reduce(0) { total, item in total + displayedItemWaterML(item) }
    }

    static func itemWaterIsEstimated(_ item: MealComposerItem) -> Bool {
        item.waterML100 != nil && FoodHydration.disclosure(for: item.waterBasis).isEstimated
    }

    static func totalWaterIsEstimated(in items: [MealComposerItem]) -> Bool {
        items.contains(where: itemWaterIsEstimated)
    }
}

struct MealComposerUndoBuffer {
    private struct Removal {
        let item: MealComposerItem
        let index: Int
        let token: UUID
        let expiresAt: Date
    }

    private var removal: Removal?

    var removedName: String? { removal?.item.name }
    var removalToken: UUID? { removal?.token }

    mutating func remove(
        _ id: UUID,
        from items: inout [MealComposerItem],
        at now: Date = Date(),
        lifetime: TimeInterval = 5
    ) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        removal = Removal(
            item: items.remove(at: index),
            index: index,
            token: UUID(),
            expiresAt: now.addingTimeInterval(lifetime)
        )
        return true
    }

    func secondsRemaining(at now: Date = Date()) -> Int {
        guard let removal else { return 0 }
        return max(0, Int(ceil(removal.expiresAt.timeIntervalSince(now))))
    }

    mutating func restore(
        into items: inout [MealComposerItem],
        at now: Date = Date()
    ) -> Bool {
        guard let removal else { return false }
        guard now < removal.expiresAt else {
            self.removal = nil
            return false
        }
        items.insert(removal.item, at: min(removal.index, items.endIndex))
        self.removal = nil
        return true
    }

    mutating func expire(token: UUID) {
        guard removal?.token == token else { return }
        removal = nil
    }
}

struct MealComposerView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @State private var language = LanguageState.shared

    let request: MealComposerRequest

    @State private var draft: MealComposerDraft
    @FocusState private var nameFocused: Bool
    @State private var density: MealComposerDensity = .compact
    @State private var selectionMode = false
    @State private var selectedItemIDs: Set<UUID> = []
    @State private var showFoodPicker = false
    @State private var showBarcodeScanner = false
    @State private var showPresetCreator = false
    @State private var showDiscardConfirmation = false
    @State private var showMealRemovalConfirmation = false
    @State private var isSaving = false
    /// The save came back and the page is closing.
    @State private var isSaved = false
    /// The middle of the save button on the screen.
    @State private var saveCentre = CGPoint.zero
    @State private var usedReadyRow = false
    /// The foods that came out of a box of the plan, and which one.
    @State private var boxed: (ref: MealPlan.BoxRef, items: Set<UUID>)?
    /// The meal whose ready row carries the hint, decided as the page opens.
    @State private var hintedMeal: UUID?
    @State private var errorMessage: String?
    @State private var hydrated = false
    @State private var hydrationFailed = false
    @State private var guideOpen = false
    @State private var guideEditing = false
    @State private var guideDraft: [String] = []
    @State private var guideQuery: MealProtocolGuide.Query?
    @State private var undoBuffer = MealComposerUndoBuffer()
    @State private var hasFinishTime: Bool

    /* Food Memory scores history against the block and clock this meal sits in,
       so a 07:00 breakfast start is not ranked by a 22:00 one. */
    private var memoryBlockID: String? {
        request.existingMeal.flatMap(MealMemory.markedBlock)
    }

    private var memoryTargetTime: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = session.data.accountTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: draft.finishedAt)
    }

    private var displayedWaterML: Int {
        MealComposerHydration.displayedTotalWaterML(in: draft.items)
    }
    private var displayedWaterLabel: String {
        let prefix = MealComposerHydration.totalWaterIsEstimated(in: draft.items) ? "≈" : ""
        return prefix + language.format("%d ml", displayedWaterML)
    }

    init(request: MealComposerRequest) {
        self.request = request
        let finished = request.existingMeal.flatMap { Self.parseTimestamp($0.loggedAt) } ?? request.suggestedFinishedAt
        _hasFinishTime = State(initialValue: finished != nil)
        _draft = State(initialValue: MealComposerDraft(
            id: request.existingMeal?.id ?? UUID(),
            localDate: request.date.apexDateKey,
            mealSlot: request.mealSlot,
            displayName: request.displayName,
            finishedAt: finished ?? .now,
            sourcePresetID: request.existingMeal?.sourcePresetID,
            sourcePlannedMealID: request.existingMeal?.sourcePlannedMealID,
            replaceMealID: request.existingMeal?.id,
            loggedAs: request.existingMeal.map { MealLogKind.normalized($0.loggedAs) } ?? "custom",
            items: request.startingItems
        ))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                /* Not lazy: the guide and discovery cards are taller than the
                   sheet, and a lazy stack stops materialising what follows
                   them. The same trap the nutrition and training pages hit. */
                VStack(spacing: 18) {
                    mealSummary
                    if request.existingMeal == nil && draft.items.isEmpty { usualMeals }
                    guideCard
                    discoveryCard
                    presetsCard
                    itemsHeader

                    if draft.items.isEmpty {
                        ContentUnavailableView(
                            language.text("This meal is empty"),
                            systemImage: "fork.knife.circle",
                            description: Text(language.text("Search Food Memory, scan a barcode, or apply a saved preset."))
                        )
                        .padding(.vertical, 38)
                    } else {
                        ForEach(Array(draft.items.enumerated()), id: \.element.id) { index, item in
                            MealComposerItemCard(
                                item: itemBinding(for: item.id),
                                food: food(for: item),
                                density: density,
                                selecting: selectionMode,
                                selected: selectedItemIDs.contains(item.id),
                                favourite: isFavourite(item),
                                canMoveUp: index > 0,
                                canMoveDown: index < draft.items.count - 1,
                                onToggleSelection: { toggleSelection(item.id) },
                                onToggleFavourite: { toggleFavourite(item) },
                                onMoveUp: { move(item.id, by: -1) },
                                onMoveDown: { move(item.id, by: 1) },
                                onDelete: { remove(item.id) }
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 112)
                .disabled(request.existingMeal != nil && !hydrated)
            }
            .overlay {
                if request.existingMeal != nil && !hydrated {
                    VStack(spacing: 12) {
                        if hydrationFailed {
                            Text(language.text("Could not load all meal ingredients."))
                            Button(language.text("Try again")) { Task { await hydrateExistingMeal() } }
                        } else {
                            ProgressView(language.text("Loading meal ingredients"))
                        }
                    }
                    .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .background(APEXBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(MealBlocks.intakeHeading(draft.mealSlot, language: language))
                            .font(APEXFont.mono(9, cap: 13))
                            .tracking(1.4)
                            .foregroundStyle(APEXColor.secondaryInk)
                        Text(language.shortText("Build this meal"))
                            .font(APEXFont.display(18, cap: 18)) // the bar stays 44 points high at every text size
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Close")) { close() }
                        .font(APEXFont.body(14, weight: .bold, cap: 19))
                }
            }
            .safeAreaInset(edge: .bottom) {
                saveBar
            }
            .sheet(item: $guideQuery) { query in
                MealFoodPicker(
                    date: request.date,
                    initialQuery: query.search,
                    slot: draft.mealSlot,
                    blockID: memoryBlockID,
                    targetTime: memoryTargetTime,
                    excludeMealID: draft.replaceMealID
                ) { food, amount, unit in
                    add(food, amount: amount, unit: unit)
                }
                .environment(session)
            }
            .sheet(isPresented: $showFoodPicker) {
                MealFoodPicker(
                    date: request.date,
                    slot: draft.mealSlot,
                    blockID: memoryBlockID,
                    targetTime: memoryTargetTime,
                    excludeMealID: draft.replaceMealID
                ) { food, amount, unit in
                    add(food, amount: amount, unit: unit)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .fullScreenCover(isPresented: $showBarcodeScanner) {
                BarcodeScannerView(date: request.date) { food, amount, unit in
                    add(food, amount: amount, unit: unit)
                    showBarcodeScanner = false
                }
            }
            .sheet(isPresented: $showPresetCreator) {
                PresetCreationSheet(
                    mealSlot: draft.mealSlot,
                    items: selectedItems.isEmpty ? draft.items : selectedItems
                ) {
                    selectionMode = false
                    selectedItemIDs.removeAll()
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            .alert(language.text("Could not update meal"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button(language.text("OK"), role: .cancel) {}
            } message: {
                Text(language.text(errorMessage ?? "Please try again."))
            }
            .confirmationDialog(language.text("Discard unsaved changes?"), isPresented: $showDiscardConfirmation) {
                Button(language.text("Discard"), role: .destructive) { dismiss() }
                Button(language.text("Keep editing"), role: .cancel) {}
            }
            .task { await hydrateExistingMeal() }
            .onAppear {
                if let ownerID = session.profile?.userID,
                   Tip.mayShow(.usualMeal, on: session.data.accountDay(), ownerID: ownerID, defaults: session.defaults) {
                    hintedMeal = UsualMeal.builtByHand(block: draft.mealSlot, ownerID: ownerID, data: session.data, defaults: session.defaults)
                }
                guard !hasFinishTime else { return }
                hasFinishTime = true
                draft.finishedAt = MealBlocks.finishTime(
                    of: draft.mealSlot, on: draft.localDate, now: .now, data: session.data
                )
            }
            .onChange(of: ownFoods) { _, foods in relabel(with: foods) }
            // The food list may bring a hint of its own, and one visit shows one.
            .onChange(of: showFoodPicker) { _, opens in if opens { hintedMeal = nil } }
        }
    }

    private var ownFoods: [Food] {
        session.data.foods.filter { $0.isOwn(of: session.profile?.userID) }
    }

    /// A label corrected while the meal is being built counts in this meal. What was saved before keeps its numbers.
    private func relabel(with foods: [Food]) {
        let saved = Set(draft.expectedEntryIDs ?? [])
        draft.items = draft.items.map { item in
            guard !saved.contains(item.id),
                  let food = foods.first(where: { UUID(uuidString: $0.id) == item.foodID }) else { return item }
            return item.relabelled(by: food)
        }
    }

    private var suggestions: [UsualMeal.Suggestion] {
        session.profile.map {
            UsualMeal.suggestions(block: draft.mealSlot, on: draft.localDate, ownerID: $0.userID, data: session.data, plan: session.planMenu)
        } ?? []
    }

    /// The dish of the plan for this meal, also when something else is logged there already.
    private var planned: UsualMeal.Suggestion? {
        session.profile.flatMap { session.planMenu?.meal(draft.mealSlot, on: draft.localDate, ownerID: $0.userID, data: session.data) }
    }

    /// What this person usually eats now. One tap fills the page, and only Save logs it.
    @ViewBuilder
    private var usualMeals: some View {
        let suggestions = self.suggestions
        let yesterday = yesterdayItems
        if !suggestions.isEmpty || !yesterday.isEmpty {
            VStack(spacing: 10) {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    usualMealRow(
                        suggestion.items, reason: suggestion.reason(on: draft.localDate, language: language), identifier: "usual-meal-\(index)",
                        name: suggestion.name, isPlanned: suggestion.planned != nil, box: suggestion.planned?.box
                    )
                    if suggestion.id == hintedMeal {
                        TipRow(text: language.text("You built this one by hand last time. Tap it and every food is filled in."),
                               topic: Tip.usualMeal.topic,
                               close: closeHint)
                            .padding(.top, -5)
                            .modifier(TakesTheDay(tip: .usualMeal))
                    }
                }
                if !yesterday.isEmpty, !suggestions.contains(where: { $0.items.hasSameFoods(as: yesterday) }) {
                    usualMealRow(yesterday, reason: language.text("Same as yesterday"), identifier: "same-as-yesterday")
                }
            }
        }
    }

    private func closeHint() {
        guard hintedMeal != nil, let ownerID = session.profile?.userID else { return }
        hintedMeal = nil
        Tip.close(.usualMeal, on: session.data.accountDay(), ownerID: ownerID, defaults: session.defaults)
    }

    private func usualMealRow(
        _ items: [MealComposerItem], reason: String, identifier: String, name: String? = nil, isPlanned: Bool = false, box: MealPlan.BoxRef? = nil
    ) -> some View {
        let foods = items.foodNames(in: session.data.foods, language: language.language).joined(separator: ", ")
        let kcal = Int(items.reduce(0) { $0 + $1.nutrients.kcal }.rounded())
        return Button {
            guard draft.items.isEmpty else { return }
            draft.items = items
            usedReadyRow = true
            boxed = box.map { ($0, Set(items.map(\.id))) }
            closeHint()
            if let name, draft.displayName == request.displayName, !isBlockName(name) { draft.displayName = name }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isPlanned ? name ?? foods : foods)
                        .font(APEXFont.body(15, weight: .bold, cap: 30))
                        .foregroundStyle(APEXColor.ink)
                    Text("\(reason) · \(language.format("%d kcal", kcal).unbroken)")
                        .font(APEXFont.body(12, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(APEXColor.amberDeep)
                    .frame(width: 48, height: 48)
                    .background(APEXColor.amber.opacity(0.1), in: Circle())
            }
            .padding(14)
            .frame(minHeight: 56)
            .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    /// The app's own names say no more than the block the page is already for.
    private func isBlockName(_ name: String) -> Bool {
        (MealBlocks.defaults.map(\.label) + ["Post-workout"]).contains { $0 == name || language.text($0) == name }
    }

    private var mealSummary: some View {
        GlassCard(radius: 30, padding: 20) {
            VStack(alignment: .leading, spacing: 17) {
                StackingRow(alignment: .top, spacing: 14, from: .xxxLarge) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(language.text("Meal name"))
                            .font(APEXFont.body(12, weight: .bold))
                            .foregroundStyle(APEXColor.secondaryInk)
                        TextField(language.text("Meal name"), text: Binding(
                            get: { request.shownName(draft.displayName, in: language) },
                            set: { typed in
                                let name = MealComposerRequest.oneLine(typed, after: request.shownName(draft.displayName, in: language))
                                draft.displayName = request.storedName(name, in: language)
                                // A field of several lines types the Return key instead of closing the keyboard.
                                if typed.contains("\n") { nameFocused = false }
                            }
                        ), axis: .vertical)
                            .focused($nameFocused)
                            .submitLabel(.done)
                            .font(APEXFont.display(26, cap: 44))
                            .textInputAutocapitalization(.words)
                            .accessibilityIdentifier("meal-composer-name")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(language.text("MEAL FINISHED AT"))
                            .font(APEXFont.mono(8))
                            .foregroundStyle(APEXColor.amberDeep)
                        DatePicker(language.text("MEAL FINISHED AT"), selection: Binding(
                            get: { draft.finishedAt },
                            set: { picked in
                                draft.finishedAt = MealBlocks.finishTime(
                                    of: draft.mealSlot, on: draft.localDate, picked: picked, now: .now, data: session.data
                                )
                            }
                        ), displayedComponents: .hourAndMinute)
                            .environment(\.timeZone, session.data.accountTimeZone)
                            .labelsHidden()
                            .accessibilityIdentifier("meal-finished-at")
                            .font(APEXFont.mono(18))
                    }
                    .padding(13)
                    .background(APEXColor.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                if draft.mealSlot != "snack", eaten.kcal > 0, !eaten.drink { mealStart }

                Divider()

                StackingRow(alignment: .firstTextBaseline, from: .xxxLarge) {
                    Text("\(Int(exactly: draft.totals.kcal.rounded()) ?? 0)")
                        .font(APEXFont.display(38))
                        .contentTransition(.numericText())
                    Text("kcal")
                        .font(APEXFont.body(14, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                    if textSize < .xxxLarge { Spacer() }
                    if !guideLines.isEmpty {
                        Button {
                            withAnimation(.snappy(duration: 0.26)) { guideOpen.toggle() }
                        } label: {
                            Text("\(language.text("Predefined list")) \(guideOpen ? "−" : "+")")
                                .font(APEXFont.body(13, weight: .bold))
                                .foregroundStyle(APEXColor.amberDeep)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6)
                                .frame(minHeight: 38)
                                .background(APEXColor.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 19))
                                .overlay(RoundedRectangle(cornerRadius: 19).stroke(APEXColor.amber.opacity(0.45), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("meal-guide-toggle")
                    }
                }

                if let mealTargets {
                    TileRow {
                        macroCard("Protein", value: draft.totals.proteinG, target: mealTargets.protein)
                        macroCard("Carbs", value: draft.totals.carbsG, target: mealTargets.carbs)
                        macroCard("Fat", value: draft.totals.fatG, target: mealTargets.fat)
                    }
                } else {
                    Label(
                        language.text("This target needs review before use."),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(APEXFont.body(12, weight: .bold))
                    .foregroundStyle(APEXColor.amberDeep)
                }
            }
        }
    }

    // MARK: - When the meal started

    private var eaten: EatingTime.Meal {
        EatingTime.Meal(kind: draft.mealSlot, kcal: draft.totals.kcal,
                        drink: EatingTime.isDrink(draft.items.map {
                            .init(name: $0.name, basis: $0.nutritionBasis, protein: $0.protein100,
                                  carbs: $0.carbs100, sugar: $0.sugar100, salt: $0.salt100)
                        }))
    }

    private var eatingTimes: EatingTime.Times { EatingTime.readEatingTimes(session.data.settings?.addons[EatingTime.key]) }

    /// The start typed when this meal was saved before.
    private func savedStart(_ times: EatingTime.Times) -> Date? {
        guard let meal = request.existingMeal, let finished = Self.parseTimestamp(meal.loggedAt),
              let minutes = times[meal.id.uuidString.lowercased()]?.minutes, minutes > 0 else { return nil }
        return finished.addingTimeInterval(Double(minutes) * -60)
    }

    /// Beside "Meal finished at": about when the meal started. A tap corrects it, and one sentence says what that taught.
    private var mealStart: some View {
        let times = eatingTimes, id = draft.id.uuidString.lowercased()
        let started = draft.startedAt ?? savedStart(times)
        let minutes = started.flatMap { EatingTime.minutesEating(from: $0, to: draft.finishedAt) }
        let label = language.text(minutes == nil ? "You started about" : "You started at")
        let guess = EatingTime.eatingMinutes(eaten, pace: EatingTime.paceOn(times, day: draft.localDate))
        return VStack(alignment: .leading, spacing: 4) {
            StackingRow(alignment: .center, spacing: 8, from: .xxxLarge) {
                Text(label)
                    .font(APEXFont.body(13, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                DatePicker(label, selection: Binding(
                    get: { started ?? draft.finishedAt.addingTimeInterval(Double(guess) * -60) },
                    set: { draft.startedAt = $0 }
                ), displayedComponents: .hourAndMinute)
                    .environment(\.timeZone, session.data.accountTimeZone)
                    .labelsHidden()
                    .accessibilityIdentifier("meal-started-at")
            }
            if started != nil, minutes == nil || minutes != times[id]?.minutes {
                Text(minutes.map {
                    let next = EatingTime.nextMinutes(times, id: id, meal: eaten, minutes: $0)
                    return language.format("Next time the app counts on about %@ for a meal like this.", language.format("%d min", next).unbroken)
                } ?? language.text("This start does not fit the finish time."))
                    .font(APEXFont.body(12, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("meal-start-learned")
            }
        }
    }

    // MARK: - Predefined list

    private var guidePersona: String { session.data.profile?.persona.rawValue ?? "constantine" }
    private var guideGoal: String { session.data.profile?.goal.rawValue ?? "recomp" }

    private var guideSlot: String {
        MealProtocolGuide.guideSlot(
            for: draft.mealSlot, finishedAt: memoryTargetTime, addons: session.data.settings?.addons
        )
    }

    private var guideSections: [MealProtocolGuide.Section] {
        MealProtocolGuide.sections(
            persona: guidePersona,
            protocolOwner: session.data.profile?.bespokePersona,
            slot: guideSlot,
            savedSlot: draft.mealSlot,
            goal: guideGoal,
            language: language.language.rawValue,
            overrides: session.data.settings?.addons["meal_protocol_overrides"]?.objectValue
        )
    }

    private var guideLines: [String] { guideSections.flatMap(\.foods) }

    /*
     * The list a person can eat from, shop from, or rewrite. Tapping a line
     * opens the search already pointed at that food and amount; Configure turns
     * the same rows into fields, so the list becomes theirs.
     */
    @ViewBuilder
    private var guideCard: some View {
        if guideOpen, !guideLines.isEmpty {
            GlassCard(radius: 27, padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    StackingRow(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text("YOUR MEAL GUIDE"))
                                .font(APEXFont.mono(10, weight: .bold))
                                .tracking(1.3)
                                .foregroundStyle(APEXColor.amberDeep)
                            Text(language.text("Adjusted for the current goal. Package labels remain the nutrition source."))
                                .font(APEXFont.body(12, weight: .medium))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            if guideEditing {
                                guideEditing = false
                            } else {
                                guideDraft = guideLines
                                guideEditing = true
                            }
                        } label: {
                            Text(language.text(guideEditing ? "Done editing" : "Configure"))
                                .font(APEXFont.body(11, weight: .bold))
                                .foregroundStyle(APEXColor.ink)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .frame(minHeight: 32)
                                .background(.white.opacity(0.78), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("meal-guide-configure")
                    }

                    if guideEditing {
                        ForEach(Array(guideDraft.indices), id: \.self) { index in
                            HStack(spacing: 10) {
                                HStack(spacing: 10) {
                                    indexBadge(index + 1)
                                    TextField(
                                        language.text("Write anything you like"),
                                        text: Binding(
                                            get: { index < guideDraft.count ? guideDraft[index] : "" },
                                            set: { if index < guideDraft.count { guideDraft[index] = $0 } }
                                        )
                                    )
                                    .font(APEXFont.body(14, weight: .bold))
                                }
                                .padding(.leading, 12)
                                .padding(.vertical, 9)
                                .frame(minHeight: 48)
                                .tapFocusesField()
                                Button {
                                    guideDraft.remove(at: index)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(APEXColor.danger)
                                        .frame(width: 30, height: 30)
                                        .background(APEXColor.danger.opacity(0.1), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(language.format("Remove %@", index < guideDraft.count ? guideDraft[index] : ""))
                            }
                            .padding(.trailing, 12)
                            .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
                        }

                        StackingRow(spacing: 10) {
                            Button {
                                guideDraft.append("")
                            } label: {
                                Text(language.text("+ Item"))
                                    .font(APEXFont.body(13, weight: .bold))
                                    .foregroundStyle(APEXColor.ink)
                                    .padding(.horizontal, 15)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 44)
                                    .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("meal-guide-add-item")

                            Button {
                                saveGuide()
                            } label: {
                                Text(language.text("Save configuration"))
                                    .font(APEXFont.body(13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(APEXColor.amber.gradient, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("meal-guide-save")
                        }
                    } else {
                        // A programme written for this person comes first.
                        let planned = planned, isWritten = session.data.profile?.bespokePersona != nil
                        if let planned, !isWritten, let words = session.planBook?.words {
                            planList(planned, PlateSay(words: words))
                            Divider()
                        }
                        ForEach(Array(guideSections.enumerated()), id: \.offset) { _, section in
                            if let title = section.title { guideTitle(title) }
                            ForEach(Array(section.foods.enumerated()), id: \.offset) { index, line in
                                HStack(spacing: 10) {
                                    indexBadge(index + 1)
                                    Text(language.text(line))
                                        .font(APEXFont.body(14, weight: .bold, cap: 25))
                                        .foregroundStyle(APEXColor.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 6)
                                    Button {
                                        guideQuery = MealProtocolGuide.Query(line: line)
                                    } label: {
                                        Image(systemName: "plus")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(APEXColor.amberDeep)
                                            .frame(width: 34, height: 34)
                                            .background(Circle().stroke(APEXColor.amber.opacity(0.55), lineWidth: 1.5))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(language.text("Add")): \(line)")
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
                            }
                        }
                        if let planned, isWritten, let words = session.planBook?.words {
                            Divider()
                            planList(planned, PlateSay(words: words))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func guideTitle(_ title: String) -> some View {
        HStack(spacing: 8) {
            Text(language.text(title))
                .font(APEXFont.mono(9, weight: .bold))
                .tracking(1.1)
                .textCase(.uppercase)
                .foregroundStyle(APEXColor.amberDeep)
                .layoutPriority(1) // the line takes what the words leave
            Rectangle()
                .fill(APEXColor.amber.opacity(0.16))
                .frame(height: 1)
        }
    }

    /// Each food goes in with the grams of the plan.
    @ViewBuilder
    private func planList(_ meal: UsualMeal.Suggestion, _ say: PlateSay) -> some View {
        guideTitle("From your plan")
        Text(meal.name)
            .font(APEXFont.body(15, weight: .bold, cap: 30))
            .foregroundStyle(APEXColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("meal-guide-plan")
        ForEach(Array(meal.items.enumerated()), id: \.offset) { _, item in
            let isIn = draft.items.contains { $0.foodID == item.foodID }
            let line = "\(say.amount(item)) \(item.name)"
            HStack(spacing: 10) {
                Text(line)
                    .font(APEXFont.body(14, weight: .bold, cap: 25))
                    .foregroundStyle(APEXColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button {
                    withAnimation(.snappy) { draft.items.append(item) }
                } label: {
                    Image(systemName: isIn ? "checkmark" : "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(APEXColor.amberDeep)
                        .frame(width: 34, height: 34)
                        .background(Circle().stroke(APEXColor.amber.opacity(isIn ? 0 : 0.55), lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .disabled(isIn)
                .accessibilityLabel("\(language.text("Add")): \(line)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func indexBadge(_ number: Int) -> some View {
        Text("\(number)")
            .font(APEXFont.mono(10, weight: .bold, cap: 20))
            .foregroundStyle(APEXColor.amberDeep)
            .frame(width: 26, height: 26)
            .background(APEXColor.amber.opacity(0.2), in: Circle())
    }

    private func saveGuide() {
        let cleaned = guideDraft
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let key = MealProtocolGuide.overrideKey(
            persona: guidePersona,
            slot: draft.mealSlot,
            goal: guideGoal,
            language: language.language.rawValue
        )
        guideEditing = false
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.saveMealProtocolOverride(
                    key: key,
                    lines: cleaned,
                    operation: operation
                )
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                errorMessage = AuthFailureCopy.key(for: error)
            }
        }
    }

    private var discoveryCard: some View {
        let prompt = language.text("Search foods, aliases or brands")
        return HStack(spacing: 10) {
            Button { showFoodPicker = true } label: {
                FoodSearchField {
                    ViewThatFits(in: .horizontal) {
                        Text(prompt).fixedSize()
                        Text(language.text("Search foods and brands")).fixedSize()
                        Text(language.text("Search"))
                    }
                    .font(APEXFont.body(15))
                    .foregroundStyle(APEXColor.secondaryInk)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("meal-food-picker-open")
            .accessibilityLabel(prompt)
            .accessibilityHint(language.text("Food Memory, recent foods and barcode scan"))

            Button { showBarcodeScanner = true } label: {
                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(APEXColor.ink)
                    .frame(width: 54, height: 54)
                    .background(APEXColor.amber.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("meal-barcode-scanner-open")
            .accessibilityLabel(language.text("Scan barcode"))
        }
    }

    @ViewBuilder
    private var presetsCard: some View {
        let presets = session.data.mealPresets
            .filter { !$0.archived && (MealBlocks.storageSlot($0.mealSlot) == MealBlocks.storageSlot(draft.mealSlot) || $0.mealSlot == "any") }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if presets.isEmpty == false {
            GlassCard(radius: 27, padding: 16) {
                VStack(alignment: .leading, spacing: 11) {
                    Text(language.text("FAST STARTS"))
                        .font(APEXFont.mono(10))
                        .tracking(1.3)
                        .foregroundStyle(APEXColor.secondaryInk)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 9) {
                            ForEach(presets) { preset in
                                Button { apply(preset) } label: {
                                    Label(preset.name, systemImage: "sparkles")
                                        .font(APEXFont.body(12, weight: .bold))
                                        .foregroundStyle(APEXColor.ink)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .frame(minHeight: 42)
                                        .background(.white.opacity(0.72), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(language.text("Delete preset"), role: .destructive) {
                                        guard let operation = session.accountOperationLease() else { return }
                                        Task {
                                            do {
                                                try await session.deleteMealPreset(
                                                    preset,
                                                    operation: operation
                                                )
                                            } catch is CancellationError {
                                                return
                                            } catch {
                                                guard session.accountOperationIsCurrent(operation) else { return }
                                                errorMessage = AuthFailureCopy.key(for: error)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var itemTotals: some View {
        Text(
            draft.items.count == 1
                ? language.text("1 food")
                : language.format("%d foods", draft.items.count)
        )
        .font(APEXFont.display(20, cap: 40))
        if draft.items.isEmpty == false {
            Label(
                displayedWaterLabel,
                systemImage: "drop.fill"
            )
            .font(APEXFont.mono(10, weight: .bold))
            .foregroundStyle(APEXColor.cyan)
            .accessibilityLabel(
                MealComposerHydration.totalWaterIsEstimated(in: draft.items)
                    ? language.format("Approximately %d millilitres water in this meal", displayedWaterML)
                    : language.format("%d millilitres water in this meal", displayedWaterML)
            )
            .accessibilityIdentifier("meal-total-water")
        }
    }

    private var itemsHeader: some View {
        VStack(spacing: 12) {
            StackingRow(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text("IN THIS MEAL"))
                        .font(APEXFont.mono(10))
                        .tracking(1.5)
                        .foregroundStyle(APEXColor.amberDeep)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) { itemTotals }
                        VStack(alignment: .leading, spacing: 3) { itemTotals }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !selectionMode {
                    Button(language.text("Select")) { selectionMode = true }
                        .buttonStyle(.bordered)
                        .disabled(draft.items.isEmpty)
                }
            }

            /* A count and two buttons beside a title overflow a phone's width,
               and a clipped view is no longer readable or reachable. Selection
               gets its own line. */
            if selectionMode {
                StackingRow(spacing: 10, from: .xxxLarge) {
                    Text(language.format("%d selected", selectedItemIDs.count))
                        .font(APEXFont.body(13, weight: .bold))
                        .foregroundStyle(APEXColor.amberDeep)
                        .fixedSize()
                        .accessibilityIdentifier("meal-selection-count")
                        .frame(maxWidth: textSize >= .xxxLarge ? .infinity : nil, alignment: .leading)
                    if textSize < .xxxLarge { Spacer(minLength: 6) }
                    Button(language.text("Cancel")) {
                        selectionMode = false
                        selectedItemIDs.removeAll()
                    }
                    .buttonStyle(.bordered)
                    Button(language.text("Create preset")) {
                        guard selectedItemIDs.isEmpty == false else { return }
                        showPresetCreator = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(APEXColor.amber)
                }
            }

            Picker(language.text("Food display"), selection: $density) {
                Text(language.text("Compact")).tag(MealComposerDensity.compact)
                Text(language.text("Expanded")).tag(MealComposerDensity.expanded)
            }
            .pickerStyle(.segmented)
        }
    }

    private var saveBar: some View {
        let commitIntent = MealComposerCommitPolicy.intent(
            itemCount: draft.items.count,
            existingMealID: request.existingMeal?.id
        )
        return VStack(spacing: 0) {
            Divider().opacity(0.4)
            if let removedName = undoBuffer.removedName {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    let seconds = undoBuffer.secondsRemaining(at: context.date)
                    StackingRow(spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: "fork.knife")
                                .foregroundStyle(APEXColor.danger)
                            Text(language.format("%@ removed", removedName))
                                .font(APEXFont.body(12, weight: .semibold))
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                        if !textSize.isAccessibilitySize { Spacer(minLength: 4) }
                        Button { undoRemoval() } label: {
                            Text("\(language.text("Undo")) · \(seconds)s")
                        }
                        .font(APEXFont.body(13, weight: .bold))
                        .foregroundStyle(APEXColor.amberDeep)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                        .background(APEXColor.amber.opacity(0.13), in: Capsule())
                        .buttonStyle(.plain)
                        .disabled(seconds == 0)
                        .accessibilityIdentifier("meal-item-undo")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 18)
                .padding(.top, 9)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Button {
                if commitIntent == .confirmRemoval {
                    showMealRemovalConfirmation = true
                    return
                }
                guard commitIntent == .save else { return }
                guard let operation = session.accountOperationLease() else {
                    errorMessage = "Your meal was not changed. Check access and try again."
                    return
                }
                Task { await save(operation: operation) }
            } label: {
                if isSaving || isSaved {
                    ProgressView().tint(.white).opacity(isSaved ? 0 : 1)
                } else if commitIntent == .confirmRemoval {
                    Text(language.shortText("Remove meal"))
                } else if commitIntent == .unavailable {
                    Text(language.text("Save changes & close"))
                } else {
                    Text(language.format("Save changes & close · %d kcal", Int(exactly: draft.totals.kcal.rounded()) ?? 0).replacingOccurrences(of: " kcal", with: "\u{00A0}kcal"))
                }
            }
            .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.amber))
            .disabled(isSaving || commitIntent == .unavailable)
            .disabled(request.existingMeal != nil && !hydrated)
            .allowsHitTesting(!isSaved)
            .onGeometryChange(for: CGPoint.self) { button in
                let frame = button.frame(in: .global)
                return CGPoint(x: frame.midX, y: frame.midY)
            } action: { saveCentre = $0 }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .confirmationDialog(
                language.text("Remove this saved meal?"),
                isPresented: $showMealRemovalConfirmation,
                titleVisibility: .visible
            ) {
                Button(language.shortText("Remove meal"), role: .destructive) {
                    guard let operation = session.accountOperationLease() else {
                        errorMessage = "Your meal was not changed. Check access and try again."
                        return
                    }
                    Task { await removeExistingMeal(operation: operation) }
                }
                Button(language.text("Keep editing"), role: .cancel) {}
            } message: {
                Text(language.text("It will be removed from this day. Your Food Memory and saved presets stay unchanged."))
            }
        }
        .background(.ultraThinMaterial)
        .task(id: undoBuffer.removalToken) {
            guard let token = undoBuffer.removalToken else { return }
            try? await Task.sleep(for: .seconds(undoLifetime))
            guard Task.isCancelled == false else { return }
            withAnimation(.snappy) { undoBuffer.expire(token: token) }
        }
    }

    private var selectedItems: [MealComposerItem] {
        draft.items.filter { selectedItemIDs.contains($0.id) }
    }

    private var mealTargets: (kcal: Double, protein: Double, carbs: Double, fat: Double)? {
        MealBlocks.macroGuide(for: draft.mealSlot, day: request.date.apexDateKey, data: session.data)
    }

    private func macroCard(_ title: String, value: Double, target: Double) -> some View {
        let over = target > 0 && value > target * 1.15
        return VStack(alignment: .leading, spacing: 6) {
            Text(language.text(title))
                .font(APEXFont.body(10, weight: .bold))
                .foregroundStyle(APEXColor.secondaryInk)
            Text(language.format("%.0f / %.0f g", value, target))
                .font(APEXFont.mono(10))
                .foregroundStyle(over ? APEXColor.danger : APEXColor.ink)
            ProgressView(value: min(value / max(target, 1), 1))
                .tint(over ? APEXColor.danger : APEXColor.amber)
                .frame(idealWidth: 0, maxWidth: .infinity) // the words set the width of the tile
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((over ? APEXColor.danger : APEXColor.amber).opacity(0.06), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private func itemBinding(for id: UUID) -> Binding<MealComposerItem> {
        Binding(
            get: { draft.items.first(where: { $0.id == id }) ?? draft.items[0] },
            set: { updated in
                guard let index = draft.items.firstIndex(where: { $0.id == id }) else { return }
                draft.items[index] = updated
            }
        )
    }

    private func food(for item: MealComposerItem) -> Food? {
        item.resolvedFood(in: session.data.foods)
    }

    private func isFavourite(_ item: MealComposerItem) -> Bool {
        guard let foodID = item.foodID else { return false }
        return session.data.foodPreferences.first { $0.foodID == foodID }?.isFavourite(in: draft.mealSlot) == true
    }

    private func toggleFavourite(_ item: MealComposerItem) {
        guard let operation = session.accountOperationLease() else { return }
        guard let food = food(for: item) else {
            errorMessage = APEXServiceError.incompleteFood.localizedDescription
            return
        }
        let nextValue = !isFavourite(item)
        Task {
            do {
                try await session.setFoodFavourite(
                    food,
                    favourite: nextValue,
                    in: draft.mealSlot,
                    operation: operation
                )
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                errorMessage = AuthFailureCopy.key(for: error)
            }
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selectedItemIDs.contains(id) { selectedItemIDs.remove(id) }
        else { selectedItemIDs.insert(id) }
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let source = draft.items.firstIndex(where: { $0.id == id }) else { return }
        let destination = source + offset
        guard draft.items.indices.contains(destination) else { return }
        withAnimation(.snappy) { draft.items.swapAt(source, destination) }
    }

    /// Whoever steps from control to control needs longer than five seconds to reach the offer.
    private var undoLifetime: TimeInterval { voiceOver || switchControl ? 30 : 5 }

    private func remove(_ id: UUID) {
        var items = draft.items
        var nextUndo = undoBuffer
        guard nextUndo.remove(id, from: &items, lifetime: undoLifetime) else { return }
        withAnimation(.snappy) {
            draft.items = items
            undoBuffer = nextUndo
        }
        selectedItemIDs.remove(id)
        if let name = nextUndo.removedName {
            UIAccessibility.post(notification: .announcement, argument: language.format("%@ removed", name))
        }
    }

    private func undoRemoval() {
        var items = draft.items
        var nextUndo = undoBuffer
        guard nextUndo.restore(into: &items) else { return }
        withAnimation(.snappy) {
            draft.items = items
            undoBuffer = nextUndo
        }
    }

    private func add(_ food: Food, amount: Double, unit: String) {
        var item = MealComposerItem(food: food, quantity: amount, unit: unit)
        if item.equivalentAmount <= 0 {
            item = MealComposerItem(
                food: food,
                quantity: unit == "g" || unit == "ml" ? max(amount, 100) : 1,
                unit: food.nutritionBasis == "per_100ml" ? "ml" : "g"
            )
        }
        withAnimation(.snappy) { draft.items.append(item) }
    }

    private func apply(_ preset: MealPreset) {
        let items: [MealComposerItem]
        do {
            items = try preset.mealItems(rows: session.data.mealPresetItems, foods: session.data.foods)
        } catch {
            let refusal = error as? MealPreset.Refusal
            errorMessage = [refusal?.foodName, language.text(refusal?.reason ?? "Please try again.")]
                .compactMap { $0 }.joined(separator: ": ")
            return
        }
        withAnimation(.snappy) {
            draft.items = items
            draft.displayName = preset.name
            draft.sourcePresetID = preset.id
        }
    }

    private var yesterdayItems: [MealComposerItem] {
        MealYesterdayCopy.items(date: request.date, slot: request.mealSlot, ownerID: session.profile?.userID,
                                meals: session.data.loggedMeals, entries: session.data.loggedFoodEntries,
                                foods: Dictionary(ownFoods.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first }))
    }

    @MainActor
    private func hydrateExistingMeal() async {
        guard !hydrated, let meal = request.existingMeal else { return }
        hydrationFailed = false
        guard let operation = session.accountOperationLease() else { hydrationFailed = true; return }
        do {
            let snapshot = try await session.mealEditSnapshot(meal, operation: operation)
            guard session.accountOperationIsCurrent(operation), !Task.isCancelled else { return }
            draft.items = snapshot.entries.map(MealComposerItem.init(entry:))
            draft.expectedMealVersion = snapshot.version
            draft.expectedEntryIDs = snapshot.entries.map(\.id)
            hydrated = true
        } catch {
            guard session.accountOperationIsCurrent(operation), !Task.isCancelled else { return }
            hydrationFailed = true
        }
    }

    @MainActor
    private func save(operation: AccountOperationLease) async {
        isSaving = true
        defer {
            if session.accountOperationIsCurrent(operation) {
                isSaving = false
            }
        }
        let stoodReady = request.existingMeal == nil && request.startingItems.isEmpty && !usedReadyRow
            && draft.sourcePresetID == nil && UsualMeal.offers(draft.items, in: suggestions)
        do {
            try await session.countingTheDay {
                try await session.saveStructuredMeal(draft, operation: operation)
                // Something of it is still on the plate, so the box was opened.
                if let boxed = boxed ?? request.box.map({ ($0, Set(request.startingItems.map(\.id))) }), draft.items.contains(where: { boxed.items.contains($0.id) }) {
                    await session.takeBox(boxed.ref, on: draft.localDate, as: draft.mealSlot)
                }
                if let started = draft.startedAt ?? savedStart(eatingTimes),
                   let meal = session.data.loggedMeals.first(where: { $0.id == draft.id }) {
                    try await session.keepEatingTime(
                        of: meal, minutes: EatingTime.minutesEating(from: started, to: draft.finishedAt), operation: operation
                    )
                }
            }
            guard session.accountOperationIsCurrent(operation) else { return }
            if stoodReady { UsualMeal.rememberBuiltByHand(draft.id, ownerID: operation.ownerID, defaults: session.defaults) }
            isSaved = true
            SavedTick.show(at: saveCentre)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            guard session.accountOperationIsCurrent(operation) else { return }
            errorMessage = AuthFailureCopy.key(for: error)
        }
    }

    @MainActor
    private func removeExistingMeal(operation: AccountOperationLease) async {
        guard let existingMeal = request.existingMeal else { return }
        isSaving = true
        defer {
            if session.accountOperationIsCurrent(operation) {
                isSaving = false
            }
        }
        do {
            try await session.deleteLoggedMeal(existingMeal, operation: operation)
            guard session.accountOperationIsCurrent(operation) else { return }
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            guard session.accountOperationIsCurrent(operation) else { return }
            errorMessage = AuthFailureCopy.key(for: error)
        }
    }

    private func close() {
        if draft.items == request.startingItems, draft.displayName == request.displayName, request.existingMeal == nil { dismiss() }
        else { showDiscardConfirmation = true }
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

private struct MealComposerItemCard: View {
    @ScaledMetric(relativeTo: .caption) private var amountWidth: CGFloat = 52
    @State private var language = LanguageState.shared
    @Binding var item: MealComposerItem
    let food: Food?
    let density: MealComposerDensity
    let selecting: Bool
    let selected: Bool
    let favourite: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onToggleSelection: () -> Void
    let onToggleFavourite: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    private var availableUnits: [String] {
        var units = [food?.nutritionBasis == "per_100ml" ? "ml" : "g"]
        if food?.servingGramsOrML != nil { units.append("serving") }
        if food?.pieceGramsOrML != nil { units.append("piece") }
        if !units.contains(item.unit) { units.append(item.unit) }
        return units
    }

    /// Breaks only after a dot, so no letter or unit stands apart from its number.
    private var nutrientLine: String {
        language.format(
            "%d kcal · P %.1f · C %.1f · F %.1f",
            Int(item.nutrients.kcal.rounded()), item.nutrients.proteinG,
            item.nutrients.carbsG, item.nutrients.fatG
        )
        .replacingOccurrences(of: " ", with: "\u{00A0}")
        .replacingOccurrences(of: "·\u{00A0}", with: "· ")
    }

    private func unitMenu(width: CGFloat, height: CGFloat, fontSize: CGFloat, radius: CGFloat) -> some View {
        Menu {
            ForEach(availableUnits, id: \.self) { unit in
                Button {
                    item.setUnit(unit, food: food)
                } label: {
                    if unit == item.unit {
                        Label(language.text(unit), systemImage: "checkmark")
                    } else {
                        Text(language.text(unit))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(language.text(item.unit))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .font(APEXFont.body(fontSize, weight: .bold))
            .foregroundStyle(APEXColor.amber)
            .frame(minWidth: width, minHeight: height)
            .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(language.format("Serving type %@", language.text(item.unit)))
            .accessibilityIdentifier("meal-item-unit-\(item.id.uuidString)")
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        GlassCard(radius: density == .compact ? 18 : 25, padding: density == .compact ? 9 : 17) {
            VStack(alignment: .leading, spacing: density == .compact ? 0 : 15) {
                if density == .compact {
                    // Keep controls together and give the factual nutrient
                    // summary the full card width, even with the star visible.
                    // A name whose longest word would break beside them stands above.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) { compactSelection; compactName; compactControls }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) { compactSelection; compactName }
                            FlowLayout(spacing: 9) { compactControls }
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(nutrientLine)
                        .font(APEXFont.mono(8))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if item.waterML100 != nil { waterBadge } // an unknown amount is not "0 ml"
                    }
                    .padding(.top, 3)
                }

                if density == .expanded {
                StackingRow(spacing: 11, from: .xxxLarge) {
                    if selecting {
                        Button(action: onToggleSelection) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(selected ? APEXColor.amber : APEXColor.secondaryInk.opacity(0.35))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(language.text(item.name))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("meal-item-select-\(item.name)")
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.personalLabel.isEmpty ? language.text(item.name) : item.personalLabel)
                            .font(APEXFont.display(density == .compact ? 16 : 21, cap: 29))
                            .fixedSize(horizontal: false, vertical: true)
                        if density == .expanded, let brand = item.brand, !brand.isEmpty {
                            Text(brand)
                                .font(APEXFont.body(11, weight: .medium))
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                        Text(nutrientLine)
                        .font(APEXFont.mono(9))
                        .foregroundStyle(APEXColor.secondaryInk)
                        if item.waterML100 != nil { waterBadge }
                    }
                    Spacer(minLength: 3)
                    if !selecting {
                        FoodFavouriteButton(
                            id: item.id.uuidString,
                            foodName: item.personalLabel.isEmpty ? item.name : item.personalLabel,
                            isFavourite: favourite,
                            action: onToggleFavourite
                        )
                    }
                }

                StackingRow(spacing: 8) {
                    TypedNumberField(title: language.text("Amount"), value: Binding(
                        get: { item.quantity },
                        set: { item.setQuantity($0, food: food) }
                    ), fraction: 0...2)
                        .keyboardType(.decimalPad)
                        .font(APEXFont.mono(density == .compact ? 18 : 22))
                        .multilineTextAlignment(.center)
                        .frame(minWidth: 65)
                        .padding(.vertical, 11)
                        .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .tapFocusesField()

                    unitMenu(width: 84, height: 48, fontSize: 13, radius: 14)

                    VStack(spacing: 2) {
                        Button(action: onMoveUp) { Image(systemName: "arrow.up") }.disabled(!canMoveUp)
                            .accessibilityLabel(language.text("Move up"))
                        Button(action: onMoveDown) { Image(systemName: "arrow.down") }.disabled(!canMoveDown)
                            .accessibilityLabel(language.text("Move down"))
                    }
                    .font(.system(size: 12, weight: .bold))
                    .buttonStyle(.plain)

                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 39, height: 43)
                            .background(APEXColor.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.format("Remove %@", item.name))
                    .accessibilityIdentifier("meal-item-delete-\(item.id.uuidString)")
                }
                } // end expanded two-row layout

                if density == .expanded {
                    Divider()
                    StackingRow(spacing: 12) {
                        Toggle(language.text("Adaptive"), isOn: $item.adjustable)
                        Toggle(language.text("Lock"), isOn: $item.locked)
                    }
                    .toggleStyle(.switch)
                    .font(APEXFont.body(11, weight: .semibold))

                    Picker(language.text("Adjustment role"), selection: $item.adjustmentRole) {
                        Text(language.text("Fixed")).tag("none")
                        Text(language.text("Carbohydrate first")).tag("carb")
                        Text(language.text("Protein last")).tag("protein")
                        Text(language.text("Fat")).tag("fat")
                    }
                    .pickerStyle(.menu)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)

                    TextField(language.text("Personal label"), text: $item.personalLabel)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meal-item-card-\(item.id.uuidString)")
    }

    @ViewBuilder
    private var compactSelection: some View {
        if selecting {
            Button(action: onToggleSelection) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(selected ? APEXColor.amber : APEXColor.secondaryInk.opacity(0.35))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text(item.name))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("meal-item-select-\(item.name)")
        }
    }

    private var compactName: some View {
        WholeWordText(text: item.personalLabel.isEmpty ? language.text(item.name) : item.personalLabel)
            .font(APEXFont.display(15, cap: 28))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var compactControls: some View {
        if !selecting {
            FoodFavouriteButton(
                id: item.id.uuidString,
                foodName: item.personalLabel.isEmpty ? item.name : item.personalLabel,
                isFavourite: favourite,
                action: onToggleFavourite
            )
        }

        TypedNumberField(title: language.text("Amount"), value: Binding(
            get: { item.quantity },
            set: { item.setQuantity($0, food: food) }
        ), fraction: 0...2)
            .keyboardType(.decimalPad)
            .font(APEXFont.mono(16))
            .multilineTextAlignment(.center)
            .frame(width: amountWidth)
            .padding(.vertical, 7)
            .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .tapFocusesField()

        unitMenu(
            width: MealComposerCompactLayout.unitControlWidth,
            height: MealComposerCompactLayout.controlHeight,
            fontSize: 12,
            radius: 11
        )

        VStack(spacing: 1) {
            Button(action: onMoveUp) { Image(systemName: "arrow.up") }.disabled(!canMoveUp)
                .accessibilityLabel(language.text("Move up"))
            Button(action: onMoveDown) { Image(systemName: "arrow.down") }.disabled(!canMoveDown)
                .accessibilityLabel(language.text("Move down"))
        }
        .font(.system(size: 10, weight: .bold))
        .buttonStyle(.plain)

        Button(role: .destructive, action: onDelete) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 28, height: 34)
                .background(APEXColor.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.format("Remove %@", item.name))
        .accessibilityIdentifier("meal-item-delete-\(item.id.uuidString)")
    }

    private var waterBadge: some View {
        let disclosure = FoodHydration.disclosure(for: item.waterBasis)
        return Label(
            disclosure.prefix + language.format("%d ml", MealComposerHydration.displayedItemWaterML(item)),
            systemImage: "drop.fill"
        )
        .font(APEXFont.mono(8, weight: .bold))
        .foregroundStyle(APEXColor.cyan)
        .accessibilityLabel(
            disclosure.isEstimated
                ? language.format("Approximately %d millilitres water", MealComposerHydration.displayedItemWaterML(item))
                : language.format("%d millilitres water", MealComposerHydration.displayedItemWaterML(item))
        )
        .accessibilityIdentifier("meal-item-water-\(item.id.uuidString)")
    }
}

/// A hint takes its day once it stood in view for a second, not while it lies below the fold or behind the keyboard.
private struct TakesTheDay: ViewModifier {
    @Environment(AppSession.self) private var session
    @State private var isInView = false
    let tip: Tip

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Bool.self) { hint in
                // The middle of its words and its button. The line to the guide under them may still be covered.
                hint.bounds(of: .scrollView)?.contains(CGPoint(x: hint.size.width / 2, y: (hint.size.height - 44) / 2)) == true
            } action: { isInView = $0 }
            .task(id: isInView) {
                guard isInView, let ownerID = session.profile?.userID else { return }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                Tip.show(tip, on: session.data.accountDay(), ownerID: ownerID, defaults: session.defaults)
            }
    }
}

/// The tick of a saved meal. It lies above the pages and stays where the save button was, because the button is the
/// first thing to leave the screen when the page closes. It takes no touches and nothing waits for it.
private struct SavedTick: View {
    @State private var isOn = false

    var body: some View {
        DrawnTick(isOn: isOn, size: 44)
            .opacity(isOn ? 1 : 0)
            .animation(APEXMotion.calm, value: isOn)
            .task {
                isOn = true
                try? await Task.sleep(for: .milliseconds(900))
                isOn = false
            }
    }

    static func show(at centre: CGPoint) {
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let tick = UIHostingConfiguration { SavedTick() }.margins(.all, 0).makeContentView()
        tick.frame = CGRect(x: centre.x - 40, y: centre.y - 40, width: 80, height: 80)
        tick.isUserInteractionEnabled = false
        window?.addSubview(tick)
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            tick.removeFromSuperview()
        }
    }
}

private struct MealFoodPicker: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    let date: Date
    /// Opens already searching, when a guide line said what to look for.
    var initialQuery: String = ""
    /* Food Memory ranks against the meal being built, not the whole day. */
    var slot: String = "lunch"
    var blockID: String?
    var targetTime: String?
    var excludeMealID: UUID?
    let onAdd: (Food, Double, String) -> Void

    @State private var query = ""
    @State private var remoteResults: [Food] = []
    @State private var isSearching = false
    @State private var showScanner = false
    @State private var message: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var searchGate = FoodSearchRequestGate()
    @FocusState private var searchFocused: Bool
    @State private var configuring: Food?
    /// The food whose plus is a tick for a moment, because it just joined the meal.
    @State private var ticked: String?
    @State private var tick: Task<Void, Never>?
    @State private var opened = false
    /// This meal's favourites as the picker opened. A star set now counts the next time, so no row moves under a thumb.
    @State private var favourites: Set<String> = []
    /// The food that carries the hint about favourites, decided as the picker opens.
    @State private var hintedFood: String?
    /// The food that just went into the meal, named until the next one is searched.
    @State private var addedName: String?
    /// Whether the keyboard was up when a food was opened, so it is there again for the next one.
    @State private var resumesTyping = false
    @State private var newFood: OwnFood?
    @State private var savedFood: Food?

    private var accountFoods: [Food] {
        let ownerID = session.profile?.userID
        let visible = session.data.foods.filter { food in
            guard let foodOwnerID = food.ownerUserID else { return true }
            return ownerID != nil && foodOwnerID == ownerID
        }
        return FoodNutrientEvidence.overlayBundledNaturalFoodEvidence(visible)
    }

    private var memoryMode: MealMemory.Mode {
        MealMemory.normalizeMode(session.data.settings?.addons["meal_memory_mode"])
    }

    /* Repeatable starts for this slot, ranked out of logged history: recency,
       same weekday, matching block, time of day and how often it repeats. */
    private var history: MealMemory.Recommendations {
        MealMemory.rank(
            context: MealMemory.Context(
                day: date,
                slot: slot,
                mode: memoryMode,
                blockID: blockID,
                targetTime: targetTime,
                excludeMealID: excludeMealID
            ),
            meals: session.data.loggedMeals,
            entries: session.data.loggedFoodEntries,
            foods: accountFoods,
            presets: session.data.mealPresets,
            foodLimit: 12
        )
    }

    private func displayedFoods(_ history: MealMemory.Recommendations) -> [Food] {
        let prefs = Dictionary(uniqueKeysWithValues: session.data.foodPreferences.map { ($0.foodID.uuidString.lowercased(), $0) })
        func visible(_ foods: [Food]) -> [Food] {
            let ownerID = session.profile?.userID
            return foods.filter { food in
                let belongsToAccount = food.ownerUserID == nil || (ownerID != nil && food.ownerUserID == ownerID)
                return belongsToAccount && prefs[food.id.lowercased()]?.hidden != true
            }
        }
        if remoteResults.isEmpty == false { return visible(remoteResults) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty == false {
            return visible(MealMemory.searchFoods(
                query: trimmed,
                foods: accountFoods,
                preferences: session.data.foodPreferences,
                userID: session.profile?.userID
            ))
        }
        let memory = MealMemory.startingFoods(
            ranked: visible(history.foods), foods: visible(accountFoods), preferences: prefs,
            favourites: favourites, mode: memoryMode
        )
        /* A brand-new account has no history to rank, so the catalogue stays
           browsable instead of showing an empty list before the first search. */
        if memory.isEmpty {
            return visible(accountFoods)
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return memory
    }

    var body: some View {
        /* Rank once per render; every row reads the same remembered amounts. */
        let history = self.history
        let remembered: [String: MealMemory.Selection] = Dictionary(
            history.selections.map { ($0.foodID.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Button { showScanner = true } label: {
                            Label(language.text("Scan barcode"), systemImage: "barcode.viewfinder")
                                .font(APEXFont.body(14, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .frame(minHeight: 56)
                                .foregroundStyle(.white)
                                .background(APEXColor.amber.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    if isSearching { ProgressView(language.text("Searching FITR MAX Food Memory")).padding(.vertical, 18) }
                    if let message {
                        Text(language.text(message))
                            .font(APEXFont.body(12, weight: .medium, cap: 31))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(APEXColor.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                    }

                    ForEach(displayedFoods(history)) { food in
                        StackingRow(spacing: 12, from: .xxxLarge) {
                            /* Tapping the food opens the amount configurator,
                               matching the web composer. Only + quick-adds. */
                            Button {
                                configureAmount(for: food)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(food.localizedName(language.language))
                                        .font(APEXFont.body(15, weight: .bold, cap: 30))
                                        .foregroundStyle(APEXColor.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(foodSubtitle(food, remembered: remembered[food.id.lowercased()]))
                                        .font(APEXFont.body(10, weight: .medium))
                                        .foregroundStyle(APEXColor.secondaryInk)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("food-row-\(food.id)")
                            .accessibilityHint(language.text("Configure amount"))

                            FoodFavouriteButton(
                                id: food.id,
                                foodName: food.localizedName(language.language),
                                isFavourite: preference(for: food)?.isFavourite(in: slot) == true
                            ) { toggleFavourite(food) }

                            Button { quickAdd(food, remembered: remembered[food.id.lowercased()]) } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(APEXColor.amberDeep)
                                    .opacity(ticked == food.id ? 0 : 1)
                                    .frame(width: 48, height: 48)
                                    .background(APEXColor.amber.opacity(0.1), in: Circle())
                                    .overlay {
                                        DrawnTick(isOn: ticked == food.id, tint: APEXColor.amberDeep, size: 48)
                                            .opacity(ticked == food.id ? 1 : 0)
                                    }
                                    .animation(APEXMotion.calm, value: ticked)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("food-quick-add-\(food.id)")
                            .accessibilityLabel(language.format("Quick add %@", food.localizedName(language.language)))
                        }
                        .padding(14)
                        .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 21, style: .continuous))

                        if food.id == hintedFood, typedName.isEmpty {
                            TipRow(
                                text: language.text("Make it a favourite and it is first next time."),
                                action: (language.text("Make favourite"), { toggleFavourite(food) }),
                                topic: Tip.favourite.topic,
                                close: closeHint
                            )
                            // Closer to its own food than to the next one, which "it" could also mean.
                            .padding(.top, -6)
                            .modifier(TakesTheDay(tip: .favourite))
                        }
                    }

                    if !typedName.isEmpty { ownFoodRow }
                }
                .padding(16)
            }
            .background(APEXBackground())
            .navigationTitle(language.text("Food Memory"))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if let addedName {
                        Label(language.format("%@ added", addedName), systemImage: "checkmark.circle.fill")
                            .font(APEXFont.body(13, weight: .bold, cap: 26))
                            .foregroundStyle(APEXColor.ink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .padding(.horizontal, 18)
                            .accessibilityIdentifier("food-added")
                    }
                    FoodMemorySearchBar(
                        query: $query,
                        isFocused: $searchFocused,
                        placeholder: language.text("Search foods, aliases or brands"),
                        onSearch: { beginSearch() }
                    )
                }
            }
            .onChange(of: query) { _, typed in
                clearSearch()
                if !typed.isEmpty { addedName = nil }
            }
            .onChange(of: session.profile?.userID) { _, _ in clearSearch() }
            .onAppear {
                // The scanner covers the list, so it appears more than once.
                guard !opened else { return }
                opened = true
                query = initialQuery
                favourites = Set(session.data.foodPreferences.filter { $0.isFavourite(in: slot) }.map { $0.foodID.uuidString.lowercased() })
                guard initialQuery.isEmpty else { return }
                hintedFood = foodForTheHint()
                searchFocused = true
            }
            .onDisappear { cancelSearch() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(language.text("Done")) { dismiss() } }
            }
            .fullScreenCover(isPresented: $showScanner) {
                BarcodeScannerView(date: date) { food, amount, unit in
                    add(food, amount, unit)
                    showScanner = false
                }
            }
            .sheet(item: $newFood, onDismiss: {
                guard let food = savedFood else { return }
                savedFood = nil
                configuring = food
            }) { food in
                OwnFoodSheet(food) { saved in
                    show(saved, insteadOf: food.existing)
                    // The amount page of a corrected food already stands below.
                    if food.existing == nil { savedFood = saved } else { configuring = saved }
                }
                .environment(session)
                .apexTaskSheet()
            }
            .apexPopover(item: $configuring, maxHeightFraction: 0.9) { food in
                FoodAmountSheet(
                    food: food,
                    preference: preference(for: food),
                    remembered: remembered[food.id.lowercased()],
                    onClose: { configuring = nil },
                    onEdit: { newFood = $0 }
                ) { amount, unit in
                    add(food, amount, unit)
                    searchFocused = resumesTyping
                }
            }
        }
    }

    private var typedName: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The way on when no search knows the food. It keeps the words that were typed.
    private var ownFoodRow: some View {
        Button {
            resumesTyping = searchFocused
            searchFocused = false
            newFood = OwnFood(name: typedName)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("Add your own food"))
                        .font(APEXFont.body(15, weight: .bold, cap: 30))
                        .foregroundStyle(APEXColor.amberDeep)
                    Text(typedName)
                        .font(APEXFont.body(12, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(APEXColor.amberDeep)
                    .frame(width: 48, height: 48)
            }
            .padding(14)
            .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).stroke(APEXColor.amber.opacity(0.45), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("own-food-add")
    }

    /// Puts a food in the meal and leaves the search ready for the next one.
    private func add(_ food: Food, _ amount: Double, _ unit: String) {
        onAdd(food, amount, unit)
        query = ""
        let name = food.localizedName(language.language)
        addedName = name
        UIAccessibility.post(notification: .announcement, argument: language.format("%@ added", name))
        tick?.cancel()
        tick = Task {
            if ticked == food.id {
                // The same food again draws a new tick.
                ticked = nil
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
            }
            ticked = food.id
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            ticked = nil
        }
    }

    /// The first food of the list that was eaten in this meal on the last three days. Only while the meal has no
    /// favourite at all: beside another star it would not be first next time.
    private func foodForTheHint() -> String? {
        guard favourites.isEmpty, let ownerID = session.profile?.userID,
              Tip.mayShow(.favourite, on: session.data.accountDay(), ownerID: ownerID, defaults: session.defaults) else { return nil }
        let daily = UsualMeal.dailyFoods(block: slot, before: date.apexDateKey, ownerID: ownerID, data: session.data)
        guard !daily.isEmpty else { return nil }
        return displayedFoods(history).first { daily.contains($0.id.lowercased()) }?.id
    }

    private func closeHint() {
        guard hintedFood != nil, let ownerID = session.profile?.userID else { return }
        hintedFood = nil
        Tip.close(.favourite, on: session.data.accountDay(), ownerID: ownerID, defaults: session.defaults)
    }

    /// The results on screen are a copy, so a food that was typed in or corrected takes its place in them.
    private func show(_ food: Food?, insteadOf old: Food?) {
        message = nil
        guard !remoteResults.isEmpty, let food else { return }
        if let index = remoteResults.firstIndex(where: { $0.id == old?.id }) { remoteResults[index] = food }
        else { remoteResults.insert(food, at: 0) }
    }

    private func preference(for food: Food) -> FoodPreference? {
        UUID(uuidString: food.id).flatMap { id in
            session.data.foodPreferences.first { $0.foodID == id }
        }
    }

    private func toggleFavourite(_ food: Food) {
        guard let operation = session.accountOperationLease() else { return }
        let nextValue = preference(for: food)?.isFavourite(in: slot) != true
        if food.id == hintedFood { closeHint() }
        Task {
            do {
                try await session.setFoodFavourite(food, favourite: nextValue, in: slot, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                message = AuthFailureCopy.key(for: error)
            }
        }
    }

    private func configureAmount(for food: Food) {
        /* Let the search field resign in this transaction before the popup is
           inserted. Presenting both states together can leave the old search
           keyboard attached, so input aimed at the amount field goes nowhere. */
        resumesTyping = searchFocused
        searchFocused = false
        DispatchQueue.main.async {
            configuring = food
        }
    }

    /* + adds the remembered portion straight away. The default now comes
       from the same beginFoodSelection rules the web uses, so the quantity
       shown in the configurator and the quantity + adds are the same. */
    private func quickAdd(_ food: Food, remembered: MealMemory.Selection?) {
        guard let start = FoodPortionMath.quickAddSelection(
            food, preference: preference(for: food), remembered: remembered
        ) else {
            configureAmount(for: food)
            return
        }
        add(food, start.quantity, start.unit.rawValue)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /* The row states the amount the + button will actually log: the grams this
       food was last confirmed at, not an abstract per-100 figure. */
    private func foodSubtitle(_ food: Food, remembered: MealMemory.Selection?) -> String {
        let preference = preference(for: food)
        let start = FoodPortionMath.defaultSelection(food, preference: preference, remembered: remembered)
        let usedBefore = (preference?.usageCount ?? 0) > 0
            && preference?.usualAmount != nil
            && preference?.usualUnit != nil
        let saved = remembered != nil || usedBefore
        let lead = language.text(saved ? "Last used" : "Suggested portion")
        var parts = [lead + " · " + describeAmount(food, start.quantity, start.unit)]
        if let portion = FoodPortionMath.portion(food, quantity: start.quantity, unit: start.unit) {
            parts.append(language.format("%d kcal", Int(portion.kcal.rounded())))
        }
        if let brand = food.brand, !brand.isEmpty { parts.append(brand) }
        return parts.joined(separator: " · ")
    }

    private func describeAmount(_ food: Food, _ quantity: Double, _ unit: FoodUnitKind) -> String {
        let number = language.decimal(FoodQuantity.formatQuantity(quantity))
        switch unit {
        case .serving, .piece:
            let equivalent = FoodPortionMath.equivalentAmount(food, quantity: quantity, unit: unit)
            let basis = food.nutritionBasis == "per_100ml" ? "ml" : "g"
            let label = language.text(unit == .piece ? "piece" : "serving")
            guard let equivalent else { return "\(number) × \(label)" }
            return "\(number) × \(label) · \(Int(equivalent.rounded())) \(basis)"
        default:
            return "\(number) \(unit.rawValue)"
        }
    }

    private func beginSearch() {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2 else {
            clearSearch()
            return
        }
        guard let operation = session.accountOperationLease() else {
            clearSearch()
            return
        }
        searchTask?.cancel()
        let request = searchGate.begin()
        remoteResults = []
        isSearching = true
        message = nil
        searchTask = Task { @MainActor in
            await search(query: value, request: request, operation: operation)
        }
    }

    private func clearSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchGate.clear()
        remoteResults = []
        isSearching = false
        message = nil
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchGate.clear()
    }

    @MainActor
    private func search(
        query: String,
        request: FoodSearchRequest,
        operation: AccountOperationLease
    ) async {
        do {
            var onlineAvailable = true
            let results = try await session.searchFoods(query: query, operation: operation) { onlineAvailable = $0 }
            guard session.accountOperationIsCurrent(operation),
                  searchGate.canPublish(request, taskIsCancelled: Task.isCancelled) else { return }
            remoteResults = results
            if !onlineAvailable {
                message = "Online search is unavailable. Your saved Food Memory remains usable."
            } else {
                message = results.isEmpty ? "No reliable nutrition match was returned." : nil
            }
            isSearching = false
            searchTask = nil
        } catch is CancellationError {
            guard session.accountOperationIsCurrent(operation),
                  searchGate.isCurrent(request) else { return }
            isSearching = false
            searchTask = nil
        } catch {
            guard session.accountOperationIsCurrent(operation),
                  searchGate.canPublish(request, taskIsCancelled: Task.isCancelled) else { return }
            remoteResults = []
            message = "Online search is unavailable. Your saved Food Memory remains usable."
            isSearching = false
            searchTask = nil
        }
    }
}

private struct PresetCreationSheet: View {
    @State private var language = LanguageState.shared
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let mealSlot: String
    let items: [MealComposerItem]
    let onSaved: () -> Void

    @State private var title = ""
    @State private var subtitle = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var confirmsOmission = false

    private var kept: [MealComposerItem] { items.filter(\.fitsPreset) }
    private var omittedNames: String { items.filter { !$0.fitsPreset }.map(\.name).joined(separator: ", ") }

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(language.text("Keep this combination"))
                    .font(APEXFont.display(24))
                TextField(language.text("Preset title"), text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(APEXFont.display(18, cap: 31))
                TextField(language.text("Subtitle (optional)"), text: $subtitle)
                    .textFieldStyle(.roundedBorder)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // the example text of a field is one line
                Button {
                    if kept.count < items.count { confirmsOmission = true } else { save() }
                } label: {
                    if isSaving { ProgressView().tint(.white) }
                    else { Text(language.text("Save preset")) }
                }
                .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.amber))
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                Text(language.text("Presets are reusable food groups. Add several presets to one meal without renaming the meal itself."))
                    .font(APEXFont.body(12, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(APEXBackground())
            .navigationTitle(language.text("Create preset"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(language.text("Cancel")) { dismiss() } } }
            .alert(language.text("Could not save preset"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) { Button(language.text("OK"), role: .cancel) {} } message: { Text(language.text(errorMessage ?? "Please try again.")) }
            .alert(language.text("Create preset"), isPresented: $confirmsOmission) {
                if kept.isEmpty {
                    Button(language.text("OK"), role: .cancel) {}
                } else {
                    Button(language.text("Continue")) { save() }
                    Button(language.text("Cancel"), role: .cancel) {}
                }
            } message: {
                Text(language.format("These foods cannot be kept in a preset: %@", omittedNames))
            }
        }
    }

    private func save() {
        guard let operation = session.accountOperationLease() else { return }
        Task { await save(operation: operation) }
    }

    @MainActor
    private func save(operation: AccountOperationLease) async {
        isSaving = true
        defer {
            if session.accountOperationIsCurrent(operation) {
                isSaving = false
            }
        }
        do {
            _ = try await session.saveMealPreset(
                name: title,
                mealSlot: mealSlot,
                items: kept,
                subtitle: subtitle,
                operation: operation
            )
            guard session.accountOperationIsCurrent(operation) else { return }
            onSaved()
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            guard session.accountOperationIsCurrent(operation) else { return }
            errorMessage = AuthFailureCopy.key(for: error)
        }
    }
}
