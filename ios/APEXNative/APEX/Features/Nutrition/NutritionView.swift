import SwiftUI

struct NutritionView: View {
    @Environment(AppSession.self) private var session
    private var selectedDate: Date {
        get { session.browsingDate }
        nonmutating set { session.browsingDate = newValue }
    }
    @State private var showAddActivity = false
    @State private var showActivityGuide = false
    @State private var showTargetEditor = false
    @State private var showCalendar = false
    @State private var showMealSlotPicker = false
    @State private var composerRequest: MealComposerRequest?
    @State private var language = LanguageState.shared

    private var dayKey: String { selectedDate.apexDateKey }
    private var dayActivities: [ActivityLog] {
        guard let ownerID = session.profile?.userID else { return [] }
        return session.data.activityLogs
            .filter { $0.userID == ownerID && $0.date == dayKey }
            .sorted { $0.createdAt < $1.createdAt }
    }
    private var dayWearableActiveCalories: Int? {
        guard let profile = session.profile else { return nil }
        return WearableActivityRecord.activeCalories(
            on: dayKey,
            settings: session.data.settings,
            ownerID: profile.userID
        )
    }
    private var targets: NutritionTargets? { session.data.nutritionTargets(on: dayKey) }
    /// A day that kept earlier targets shows them without today's goal and level, which did not set them.
    private var namesTodaysGoal: Bool { session.data.pastTargets(on: dayKey) == nil }

    private var goalLabel: String {
        guard let goal = session.profile?.goal else { return "Goal" }
        return NutritionGoalPolicy.preset(
            for: goal,
            context: NutritionGoalPolicy.context(from: session.data.settings)
        ).label
    }

    /* Mirrors the web's collapsed supplement row: "3/7 · 17 Aug" */
    private var supplementSummary: String {
        let activeIDs = Set(session.activeSupplements.map(\.id))
        let total = activeIDs.count
        let done = session.data.supplementLogs.filter {
            $0.userID == session.profile?.userID && $0.date == dayKey && activeIDs.contains($0.supplementID)
        }.count
        let day = selectedDate.formatted(.dateTime.day().month(.abbreviated).gregorian(language.language.locale))
        return "\(min(done, total))/\(total) · \(day)"
    }

    var body: some View {
        VStack(spacing: 8) {
            nutritionHeader
                .padding(.horizontal, 18)
                .padding(.top, 10)

            /* The web renders its top bar once for every page, so the mode
               switch is reachable from nutrition too. Native only had it on
               the two portal screens. */
            HStack {
                PortalModeSwitcher()
                Spacer()
            }
            .padding(.horizontal, 18)

            APEXDateNavigator(
                date: selectedDate,
                onPrevious: { changeDate(-1) },
                onNext: { changeDate(1) },
                onOpenCalendar: { showCalendar = true }
            )
            .padding(.horizontal, 18)

            ScrollView {
                /* Not lazy: the 900pt Dayline is taller than the viewport, and
                   a lazy stack never materialised what follows it, so the page
                   stopped scrolling at the timeline and the sections below were
                   unreachable. The page holds a handful of cards, so building
                   them all costs nothing. */
                VStack(spacing: 22) {
                    if let targets {
                        VStack(spacing: 0) {
                            NutritionGlanceCard(
                                date: selectedDate,
                                targets: targets,
                                onEditTargets: { showTargetEditor = true },
                                canEditTargets: session.coachClientPolicy.canRebuildFitnessPlan,
                                onOpenCalendar: { showCalendar = true }
                            )
                            MealPlanCard(place: .nutrition, date: selectedDate, gap: 22)
                        }
                    }
                    /*
                     * Web parity: only what you act on every day stays open.
                     * Reference and configuration sit behind a disclosure the
                     * way the web page does, which is why the web fits this
                     * page in four screens where the native build needed nine.
                     */
                    if let targets {
                        APEXDaylineView(
                            date: selectedDate,
                            onOpenComposer: { composerRequest = $0 },
                            onAddMeal: { showMealSlotPicker = true },
                            compact: false
                        )

                        NutrientPatternsCard(date: selectedDate)

                        CollapsibleSection(
                            id: "activities",
                            title: language.text("Activity & nutrition targets"),
                            subtitle: !targets.isPublishable
                                ? language.text("This target needs review before use.")
                                : namesTodaysGoal
                                ? language.format(
                                    "%d kcal · %@ · %@",
                                    targets.targetCalories,
                                    language.text(targets.level.title),
                                    language.text(goalLabel)
                                )
                                : language.format("%d kcal", targets.targetCalories)
                        ) {
                            VStack(spacing: 18) {
                                TodaysActivitiesPanel(
                                    date: selectedDate,
                                    logs: dayActivities,
                                    targets: targets,
                                    onAdd: { showAddActivity = true },
                                    onGuide: { showActivityGuide = true }
                                )
                                DailyTargetsCard(
                                    targets: targets,
                                    precise: EnergyEngine.hasMeaningfulActivity(
                                        wearableActiveCalories: dayWearableActiveCalories,
                                        logs: dayActivities
                                    ),
                                    namesGoal: namesTodaysGoal
                                )
                            }
                        }

                        GlassCard(radius: 32, padding: 22) {
                            VStack(alignment: .leading, spacing: 14) {
                                let title = Text(language.text("Supplements")).font(APEXFont.display(24))
                                let summary = Text(supplementSummary)
                                    .font(APEXFont.mono(11))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                ViewThatFits(in: .horizontal) {
                                    HStack(alignment: .firstTextBaseline) { title; Spacer(minLength: 8); summary }
                                    VStack(alignment: .leading) { title; summary }
                                }
                                SupplementStackEditor(date: selectedDate, showsHeader: false)
                            }
                        }

                        DailyLogCard(
                            date: selectedDate,
                            targets: targets,
                            onAdjustActivities: { showAddActivity = true }
                        )

                        CollapsibleSection(
                            id: "assessment",
                            title: language.text("FITR MAX assessment"),
                            subtitle: language.text("Your logged activity and nutrition priorities.")
                        ) {
                            BodyAssessmentCard(targets: targets, date: selectedDate)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 28)
.dockClearance()
            }
            .refreshable { await session.refresh() }
        }
        .apexEdgeDateSwipe(onPrevious: { changeDate(-1) }, onNext: { changeDate(1) })
        .background(Color.clear)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAddActivity) {
            AddActivitySheet(date: selectedDate)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showActivityGuide) {
            ActivityGuideSheet()
                .apexTransientSheet()
                .presentationDragIndicator(.visible)
        }
        .apexPopover(isPresented: $showTargetEditor) {
            NutritionTargetSheet(date: selectedDate, onClose: { showTargetEditor = false })
                .environment(session)
        }
        .sheet(isPresented: $showCalendar) {
            NutritionCalendarSheet(selectedDate: selectedDate) { selectedDate = $0 }
                /* A month grid is six rows tall, so opening at full height left
                   the bottom third empty. */
                .apexTransientSheet(.fraction(0.74))
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showMealSlotPicker) {
            MealSlotPickerSheet(date: selectedDate) { composerRequest = $0 }
                .apexTransientSheet()
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $composerRequest) { request in
            MealComposerView(request: request)
        }
        .task(id: dayKey) {
            guard let operation = session.accountOperationLease() else { return }
            do {
                try await session.prefillEventActivitiesIfNeeded(
                    for: selectedDate,
                    operation: operation
                )
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func changeDate(_ offset: Int) {
        withAnimation(.snappy) {
            selectedDate = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) ?? selectedDate
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private var nutritionHeader: some View {
        APEXTopBar(profile: session.profile) {
            session.openPortalDestination(.settings)
        }
    }

}

private struct TodaysActivitiesPanel: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    let date: Date
    let logs: [ActivityLog]
    let targets: NutritionTargets?
    let onAdd: () -> Void
    let onGuide: () -> Void

    private var resolvedActivity: WearableActivityEngine.Resolution {
        let wearable = WearableActivityRecord
            .history(from: session.data.settings?.addons["watch_activity_history"])
            .last { $0.date == date.apexDateKey }
        return WearableActivityEngine.resolve(
            persona: session.profile?.bespokePersona,
            wearable: wearable,
            logs: logs
        )
    }

    private var hasMeaningfulActivity: Bool {
        EnergyEngine.hasMeaningfulActivity(
            wearableActiveCalories: resolvedActivity.activeCalories,
            logs: logs
        )
    }

    private var catalog: [String: ActivityType] {
        Dictionary(uniqueKeysWithValues: session.data.activityTypes.map { ($0.id, $0) })
    }

    var body: some View {
        GlassCard(radius: 32, padding: 20) {
            VStack(alignment: .leading, spacing: 17) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(language.text("Today's Activities"))
                            .font(APEXFont.display(25))
                        Text(language.text(hasMeaningfulActivity ? "Precise mode · computed from your day" : "Quick mode"))
                            .font(APEXFont.body(13, weight: .semibold))
                            .foregroundStyle(hasMeaningfulActivity ? APEXColor.amberDeep : APEXColor.secondaryInk)
                    }
                    Spacer()
                    Button(action: onGuide) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 22, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("Activity guide"))
                }

                if let targets, targets.isPublishable {
                    StackingRow(alignment: .firstTextBaseline, from: .xxxLarge) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(resolvedActivity.activeCalories)")
                                .font(APEXFont.display(44))
                                .contentTransition(.numericText())
                            Text(language.text("NET ACTIVITY KCAL"))
                                .font(APEXFont.mono(9))
                                .tracking(1.4)
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                        .frame(maxWidth: textSize >= .xxxLarge ? .infinity : nil, alignment: .leading)
                        if textSize < .xxxLarge { Spacer() }
                        VStack(alignment: textSize >= .xxxLarge ? .leading : .trailing, spacing: 5) {
                            Text(language.text(targets.estimatedLevel.title).uppercased(with: language.language.locale))
                                .font(APEXFont.mono(11))
                                .tracking(1.1)
                                .foregroundStyle(APEXColor.amberDeep)
                            Text(language.format("PAL %.2f · %d kcal day", targets.pal, targets.tdee))
                                .font(APEXFont.body(12, weight: .semibold))
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                    }
                    .padding(16)
                    .background(APEXColor.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }

                if !logs.isEmpty {
                    VStack(spacing: 9) {
                        ForEach(logs) { log in
                            StackingRow(spacing: 11, from: .xxxLarge) {
                                Image(systemName: systemIcon(catalog[log.typeID]?.icon ?? "figure.walk"))
                                    .font(.system(size: 17))
                                    .foregroundStyle(APEXColor.amberDeep)
                                    .frame(width: 32, height: 32)
                                    .background(APEXColor.amber.opacity(0.12), in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(language.text(catalog[log.typeID]?.name ?? "Activity"))
                                        .font(APEXFont.body(14, weight: .bold, cap: 30))
                                    Text(detail(log))
                                        .font(APEXFont.body(11, weight: .medium))
                                        .foregroundStyle(APEXColor.secondaryInk)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Text(language.format("%d kcal", Int(log.computedKcal.rounded())))
                                    .font(APEXFont.mono(11))
                                Button(role: .destructive) {
                                    guard let operation = session.accountOperationLease() else { return }
                                    Task {
                                        do {
                                            try await session.removeActivity(log, operation: operation)
                                        } catch is CancellationError {
                                            return
                                        } catch {
                                            guard session.accountOperationIsCurrent(operation) else { return }
                                            session.showAlert(for: error)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(APEXColor.secondaryInk.opacity(0.6))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(language.format("Remove %@", language.text(catalog[log.typeID]?.name ?? "Activity")))
                            }
                            .padding(12)
                            .background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                    }
                }

                CompletedWorkoutHistoryCards(
                    date: date.apexDateKey,
                    accent: APEXColor.amber
                )

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        ForEach(frequentTypes.prefix(5)) { type in
                            Button {
                                guard let operation = session.accountOperationLease() else { return }
                                Task {
                                    do {
                                        try await session.addActivity(
                                            type: type,
                                            date: date,
                                            durationMinutes: type.defaultDurationMinutes,
                                            operation: operation
                                        )
                                    } catch is CancellationError {
                                        return
                                    } catch {
                                        guard session.accountOperationIsCurrent(operation) else { return }
                                        session.showAlert(for: error)
                                    }
                                }
                            } label: {
                                Label(language.text(type.name), systemImage: systemIcon(type.icon))
                                    .font(APEXFont.body(12, weight: .semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 40)
                                    .background(.white.opacity(0.66), in: Capsule())
                                    .overlay(Capsule().stroke(.white.opacity(0.9)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button(action: onAdd) {
                    Label(language.text("Add activity block"), systemImage: "plus")
                        .font(APEXFont.body(17, weight: .bold, cap: 30))
                }
                .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.amber))

                HStack(spacing: 10) {
                    if logs.isEmpty, yesterdayLogs.isEmpty == false {
                        Button {
                            guard let operation = session.accountOperationLease() else { return }
                            Task {
                                do {
                                    try await session.repeatYesterday(
                                        onto: date,
                                        operation: operation
                                    )
                                } catch is CancellationError {
                                    return
                                } catch {
                                    guard session.accountOperationIsCurrent(operation) else { return }
                                    session.showAlert(for: error)
                                }
                            }
                        } label: {
                            Label(language.text("Repeat yesterday"), systemImage: "arrow.uturn.backward.circle")
                        }
                        .buttonStyle(.bordered)
                    }
                    if logs.isEmpty == false {
                        Button(role: .destructive) {
                            guard let operation = session.accountOperationLease() else { return }
                            Task {
                                do {
                                    try await session.clearActivities(
                                        on: date,
                                        operation: operation
                                    )
                                } catch is CancellationError {
                                    return
                                } catch {
                                    guard session.accountOperationIsCurrent(operation) else { return }
                                    session.showAlert(for: error)
                                }
                            }
                        } label: {
                            Label(language.text("Clear day"), systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
        }
    }

    private var yesterdayLogs: [ActivityLog] {
        guard
            let ownerID = session.profile?.userID,
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: date)
        else { return [] }
        return session.data.activityLogs.filter {
            $0.userID == ownerID && $0.date == yesterday.apexDateKey
        }
    }

    private var frequentTypes: [ActivityType] {
        let counts = Dictionary(grouping: session.data.activityLogs, by: \.typeID).mapValues(\.count)
        return session.data.activityTypes.sorted { (counts[$0.id] ?? 0) > (counts[$1.id] ?? 0) }
    }

    private func detail(_ log: ActivityLog) -> String {
        if let distance = log.distanceKM { return language.format("%.1f km", distance) }
        if let duration = log.durationMinutes {
            return log.quantity > 1
                ? language.format("%d min × %d", duration, Int(log.quantity))
                : language.format("%d min", duration)
        }
        if log.typeID == "incidental-steps" { return language.format("%d steps", Int(log.quantity)) }
        return language.format("× %d", Int(log.quantity))
    }
}

private struct DailyTargetsCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let targets: NutritionTargets
    let precise: Bool
    let namesGoal: Bool

    private var activeGoalLabel: String {
        guard let goal = session.profile?.goal else { return "Goal" }
        return NutritionGoalPolicy.preset(
            for: goal,
            context: NutritionGoalPolicy.context(from: session.data.settings)
        ).label
    }

    var body: some View {
        GlassCard(radius: 32, padding: 20) {
            VStack(alignment: .leading, spacing: 20) {
                StackingRow(from: .xxxLarge) {
                    Text(language.text("Daily targets"))
                        .font(APEXFont.display(27, cap: 44))
                    if textSize < .xxxLarge { Spacer() }
                    if namesGoal {
                        Text(language.text(activeGoalLabel).uppercased(with: language.language.locale))
                            .font(APEXFont.mono(10, cap: 19))
                            .tracking(1.2)
                            .foregroundStyle(APEXColor.amberDeep)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(APEXColor.amber.opacity(0.1), in: Capsule())
                    }
                }

                if targets.isPublishable {
                    VStack(spacing: 20) {
                        TileRow(spacing: 25) {
                            targetMetric("CALORIES", "\(targets.targetCalories)", APEXColor.amberDeep)
                            targetMetric("PROTEIN", language.format("%d g", targets.proteinG), APEXColor.ink)
                        }
                        TileRow(spacing: 25) {
                            targetMetric("FAT", language.format("%d g", targets.fatG), APEXColor.ink)
                            targetMetric("CARBS", language.format("%d g", targets.carbsG), APEXColor.ink)
                        }
                    }

                    Divider().opacity(0.55)

                    // Long languages stack the two; the no-break space keeps the figure with its unit. Text is never scaled down.
                    let bmr = Text(language.format("BMR: %d", targets.bmr))
                    let estimate = Text(language.format("This day's estimate: %d kcal", targets.tdee).replacingOccurrences(of: " kcal", with: "\u{00A0}kcal"))
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) { bmr; estimate }
                        VStack(alignment: .leading, spacing: 4) { bmr; estimate }
                    }
                    .font(APEXFont.body(13, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)

                    Label(language.text(restingEnergyLabel), systemImage: "function")
                        .font(APEXFont.body(12, weight: .semibold, cap: 21))
                        .foregroundStyle(APEXColor.secondaryInk)

                    Label(language.text(targetProvenanceLabel), systemImage: "checkmark.seal")
                        .font(APEXFont.body(12, weight: .semibold, cap: 21))
                        .foregroundStyle(APEXColor.secondaryInk)
                }

                if !targets.reviewReasons.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        if targets.requiresReview {
                            Label(language.text("This target needs review before use."), systemImage: "exclamationmark.triangle.fill")
                                .font(APEXFont.body(13, weight: .bold))
                        }
                        ForEach(targets.reviewReasons.sorted { $0.rawValue < $1.rawValue }, id: \.self) { reason in
                            Text("\(targets.requiresReview ? "• " : "")\(language.text(reason.message))")
                                .font(APEXFont.body(12, weight: .medium, cap: 27))
                        }
                    }
                    .foregroundStyle(APEXColor.amberDeep)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(APEXColor.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if !precise {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(language.text("QUICK MODE"))
                            .font(APEXFont.mono(9))
                            .tracking(1.5)
                            .foregroundStyle(APEXColor.secondaryInk)
                        FlowLayout(spacing: 8) {
                            ForEach(ActivityLevel.allCases, id: \.self) { level in
                                Button(language.text(level.title)) {
                                    guard let operation = session.accountOperationLease() else { return }
                                    Task {
                                        do {
                                            try await session.setActivityLevel(
                                                level,
                                                operation: operation
                                            )
                                        } catch is CancellationError {
                                            return
                                        } catch {
                                            guard session.accountOperationIsCurrent(operation) else { return }
                                            session.showAlert(for: error)
                                        }
                                    }
                                }
                                .buttonStyle(ChoicePillStyle(selected: session.profile?.activityLevel == level))
                            }
                        }
                    }
                } else {
                    Label(language.text("Activity energy is tracked separately and never raises your food target automatically."), systemImage: "shield.lefthalf.filled")
                        .font(APEXFont.body(12, weight: .semibold, cap: 30))
                        .foregroundStyle(APEXColor.secondaryInk)
                }

                NutritionGoalPresetPicker(
                    presets: NutritionGoalPolicy.presets(
                        context: NutritionGoalPolicy.context(from: session.data.settings)
                    ).map { $0.applied(to: session.data.weighedProfile(), settings: session.data.settings) },
                    selected: session.profile?.goal,
                    onSelect: { goal in
                        guard let operation = session.accountOperationLease() else { return }
                        Task {
                            do {
                                try await session.setGoal(goal, operation: operation)
                            } catch is CancellationError {
                                return
                            } catch {
                                guard session.accountOperationIsCurrent(operation) else { return }
                                session.showAlert(for: error)
                            }
                        }
                    }
                )
                .disabled(!targets.isPublishable)
                .opacity(targets.isPublishable ? 1 : 0.55)

            }
        }
    }

    private var restingEnergyLabel: String {
        switch targets.restingEnergyProvenance {
        case .indirectCalorimetry: "Indirect calorimetry measurement"
        case .legacyUserEntered: "Saved resting-energy value · source not verified"
        case .bodyCompositionEstimate: "Body-composition estimate"
        case .mifflinEstimate: "Mifflin–St Jeor estimate"
        }
    }

    private var targetProvenanceLabel: String {
        switch targets.targetProvenance {
        case .authoredProtocol: "Bespoke target authored for this account"
        case .calculatedEstimate: "Calculated from your profile and plan"
        }
    }

    private func targetMetric(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(language.text(label))
                .font(APEXFont.mono(10))
                .foregroundStyle(APEXColor.secondaryInk)
            Text(value)
                .font(APEXFont.display(36))
                .foregroundStyle(color)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MealTimeline: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    let date: Date
    let targets: NutritionTargets

    private var plan: [AdaptiveMeal] {
        AdaptiveMealPlanEngine.build(
            meals: session.data.meals,
            targets: targets,
            dayLabel: targets.level.title
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(language.text("Meal timeline"))
                .font(APEXFont.display(28))
            Text(language.text("Portions adapt to your activity and goal selection."))
                .font(APEXFont.body(14, weight: .medium))
                .foregroundStyle(APEXColor.secondaryInk)

            ForEach(plan) { prescription in
                let meal = prescription.source
                let checked = session.data.mealLogs.contains { $0.date == date.apexDateKey && $0.mealID == meal.id }
                Button {
                    guard let operation = session.accountOperationLease() else { return }
                    Task {
                        do {
                            try await session.toggleMeal(
                                meal,
                                on: date,
                                operation: operation
                            )
                        } catch is CancellationError {
                            return
                        } catch {
                            guard session.accountOperationIsCurrent(operation) else { return }
                            session.showAlert(for: error)
                        }
                    }
                } label: {
                    GlassCard(radius: 27, padding: 18) {
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(checked ? APEXColor.amber : APEXColor.amberDeep)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(meal.time)
                                        .font(APEXFont.mono(16))
                                        .foregroundStyle(APEXColor.amberDeep)
                                    Text(language.text(meal.name))
                                        .font(APEXFont.display(19))
                                }
                                Text(language.text(meal.foods))
                                    .font(APEXFont.body(14, weight: .medium))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                    .multilineTextAlignment(.leading)
                                Text(language.format("%d kcal   P %d   F %d   C %d", prescription.kcal, prescription.proteinG, prescription.fatG, prescription.carbsG))
                                    .font(APEXFont.mono(11))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                Text(language.text(prescription.portionNote))
                                    .font(APEXFont.body(11, weight: .bold))
                                    .foregroundStyle(APEXColor.amberDeep)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background(APEXColor.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .opacity(checked ? 0.64 : 1)
                }
                .buttonStyle(.plain)
            }
        }
    }

}

private struct NutrientPatternsCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var language = LanguageState.shared
    @State private var period: NutrientPatternPeriod = .week
    @State private var showAllRows = false

    let date: Date

    private var summary: NutrientPatternSummary {
        guard let ownerID = session.profile?.userID else {
            return NutrientPatternEngine.summarize(
                meals: [], entries: [], ownerID: UUID(),
                anchorDate: date.apexDateKey, period: period
            )
        }
        return NutrientPatternEngine.summarize(
            meals: session.data.loggedMeals.map {
                NutrientPatternMeal(id: $0.id, userID: $0.userID, localDate: $0.localDate)
            },
            entries: session.data.loggedFoodEntries.map {
                NutrientPatternEntry(
                    mealID: $0.mealID,
                    userID: $0.userID,
                    equivalentAmount: $0.equivalentAmount,
                    evidence: $0.snapshotNutrientEvidence ?? []
                )
            },
            ownerID: ownerID,
            anchorDate: date.apexDateKey,
            period: period
        )
    }

    private var previewRows: [NutrientPatternRow] {
        NutrientCategory.allCases.flatMap { category in
            Array(summary.rows.filter { $0.category == category }.prefix(3))
        }
    }

    private var visibleRows: [NutrientPatternRow] {
        showAllRows ? summary.rows : previewRows
    }

    var body: some View {
        GlassCard(radius: 30, padding: 19) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(language.text("OBSERVED INTAKE"))
                        .font(APEXFont.mono(9))
                        .tracking(1.7)
                        .foregroundStyle(APEXColor.violet)
                    Text(language.text("Nutrient patterns"))
                        .font(APEXFont.display(25, cap: 38))
                    Text(language.text("Your recorded vitamins, minerals and nutrient details—without diagnosing deficiency or excess."))
                        .font(APEXFont.body(12, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Picker(language.text("Nutrient pattern period"), selection: $period) {
                    Text(language.text("Day")).tag(NutrientPatternPeriod.day)
                    Text(language.text("7 days")).tag(NutrientPatternPeriod.week)
                    Text(language.text("Month")).tag(NutrientPatternPeriod.month)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("nutrient-pattern-period")

                TileRow(spacing: 8) {
                    summaryTile(
                        value: "\(summary.observedDays)/\(summary.calendarDays)",
                        label: language.text("Observed days"),
                        color: APEXColor.violet
                    )
                    summaryTile(
                        value: "\(Int((summary.coverage * 100).rounded()))%",
                        label: language.text("Evidence coverage"),
                        color: APEXColor.cyan
                    )
                    summaryTile(
                        value: "\(summary.evidenceFoodEntries)",
                        label: language.text("Detailed foods"),
                        color: APEXColor.amberDeep
                    )
                }

                if visibleRows.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(language.text("No detailed pattern yet"))
                            .font(APEXFont.body(15, weight: .bold))
                        Text(language.text("Log foods with reported nutrient evidence to build this private view."))
                            .font(APEXFont.body(12, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    VStack(spacing: 13) {
                        ForEach(visibleRows, id: \.self) { row in
                            nutrientRow(row)
                        }
                    }
                }

                if summary.rows.count > previewRows.count {
                    Button {
                        showAllRows.toggle()
                    } label: {
                        Text(language.text(showAllRows ? "Show fewer nutrients" : "Show all nutrients"))
                            .font(APEXFont.body(12, weight: .bold))
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(APEXColor.violet)
                    .background(APEXColor.violet.opacity(0.07), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                    .accessibilityValue(language.text(showAllRows ? "Expanded" : "Collapsed"))
                }

                Text(language.text("Each average uses only days when that nutrient had a reportable value. Coverage counts foods with at least one detailed fact beyond calories and core macros; missing values are excluded, never counted as zero."))
                    .font(APEXFont.body(10, weight: .semibold, cap: 27))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.text("Bars compare your recorded pattern, not a health target. Food-database coverage and personal needs vary."))
                    .font(APEXFont.body(10, weight: .semibold, cap: 27))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nutrient-patterns-board")
    }

    private func summaryTile(value: String, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(APEXFont.mono(17))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
            WholeWordText(text: label.uppercased())
                .font(APEXFont.mono(8))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private func nutrientRow(_ row: NutrientPatternRow) -> some View {
        let maximum = visibleRows
            .filter { $0.category == row.category && $0.unit == row.unit }
            .map(\.averagePerObservedDay)
            .max() ?? row.averagePerObservedDay
        let fraction = maximum > 0 ? min(1, max(0.04, row.averagePerObservedDay / maximum)) : 0
        return VStack(spacing: 7) {
            StackingRow(alignment: .firstTextBaseline, spacing: 10) {
                Text(language.text(row.name))
                    .font(APEXFont.body(12, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
                if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text("\(formatted(row.averagePerObservedDay)) \(row.unit) / \(language.text("observed day"))")
                    .font(APEXFont.mono(10))
                    .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(APEXColor.ink.opacity(0.06))
                    Capsule()
                        .fill(LinearGradient(
                            colors: [APEXColor.violet, Color.pink.opacity(0.8), APEXColor.amber],
                            startPoint: .leading,
                            endPoint: .trailing
                        ))
                        .frame(width: proxy.size.width * fraction)
                        .animation(accessibilityReduceMotion ? nil : .easeOut(duration: 0.45), value: fraction)
                }
            }
            .frame(height: 8)
        }
    }

    private func formatted(_ value: Double) -> String {
        if value >= 100 { return String(format: "%.0f", value) }
        if value >= 10 { return language.decimal(String(format: "%.1f", value)) }
        return language.decimal(String(format: "%.2f", value))
    }
}

private struct FoodLoggingCard: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    let date: Date
    @Binding var showBarcode: Bool
    @Binding var showFoodSearch: Bool

    private var meals: [LoggedMeal] {
        session.data.loggedMeals
            .filter { $0.localDate == date.apexDateKey }
            .sorted { $0.loggedAt > $1.loggedAt }
    }

    var body: some View {
        GlassCard(radius: 30, padding: 20) {
            VStack(alignment: .leading, spacing: 15) {
                ViewThatFits(in: .horizontal) {
                    HStack { title; scanButton }
                    VStack(alignment: .leading) { title; scanButton }
                }

                if !meals.isEmpty {
                    VStack(spacing: 9) {
                        ForEach(meals) { meal in
                            StackingRow(spacing: 11) {
                                Image(systemName: "fork.knife")
                                    .foregroundStyle(APEXColor.amberDeep)
                                    .frame(width: 34, height: 34)
                                    .background(APEXColor.amber.opacity(0.12), in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(language.text(meal.displayName))
                                        .font(APEXFont.body(14, weight: .bold))
                                    Text(language.format(
                                        "%d kcal · P %d · C %d · F %d",
                                        Int(meal.totalKcal.rounded()),
                                        Int(meal.totalProteinG.rounded()),
                                        Int(meal.totalCarbsG.rounded()),
                                        Int(meal.totalFatG.rounded())
                                    ))
                                        .font(APEXFont.mono(9))
                                        .foregroundStyle(APEXColor.secondaryInk)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Button(role: .destructive) {
                                    guard let operation = session.accountOperationLease() else { return }
                                    Task {
                                        do {
                                            try await session.deleteLoggedMeal(
                                                meal,
                                                operation: operation
                                            )
                                        } catch is CancellationError {
                                            return
                                        } catch {
                                            guard session.accountOperationIsCurrent(operation) else { return }
                                            session.showAlert(for: error)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(language.format("Remove %@", language.text(meal.displayName)))
                                .foregroundStyle(APEXColor.danger)
                            }
                            .padding(12)
                            .background(.white.opacity(0.5), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                    }
                }

                Button { showFoodSearch = true } label: {
                    Label(language.text("Add food or use a saved meal"), systemImage: "plus.circle.fill")
                        .font(APEXFont.body(14, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(15)
                        .background(.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            WholeWordText(text: language.text("Food log"))
                .font(APEXFont.display(25, cap: 33))
            Text(language.text("Log what you actually ate"))
                .font(APEXFont.body(13, weight: .medium))
                .foregroundStyle(APEXColor.secondaryInk)
                // The longest word of the title alone decides whether the button fits beside it.
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var scanButton: some View {
        Button {
            showBarcode = true
        } label: {
            VStack(spacing: 5) {
                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 30, weight: .semibold))
                Text(language.text("SCAN"))
                    .font(APEXFont.mono(8))
                    .tracking(1)
            }
            .foregroundStyle(.white)
            .padding(6)
            .frame(minWidth: 76, minHeight: 72)
            .background(APEXColor.ink, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct DailyLogCard: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var morningWeightText = ""
    let date: Date
    let targets: NutritionTargets
    let onAdjustActivities: () -> Void

    private var weightUnit: WeightUnit { .current(session.data.settings) }
    /// The accessibility sizes, where a field and its button no longer fit beside each other.
    private var stacks: Bool { textSize.isAccessibilitySize }

    private var current: DailyLog? {
        session.data.dailyLogs.first { $0.date == date.apexDateKey }
    }

    /// A weight Apple Health measured on this day, in words. The field stays empty then, so Save cannot store it as typed.
    private var measuredWeight: String? {
        guard case .measured(let kilograms) = MorningCheckLogic.weight(on: date.apexDateKey, data: session.data) else { return nil }
        let text = MorningCheckLogic.weightText(kilograms: kilograms, unit: weightUnit, locale: language.language.locale)
        return language.format("%@ from Apple Health", text + " " + weightUnit.suffix)
    }

    var body: some View {
        GlassCard(radius: 32, padding: 21) {
            VStack(alignment: .leading, spacing: 19) {
                Text(language.text("Daily log"))
                    .font(APEXFont.display(27, cap: 42))
                Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().gregorian(language.language.locale)))
                    .font(APEXFont.mono(12))
                    .foregroundStyle(APEXColor.secondaryInk)

                Text(language.text("Nutrition is calculated from logged meals. Enter only water and morning weight here."))
                    .font(APEXFont.body(13, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .lineSpacing(3)

                if preciseLogs.isEmpty == false, targets.isPublishable {
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(language.text(allReconciled ? "Day reconciled" : "Did the day go as planned?"))
                                    .font(APEXFont.display(19, cap: 36))
                                // Wraps in long languages; the no-break space keeps the figure with its unit. Text is never scaled down.
                                Text(language.format("This day's estimate %d kcal · PAL %.2f · %@", targets.tdee, targets.pal, language.text(targets.estimatedLevel.title)).replacingOccurrences(of: " kcal", with: "\u{00A0}kcal"))
                                    .font(APEXFont.body(11, weight: .semibold, cap: 27))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                            Spacer()
                            if allReconciled {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 25))
                                    .foregroundStyle(APEXColor.green)
                            }
                        }
                        StackingRow(spacing: 10, from: .xxxLarge) {
                            Button(language.text("Adjust blocks"), action: onAdjustActivities)
                                .buttonStyle(.bordered)
                            if allReconciled == false {
                                Button(language.text("Yes, finalize")) {
                                    guard let operation = session.accountOperationLease() else { return }
                                    Task {
                                        do {
                                            try await session.countingTheDay {
                                                try await session.finalizeActivityDay(date, targets: targets, operation: operation)
                                            }
                                        } catch is CancellationError {
                                            return
                                        } catch {
                                            guard session.accountOperationIsCurrent(operation) else { return }
                                            session.showAlert(for: error)
                                        }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(APEXColor.amber)
                            }
                        }
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    }
                    .padding(16)
                    .background(APEXColor.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                }

                Divider()

                VStack(alignment: .leading, spacing: 11) {
                    Text(language.text("Water"))
                        .font(APEXFont.display(19))
                    Text(language.text("Editable here or from the workout calendar."))
                        .font(APEXFont.body(11, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                    logStepper(title: "Water", value: current?.waterL ?? 0, unit: language.language.locale.litre, step: 0.25)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(language.text("Morning weight"))
                        .font(APEXFont.display(19, cap: 40))
                    Text(measuredWeight ?? language.text("Optional · your latest weigh-in sets your targets"))
                        .font(APEXFont.body(11, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                    StackingRow(spacing: 10) {
                        HStack(spacing: 10) {
                            TextField(language.text("Weight"), text: $morningWeightText)
                                .keyboardType(.decimalPad)
                                .font(APEXFont.mono(stacks ? 14 : 17))
                                .multilineTextAlignment(.trailing)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 52)
                                .background(.white.opacity(0.68), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(APEXColor.ink.opacity(0.08)))
                                .tapFocusesField()
                                .onSubmit(saveMorningWeight)
                            Text(weightUnit == .kilograms ? language.text("kg") : weightUnit.suffix)
                                .font(APEXFont.mono(12))
                                .fixedSize()
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                        Button(language.text("Save"), action: saveMorningWeight)
                            .buttonStyle(.borderedProminent)
                            .tint(APEXColor.teal)
                    }
                }

            }
        }
        .task(id: [date.apexDateKey, weightUnit.rawValue, measuredWeight ?? ""]) {
            morningWeightText = switch MorningCheckLogic.weight(on: date.apexDateKey, data: session.data) {
            case .typed(let kilograms), .last(let kilograms):
                MorningCheckLogic.weightText(kilograms: kilograms, unit: weightUnit, locale: language.language.locale)
            case .measured, nil: ""
            }
        }
    }

    private var preciseLogs: [ActivityLog] {
        guard let ownerID = session.profile?.userID else { return [] }
        return session.data.activityLogs.filter {
            $0.userID == ownerID
                && $0.date == date.apexDateKey
                && $0.computedKcal.isFinite
                && $0.computedKcal > 0
        }
    }

    private var allReconciled: Bool {
        preciseLogs.isEmpty == false && preciseLogs.allSatisfy(\.reconciled)
    }

    private func logStepper(title: String, value: Double, unit: String, step: Double) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(language.text(title)).font(APEXFont.display(18))
                Text(language.format(
                    "%@ %@",
                    value.formatted(.number.precision(.fractionLength(step < 1 ? 2 : 0)).locale(language.language.locale)),
                    language.text(unit)
                ))
                    .font(APEXFont.mono(12))
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            Spacer()
            Button { update(title: title, delta: -step) } label: { Image(systemName: "minus") }
                .buttonStyle(LogStepperButtonStyle())
                .accessibilityLabel(language.stepLabel(title, up: false))
            Button { update(title: title, delta: step) } label: { Image(systemName: "plus") }
                .buttonStyle(LogStepperButtonStyle())
                .accessibilityLabel(language.stepLabel(title, up: true))
        }
    }

    private func update(title: String, delta: Double) {
        guard title == "Water" else { return }
        /* Routed through the session so the HealthKit watermark moves with the
           edit. Writing the row directly here let the next sync restore the
           old, higher total and a decrease could never stick. */
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                _ = try await session.adjustWater(
                    deltaLiters: delta,
                    on: date,
                    operation: operation
                )
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func saveMorningWeight() {
        // The same parser the Home morning check uses: the chosen unit in, kilograms out.
        guard let weight = MorningCheckLogic.entry(
            sleep: "", recovery: "", weight: morningWeightText, source: "apple", weightUnit: weightUnit
        ).weightKG else {
            session.alertMessage = MorningCheckLogic.weightRefusal(weightUnit)
            return
        }
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.saveMorningWeight(weight, on: date, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }
}

/*
 * Web-parity disclosure: a single glass row that states what is inside and
 * expands on tap. Expansion is remembered per section so a person who always
 * opens their supplements keeps them open.
 */
struct CollapsibleSection<Content: View>: View {
    let id: String
    let title: String
    let subtitle: String
    @ViewBuilder let content: () -> Content

    @AppStorage private var expanded: Bool

    init(id: String, title: String, subtitle: String, @ViewBuilder content: @escaping () -> Content) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.content = content
        _expanded = AppStorage(wrappedValue: false, "apex.section.expanded.\(id)")
    }

    var body: some View {
        VStack(spacing: 14) {
            Button {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { expanded.toggle() }
            } label: {
                GlassCard(radius: 26, padding: 17) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title)
                                .font(APEXFont.display(19, cap: 36))
                                .foregroundStyle(APEXColor.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(subtitle)
                                .font(APEXFont.body(11, weight: .medium, cap: 27))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .rotationEffect(.degrees(expanded ? 45 : 0))
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("section-toggle-\(id)")
            /* A disclosure control should say whether it is open, both for
               VoiceOver and so a test can tell without guessing. */
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint(expanded ? "Collapse" : "Expand")

            if expanded {
                content()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

private struct BodyAssessmentCard: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    let targets: NutritionTargets
    let date: Date

    var body: some View {
        GlassCard(radius: 32, padding: 22) {
            VStack(alignment: .leading, spacing: 13) {
                Label(language.text("FITR MAX assessment"), systemImage: "sparkles")
                    .font(APEXFont.display(24))
                Text(assessment)
                    .font(APEXFont.body(15, weight: .medium, cap: 31))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .lineSpacing(4)
                Text(language.text("This is performance guidance, not medical advice."))
                    .font(APEXFont.body(10, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk.opacity(0.75))
            }
        }
    }

    private var assessment: String {
        guard let profile = session.profile else { return "" }
        guard targets.isPublishable else {
            return language.text("This target needs review before use.")
        }
        let log = session.data.dailyLogs.first {
            $0.userID == profile.userID && $0.date == date.apexDateKey
        }
        let protein = log?.proteinG ?? 0
        let water = log?.waterL ?? 0
        let activity = NutritionRecordedActivity.resolve(
            profile: session.data.weighedProfile(),
            settings: session.data.settings,
            logs: session.data.activityLogs,
            date: date.apexDateKey
        )
        var statements: [String] = []
        statements.append(language.format(
            "Your logged activity is %@. Your plan target remains %d kcal.",
            language.lowercased(activity.level.title),
            targets.targetCalories
        ))
        if DailyNudges.proteinIsShort(
            consumedG: Double(protein),
            targetG: Double(targets.proteinG),
            losingWeight: NutritionGoalPolicy.energyGoal(
                for: session.data.weighedProfile() ?? profile,
                settings: session.data.settings
            ) == .recomp
        ) {
            statements.append(language.format(
                "Protein is currently the clearest nutrition gap. Aim toward %d g to protect recovery and lean mass.",
                targets.proteinG
            ))
        } else {
            let goalLabel = NutritionGoalPolicy.preset(
                for: profile.goal,
                context: NutritionGoalPolicy.context(from: session.data.settings)
            ).label
            statements.append(language.format("Protein coverage is on track for %@.", language.lowercased(goalLabel)))
        }
        if water < 1.5 {
            statements.append(language.text("Hydration is still light in the log. Add water progressively, especially around training or physical work."))
        }
        return statements.joined(separator: " ")
    }
}

struct ChoicePillStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // The row of pills never wraps one, so its longest name has to fit the card whole.
            .font(APEXFont.body(12, weight: .bold, cap: 24))
            .foregroundStyle(selected ? .white : APEXColor.secondaryInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 39)
            .background(selected ? APEXColor.amber : .white.opacity(0.62), in: Capsule())
            .overlay(Capsule().stroke(selected ? APEXColor.amber : .white.opacity(0.92)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

private struct LogStepperButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 48, height: 44)
            .background(APEXColor.amber, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

/// Side by side, and one below the other at the accessibility text sizes. A row whose words already break at the
/// largest ordinary size stacks `from` there.
struct StackingRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat? = nil
    var from: DynamicTypeSize = .accessibility1
    @ViewBuilder var content: Content

    var body: some View {
        let layout = textSize >= from
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content }
    }
}

/// A choice with its name in front. Segments cut longer words, and a menu alone shows only the answer.
struct MenuChoice<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder var options: Options

    var body: some View {
        StackingRow {
            Text(title).font(APEXFont.body(14, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Picker(title, selection: $selection) { options }
                .pickerStyle(.menu)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }
}

/// Tiles beside each other: equal widths while every tile keeps its words whole, more for the tile that needs it,
/// and one below the other when a word would break.
struct TileRow: Layout {
    var spacing: CGFloat = 9

    /// The width of each tile, or nil when one row is too narrow for them.
    static func widths(ideal: [CGFloat], available: CGFloat, spacing: CGFloat) -> [CGFloat]? {
        var room = available - spacing * CGFloat(max(0, ideal.count - 1))
        guard ideal.reduce(0, +) <= room else { return nil }
        // A tile wider than an equal share keeps its width; the others share the rest.
        var sharing = ideal.count
        for width in ideal.sorted(by: >) where width > room / CGFloat(max(1, sharing)) {
            room -= width
            sharing -= 1
        }
        return ideal.map { max($0, room / CGFloat(max(1, sharing))) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(proposal.width, subviews)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(bounds.width, subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.midX, y: bounds.minY + frame.midY),
                anchor: .center,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(_ proposed: CGFloat?, _ subviews: Subviews) -> [CGRect] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width.rounded(.up) }
        let whole = ideal.reduce(0, +) + spacing * CGFloat(max(0, ideal.count - 1))
        let available = proposed.flatMap { $0.isFinite ? $0 : nil } ?? whole
        let row = Self.widths(ideal: ideal, available: available, spacing: spacing)
        let sizes = zip(subviews, row ?? ideal.map { _ in available }).map {
            CGSize(width: $1, height: $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height)
        }
        var origin = CGPoint.zero
        return sizes.map { size in
            let frame = CGRect(origin: origin, size: row == nil ? size : CGSize(width: size.width, height: sizes.map(\.height).max() ?? 0))
            if row == nil { origin.y += size.height + spacing } else { origin.x += size.width + spacing }
            return frame
        }
    }
}

/// Text that asks for the width of its longest word, so `ViewThatFits` gives it another place before a word breaks.
struct WholeWordText: View {
    let text: String

    var body: some View {
        LongestWordLayout {
            Text(text)
            ForEach(Array(Self.pieces(text).enumerated()), id: \.offset) { Text($0.element).hidden() }
        }
    }

    /// What a line must not break. Japanese and Thai have no spaces, and a hyphen ends a piece.
    /// One Japanese character fits beside anything, so there five of them count as a word.
    static func pieces(_ text: String) -> [String] {
        let whole = text as NSString
        let breaks = CFStringTokenizerCreate(nil, whole, CFRange(location: 0, length: whole.length), kCFStringTokenizerUnitLineBreak, nil)
        var pieces: [String] = []
        var joins = false
        while !CFStringTokenizerAdvanceToNextToken(breaks).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(breaks)
            let part = whole.substring(with: NSRange(location: range.location, length: range.length))
            let piece = part.trimmingCharacters(in: .whitespaces)
            if joins, let last = pieces.last, last.count < 5 { pieces[pieces.count - 1] = last + piece } else { pieces.append(piece) }
            joins = piece == part && !part.hasSuffix("-")
        }
        return pieces
    }

    private struct LongestWordLayout: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let word = subviews.dropFirst().map { $0.sizeThatFits(.unspecified).width.rounded(.up) }.max()
            // `ViewThatFits` asks without a width but with a height. Text cut at that height is narrower, and too large a size would fit.
            return subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width ?? word, height: proposal.width == nil ? nil : proposal.height))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for subview in subviews { subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
        }
    }
}

/// Lines of buttons, from the left or around the middle. Nothing gets wider than the page, however large the text is.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat?
    var isCentred = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? lines.map(\.width).max() ?? 0,
                      height: lines.map(\.height).reduce(0, +) + CGFloat(max(0, lines.count - 1)) * (lineSpacing ?? spacing))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(bounds.width, subviews) {
            var x = bounds.minX + (isCentred ? (bounds.width - line.width) / 2 : 0)
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: isCentred ? y + (line.height - size.height) / 2 : y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + (lineSpacing ?? spacing)
        }
    }

    private struct Line {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(_ width: CGFloat, _ subviews: Subviews) -> [Line] {
        var lines = [Line()]
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            // Words wider than the whole row wrap instead of running over its edge.
            if size.width > width { size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            let wider = lines[lines.count - 1].width + (lines[lines.count - 1].items.isEmpty ? 0 : spacing) + size.width
            if wider > width, !lines[lines.count - 1].items.isEmpty { lines.append(Line()) }
            var line = lines[lines.count - 1]
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((index, size))
            lines[lines.count - 1] = line
        }
        return lines
    }
}

func systemIcon(_ catalogIcon: String) -> String {
    switch catalogIcon {
    case "hands": "hand.raised.fingers.spread"
    case "camera": "video"
    case "tripod": "camera.on.rectangle"
    case "case": "suitcase.rolling"
    case "desk": "desktopcomputer"
    case "stand": "figure.stand"
    case "walk": "figure.walk"
    case "hammer": "hammer"
    case "play": "figure.play"
    case "cart": "cart"
    case "home": "house"
    case "route": "point.topleft.down.to.point.bottomright.curvepath"
    case "steps": "shoeprints.fill"
    case "strength": "dumbbell"
    case "bolt": "bolt.fill"
    case "mobility": "figure.cooldown"
    case "run": "figure.run"
    case "watch": "applewatch"
    default: "figure.walk"
    }
}
