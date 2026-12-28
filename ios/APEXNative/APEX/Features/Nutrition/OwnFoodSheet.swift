import SwiftUI

/// The label of a food no search knows, typed in once and found from then on.
struct OwnFoodSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var draft: OwnFood
    /// Problems are named from the first try on, not while the first number is still being typed.
    @State private var tried = false
    @State private var energyAsked = false
    @State private var showsMore: Bool
    @State private var isSaving = false
    @State private var confirmsDeletion = false
    @State private var confirmsDiscard = false
    @State private var errorMessage: String?
    @FocusState private var focus: OwnFood.Field?

    /// The page as it opened, so typed numbers are not dropped without a question.
    private let opened: OwnFood
    /// The food as it was saved, or nil once it was deleted.
    let onDone: (Food?) -> Void

    init(_ food: OwnFood, onDone: @escaping (Food?) -> Void) {
        opened = food
        _draft = State(initialValue: food)
        _showsMore = State(initialValue: OwnFood.Field.optional.contains { food.text[$0] != nil })
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(language.text("Type the numbers from the label. Only you can see this food."))
                            .font(APEXFont.body(13, weight: .medium))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                        GlassCard(radius: 24, padding: 16) {
                            VStack(alignment: .leading, spacing: 14) {
                                nameField
                                Divider()
                                MenuChoice(title: language.text("The label says"), selection: $draft.basis) {
                                    Text(language.format("Per 100 %@", "g")).tag(OwnFood.Basis.per100g)
                                    Text(language.format("Per 100 %@", "ml")).tag(OwnFood.Basis.per100ml)
                                    Text(language.text("Per serving")).tag(OwnFood.Basis.perServing)
                                }
                                .accessibilityIdentifier("own-food-basis")
                                if draft.basis == .perServing { numberField(.servingWeight, "Weight of one serving") }
                                numberField(.kcal, "Calories", unit: "kcal")
                                numberField(.protein, "Protein")
                                numberField(.carbs, "Carbs")
                                numberField(.fat, "Fat")
                                if showsMore {
                                    numberField(.fibre, "Dietary fibre")
                                    numberField(.sugar, "Total sugars")
                                    numberField(.saturatedFat, "Saturated fat")
                                    numberField(.salt, "Salt")
                                } else {
                                    Button { showsMore = true } label: {
                                        Label(language.text("More: fibre, sugar, saturated fat, salt"), systemImage: "chevron.down")
                                            .font(APEXFont.body(14, weight: .semibold))
                                            .foregroundStyle(APEXColor.amberDeep)
                                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("own-food-more")
                                }
                            }
                        }
                        if let barcode = draft.barcode {
                            Label(language.format("The next scan of barcode %@ finds this food.", barcode), systemImage: "barcode")
                                .font(APEXFont.body(12, weight: .medium))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("own-food-barcode")
                        }
                        if draft.existing != nil {
                            Button(role: .destructive) { confirmsDeletion = true } label: {
                                Label(language.text("Delete this food"), systemImage: "trash")
                                    .font(APEXFont.body(14, weight: .bold))
                                    .foregroundStyle(APEXColor.danger)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("own-food-delete")
                            .confirmationDialog(
                                language.text("Delete this food?"), isPresented: $confirmsDeletion, titleVisibility: .visible
                            ) {
                                Button(language.text("Delete"), role: .destructive) { delete() }
                                Button(language.text("Cancel"), role: .cancel) {}
                            } message: {
                                Text(language.text("It no longer appears in your searches. Meals you already logged keep it."))
                            }
                        }
                    }
                    .padding(18)
                }
                .scrollDismissesKeyboard(.interactively)
                // The next field and the words under it stay in sight over the keyboard.
                .onChange(of: focus) { _, field in
                    guard let field else { return }
                    withAnimation(reduceMotion ? nil : .snappy) { page.scrollTo(field, anchor: textSize.isAccessibilitySize ? .top : .center) }
                }
            }
            .background(APEXBackground())
            .navigationTitle(language.text("Your own food"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel")) {
                        if draft.says(theSameAs: opened) { dismiss() } else { confirmsDiscard = true }
                    }
                    .confirmationDialog(
                        language.text("Discard unsaved changes?"), isPresented: $confirmsDiscard, titleVisibility: .visible
                    ) {
                        Button(language.text("Discard"), role: .destructive) { dismiss() }
                        Button(language.text("Keep editing"), role: .cancel) {}
                    }
                }
            }
            // At the largest sizes the button over the keyboard would leave no room for the field being typed in.
            .safeAreaInset(edge: .bottom) { if focus == nil || !textSize.isAccessibilitySize { saveButton } }
            .alert(language.text("Could not save this food"), isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button(language.text("OK"), role: .cancel) {} } message: { Text(language.text(errorMessage ?? "Please try again.")) }
        }
        .interactiveDismissDisabled()
        .onAppear { if draft.existing == nil { focus = draft.text[.name]?.isEmpty == false ? .kcal : .name } }
        .onChange(of: draft.text) { _, _ in energyAsked = false }
        .onChange(of: draft.basis) { _, _ in energyAsked = false }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(language.text("Name"))
                .font(APEXFont.body(12, weight: .bold))
                .foregroundStyle(APEXColor.secondaryInk)
                .accessibilityHidden(true)
            // The heading above says the same, and at the largest sizes the words here would be cut off.
            TextField(textSize.isAccessibilitySize ? "" : language.text("Food name"), text: text(.name), axis: .vertical)
                .font(APEXFont.display(20, cap: 40))
                .focused($focus, equals: .name)
                .submitLabel(.next)
                .accessibilityLabel(language.text("Food name"))
                .accessibilityHint(problem(.name) ?? "")
                .accessibilityIdentifier("own-food-name")
                .frame(minHeight: 44)
            problemText(.name)
        }
        .id(OwnFood.Field.name)
    }

    private func numberField(_ field: OwnFood.Field, _ title: String, unit: String = "g") -> some View {
        VStack(alignment: .leading, spacing: 5) {
            StackingRow(spacing: 12) {
                Text(language.text(title))
                    .font(APEXFont.body(15, weight: .semibold))
                    .foregroundStyle(APEXColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    TextField("", text: text(field))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(APEXFont.mono(17, weight: .bold))
                        .foregroundStyle(APEXColor.ink)
                        .focused($focus, equals: field)
                        .accessibilityLabel("\(language.text(title)), \(unit)")
                        .accessibilityHint(problem(field) ?? "")
                        .accessibilityIdentifier("own-food-\(field)")
                        .padding(.leading, 12)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle()).onTapGesture { focus = field }
                    Text(unit).font(APEXFont.body(13, weight: .semibold)).foregroundStyle(APEXColor.secondaryInk)
                        .accessibilityHidden(true)
                    if focus == field { HideKeyboardButton { focus = nil } }
                }
                .padding(.trailing, focus == field ? 6 : 12)
                .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 156)
                .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(problem(field) == nil ? .clear : APEXColor.danger, lineWidth: 1.5))
            }
            problemText(field)
        }
        .id(field)
    }

    @ViewBuilder
    private func problemText(_ field: OwnFood.Field) -> some View {
        if let problem = problem(field) {
            Text(problem)
                .font(APEXFont.body(13, weight: .semibold))
                .foregroundStyle(problems[field] == nil ? APEXColor.amberDeep : APEXColor.danger)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("own-food-problem-\(field)")
        }
    }

    private var problems: [OwnFood.Field: String] { tried ? draft.problems : [:] }

    private func problem(_ field: OwnFood.Field) -> String? {
        if let problem = problems[field] { return language.text(problem) }
        guard field == .kcal, energyAsked, let energy = draft.questionableEnergy else { return nil }
        return language.format(
            "Protein, carbs and fat give about %d kcal, not %d. Is this what the label says?", energy.fromMacros, energy.typed
        )
    }

    private func text(_ field: OwnFood.Field) -> Binding<String> {
        Binding(get: { draft.text[field] ?? "" }, set: { typed in
            // The name takes several lines when it is long, and there the Return key types a line.
            if field == .name, typed.hasSuffix("\n") { focus = .kcal }
            draft.text[field] = typed.replacingOccurrences(of: "\n", with: field == .name && typed.hasSuffix("\n") ? "" : " ")
        })
    }

    private var saveButton: some View {
        Button(action: save) {
            Text(language.text(energyAsked && draft.questionableEnergy != nil ? "Save anyway" : "Save"))
        }
        .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.amber))
        .disabled(isSaving)
        .accessibilityIdentifier("own-food-save")
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func save() {
        tried = true
        if let first = OwnFood.Field.allCases.first(where: { draft.problems[$0] != nil }) {
            if OwnFood.Field.optional.contains(first) { showsMore = true }
            focus = first
            announce(first)
        } else if draft.questionableEnergy != nil, !energyAsked {
            energyAsked = true
            focus = nil
            announce(.kcal)
        } else {
            finish { operation in
                guard let food = draft.food(ownerID: operation.ownerID) else { return nil }
                try await session.saveOwnFood(food, operation: operation)
                return food
            }
        }
    }

    private func delete() {
        guard let food = draft.existing else { return }
        finish { operation in
            try await session.deleteOwnFood(food, operation: operation)
            return nil
        }
    }

    private func finish(_ work: @escaping @MainActor (AccountOperationLease) async throws -> Food?) {
        guard !isSaving else { return }
        guard let operation = session.accountOperationLease() else { errorMessage = "Please try again."; return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let food = try await work(operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                // A deleted food comes back as nothing.
                if food != nil { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                onDone(food)
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                errorMessage = AuthFailureCopy.key(for: error)
            }
        }
    }

    private func announce(_ field: OwnFood.Field) {
        if let problem = problem(field) { UIAccessibility.post(notification: .announcement, argument: problem) }
    }
}
