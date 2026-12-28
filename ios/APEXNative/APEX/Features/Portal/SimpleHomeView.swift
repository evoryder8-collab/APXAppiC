import SwiftUI

private struct CoachSimpleShortcut: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(APEXColor.violet.gradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(APEXFont.body(15, weight: .bold, cap: 22))
                    .foregroundStyle(APEXColor.ink)
                    .lineLimit(textSize >= .xxxLarge ? nil : 1)
                Text(subtitle)
                    .font(APEXFont.body(10, weight: .semibold, cap: 18)) // above the page, so it leaves the page its room
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(APEXColor.violet)
        }
        .padding(12)
        .background(.ultraThinMaterial.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.84)))
    }
}

struct SimpleHomeView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var nudges = NudgeCenter.shared
    @State private var showNudges = false
    @State private var showWorkout = false
    @State private var workoutIsLite = false
    @State private var selectedProgramDayID: UUID?
    @State private var showDailyTrainingChooser = false
    @State private var showManualLogger = false
    private var selectedDate: Date {
        get { session.browsingDate }
        nonmutating set { session.browsingDate = newValue }
    }
    @State private var showTargetEditor = false
    @State private var showCalendar = false
    @State private var showMealSlotPicker = false
    @State private var composerRequest: MealComposerRequest?
    @State private var quickPanel: SimpleQuickPanel?
    @State private var showingSyncIssues = false

    private var today: String { selectedDate.apexDateKey }

    /* Clean hides the explanatory lines under each card; detailed keeps them.
       The setting has existed since Simple mode did and nothing had ever read
       it, so both choices produced the same screen. */
    private var showsGuidance: Bool {
        (session.data.settings?.addons["interface_mode"]?.stringValue ?? "clean") == "detailed"
    }
    private var profile: Profile? { session.profile }
    private var meals: [Meal] { session.data.meals.sorted { $0.sortOrder < $1.sortOrder } }
    private var activities: [ActivityLog] {
        guard let ownerID = profile?.userID else { return [] }
        return session.data.activityLogs.filter {
            $0.userID == ownerID && $0.date == today
        }
    }
    private var targets: NutritionTargets? { session.data.nutritionTargets(on: today) }
    private var adaptivePlan: [AdaptiveMeal] {
        guard let targets else { return [] }
        return AdaptiveMealPlanEngine.build(
            meals: meals,
            targets: targets,
            dayLabel: targets.level.title
        )
    }
    private var hydrationResolution: HydrationDayResolution { session.hydrationResolution(on: selectedDate) }
    private var drinkWaterL: Double { Double(hydrationResolution.drinkML) / 1_000 }
    // Food is the day's total less its drinks, so the sheet's two parts add up to the figure on the tile.
    private var foodWaterL: Double { Double(waterML - hydrationResolution.drinkML) / 1_000 }
    private var waterTargetML: Int { session.hydrationTargetResolution(on: selectedDate).targetML }
    private var waterTargetL: Double { Double(waterTargetML) / 1_000 }
    private var waterML: Int { session.hydrationIntakeML(on: selectedDate) }
    private var waterL: Double { Double(waterML) / 1_000 }
    // Whole millilitres, the comparison the score engine makes.
    private var waterDone: Bool { waterML >= waterTargetML }

    private var supplementGroups: [SimpleSupplementGroup] {
        let grouped = Dictionary(grouping: session.activeSupplements, by: \.groupLabel)
        return grouped.map { label, items in
            let sorted = items.sorted { $0.sortOrder < $1.sortOrder }
            return SimpleSupplementGroup(
                label: label,
                timeMinutes: sorted.map(supplementTime).min() ?? 0,
                supplements: sorted
            )
        }
        .sorted { left, right in
            if left.timeMinutes == right.timeMinutes { return left.label < right.label }
            return left.timeMinutes < right.timeMinutes
        }
    }

    private var schedule: SimpleHomeLogic.TrainingSchedule { session.trainingSchedule(on: today) }
    private var guidedProgramSlug: String { schedule.primary }
    private var guidedProgramRoute: PortalDestination {
        if guidedProgramSlug == "coach" {
            return TrainingInduction.hasUsablePrescription(in: session.data, slug: "coach")
                ? .coachWorkouts : .coachPlan
        }
        return guidedProgramSlug == "main" ? .mainPhase : .transition
    }
    private var hasUsableTrainingPlan: Bool { schedule.hasPrescription }
    private func dailyPlans(lite: Bool) -> [PlannedDay] {
        schedule.plans(in: session.data, on: today, lite: lite)
    }
    private var workoutPlans: [PlannedDay] {
        dailyPlans(lite: workoutIsLite)
    }
    private var todayProgramDays: [ProgramDay] {
        workoutPlans.compactMap(\.programDay)
    }
    private var dailyTrainingSessions: [SimpleHomeLogic.DailyGuidedSession] {
        guard hasUsableTrainingPlan, let ownerID = session.data.profile?.userID else { return [] }
        let plans = dailyPlans(lite: false)
        var resumableModes: [UUID: Bool] = [:]
        for plan in plans {
            guard let day = plan.programDay else { continue }
            for lite in [false, true] {
                let exercises = workoutExercises(for: day.id, lite: lite)
                if let draft = PlayerTimeline.DraftStore.load(userID: ownerID, dayID: day.id, date: performedDay,
                                                             lite: lite, exerciseIDs: exercises.map(\.id)),
                   ["warmup", "active", "sideSwitch", "rest", "review", "complete"].contains(draft.phase),
                   exercises.indices.contains(draft.currentIndex), draft.currentSet >= 1,
                   draft.currentSet <= max(1, exercises[draft.currentIndex].sets) {
                    resumableModes[day.id] = lite
                    break
                }
            }
        }
        return SimpleHomeLogic.dailyGuidedSessions(plans: plans, sessions: session.data.workoutSessions,
                                                  ownerID: ownerID, date: today, resumableModes: resumableModes)
    }
    /// The day a workout started from this page is saved under: today, even from tomorrow's page.
    private var performedDay: String { min(today, session.data.accountDay()) }
    private var todayProgramDay: ProgramDay? {
        todayProgramDays.first { $0.id == selectedProgramDayID } ?? todayProgramDays.first
    }
    private var workoutDone: Bool {
        guard hasUsableTrainingPlan else { return false }
        let sessions = dailyTrainingSessions
        return !sessions.isEmpty && sessions.allSatisfy { $0.completedSessionID != nil }
    }
    private var completedWorkoutSessionID: UUID? {
        guard let todayProgramDay, let ownerID = session.data.profile?.userID else { return nil }
        return SimpleHomeLogic.completedSessionID(
            sessions: session.data.workoutSessions,
            ownerID: ownerID,
            date: today,
            programDayID: todayProgramDay.id
        )
    }
    private var workoutPlan: PlannedDay {
        workoutPlans.first { $0.programDay?.id == todayProgramDay?.id } ?? PlannedDay(programDay: nil)
    }
    private var workoutExercises: [Exercise] {
        guard let todayProgramDay else { return [] }
        return workoutExercises(for: todayProgramDay.id, lite: workoutIsLite)
    }
    private func workoutExercises(for dayID: UUID, lite: Bool) -> [Exercise] {
        guard let ownerID = session.data.profile?.userID,
              let day = session.data.programDays.first(where: { $0.id == dayID && $0.userID == ownerID }),
              let slug = session.data.programs.first(where: { $0.id == day.programID && $0.userID == ownerID })?.slug else { return [] }
        let plan = TrainingPlanEngine.plan(session.data, slug: slug, date: today,
                                          lite: lite, programDayID: dayID)
        return SimpleHomeLogic.sessionExercises(plan: plan, ownerID: ownerID, programDayID: dayID)
    }

    private var todayIsDeload: Bool {
        TrainingAdjustmentEngine.isDeload(on: today, marks: session.data.deloadMarks ?? [])
    }

    private var completedMealCount: Int { meals.filter(mealDone).count }

    /* Individual supplements, for the tile. The tile opens a list of
       supplements with ticks against them, so it has to count the same things
       that list does. Showing "1/3" over a popup with three of seven ticked
       was two different questions wearing one answer. */
    private var takenSupplementCount: Int {
        session.activeSupplements.filter { supplement in
            session.data.supplementLogs.contains {
                $0.date == today && $0.supplementID == supplement.id
            }
        }.count
    }

    private var consumedNutrition: (kcal: Double, protein: Double, carbs: Double, fat: Double) {
        session.data.loggedMeals
            .filter { $0.localDate == today }
            .reduce(into: (0, 0, 0, 0)) { totals, meal in
                totals.0 += meal.totalKcal
                totals.1 += meal.totalProteinG
                totals.2 += meal.totalCarbsG
                totals.3 += meal.totalFatG
            }
    }

    private var wearableActivity: WearableActivityRecord? {
        WearableActivityRecord
            .history(from: session.data.settings?.addons["watch_activity_history"])
            .last { $0.date == today }
    }

    private var resolvedActivity: WearableActivityEngine.Resolution {
        WearableActivityEngine.resolve(
            persona: profile?.bespokePersona,
            wearable: wearableActivity,
            logs: activities
        )
    }

    private var completion: Int {
        guard let profile, let targets else { return 0 }
        let consumed = consumedNutrition
        // A cut in any slot of a fat-loss plan is held to the deficit's activity goal.
        let energyGoal = NutritionGoalPolicy.energyGoal(
            for: session.data.weighedProfile() ?? profile,
            settings: session.data.settings
        )
        let activityProgress = SimpleHomeLogic.activityProgress(
            persona: profile.bespokePersona,
            goal: energyGoal,
            steps: resolvedActivity.steps,
            activeCalories: resolvedActivity.activeCalories,
            exerciseMinutes: resolvedActivity.exerciseMinutes
        )
        let supplements = session.activeSupplements.map { supplement in
            (
                name: supplement.name,
                taken: session.data.supplementLogs.contains {
                    $0.date == today && $0.supplementID == supplement.id
                }
            )
        }
        return SimpleHomeLogic.dailyProgress(
            completedMeals: completedMealCount,
            totalMeals: meals.count,
            consumedKcal: consumed.kcal,
            targetKcal: Double(targets.targetCalories),
            consumedProteinG: consumed.protein,
            targetProteinG: Double(targets.proteinG),
            consumedCarbsG: consumed.carbs,
            targetCarbsG: Double(targets.carbsG),
            consumedFatG: consumed.fat,
            targetFatG: Double(targets.fatG),
            waterL: waterL,
            waterTargetL: waterTargetL,
            workoutScheduled: !dailyTrainingSessions.isEmpty,
            workoutCompleted: workoutDone,
            activityProgress: activityProgress,
            supplements: supplements,
            goal: energyGoal
        )
    }

    /* Simple-mode surface preferences, mirroring the web's defaults exactly */
    private var addons: [String: JSONValue] { session.data.settings?.addons ?? [:] }
    private func flag(_ key: String, default fallback: Bool) -> Bool {
        addons[key]?.boolValue ?? fallback
    }
    private var showNextAction: Bool { flag("simple_show_next_action", default: false) }
    private var showGuidedPlan: Bool { flag("simple_show_guided_plan", default: true) }
    private var showOrbitShortcut: Bool { flag("simple_show_orbit", default: true) }
    private var showBodyIndexShortcut: Bool { flag("simple_show_body_index", default: true) }

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 8) {
                APEXTopBar(
                    profile: profile,
                    onSettings: { session.openPortalDestination(.settings) },
                    nudges: session.isDeveloperSandbox ? nil : nudges,
                    onOpenNudges: { showNudges = true }
                )

                HStack {
                    PortalModeSwitcher()
                    Spacer()
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)

            APEXDateNavigator(
                date: selectedDate,
                onPrevious: { changeDate(-1) },
                onNext: { changeDate(1) },
                onOpenCalendar: { showCalendar = true }
            )
            .padding(.horizontal, 18)

            if session.coachContext.activelyCoached {
                Button {
                    session.openPortalDestination(.coachPlan)
                } label: {
                    CoachSimpleShortcut(
                        title: language.text("Your coach plan"),
                        subtitle: language.format("Provided by %@", PersonName.given(session.coachContext.sponsorship?.coachDisplayName) ?? "FITR MAX"),
                        icon: "person.crop.circle.badge.checkmark"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("portal.coach-plan")
                .padding(.horizontal, 18)
            }
            if session.coachContext.capabilities.coachWorkspace {
                Button {
                    session.openPortalDestination(.coachWorkspace)
                } label: {
                    CoachSimpleShortcut(
                        title: language.text("Coach workspace"),
                        subtitle: language.text("Your clients, plans and reviews in one private place."),
                        icon: "person.2.badge.gearshape"
                    )
                }
                .accessibilityIdentifier("portal.coach-workspace")
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
            }

            ScrollView {
                /* The Dayline is taller than the viewport and owns a fixed-height
                   geometry canvas. Keeping that canvas in a lazy stack can make
                   SwiftUI repeatedly evict and remeasure it while a fast scroll
                   crosses the viewport boundary, pinning the main thread in an
                   AttributeGraph layout cycle. This screen has only a handful
                   of cards, so eager layout is both bounded and stable. */
                VStack(spacing: 15) {
                    // A card for each day, so nothing typed or loaded for one day is saved on another.
                    RecoveryMorningCard(date: selectedDate).id(today)

                    if let targets {
                        NutritionGlanceCard(
                            date: selectedDate,
                            targets: targets,
                            onEditTargets: { showTargetEditor = true },
                            canEditTargets: session.coachClientPolicy.canRebuildFitnessPlan,
                            onOpenCalendar: { showCalendar = true },
                            completion: completion
                        )
                        APEXDaylineView(
                            date: selectedDate,
                            onOpenComposer: { composerRequest = $0 },
                            onAddMeal: { showMealSlotPicker = true },
                            compact: false
                        )
                    }

                    /* The web keeps this card behind a preference that is off
                       by default, because the metric tiles below already
                       cover water, supplements, stats and training. iOS was
                       rendering it unconditionally, which is why a large
                       hydration block sat above tiles that do the same job
                       and why the settings switch appeared to do nothing. */
                    if showNextAction, let action = nextAction {
                        NextActionCard(action: action) {
                            perform(action.kind)
                        }
                    }

                    metrics
                    // A finished session leaves the page; the Training tile above still opens it.
                    let unfinishedTraining = dailyTrainingSessions.filter { $0.completedSessionID == nil }
                    if !unfinishedTraining.isEmpty {
                        dailyTrainingList(unfinishedTraining)
                    }
                    GroupWorkoutCard()
                    if session.coachClientPolicy.canCreateCustomWorkouts {
                        Button { showManualLogger = true } label: {
                            Label(language.text("Quick log"), systemImage: "square.and.pencil")
                                .font(APEXFont.body(14, weight: .semibold, cap: 32))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(APEXColor.teal)
                        .accessibilityIdentifier("simple-quick-log")
                    }
                    CompletedWorkoutHistoryCards(date: selectedDate.apexDateKey, accent: APEXColor.teal)
                    WearableActivityCard(date: selectedDate)
                    WorkoutInsightsCard(
                        anchorDate: selectedDate.apexDateKey,
                        accent: APEXColor.teal,
                        collapsedInitially: true
                    )

                    if showGuidedPlan {
                        ForEach(workoutPlans.compactMap(\.programDay)) { day in
                            if SimpleHomeLogic.completedSessionID(
                                sessions: session.data.workoutSessions,
                                ownerID: day.userID,
                                date: today,
                                programDayID: day.id
                            ) == nil,
                               workoutPlans.first(where: { $0.programDay?.id == day.id })?.exercises.isEmpty == false {
                                workoutShortcut(day: day)
                            }
                        }
                    }

                    if showOrbitShortcut, session.coachClientPolicy.canUseOrbit { orbitShortcut }
                    if showBodyIndexShortcut { avatarShortcut }

                    SyncFooterLayout {
                        PortalLanguagePicker()
                        if session.failedSyncCount > 0 {
                            SyncIssuesButton(count: session.failedSyncCount) {
                                showingSyncIssues = true
                            }
                        } else {
                            SyncStatus(pending: session.pendingSyncCount > 0) {
                                Label(language.text("Synced"), systemImage: "checkmark.icloud")
                                    .font(APEXFont.mono(9))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 2)
                .padding(.bottom, 38)
.dockClearance()
            }
            .refreshable { await session.refresh() }
        }
        .apexEdgeDateSwipe(onPrevious: { changeDate(-1) }, onNext: { changeDate(1) })
        .sheet(isPresented: $showNudges) {
            NudgeSheet(nudges: nudges) { showNudges = false }
                .apexTransientSheet(.fraction(0.62))
        }
        .sheet(isPresented: $showingSyncIssues) {
            SyncIssuesSheet()
                .environment(session)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            // A screen torn down with its workout still open never reported the close.
            session.holdBrowsingDate(showWorkout)
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-open-water") {
                /* Let the Simple/Advanced mode transition finish before the
                   test-only presentation. Presenting in the same render pass
                   is discarded by SwiftUI on iOS 27. */
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    quickPanel = .water
                }
            }
#endif
        }
        .task { session.refreshNudges() }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $showWorkout) {
            if let todayProgramDay, !workoutExercises.isEmpty || workoutPlan.hasWalkOnly,
               let slug = session.data.programs.first(where: { $0.id == todayProgramDay.programID && $0.userID == todayProgramDay.userID })?.slug,
               SimpleHomeLogic.canPresentGuidedWorkout(
                slug: slug,
                policy: session.coachClientPolicy,
                capabilities: session.coachContext.capabilities
            ) {
                if slug == "custom", todayProgramDay.sessionMode == WorkoutSessionMode.tracked.rawValue,
                   dailyTrainingSessions.first(where: { $0.id == todayProgramDay.id })?.resumeLite == nil {
                    TrackedWorkoutView(day: todayProgramDay, exercises: workoutExercises, accent: APEXColor.teal,
                                       lite: workoutIsLite, date: performedDay)
                } else {
                    WorkoutPlayerView(
                        day: todayProgramDay, exercises: workoutExercises, accent: APEXColor.teal,
                        lite: workoutIsLite, date: performedDay,
                        warmupText: workoutPlan.warmup, warmupDuration: workoutPlan.warmupDuration
                    )
                }
            } else {
                // The day was removed or emptied under an open workout: close, never a blank screen with no way out.
                Color.clear.onAppear { showWorkout = false }
            }
        }
        // The cover is built from the shared date, so midnight must not move the day under an open workout.
        .onChange(of: showWorkout) { _, open in session.holdBrowsingDate(open) }
        .apexPopover(isPresented: $showTargetEditor) {
            NutritionTargetSheet(date: selectedDate, onClose: { showTargetEditor = false })
                .environment(session)
        }
        .sheet(isPresented: $showManualLogger) {
            ManualWorkoutLoggerView(date: selectedDate.apexDateKey)
                .environment(session)
        }
        .sheet(isPresented: $showCalendar) {
            NutritionCalendarSheet(selectedDate: selectedDate) { selectedDate = $0 }
                /* A month grid is six rows tall, so full height left the bottom
                   third of the sheet empty. */
                .apexTransientSheet(.fraction(0.74))
        }
        .sheet(isPresented: $showMealSlotPicker) {
            MealSlotPickerSheet(date: selectedDate) { composerRequest = $0 }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        /* Water is a task with its own interface and keeps the sheet. The rest
           are glances, and a glance belongs in a card over the page. */
        .sheet(isPresented: Binding(
            get: { quickPanel == .water },
            set: { if !$0, quickPanel == .water { quickPanel = nil } }
        )) {
            WaterQuickAddSheet(
                date: selectedDate,
                drinkLiters: drinkWaterL,
                foodLiters: foodWaterL,
                targetLiters: waterTargetL,
                sex: profile?.sex ?? "male",
                composition: hydrationResolution.composition
            )
            .presentationDetents([.large])
        }
        .apexPopover(item: Binding(
            get: { quickPanel == .water ? nil : quickPanel },
            set: { quickPanel = $0 }
        )) { panel in
            switch panel {
            case .supplements:
                SupplementStackEditor(date: selectedDate, onClose: { quickPanel = nil })
            case .stats:
                StatsQuickSheet(date: selectedDate, onClose: { quickPanel = nil })
            case .training:
                if showDailyTrainingChooser && !dailyTrainingSessions.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(language.text("Training")).font(APEXFont.display(20))
                            Spacer()
                            Button { quickPanel = nil } label: {
                                Image(systemName: "xmark").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(language.text("Close"))
                        }
                        dailyTrainingList(dailyTrainingSessions)
                    }
                    .padding(5)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("simple-training-chooser")
                } else if let completedWorkoutSessionID {
                    WorkoutReceiptSheet(sessionID: completedWorkoutSessionID) {
                        quickPanel = nil
                    }
                    .environment(session)
                } else {
                    TrainingQuickSheet(
                        day: todayProgramDay,
                        fullExercises: todayProgramDay.map { workoutExercises(for: $0.id, lite: false) } ?? [],
                        liteExercises: todayProgramDay.map { workoutExercises(for: $0.id, lite: true) } ?? [],
                        warmup: workoutPlan.warmup, hasWalk: workoutPlan.hasWalkOnly,
                        hasUsablePrescription: hasUsableTrainingPlan,
                        isDeload: todayIsDeload,
                        completed: false,
                        onClose: { quickPanel = nil }
                    ) { lite in
                        quickPanel = nil
                        guard todayProgramDay != nil, !workoutPlan.exercises.isEmpty || workoutPlan.hasWalkOnly else {
                            session.openPortalDestination(guidedProgramRoute)
                            return
                        }
                        workoutIsLite = lite
                        showWorkout = true
                    }
                }
            case .water:
                EmptyView()
            }
        }
        .fullScreenCover(item: $composerRequest) { request in
            MealComposerView(request: request)
        }
    }

    private func changeDate(_ offset: Int) {
        withAnimation(.snappy) {
            selectedDate = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) ?? selectedDate
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    @ViewBuilder
    private var metrics: some View {
        if textSize.isAccessibilitySize {
            VStack(spacing: 7) {
                TileRow(spacing: 7) { waterAndSupplementTiles }
                TileRow(spacing: 7) { statsAndTrainingTiles }
            }
        } else {
            TileRow(spacing: 7) { waterAndSupplementTiles; statsAndTrainingTiles }
        }
    }

    @ViewBuilder
    private var waterAndSupplementTiles: some View {
        SimpleMetric(
            icon: "drop.fill",
            value: language.format("%.1f L", waterL),
            label: "Water",
            done: waterDone,
            color: APEXColor.cyan,
            action: { quickPanel = .water }
        )
        .accessibilityIdentifier("simple-water-metric")
        .accessibilityLabel(language.text("Water"))
        SimpleMetric(
            icon: "sparkles",
            value: "\(takenSupplementCount)/\(session.activeSupplements.count)",
            label: "Supps",
            done: !session.activeSupplements.isEmpty
                && takenSupplementCount == session.activeSupplements.count,
            color: APEXColor.violet,
            action: { quickPanel = .supplements }
        )
    }

    @ViewBuilder
    private var statsAndTrainingTiles: some View {
        SimpleMetric(
            icon: "chart.xyaxis.line",
            value: latestSnapshot.map { String(Int($0.overall.rounded())) } ?? "—",
            label: "Stats",
            done: false,
            color: APEXColor.green,
            portrait: profile,
            action: { quickPanel = .stats }
        )
        SimpleMetric(
            icon: "figure.strengthtraining.traditional",
            value: !hasUsableTrainingPlan
                ? language.text("No plan")
                : workoutPlan.exercises.isEmpty
                    ? language.text("Rest")
                    : workoutDone
                        ? language.text("Done")
                        : dailyTrainingSessions.count > 1
                            ? "\(dailyTrainingSessions.filter { $0.completedSessionID != nil }.count)/\(dailyTrainingSessions.count)"
                            : todayProgramDay.map { language.format("%d min", $0.estimatedMinutes) } ?? language.text("Rest"),
            label: "Training",
            done: workoutDone,
            color: APEXColor.teal,
            action: {
                showDailyTrainingChooser = !dailyTrainingSessions.isEmpty
                quickPanel = .training
            }
        )
        .accessibilityIdentifier("simple-training-metric")
        .accessibilityLabel(language.text("Training"))
        .accessibilityValue(
            dailyTrainingSessions.count > 1
                ? "\(dailyTrainingSessions.filter { $0.completedSessionID != nil }.count)/\(dailyTrainingSessions.count)"
                : todayProgramDay.map { language.text($0.name) }
                ?? language.text(hasUsableTrainingPlan ? "Rest" : "No plan")
        )
    }

    private func dailyTrainingList(_ sessions: [SimpleHomeLogic.DailyGuidedSession]) -> some View {
        VStack(spacing: 12) {
            ForEach(sessions) { item in
                DailyTrainingSessionPreviewCard(
                    item: item,
                    fullExercises: workoutExercises(for: item.id, lite: false),
                    lightExercises: workoutExercises(for: item.id, lite: true),
                    trainToday: today > session.data.accountDay(),
                    fixedLite: item.resumeLite ?? session.data.workoutSessions.first {
                        $0.id == item.completedSessionID && $0.userID == session.data.profile?.userID
                    }?.isLite
                ) { lite in
                    openDailyTrainingSession(item, lite: lite)
                }
                .id("\(session.data.profile?.userID.uuidString ?? ""): \(today): \(item.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("simple-daily-training-sessions")
    }

    private func openDailyTrainingSession(_ item: SimpleHomeLogic.DailyGuidedSession, lite: Bool = false) {
        selectedProgramDayID = item.id
        showDailyTrainingChooser = false
        if item.completedSessionID != nil {
            quickPanel = .training
        } else {
            quickPanel = nil
            workoutIsLite = item.resumeLite ?? lite
            showWorkout = true
        }
    }

    private func startFromShortcut(_ day: ProgramDay, lite: Bool) {
        selectedProgramDayID = day.id
        // A half-done workout continues in the mode it was started in, as it does from the card above.
        workoutIsLite = dailyTrainingSessions.first { $0.id == day.id }?.resumeLite ?? lite
        showWorkout = true
    }

    private func workoutShortcut(day: ProgramDay) -> some View {
        GlassCard(radius: 27, padding: 17) {
            StackingRow(spacing: 13, from: .xxxLarge) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 51, height: 51)
                    .background(APEXColor.teal.gradient, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text(day.name))
                        .font(APEXFont.display(17, cap: 38))
                    /* Guidance, which Clean mode hides. The card is a button
                       with a name on it: what it does is not a mystery that
                       needs a sentence under it every day. */
                    if showsGuidance {
                        Text(language.text("Start directly. Skip calendar and setup."))
                            .font(APEXFont.body(10, weight: .medium))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                }
                if textSize < .xxxLarge { Spacer(minLength: 2) }
                VStack(spacing: 6) {
                    Button(language.text("Quick")) { startFromShortcut(day, lite: true) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button(today > session.data.accountDay() ? "\(language.text("Start")) · \(language.text("Today"))" : language.text("Start")) {
                        startFromShortcut(day, lite: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(APEXColor.teal)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var orbitShortcut: some View {
        Button {
            session.openPortalDestination(.orbit)
        } label: {
            SimpleShortcutCard(
                icon: "figure.run",
                title: "FITR MAX Orbit",
                subtitle: orbitSubtitle,
                trailing: language.text("RUN"),
                color: APEXColor.cyan
            )
        }
        .buttonStyle(.plain)
    }

    private var avatarShortcut: some View {
        Button {
            session.openPortalDestination(.avatar)
        } label: {
            SimpleShortcutCard(
                icon: "sparkles",
                title: "Your body index",
                subtitle: avatarSubtitle,
                trailing: latestSnapshot.map { String(Int($0.overall.rounded())) } ?? "—",
                color: APEXColor.green,
                medal: session.closestMedal
            )
        }
        .buttonStyle(.plain)
    }

    private var latestSnapshot: RPGSnapshot? {
        session.data.snapshots.filter { $0.date <= today }.max { $0.date < $1.date }
    }

    private var avatarSubtitle: String {
        let sorted = session.data.snapshots.filter { $0.date <= today }.sorted { $0.date < $1.date }
        // A change needs two days to stand on; a younger account is told the span it really has.
        guard let current = sorted.last, let earlier = AvatarIndex.comparison(in: sorted, window: 14),
              earlier.days >= 2 else {
            return language.text("Complete your first logs to give the Avatar reliable signals.")
        }
        let delta = current.overall - earlier.snapshot.overall
        let change = earlier.days == 14
            ? language.format("%+.1f over 14 days · tap for the full story", delta)
            : language.format("%+.1f over %d days · tap for the full story", delta, earlier.days)
        return change.replacing(#/[+\-](0[.,]0)(?!\d)/#) { $0.output.1 } // an unchanged score has no sign
    }

    private var orbitSubtitle: String {
        if !session.isDeveloperSandbox && OrbitLocationManager.shared.hasRecoverableRun(for: session.profile?.userID) {
            return language.text("Continue interrupted run")
        }
        if let campaign = session.data.orbitCampaigns.first(where: { $0.status == "active" }),
           let planned = session.data.orbitCampaignSessions.first(where: {
               $0.campaignID == campaign.id && $0.date == today && $0.status == "planned"
           }) {
            let duration = Int(planned.adapted["duration_min"]?.numberValue ?? 0)
            let rawMission = planned.adapted["mission"]?.stringValue ?? "Run"
            let mission = rawMission.replacingOccurrences(of: "_", with: " ").capitalized
            return language.format("%d min · %@", duration, language.text(mission))
        }
        return language.text("Your next run, already reasoned through")
    }

    private var nextAction: SimpleAction? {
        var candidates: [SimpleAction] = []
        for prescription in adaptivePlan where !mealDone(prescription.source) {
            let meal = prescription.source
            candidates.append(.init(
                time: minutes(meal.time), kind: .meal(meal.id), eyebrow: "Next meal",
                title: language.text(meal.name), meta: language.format("%@ · %d kcal", meal.time, prescription.kcal),
                button: "Log as planned", color: APEXColor.amber
            ))
        }
        for group in supplementGroups where !groupDone(group) {
            candidates.append(.init(
                time: group.timeMinutes, kind: .supplements(group.id), eyebrow: "Next supplements",
                title: language.text(group.label), meta: group.supplements.count == 1
                    ? language.format("%@ · 1 item", clock(group.timeMinutes))
                    : language.format("%@ · %d items", clock(group.timeMinutes), group.supplements.count),
                button: "Mark group done", color: APEXColor.cyan
            ))
        }
        // The first session still open: on a two-session day a finished morning is not offered again.
        if let next = SimpleHomeLogic.nextSession(dailyTrainingSessions, selected: selectedProgramDayID),
           let planned = workoutPlans.first(where: { $0.programDay?.id == next.id })?.exercises, !planned.isEmpty {
            candidates.append(.init(
                time: minutes(profile?.trainingTime ?? "19:00"), kind: .workout, eyebrow: "Today’s movement",
                title: language.text(next.day.name), meta: planned.count == 1
                    ? language.format("~%d min · 1 exercise", next.day.estimatedMinutes)
                    : language.format("~%d min · %d exercises", next.day.estimatedMinutes, planned.count),
                button: "Start session", color: APEXColor.teal
            ))
        }
        if !waterDone {
            candidates.append(.init(
                time: 21 * 60, kind: .water, eyebrow: "Hydration",
                title: language.format("%.2f of %.2f L", waterL, waterTargetL), meta: "One glass takes one tap",
                button: "+ 250 ml", color: APEXColor.cyan
            ))
        }
        if candidates.isEmpty {
            return .init(
                time: nowMinutes, kind: .progress, eyebrow: "Routine complete",
                title: "You kept the promise today", meta: "Everything essential is logged",
                button: "View progress", color: APEXColor.green
            )
        }
        guard let index = SimpleHomeLogic.nextCandidateIndex(times: candidates.map(\.time), nowMinutes: nowMinutes) else { return nil }
        return candidates[index]
    }

    private var nowMinutes: Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = session.data.accountTimeZone
        let components = calendar.dateComponents([.hour, .minute], from: .now)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    private func perform(_ kind: SimpleAction.Kind) {
        switch kind {
        case .meal(let id):
            guard let prescription = adaptivePlan.first(where: { $0.id == id }) else { return }
            guard let operation = session.accountOperationLease() else { return }
            // Read and written from one value: the day the screen shows.
            let date = selectedDate
            Task {
                do {
                    try await session.togglePlannedMeal(prescription, on: date, operation: operation)
                } catch is CancellationError {
                    return
                } catch {
                    return
                }
            }
        case .supplements(let id):
            guard let group = supplementGroups.first(where: { $0.id == id }) else { return }
            toggle(group)
        case .workout:
            guard let next = SimpleHomeLogic.nextSession(dailyTrainingSessions, selected: selectedProgramDayID) else { return }
            openDailyTrainingSession(next)
        case .water:
            addWater()
        case .progress:
            session.openPortalDestination(.avatar)
        }
    }

    private func mealDone(_ meal: Meal) -> Bool {
        session.data.mealLogs.contains { $0.date == today && $0.mealID == meal.id }
    }

    private func groupDone(_ group: SimpleSupplementGroup) -> Bool {
        !group.supplements.isEmpty && group.supplements.allSatisfy { supplement in
            session.data.supplementLogs.contains { $0.date == today && $0.supplementID == supplement.id }
        }
    }

    private func toggle(_ group: SimpleSupplementGroup) {
        guard let operation = session.accountOperationLease() else { return }
        let date = selectedDate
        Task {
            do {
                try await session.toggleSupplementGroup(group.supplements, on: date, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    /* Single owner of water writes: keeps the HealthKit watermark honest so a
       later reduction is never undone by the next sync. */
    private func addWater(_ liters: Double = 0.25) {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                _ = try await session.adjustWater(
                    deltaLiters: liters,
                    on: selectedDate,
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

    private func supplementTime(_ supplement: Supplement) -> Int {
        if supplement.timing == "clock", let clockTime = supplement.clockTime {
            return minutes(clockTime)
        }
        return minutes(profile?.trainingTime ?? "19:00") + (supplement.offsetMinutes ?? 0)
    }

    private func minutes(_ clock: String) -> Int {
        let components = clock.split(separator: ":").compactMap { Int($0) }
        guard components.count == 2 else { return 0 }
        return components[0] * 60 + components[1]
    }

    private func clock(_ rawMinutes: Int) -> String {
        let safe = (rawMinutes % 1_440 + 1_440) % 1_440
        return String(format: "%02d:%02d", safe / 60, safe % 60)
    }
}

private struct SimpleSupplementGroup: Identifiable {
    let label: String
    let timeMinutes: Int
    let supplements: [Supplement]
    var id: String { label }
}

private func hydrationColor(_ token: String) -> Color {
    switch token {
    case "espresso": Color(red: 0.55, green: 0.29, blue: 0.13)
    case "tea": Color(red: 0.24, green: 0.68, blue: 0.34)
    case "citrus": Color(red: 1.00, green: 0.52, blue: 0.05)
    case "cocoa": Color(red: 0.66, green: 0.39, blue: 0.24)
    case "violet": Color(red: 0.55, green: 0.34, blue: 0.98)
    case "food": Color(red: 0.12, green: 0.66, blue: 0.56)
    case "external": Color(red: 0.90, green: 0.24, blue: 0.55)
    case "legacy": Color(red: 0.32, green: 0.52, blue: 0.72)
    case "blue": Color(red: 0.11, green: 0.39, blue: 0.98)
    default: APEXColor.cyan
    }
}

private struct SimpleAction {
    enum Kind {
        case meal(UUID)
        case supplements(String)
        case workout
        case water
        case progress
    }

    let time: Int
    let kind: Kind
    let eyebrow: String
    let title: String
    let meta: String
    let button: String
    let color: Color
}

private struct NextActionCard: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let action: SimpleAction
    let perform: () -> Void

    var body: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text(action.eyebrow).uppercased(with: language.language.locale))
                    .font(APEXFont.mono(9))
                    .tracking(1.7)
                    .foregroundStyle(action.color)
                StackingRow(alignment: .bottom, spacing: 13, from: .xxxLarge) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(language.text(action.title))
                            .font(APEXFont.display(23, cap: 37))
                        Text(language.text(action.meta))
                            .font(APEXFont.body(11, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    if textSize < .xxxLarge { Spacer(minLength: 4) }
                    Button(language.text(action.button), action: perform)
                        .font(APEXFont.body(12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(minHeight: 42)
                        .background(action.color.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .shadow(color: action.color.opacity(0.12), radius: 23, y: 12)
    }
}

private struct SimpleMetric: View {
    @State private var language = LanguageState.shared
    let icon: String
    let value: String
    let label: String
    let done: Bool
    let color: Color
    /* When set, the tile shows the person instead of a glyph, as the web does */
    var portrait: Profile? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
        VStack(spacing: 5) {
            if let portrait {
                AccountPortrait(profile: portrait)
                    .frame(width: 27, height: 27)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(color.opacity(0.5), lineWidth: 1.5))
            } else {
            Image(systemName: done ? "checkmark" : icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(done ? .white : color)
                .frame(width: 27, height: 27)
                .background(done ? APEXColor.green : color.opacity(0.11), in: Circle())
            }
            Text(value)
                .font(APEXFont.mono(9))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(language.shortText(label).uppercased(with: language.language.locale))
                .font(APEXFont.mono(7))
                .tracking(0.4)
                .foregroundStyle(APEXColor.secondaryInk)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity)
        .background(.ultraThinMaterial.opacity(0.84), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(done ? APEXColor.green.opacity(0.26) : .white.opacity(0.82)))
        }
        .buttonStyle(.plain)
    }
}

private struct SimpleShortcutCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var language = LanguageState.shared

    /// Clean hides the explanatory line; Detailed keeps it.
    private var showsGuidance: Bool {
        (session.data.settings?.addons["interface_mode"]?.stringValue ?? "clean") == "detailed"
    }

    let icon: String
    let title: String
    let subtitle: String
    let trailing: String
    let color: Color
    /// The medal closest to done, shown in every interface mode: it is what brings people back.
    var medal: SkillMedals.Next? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StackingRow(spacing: 13) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text(title))
                        .font(APEXFont.display(17))
                    if showsGuidance {
                        Text(language.text(subtitle))
                            .font(APEXFont.body(10, weight: .medium))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .multilineTextAlignment(.leading)
                    }
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
                Text(language.text(trailing))
                    .font(APEXFont.mono(trailing.count <= 3 ? 19 : 9))
                    .foregroundStyle(color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Under the heading, across the card, so a figure keeps to the line of its unit; large text puts the disc above.
            if let medal {
                let row = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .top, spacing: 7))
                row {
                    MedalDisc(level: medal.level, size: 18)
                    Text(SkillMedals.nextStep(medal, language: language))
                        .font(APEXFont.body(13, weight: .semibold))
                        .foregroundStyle(APEXColor.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(15)
        .background(.ultraThinMaterial.opacity(0.9), in: RoundedRectangle(cornerRadius: 27, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 27, style: .continuous).stroke(.white.opacity(0.88)))
        .shadow(color: color.opacity(0.1), radius: 18, y: 9)
    }
}

enum SimpleQuickPanel: String, Identifiable {
    case water, supplements, stats, training
    var id: String { rawValue }
}

struct WearableActivityRecord: Hashable, Sendable {
    let date: String
    let steps: Int
    let activeCalories: Int
    let exerciseMinutes: Int
    let source: String
    let updatedAt: String

    var jsonValue: JSONValue {
        .object([
            "date": .string(date), "steps": .number(Double(steps)),
            "active_calories": .number(Double(activeCalories)),
            "exercise_minutes": .number(Double(exerciseMinutes)),
            "source": .string(source), "updated_at": .string(updatedAt)
        ])
    }

    static func history(from value: JSONValue?) -> [Self] {
        (value?.arrayValue ?? []).compactMap { item in
            guard let object = item.objectValue, let date = object["date"]?.stringValue else { return nil }
            return Self(
                date: date,
                steps: Int(object["steps"]?.numberValue ?? 0),
                activeCalories: Int(object["active_calories"]?.numberValue ?? 0),
                exerciseMinutes: Int(object["exercise_minutes"]?.numberValue ?? 0),
                source: object["source"]?.stringValue ?? "manual",
                updatedAt: object["updated_at"]?.stringValue ?? ""
            )
        }
    }

    static func activeCalories(
        on date: String,
        settings: UserSettings?,
        ownerID: UUID
    ) -> Int? {
        guard settings?.userID == ownerID else { return nil }
        return history(from: settings?.addons["watch_activity_history"])
            .last { $0.date == date }?
            .activeCalories
    }

    static func mergingHealthImport(
        date: String,
        existing: Self?,
        steps: Double?,
        activeEnergyKcal: Double?,
        exerciseMinutes: Double?,
        updatedAt: String
    ) -> Self? {
        guard steps != nil || activeEnergyKcal != nil || exerciseMinutes != nil else {
            return nil
        }
        let prior = existing?.date == date ? existing : nil
        return Self(
            date: date,
            steps: resolvedCount(steps, fallback: prior?.steps ?? 0),
            activeCalories: resolvedCount(activeEnergyKcal, fallback: prior?.activeCalories ?? 0),
            exerciseMinutes: resolvedCount(exerciseMinutes, fallback: prior?.exerciseMinutes ?? 0),
            source: "apple_health",
            updatedAt: updatedAt
        )
    }

    private static func resolvedCount(_ value: Double?, fallback: Int) -> Int {
        guard let value, value.isFinite else { return fallback }
        return Int(min(Double(Int.max), max(0, value)).rounded())
    }
}

enum WearableActivityEngine {
    struct Resolution: Equatable, Sendable {
        let steps: Int
        let activeCalories: Int
        let exerciseMinutes: Int
        let level: ActivityLevel
    }

    static func shouldAutomaticallyApplyMode(
        profile: Profile?,
        requested: Bool,
        hasActivityLogs: Bool
    ) -> Bool {
        guard requested, hasActivityLogs == false, let profile else { return false }
        return EnergyEngine.usesPersonalProtocol(profile) == false
    }

    static func resolve(
        persona: Persona?,
        wearable: WearableActivityRecord?,
        logs: [ActivityLog],
        profile: Profile? = nil,
        settings: UserSettings? = nil
    ) -> Resolution {
        let activeCalories = EnergyEngine.resolvedActiveCalories(
            wearableActiveCalories: wearable?.activeCalories,
            logs: logs
        )
        let loggedMinutes = logs.reduce(0) { $0 + max(0, $1.durationMinutes ?? 0) }
        let exerciseMinutes = max(wearable?.exerciseMinutes ?? 0, loggedMinutes)
        let steps = max(0, wearable?.steps ?? 0)
        /* Measured activity energy is what the day's estimate is built from, so the level it
           amounts to is the level of that estimate. A suggestion can then never ask for more food
           than the app says was burned: 125 exercise minutes on a 441 kcal day is not Extra active.
           Steps and minutes decide only when there is no energy figure, or on an authored protocol. */
        let estimated = profile.flatMap {
            EnergyEngine.estimatedLevel(
                profile: $0,
                settings: settings,
                activityEnergy: EnergyEngine.activityEnergy(
                    wearableActiveCalories: wearable?.activeCalories,
                    logs: logs
                )
            )
        }
        return Resolution(
            steps: steps,
            activeCalories: activeCalories,
            exerciseMinutes: exerciseMinutes,
            level: estimated ?? suggestedLevel(
                persona: persona,
                steps: steps,
                activeCalories: activeCalories,
                exerciseMinutes: exerciseMinutes
            )
        )
    }

    static func suggestedLevel(persona: Persona?, steps: Int, activeCalories: Int, exerciseMinutes: Int) -> ActivityLevel {
        let stepCuts = persona == .june ? [4_000, 7_000, 11_500, 16_000] : [4_000, 7_500, 12_000, 18_000]
        let calorieCuts = persona == .june ? [180, 350, 550, 800] : [250, 500, 750, 1_100]
        let exerciseCuts = [10, 25, 50, 80]
        let rank = max(rank(steps, cuts: stepCuts), rank(activeCalories, cuts: calorieCuts), rank(exerciseMinutes, cuts: exerciseCuts))
        return [ActivityLevel.sedentary, .light, .moderate, .very, .extra][rank]
    }

    private static func rank(_ value: Int, cuts: [Int]) -> Int {
        cuts.reduce(0) { $0 + (value >= $1 ? 1 : 0) }
    }
}

private struct WaterQuickAddSheet: View {
    @State private var language = LanguageState.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppSession.self) private var session
    let date: Date
    let drinkLiters: Double
    let foodLiters: Double
    let targetLiters: Double
    let sex: String
    let composition: [HydrationCompositionBand]
    @State private var customML = ""
    @State private var pulse = false
    @State private var showsManagement = false
    @FocusState private var customIsFocused: Bool

    private var totalLiters: Double { drinkLiters + foodLiters }
    private var progress: Double { targetLiters > 0 ? min(1, max(0, totalLiters / targetLiters)) : 0 }
    private var customAmountML: Double? {
        guard let amount = Double(typed: customML), amount > 0 else { return nil }
        return min(3_000, amount)
    }

    private var compositionGradient: LinearGradient {
        let stops = HydrationCompositionLayout.timelineStops(for: composition).map { stop in
            Gradient.Stop(
                color: hydrationColor(stop.paletteToken),
                location: CGFloat(stop.location)
            )
        }
        return LinearGradient(
            gradient: Gradient(stops: stops.isEmpty
                ? [
                    .init(color: APEXColor.cyan, location: 0),
                    .init(color: APEXColor.cyan, location: 1),
                ]
                : stops),
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var body: some View {
        /* Fills the sheet, and scrolls when large text needs more than the sheet has. */
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    /* The figure owns the free space, so it grows with the sheet
                       instead of sitting small above a field of emptiness. */
                    HydrationFigureGauge(
                        totalLiters: totalLiters,
                        targetLiters: targetLiters,
                        sex: sex,
                        composition: composition
                    )
                    .allowsHitTesting(false) // hydration gauge is presentation only
                    .frame(maxWidth: .infinity, minHeight: customIsFocused ? 0 : 150, maxHeight: .infinity)
                    .padding(.top, 8)
                    totalCard
                    controls
                }
                .frame(minHeight: proxy.size.height)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .presentationBackground(.ultraThinMaterial)
        .sheet(isPresented: $showsManagement) {
            HydrationManagementSheet(date: date)
                .environment(session)
        }
        .background {
            ZStack {
                APEXColor.canvas
                RadialGradient(
                    colors: [APEXColor.cyan.opacity(0.10), .clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 360
                )
            }
            .ignoresSafeArea()
        }
    }

    /// The accessibility sizes, where two things no longer fit beside each other.
    private var stacks: Bool { textSize.isAccessibilitySize }

    private var header: some View {
        StackingRow(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(language.text("Water quick add")).font(APEXFont.display(24, cap: 55))
                Text(language.format("Drinks %.2f L · Food %.2f L", drinkLiters, foodLiters).replacingOccurrences(of: #"(\d) "#, with: "$1\u{00A0}", options: .regularExpression))
                    .font(APEXFont.body(10, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { dismiss() } label: {
                Text(language.text("Done"))
                    .font(APEXFont.body(13, weight: .bold))
                    .fixedSize()
                    .foregroundStyle(APEXColor.cyan)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(minHeight: 40)
                    .background(.thinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(APEXColor.cyan.opacity(0.20), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hydration-done")
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var totalCard: some View {
        VStack(spacing: 11) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 7) { amounts }
                VStack(spacing: 0) { amounts }
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(APEXColor.ink.opacity(0.08))
                    compositionGradient
                        .frame(width: max(0, proxy.size.width * progress))
                        .clipShape(Capsule())
                }
            }
            .frame(height: 8)

            Text(targetLiters > 0
                 ? language.format("%.0f%% of today's target", min(1, totalLiters / targetLiters) * 100)
                 : "")
                .font(APEXFont.body(11, weight: .semibold))
                .foregroundStyle(APEXColor.secondaryInk)
                .multilineTextAlignment(.center)

            if !composition.isEmpty {
                if stacks {
                    VStack(alignment: .leading, spacing: 8) { bands }
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) { bands }
                    }
                    .scrollIndicators(.hidden)
                    .accessibilityIdentifier("hydration-composition")
                }
            }
        }
        .padding(15)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.white.opacity(0.72), lineWidth: 1)
        )
        .shadow(color: APEXColor.cyan.opacity(0.08), radius: 18, y: 8)
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var amounts: some View {
        Text(language.format("%.2f", totalLiters))
            .font(APEXFont.mono(30, weight: .bold))
            .foregroundStyle(APEXColor.ink)
            .contentTransition(.numericText())
            .scaleEffect(pulse ? 1.06 : 1)
        Text(language.format("/ %.2f L", targetLiters))
            .font(APEXFont.mono(18, weight: .semibold))
            .foregroundStyle(APEXColor.secondaryInk)
    }

    private var bands: some View {
        ForEach(Array(composition.enumerated()), id: \.offset) { _, band in
            Label {
                Text("\(hydrationBandName(band.kind)) · \(band.milliliters)\u{00A0}\(language.language.locale.millilitre)")
            } icon: {
                Image(systemName: band.iconToken)
            }
            .font(APEXFont.mono(9, weight: .bold))
            .foregroundStyle(hydrationColor(band.paletteToken))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                hydrationColor(band.paletteToken).opacity(0.10),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(language.text("ADD")).font(APEXFont.mono(10, weight: .bold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView(.horizontal) {
                    HStack(spacing: 9) {
                        ForEach(session.hydrationPresets) { preset in
                            presetButton(preset)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("hydration-presets")
                Text(language.text("Custom amount"))
                    .font(APEXFont.body(11, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .accessibilityHidden(true) // the field says it
                StackingRow(spacing: 9) {
                    HStack(spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Custom amount", text: $customML, prompt: Text(verbatim: "0"))
                                .keyboardType(.numberPad)
                                .font(APEXFont.mono(14, weight: .semibold))
                                .multilineTextAlignment(.trailing)
                                .onSubmit(addCustom)
                                .submitLabel(.done)
                                .focused($customIsFocused)
                                .accessibilityIdentifier("hydration-custom-ml")
                            Text(language.language.locale.millilitre)
                                .font(APEXFont.mono(12, weight: .bold))
                                .fixedSize()
                                .foregroundStyle(APEXColor.secondaryInk)
                                .allowsHitTesting(false)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .contentShape(Rectangle())
                        .onTapGesture { customIsFocused = true }
                        if customIsFocused {
                            HideKeyboardButton { customIsFocused = false }
                                .accessibilityIdentifier("hydration-keyboard-dismiss")
                        }
                    }
                    .padding(.horizontal, 13)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(APEXColor.cyan.opacity(customIsFocused ? 0.55 : 0.16), lineWidth: 1)
                    )

                    Button(action: addCustom) {
                        Label(language.text("Add"), systemImage: "plus")
                            .font(APEXFont.body(12, weight: .bold))
                            .fixedSize()
                            .foregroundStyle(customAmountML == nil ? APEXColor.ink.opacity(0.72) : .white)
                            .padding(.horizontal, 14)
                            .frame(maxWidth: stacks ? .infinity : nil, minHeight: 54)
                            .background(
                                customAmountML == nil
                                    ? AnyShapeStyle(APEXColor.ink.opacity(0.09))
                                    : AnyShapeStyle(APEXColor.cyan.gradient),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                            .overlay {
                                if customAmountML == nil {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(APEXColor.ink.opacity(0.12), lineWidth: 1)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .disabled(customAmountML == nil)
                    .accessibilityIdentifier("hydration-custom-add")
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(language.text("REMOVE")).font(APEXFont.mono(10, weight: .bold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: stacks ? 2 : 4),
                    spacing: 9
                ) {
                    ForEach([250, 300, 500], id: \.self) { amount in
                        quickButton("− \(amount)", tint: APEXColor.danger) {
                            commit(-Double(amount) / 1_000)
                        }
                        .accessibilityLabel(language.format("Remove %@", "\(amount) \(language.language.locale.millilitre)"))
                        .disabled(drinkLiters <= 0)
                        .opacity(drinkLiters <= 0 ? 0.35 : 1)
                    }
                    Button {
                        showsManagement = true
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "gearshape.fill")
                            Text(language.shortText("Settings"))
                                .font(APEXFont.body(10, weight: .bold))
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(APEXColor.cyan)
                        .background(APEXColor.cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
                        .overlay(
                            RoundedRectangle(cornerRadius: 15)
                                .stroke(APEXColor.cyan.opacity(0.16), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hydration settings, presets and history")
                    .accessibilityIdentifier("hydration-settings-bottom")
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 26)
        .fixedSize(horizontal: false, vertical: true)
    }

    /* Logging never dismisses the sheet: the figure animates the new level
       and you close it when you have finished drinking. */
    private func commit(_ liters: Double) {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                _ = try await session.adjustWater(
                    deltaLiters: liters,
                    on: date,
                    operation: operation
                )
                guard session.accountOperationIsCurrent(operation) else { return }
                animateConfirmation()
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func commit(_ preset: HydrationPreset) {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.logHydration(
                    preset: preset,
                    on: date,
                    operation: operation
                )
                guard session.accountOperationIsCurrent(operation) else { return }
                animateConfirmation()
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func animateConfirmation() {
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) { pulse = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { pulse = false }
        }
    }

    private func presetButton(_ preset: HydrationPreset) -> some View {
        let tint = hydrationColor(preset.paletteToken)
        let displayName = language.hydrationPresetName(preset.name)
        return Button {
            commit(preset)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: preset.iconToken)
                Text(displayName).lineLimit(1)
                Text("\(preset.amountML) \(language.language.locale.millilitre)")
                    .font(APEXFont.mono(9, weight: .medium))
            }
            .font(APEXFont.body(11, weight: .bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minWidth: 84, minHeight: 58)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            language.format("Add %d millilitres of %@", preset.amountML, displayName)
        )
    }

    private func quickButton(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(APEXFont.mono(13, weight: .bold))
            .lineLimit(1)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(tint)
            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
            .buttonStyle(.plain)
    }

    private func addCustom() {
        guard let ml = customAmountML else { return }
        commit(ml / 1_000)
        customML = ""
        customIsFocused = false
    }

    private func hydrationBandName(_ kind: HydrationKind) -> String {
        switch kind {
        case .water: language.text("Water")
        case .coffee: language.text("Coffee")
        case .tea: language.text("Tea")
        case .juice: language.text("Juice")
        case .shake: language.text("Shake")
        case .food: language.text("Food")
        case .external: language.text("Health")
        case .legacy: language.text("Imported")
        case .other: language.text("Other")
        }
    }
}

private struct HydrationManagementSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    let date: Date
    @State private var draft = WatchHydrationPreferences.default
    @State private var loaded = false
    @State private var editingPreset: HydrationPreset?
    @State private var addingPreset = false
    @State private var validationMessage: String?

    private var automaticTarget: HydrationTargetResolution {
        session.hydrationTargetResolution(on: date)
    }

    private var events: [HydrationEvent] {
        guard let ownerID = session.profile?.userID else { return [] }
        return (session.data.hydrationEvents ?? [])
            .filter { $0.userID == ownerID && $0.localDate == date.apexDateKey }
            .sorted { $0.occurredAt > $1.occurredAt }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Daily target") {
                    Picker(
                        "Target mode",
                        selection: Binding(
                            get: { draft.effectiveTargetMode },
                            set: { next in
                                if next == .custom,
                                   draft.effectiveTargetMode == .automatic,
                                   abs(draft.targetLiters - 2.75) < 0.001 {
                                    draft.targetLiters = Double(automaticTarget.targetML) / 1_000
                                }
                                draft.targetMode = next
                            }
                        )
                    ) {
                        Text("Automatic").tag(HydrationTargetMode.automatic)
                        Text("Custom").tag(HydrationTargetMode.custom)
                    }
                    .pickerStyle(.segmented)

                    if draft.effectiveTargetMode == .automatic {
                        Text(draft.formattedAmount(liters: Double(automaticTarget.targetML) / 1_000, locale: language.language.locale))
                            .font(APEXFont.display(20))
                        Text(
                            language.format("Body baseline %d mL", automaticTarget.baselineML)
                                + (automaticTarget.exerciseAdjustmentML > 0
                                    ? language.format(" · exercise +%d mL", automaticTarget.exerciseAdjustmentML) : "")
                                + (automaticTarget.wearableAdjustmentML > 0
                                    ? language.format(" · wearable +%d mL", automaticTarget.wearableAdjustmentML) : "")
                        )
                        .font(APEXFont.body(11))
                        .foregroundStyle(APEXColor.secondaryInk)
                        Text("A FITR MAX estimate for total water from drinks and food. Sweat loss varies, so thirst and measured pre/post-workout weight change remain more personal than wearable calories.")
                            .font(APEXFont.body(10))
                            .foregroundStyle(APEXColor.secondaryInk)
                    } else {
                        TypedNumberField(title: language.text("Exact litres"), value: $draft.targetLiters, fraction: 0...2)
                        .keyboardType(.decimalPad)
                        Stepper(value: $draft.targetLiters, in: 1...6, step: 0.1) {
                            Text(language.format("%.2f L", draft.targetLiters))
                                .accessibilityLabel(language.text("Daily target"))
                                .accessibilityValue(language.format("%.2f L", draft.targetLiters))
                        }
                    }
                    Picker("Units", selection: $draft.unit) {
                        ForEach(WatchHydrationPreferences.Unit.allCases) { unit in
                            Text(language.text(unit.label)).tag(unit)
                        }
                    }
                }

                Section("Gentle reminders") {
                    Toggle("Remind only when behind pace", isOn: $draft.remindersEnabled)
                    if draft.remindersEnabled {
                        Picker("Minimum gap", selection: $draft.reminderIntervalMinutes) {
                            Text("60 minutes").tag(60)
                            Text("90 minutes").tag(90)
                            Text("120 minutes").tag(120)
                        }
                        Text("Quiet hours and the three-per-day ceiling stay synchronized with the Watch.")
                            .font(APEXFont.body(11))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                }

                Section("Preset buttons") {
                    ForEach(session.hydrationPresets) { preset in
                        Button {
                            editingPreset = preset
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: preset.iconToken)
                                    .foregroundStyle(hydrationColor(preset.paletteToken))
                                    .frame(width: 28)
                                VStack(alignment: .leading) {
                                    Text(language.hydrationPresetName(preset.name))
                                        .font(APEXFont.body(14, weight: .bold, cap: 34))
                                    Text("\(preset.amountML)\u{00A0}\(language.language.locale.millilitre) · \(language.text(preset.kind.rawValue.capitalized))")
                                        .font(APEXFont.mono(10))
                                        .foregroundStyle(APEXColor.secondaryInk)
                                }
                            }
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                guard let operation = session.accountOperationLease() else { return }
                                Task {
                                    do {
                                        try await session.deleteHydrationPreset(
                                            preset,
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
                        }
                    }
                    Button("Create preset", systemImage: "plus.circle.fill") {
                        addingPreset = true
                    }
                }

                Section("Presentation") {
                    Toggle("Show preset names", isOn: $draft.showsPresetNames)
                    Toggle("Confirmation haptics", isOn: $draft.confirmationHaptics)
                    Picker("Motion", selection: $draft.motionIntensity) {
                        ForEach(WatchHydrationPreferences.MotionIntensity.allCases) { value in
                            Text(language.text(value.label)).tag(value)
                        }
                    }
                }

                Section("History") {
                    if events.isEmpty {
                        Text("No hydration facts for this day.")
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    ForEach(events) { event in
                        HStack(spacing: 10) {
                            Image(systemName: event.iconToken)
                                .foregroundStyle(hydrationColor(event.paletteToken))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(event.amountML)\u{00A0}\(language.language.locale.millilitre) · \(language.text(event.kind.rawValue.capitalized))")
                                    .font(APEXFont.body(13, weight: .bold, cap: 34))
                                Text(language.text(event.source.label))
                                    .font(APEXFont.mono(9))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                            Spacer()
                            Image(systemName: canDelete(event) ? "trash.circle" : "lock.fill")
                                .foregroundStyle(canDelete(event) ? APEXColor.danger : APEXColor.secondaryInk)
                        }
                        .swipeActions {
                            if canDelete(event) {
                                Button("Remove", role: .destructive) {
                                    guard let operation = session.accountOperationLease() else { return }
                                    Task {
                                        do {
                                            try await session.deleteHydrationEvent(
                                                event,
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
                            }
                        }
                    }
                }

                if let validationMessage {
                    Text(language.text(validationMessage)).foregroundStyle(APEXColor.danger)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2) // the switches leave their words 240 points
            .navigationTitle("Hydration")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .task { load() }
            .sheet(item: $editingPreset) { preset in
                HydrationPresetEditor(preset: preset).environment(session)
            }
            .sheet(isPresented: $addingPreset) {
                HydrationPresetEditor(preset: nil).environment(session)
            }
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        draft = session.hydrationPreferences.map(WatchHydrationPreferences.init(account:)) ?? .default
    }

    private func save() {
        guard let operation = session.accountOperationLease() else { return }
        do {
            if draft.effectiveTargetMode == .custom {
                draft.targetLiters = try WatchHydrationPreferences.validatedTargetLiters(draft.targetLiters)
            }
            let preferences = draft.accountRow(
                ownerID: operation.ownerID,
                existing: session.hydrationPreferences
            )
            Task {
                do {
                    try await session.saveHydrationPreferences(
                        preferences,
                        operation: operation
                    )
                    guard session.accountOperationIsCurrent(operation) else { return }
                    dismiss()
                } catch is CancellationError {
                    return
                } catch {
                    guard session.accountOperationIsCurrent(operation) else { return }
                    validationMessage = AuthFailureCopy.key(for: error)
                }
            }
        } catch {
            validationMessage = AuthFailureCopy.key(for: error)
        }
    }

    private func canDelete(_ event: HydrationEvent) -> Bool {
        event.source == .iPhone || event.source == .legacy
    }
}

private struct HydrationPresetEditor: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    let preset: HydrationPreset?
    @State private var name: String
    @State private var amountML: Int
    @State private var kind: HydrationPresetKind
    @State private var paletteToken: String
    @State private var iconToken: String

    private let kinds = HydrationPresetKind.allCases
    private let palettes = ["aqua", "blue", "espresso", "tea", "citrus", "cocoa", "violet"]
    private let icons: [(symbol: String, name: String)] = [
        ("drop.fill", "Water"), ("waterbottle.fill", "Bottle"), ("cup.and.saucer.fill", "Coffee"), ("mug.fill", "Other"),
        ("takeoutbag.and.cup.and.straw.fill", "Juice"), ("bolt.heart.fill", "Electrolytes"), ("leaf.fill", "Tea"),
    ]

    init(preset: HydrationPreset?) {
        self.preset = preset
        _name = State(initialValue: preset?.name ?? "")
        _amountML = State(initialValue: preset?.amountML ?? 250)
        _kind = State(initialValue: preset?.kind ?? .water)
        _paletteToken = State(initialValue: preset?.paletteToken ?? "aqua")
        _iconToken = State(initialValue: preset?.iconToken ?? "drop.fill")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Preset name", text: $name)
                let amount = "\(amountML) \(language.language.locale.millilitre)"
                Stepper(value: $amountML, in: 10...5_000, step: 10) {
                    Text(amount)
                        .accessibilityLabel(language.text("Amount"))
                        .accessibilityValue(amount)
                }
                Picker("Drink type", selection: $kind) {
                    ForEach(kinds, id: \.self) { value in
                        Text(language.text(value.rawValue.capitalized)).tag(value)
                    }
                }
                Section("Colour") {
                    HStack {
                        ForEach(Array(palettes.enumerated()), id: \.element) { index, token in
                            Button {
                                paletteToken = token
                            } label: {
                                Circle()
                                    .fill(hydrationColor(token))
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        if token == paletteToken {
                                            Image(systemName: "checkmark")
                                                .font(.caption.bold())
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(language.text("Colour")) \(index + 1)")
                            .accessibilityAddTraits(token == paletteToken ? .isSelected : [])
                        }
                    }
                }
                Picker("Icon", selection: $iconToken) {
                    ForEach(icons, id: \.symbol) { icon in
                        Label(language.text(icon.name), systemImage: icon.symbol).tag(icon.symbol)
                    }
                }
            }
            .navigationTitle(preset == nil ? "New preset" : "Edit preset")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        guard let operation = session.accountOperationLease() else { return }
        let now = Date().ISO8601Format()
        let row = HydrationPreset(
            id: preset?.id ?? UUID(),
            userID: operation.ownerID,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            amountML: amountML,
            kind: kind,
            paletteToken: paletteToken,
            iconToken: iconToken,
            sortOrder: preset?.sortOrder ?? ((session.hydrationPresets.map(\.sortOrder).max() ?? -1) + 1),
            enabled: true,
            createdAt: preset?.createdAt ?? now,
            updatedAt: now
        )
        Task {
            do {
                try await session.saveHydrationPreset(row, operation: operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                dismiss()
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
 * The silhouette with a litre scale locked to its body.
 *
 * The figure is an SVG whose viewBox is `-150 -150 W 1015`, drawn with
 * xMidYMid meet. Inside that box the crown of the head sits at y = 0 and the
 * feet, where the water level rests at zero, sit at y = 712. So the body
 * occupies a fixed slice of the rendered frame: 150/1015 of the way down at
 * the hairline and 862/1015 at the feet. Sizing the frame to the viewBox's
 * own aspect ratio removes any letterboxing, which lets the ruler land
 * exactly on the body: 0 L at the feet, the target at the crown.
 */
private struct HydrationFigureGauge: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .caption) private var labelHeight: CGFloat = 13
    @ScaledMetric(relativeTo: .caption) private var scaledRulerWidth: CGFloat = 62
    @State private var language = LanguageState.shared
    let totalLiters: Double
    let targetLiters: Double
    let sex: String
    let composition: [HydrationCompositionBand]

    private var isFemale: Bool { sex.lowercased().contains("female") }
    /* viewBox widths differ slightly between the two figures */
    private var aspect: CGFloat { (isFemale ? 568.0 : 583.6) / 1015.0 }

    private let crownFraction: CGFloat = 150.0 / 1015.0
    private let feetFraction: CGFloat = 862.0 / 1015.0

    private var progress: Double { targetLiters > 0 ? min(1, max(0, totalLiters / targetLiters)) : 0 }

    /* Minor ticks every 250 ml, labels every 500 ml, plus 0 and the target. */
    private var minorStep: Double { targetLiters > 4 ? 0.5 : 0.25 }

    private var tickValues: [Double] {
        guard targetLiters > 0 else { return [] }
        var values: [Double] = []
        var value: Double = 0
        while value < targetLiters - 0.001 {
            values.append((value * 100).rounded() / 100)
            value += minorStep
        }
        values.append(targetLiters)
        return values
    }

    private func isLabelled(_ value: Double, span: CGFloat) -> Bool {
        if value == 0 || value == targetLiters { return true }
        let halves = value / 0.5
        guard abs(halves - halves.rounded()) < 0.001 else { return false }
        // Only where the label is clear of the one below it and of the target.
        return span * min(0.5, targetLiters - value) / targetLiters >= labelHeight
    }

    var body: some View {
        GeometryReader { proxy in
            let available = proxy.size
            /* Reserve the ruler column, then take the largest figure that
               still fits both dimensions. At the accessibility sizes the
               labels would lie over each other, and the amounts stand in large
               type right below, so the figure stands alone. */
            let showsRuler = !textSize.isAccessibilitySize
            let rulerWidth: CGFloat = showsRuler ? scaledRulerWidth : 0
            let heightLimited = available.height
            let widthLimited = max(0, available.width - rulerWidth - 10) / aspect
            /* Never overflow the GeometryReader. UIKit-backed content can
               otherwise keep an invisible hit region over the controls that
               follow this gauge when vertical space is compressed. */
            let figureHeight = max(0, min(heightLimited, widthLimited))
            let figureWidth = figureHeight * aspect

            let crownY = crownFraction * figureHeight
            let feetY = feetFraction * figureHeight
            let span = feetY - crownY

            HStack(spacing: 10) {
                Spacer(minLength: 0)

                if showsRuler {
                    ZStack(alignment: .topLeading) {
                        ForEach(tickValues, id: \.self) { value in
                            let fraction = targetLiters > 0 ? value / targetLiters : 0
                            let y = feetY - CGFloat(fraction) * span
                            let labelled = isLabelled(value, span: span)
                            let isTarget = value == targetLiters
                            HStack(spacing: 4) {
                                Spacer(minLength: 0)
                                if labelled {
                                    Text(isTarget || value == 0
                                         ? language.format("%.2f L", value).replacing(" ", with: "")
                                         : language.format("%.1f", value))
                                        .font(APEXFont.mono(isTarget ? 11 : 10, weight: isTarget ? .bold : .medium))
                                        .foregroundStyle(isTarget ? APEXColor.cyan : APEXColor.secondaryInk)
                                        .fixedSize()
                                }
                                Rectangle()
                                    .fill(isTarget ? APEXColor.cyan : APEXColor.secondaryInk.opacity(labelled ? 0.45 : 0.22))
                                    .frame(width: labelled ? 12 : 6, height: isTarget ? 1.6 : 1)
                            }
                            .frame(width: rulerWidth, alignment: .trailing)
                            .position(x: rulerWidth / 2, y: y)
                        }

                        /* Where the level actually stands right now */
                        if progress > 0 {
                            let y = feetY - CGFloat(progress) * span
                            Text(language.format("%.2f", totalLiters))
                                .font(APEXFont.mono(10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(APEXColor.cyan, in: Capsule())
                                .position(x: rulerWidth / 2, y: y)
                                .animation(.spring(response: 0.75, dampingFraction: 0.85), value: progress)
                        }
                    }
                    .frame(width: rulerWidth, height: figureHeight)
                }

                HydrationFigureWebView(
                    progress: progress,
                    sex: sex,
                    composition: composition
                )
                    .frame(width: figureWidth, height: figureHeight)

                Spacer(minLength: 0)
            }
            .frame(width: available.width, height: available.height, alignment: .center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(language.format("Hydration %.2f of %.2f litres", totalLiters, targetLiters))
    }
}

struct SupplementStackEditor: View {
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 78
    @State private var language = LanguageState.shared
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let date: Date
    var showsHeader = true
    var onClose: () -> Void = {}

    @State private var showPicker = false
    @State private var pendingDelete: Supplement?
    @State private var editingDefaults = false

    private var supplements: [Supplement] {
        session.activeSupplements
    }

    private var taken: Int {
        session.activeSupplements.filter { supplement in
            session.data.supplementLogs.contains { $0.date == date.apexDateKey && $0.supplementID == supplement.id }
        }.count
    }

    var body: some View {
        /* Card content, not a screen: no stack, no bar, no scrolling to see
           what is a short list. */
        VStack(alignment: .leading, spacing: 14) {
            if showsHeader {
                APEXPopoverHeader(
                    title: language.text("Supplement stack"),
                    subtitle: language.format(
                        "%d of %d taken",
                        taken,
                        session.activeSupplements.count
                    ),
                    onClose: onClose
                )
            }

            StackingRow(alignment: .top, spacing: 12) {
                if editingDefaults {
                    Text(language.text("Changes apply to every day. Previous doses stay in your history."))
                        .font(APEXFont.body(11))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(language.text(editingDefaults ? "Done" : "Edit")) {
                    editingDefaults.toggle()
                }
                .font(APEXFont.body(13, weight: .bold))
                .buttonStyle(.bordered)
                .tint(APEXColor.violet)
                .accessibilityIdentifier("supplement-edit-defaults")
            }

            // Check-offs belong to the selected date; Edit changes the routine.
            // Swipe removal remains an optional shortcut to the same archive.
            List {
                ForEach(supplements) { supplement in
                    let done = session.data.supplementLogs.contains {
                        $0.date == date.apexDateKey && $0.supplementID == supplement.id
                    }
                    StackingRow(spacing: 8, from: .xxxLarge) {
                    Button {
                        guard let operation = session.accountOperationLease() else { return }
                        Task {
                            do {
                                try await session.toggleSupplement(
                                    supplement,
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
                        HStack(spacing: 11) {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 19))
                                .foregroundStyle(done ? APEXColor.green : APEXColor.secondaryInk)
                            VStack(alignment: .leading, spacing: 2) {
                                // A name with a long word is smaller rather than broken.
                                ViewThatFits(in: .horizontal) {
                                    WholeWordText(text: language.text(supplement.name)).font(APEXFont.body(14, weight: .bold))
                                    Text(language.text(supplement.name)).font(APEXFont.body(14, weight: .bold, cap: 21))
                                }
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("\(SupplementCatalogue.localizedDose(supplement.dose, language: language)) · \(language.text(supplement.groupLabel))")
                                    .font(APEXFont.body(10))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 11)
                        .background(.white.opacity(done ? 0.85 : 0.6), in: RoundedRectangle(cornerRadius: 15))
                    }
                    .buttonStyle(.plain)
                    .disabled(editingDefaults)
                    if editingDefaults {
                        Button(role: .destructive) { pendingDelete = supplement } label: {
                            Text(language.text("Remove"))
                                .font(APEXFont.body(12, weight: .bold))
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 44)
                                .padding(.horizontal, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .accessibilityLabel(Text(language.text("Remove")) + Text(" ") + Text(language.text(supplement.name)))
                        .accessibilityIdentifier("supplement-remove-\(supplement.id.uuidString.lowercased())")
                    }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        /* Retires it from the plan and keeps the history.
                           Not a full swipe, so it cannot happen by accident
                           while scrolling a list you check off every morning. */
                        Button(role: .destructive) { pendingDelete = supplement } label: {
                            Label(language.text("Remove"), systemImage: "archivebox")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            /* The height used to grow with the number of supplements and
               scrolling was switched off, so anyone whose stack ran past the
               bottom of the sheet could not reach the rest of it. It now takes
               what it needs up to a ceiling, and scrolls beyond that. */
            /* A definite height, not a maximum: a List has no intrinsic
               height of its own, so maxHeight let it collapse to nothing and
               the sheet rendered empty. Capped so a long stack scrolls. */
            .frame(height: min(CGFloat(max(1, supplements.count)) * rowHeight, 420))
            .scrollDisabled(false)

            Button {
                showPicker = true
            } label: {
                Label(language.text("Add"), systemImage: "plus")
                    .font(APEXFont.body(13, weight: .bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(APEXColor.green)
        }
        .sheet(isPresented: $showPicker) {
            SupplementPickerSheet { entry, dose in
                guard let operation = session.accountOperationLease() else { return }
                Task {
                    do {
                        try await session.addSupplement(
                            name: entry.name,
                            dose: entry.formattedDose(dose),
                            groupLabel: entry.timing,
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
        }
        .confirmationDialog(
            language.text("Remove from your daily routine?"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(language.text("Remove"), role: .destructive) {
                if let supplement = pendingDelete {
                    guard let operation = session.accountOperationLease() else { return }
                    Task {
                        do {
                            try await session.archiveSupplement(
                                supplement,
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
                pendingDelete = nil
            }
            Button(language.text("Keep"), role: .cancel) { pendingDelete = nil }
        } message: {
            Text(language.text("Changes apply to every day. Previous doses stay in your history."))
        }
    }

}

private struct StatsQuickSheet: View {
    @State private var language = LanguageState.shared
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let date: Date
    var onClose: () -> Void = {}
    private var snapshot: RPGSnapshot? { session.data.snapshots.filter { $0.date <= date.apexDateKey }.max { $0.date < $1.date } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            APEXPopoverHeader(title: language.text("Body signals"), onClose: onClose)
            if let snapshot {
                VStack(spacing: 3) {
                    Text(String(Int(snapshot.overall.rounded())))
                        .font(APEXFont.mono(52))
                        .foregroundStyle(APEXColor.green)
                    Text(language.text("Overall Fitness Level")).font(APEXFont.body(12, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                .frame(maxWidth: .infinity)
            } else {
                Text(language.text("No stats yet"))
                    .font(APEXFont.body(13, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .frame(maxWidth: .infinity)
            }
            Button(language.text("Open full Avatar")) {
                onClose()
                session.openPortalDestination(.avatar)
            }
            .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.green))
        }
    }
}

/*
 * Training preview, matching the web quick panel: today's session at a
 * glance with both prescriptions side by side, so the choice between the
 * full session and the short one is made before the player opens.
 *
 * Durations use the web's formulas exactly. Full is the authored estimate
 * for the day; Light is derived from the session timeline, so it reflects
 * the sets, rests and holds that will actually run.
 */
private struct TrainingQuickSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var lite = false
    let day: ProgramDay?
    let fullExercises: [Exercise]
    let liteExercises: [Exercise]
    let warmup: String
    let hasWalk: Bool
    let hasUsablePrescription: Bool
    let isDeload: Bool
    let completed: Bool
    var onClose: () -> Void = {}
    let start: (Bool) -> Void

    private var shown: [Exercise] { lite ? liteExercises : fullExercises }

    /* Web parity: est_minutes for the full day, timeline estimate for light */
    private var fullMinutes: Int {
        day?.estimatedMinutes ?? max(15, fullExercises.count * 8)
    }
    private var liteMinutes: Int { max(8, SimpleHomeLogic.estimatedMinutes(liteExercises)) }
    private var shownMinutes: Int { lite ? liteMinutes : fullMinutes }
    private var shownExercises: String {
        language.count(shown.count, one: "1 exercise", many: "%d exercises")
    }

    private func prescription(_ exercise: Exercise) -> String {
        let reps = exercise.repUnit == "check" ? language.text("DONE") : WorkoutDayView.shortReps(exercise, language: language)
        let base = "\(exercise.sets) × \(reps)"
        return exercise.perSide ? base + " / " + language.text("side") : base
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text(completed ? "Completed training" : "Training preview"))
                        .font(APEXFont.display(20, cap: 29))
                    if !shown.isEmpty {
                        Text("\(shownExercises) · \(language.format("%d min", shownMinutes))")
                            .font(APEXFont.body(12, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                }
                Spacer(minLength: 6)
                Button { onClose() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.7), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("Close"))
            }

            if let day, !fullExercises.isEmpty || !liteExercises.isEmpty {
                /* Prescription switch */
                StackingRow(spacing: 0) {
                    ForEach([false, true], id: \.self) { wantsLite in
                        Button {
                            withAnimation(.snappy(duration: 0.2)) { lite = wantsLite }
                        } label: {
                            Text(language.text(wantsLite ? "LIGHT PRESCRIPTION" : "FULL PRESCRIPTION"))
                                .font(APEXFont.mono(10, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(lite == wantsLite ? .white : APEXColor.secondaryInk)
                                .multilineTextAlignment(.center)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(
                                    lite == wantsLite
                                        ? AnyShapeStyle(APEXColor.green.gradient)
                                        : AnyShapeStyle(Color.clear),
                                    in: RoundedRectangle(cornerRadius: 17)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(wantsLite ? "prescription-light" : "prescription-full")
                    }
                }
                .padding(3)
                .background(.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
                .padding(.top, 14)

                Group {
                    VStack(alignment: .leading, spacing: 9) {
                        StackingRow(spacing: 9) {
                            Image(systemName: "figure.strengthtraining.traditional")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(APEXColor.teal.gradient, in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.text(day.name)).font(APEXFont.display(16))
                                Text("\(language.format("%d min", shownMinutes)) · \(shownExercises)")
                                    .font(APEXFont.mono(10))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                            Spacer(minLength: 0)
                        }

                        if isDeload {
                            Text(language.text("Deload week: one fewer set per exercise, 3 RIR, no tests or burnouts."))
                                .font(APEXFont.body(11, weight: .semibold))
                                .foregroundStyle(APEXColor.cyan)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(11)
                                .background(APEXColor.cyan.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
                        }

                        Text(language.text("TODAY’S EXERCISES"))
                            .font(APEXFont.mono(10, weight: .bold))
                            .tracking(1)
                            .foregroundStyle(APEXColor.green)
                            .padding(.top, 2)

                        GuidedExerciseLineup(exercises: shown, accent: APEXColor.green,
                                             prescription: prescription)
                    }
                    .padding(.horizontal, textSize.isAccessibilitySize ? 0 : 20)
                    .padding(.top, 14)
                }

                VStack(spacing: 9) {
                    Button {
                        dismiss(); start(false)
                    } label: {
                        Text(language.format("Start Full · %d min", fullMinutes).replacingOccurrences(of: #"(\d) "#, with: "$1\u{00A0}", options: .regularExpression))
                            .font(APEXFont.body(15, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(APEXColor.green.gradient, in: RoundedRectangle(cornerRadius: 17))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("start-full")

                    Button {
                        dismiss(); start(true)
                    } label: {
                        Text(language.format("Start Light · %d min", liteMinutes).replacingOccurrences(of: #"(\d) "#, with: "$1\u{00A0}", options: .regularExpression))
                            .font(APEXFont.body(12, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(APEXColor.cyan.gradient, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("start-light")
                }
            } else if hasUsablePrescription {
                VStack(spacing: 14) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(APEXColor.teal.opacity(0.75))
                    Text(language.text(day?.name ?? "Recovery day"))
                        .font(APEXFont.display(21, cap: 39))
                    Text(language.text(warmup.isEmpty ? "No planned strength session today. Rest is part of the plan." : warmup))
                        .font(APEXFont.body(12))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(APEXColor.secondaryInk)
                    Button { dismiss(); start(false) } label: {
                        Text(language.text(hasWalk ? "Walking" : "Open plan"))
                            .font(APEXFont.body(12, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(APEXColor.teal.gradient, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "list.bullet.clipboard")
                        .font(.system(size: 38))
                        .foregroundStyle(APEXColor.teal.opacity(0.75))
                    Text(language.text("No training plan yet"))
                        .font(APEXFont.display(21))
                    Text(language.text("Build a plan before FITR MAX labels any day as training or recovery."))
                        .font(APEXFont.body(12))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(APEXColor.secondaryInk)
                    Button { dismiss(); start(false) } label: {
                        Text(language.text("Build plan"))
                            .font(APEXFont.body(12, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(APEXColor.teal.gradient, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 8)
            }
        }
    }
}

private struct WearableActivityCard: View {
    @State private var language = LanguageState.shared
    @Environment(AppSession.self) private var session
    @State private var showEditor = false
    @AppStorage("apex.section.expanded.wearable") private var expanded = false
    let date: Date

    private var record: WearableActivityRecord? {
        let history = WearableActivityRecord.history(from: session.data.settings?.addons["watch_activity_history"])
        return history.last { $0.date == date.apexDateKey }
    }
    /// The same level the Burned ring and the assessment name for this day.
    private var level: ActivityLevel {
        NutritionRecordedActivity.resolve(
            profile: session.data.weighedProfile(),
            settings: session.data.settings,
            logs: session.data.activityLogs,
            date: date.apexDateKey
        ).level
    }

    var body: some View {
        GlassCard(radius: 25, padding: 16) {
            VStack(alignment: .leading, spacing: expanded ? 11 : 0) {
                /* Collapsed to its name by default. Steps and mode are
                   reference, not something acted on every day. */
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { expanded.toggle() }
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text("Wearable activity"))
                                .font(APEXFont.display(18))
                                .foregroundStyle(APEXColor.ink)
                            if let record {
                                let locale = language.language.locale
                                Text(language.format("%@ steps · %@", record.steps.formatted(.number.locale(locale)),
                                                     "\(record.activeCalories.formatted(.number.locale(locale))) \(language.text("Active kcal")) · "
                                                         + language.format("%d min", record.exerciseMinutes))
                                    .replacingOccurrences(of: #"(\d) "#, with: "$1\u{00A0}", options: .regularExpression))
                                .font(APEXFont.body(9, weight: .semibold))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wearable-activity-toggle")

                if expanded {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.map {
                            language.format("%@ steps · %@", $0.steps.formatted(.number.locale(language.language.locale)), language.text(level.title))
                        } ?? language.text("No wearable data for this day"))
                            .font(APEXFont.body(10, weight: .medium, cap: 25)).foregroundStyle(APEXColor.secondaryInk)
                    }
                    Spacer()
                    Button { showEditor = true } label: { Image(systemName: record == nil ? "plus" : "pencil") }.buttonStyle(.bordered)
                        .accessibilityLabel("\(language.text("Wearable activity")), \(language.text(record == nil ? "Add" : "Edit"))")
                }
                if let record {
                    TileRow(spacing: 8) {
                        wearableMetric("Steps", record.steps)
                        wearableMetric("Active kcal", record.activeCalories)
                        wearableMetric("Exercise min", record.exerciseMinutes)
                    }
                    Button(language.format("Use %@", language.text(level.title))) {
                        guard let operation = session.accountOperationLease() else { return }
                        Task {
                            do {
                                try await session.setActivityLevel(level, operation: operation)
                            } catch is CancellationError {
                                return
                            } catch {
                                return
                            }
                        }
                    }
                        .buttonStyle(.borderedProminent).tint(APEXColor.cyan)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                } else if session.isDeveloperSandbox {
                    DeveloperSandboxNotice()
                } else if date.apexDateKey == session.data.accountDay() {
                    Button(language.text(
                        session.healthImportIsEnabledForCurrentAccount
                            ? "Refresh Apple Health" : "Connect Apple Health"
                    )) {
                        guard let operation = session.accountOperationLease() else { return }
                        Task { _ = await session.connectHealth(operation: operation) }
                    }.buttonStyle(.borderedProminent).tint(APEXColor.cyan).dynamicTypeSize(...DynamicTypeSize.accessibility2)
                }
                } // end expanded
            }
        }
        .sheet(isPresented: $showEditor) { WearableActivityEditor(date: date, existing: record).presentationDetents([.medium, .large]) }
    }

    private func wearableMetric(_ label: String, _ value: Int) -> some View {
        VStack(spacing: 3) { Text(value.formatted(.number.locale(language.language.locale))).font(APEXFont.mono(12)); Text(language.text(label)).font(APEXFont.body(8)).foregroundStyle(APEXColor.secondaryInk) }
            .padding(.horizontal, 6).frame(maxWidth: .infinity).padding(.vertical, 10).background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct WearableActivityEditor: View {
    @State private var language = LanguageState.shared
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let date: Date
    let existing: WearableActivityRecord?
    @State private var steps = ""
    @State private var calories = ""
    @State private var minutes = ""
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 15) {
            Text(language.text("Wearable activity")).font(APEXFont.display(25))
            TileRow { field("Steps", text: $steps); field("Active kcal", text: $calories); field("Exercise min", text: $minutes) }
            Button(language.text("Save and use suggested mode")) {
                let record = WearableActivityRecord(date: date.apexDateKey, steps: Int(typed: steps) ?? 0, activeCalories: Int(typed: calories) ?? 0, exerciseMinutes: Int(typed: minutes) ?? 0, source: "manual", updatedAt: Date().ISO8601Format())
                guard let operation = session.accountOperationLease() else { return }
                Task { [record] in
                    await session.saveWearableActivity(record, operation: operation)
                    await session.useSuggestedActivityLevel(on: record.date, operation: operation)
                    guard session.accountOperationIsCurrent(operation) else { return }
                    dismiss()
                }
            }.buttonStyle(.borderedProminent).tint(APEXColor.cyan).dynamicTypeSize(...DynamicTypeSize.accessibility2).frame(maxWidth: .infinity)
        }.padding(22) }.scrollBounceBehavior(.basedOnSize).onAppear { steps = existing.map { String($0.steps) } ?? ""; calories = existing.map { String($0.activeCalories) } ?? ""; minutes = existing.map { String($0.exerciseMinutes) } ?? "" }
    }
    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading) { Text(language.text(label)).font(APEXFont.body(9, weight: .bold)); TextField("0", text: text).accessibilityLabel(language.text(label)).keyboardType(.numberPad).font(APEXFont.mono(14)).frame(idealWidth: 0, maxWidth: .infinity).padding(11).background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 13)).tapFocusesField() }
    }
}

private struct RecoveryMorningCard: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppSession.self) private var session
    @State private var health = HealthKitManager.shared
    @State private var language = LanguageState.shared
    @State private var sleep = ""
    @State private var recovery = ""
    @State private var weight = ""
    @State private var expanded = false
    @State private var refused: Set<MorningCheckLogic.Field> = []
    @State private var saving = false
    @FocusState private var focusedField: MorningCheckLogic.Field?
    let date: Date
    private var source: String { session.data.settings?.addons["recovery_data_source"]?.stringValue ?? "apple" }
    private var weightUnit: WeightUnit { .current(session.data.settings) }
    private var importedSleepHours: Double? {
        RecoveryAssessment.sleepDurationHours(session.data, date: date.apexDateKey)
    }

    private var dayWeight: MorningCheckLogic.DayWeight? {
        MorningCheckLogic.weight(on: date.apexDateKey, data: session.data)
    }

    private func weightWithUnit(_ kilograms: Double) -> String {
        MorningCheckLogic.weightText(kilograms: kilograms, unit: weightUnit, locale: language.language.locale) + " " + weightUnit.suffix
    }

    /// The day's weight for the closed card. A weight nobody typed says who measured it.
    private var weightLine: String? {
        switch dayWeight {
        case .typed(let kilograms): weightWithUnit(kilograms)
        case .measured(let kilograms): language.format("%@ from Apple Health", weightWithUnit(kilograms))
        case .last, nil: nil
        }
    }

    /* Today's explicit vendor score, if one was recorded. */
    private var checkin: RecoveryAssessment.Checkin? {
        RecoveryAssessment.todaysCheckin(session.data, date: date.apexDateKey)
    }

    private var verdict: RecoveryAssessment.Verdict? {
        checkin.map { RecoveryAssessment.verdict(for: $0, addons: session.data.settings?.addons) }
    }

    private var headlineScore: Int? {
        guard let checkin else { return nil }
        return source == "other" ? checkin.recoveryPercent : checkin.sleepScore
    }

    private var statusTint: Color {
        switch verdict?.state {
        case .strong: APEXColor.green
        case .normal: APEXColor.cyan
        case .low: APEXColor.amberDeep
        case .veryLow: APEXColor.danger
        case nil: APEXColor.secondaryInk
        }
    }

    var body: some View {
        /* Always a single thin line until it is asked to open. It is the first
           thing on the page every day, and an unanswered question was costing
           half the first screen: the editor used to force itself open whenever
           no score had arrived yet, which is most mornings before the watch
           syncs. The arrow is how you get to it instead. */
        GlassCard(radius: 18, padding: expanded ? 14 : 9) {
            VStack(alignment: .leading, spacing: 9) {
                summary
                if expanded { editor }
            }
        }
        .onAppear { load() }
        .animation(.snappy(duration: 0.22), value: expanded)
    }

    private var summary: some View {
        let stacksFrom: DynamicTypeSize = expanded ? .xxxLarge : .accessibility1
        return Button {
            expanded.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                StackingRow(spacing: 9, from: stacksFrom) {
                    Text(language.text("Morning check"))
                        .font(APEXFont.display(expanded ? 17 : 14))
                        .foregroundStyle(APEXColor.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    /* Collapsed, the line carries only what it can prove: the
                       score if the watch supplied one, and nothing at all if it
                       did not. The subtitle moves inside the editor, where there
                       is room for it. */
                    if expanded {
                        Text(collapsedSubtitle)
                            .font(APEXFont.body(9, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if textSize < stacksFrom { Spacer(minLength: 6) }

                    if let headlineScore {
                        Text("\(headlineScore)")
                            .font(APEXFont.mono(15, weight: .bold))
                            .foregroundStyle(statusTint)
                        if let state = verdict?.state {
                            /* One word at a glance. The full verdict sentence keeps
                               its place in the body signals panel. */
                            Text(language.text(stateLabel(state)).uppercased())
                                .font(APEXFont.mono(8))
                                .tracking(0.9)
                                .foregroundStyle(statusTint)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(statusTint.opacity(0.12), in: Capsule())
                        }
                    } else if let importedSleepHours {
                        Text(language.format("%.1f h", importedSleepHours))
                            .font(APEXFont.mono(15, weight: .bold))
                            .foregroundStyle(APEXColor.cyan)
                        Text(language.text("Sleep").uppercased(with: language.language.locale))
                            .font(APEXFont.mono(8))
                            .tracking(0.9)
                            .foregroundStyle(APEXColor.cyan)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(APEXColor.cyan.opacity(0.12), in: Capsule())
                    } else {
                        /* No score or measured sleep fact yet. Say so in one word
                           rather than opening a form nobody asked for. */
                        Text(language.text(!session.isDeveloperSandbox && health.isAuthorized ? "Waiting" : "Tap to add"))
                            .font(APEXFont.mono(8))
                            .tracking(0.9)
                            .foregroundStyle(APEXColor.secondaryInk)
                    }

                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                if !expanded, let weightLine {
                    Text(weightLine)
                        .font(APEXFont.body(11, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The line stays thin, the finger gets its 44 points.
            .contentShape(Rectangle().inset(by: -14))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("morning-check-summary")
        .accessibilityLabel(summaryAccessibilityLabel)
        .accessibilityValue(weightLine ?? "")
        .accessibilityHint(headlineScore == nil ? "" : language.text(expanded ? "Collapse" : "Edit the score"))
    }

    private var summaryAccessibilityLabel: String {
        if let headlineScore { return language.format("Morning check, %d", headlineScore) }
        if let importedSleepHours { return language.format("Morning check, %.1f hours sleep", importedSleepHours) }
        return language.text("Morning check")
    }

    private func stateLabel(_ state: RecoveryAssessment.State) -> String {
        switch state {
        case .strong: "Strong"
        case .normal: "Steady"
        case .low: "Low"
        case .veryLow: "Very low"
        }
    }

    private var collapsedSubtitle: String {
        if let hours = importedSleepHours {
            return String(format: language.text("%@ Health sleep: %.1f h"), source == "other" ? language.text("Your device") : "Apple", hours)
        }
        return language.text(source == "other" ? "Recovery score" : "Apple Health sleep")
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let reasons = verdict?.reasons, !reasons.isEmpty {
                Text(language.format(
                    "Also counted today: %@", reasons.map { language.text($0) }.joined(separator: " · ")
                ))
                .font(APEXFont.body(9, weight: .semibold))
                .foregroundStyle(statusTint)
                .fixedSize(horizontal: false, vertical: true)
            }
            StackingRow(alignment: .bottom) {
                scoreField(
                    language.text(source == "other" ? "Sleep" : "Watch Sleep Score"),
                    text: $sleep,
                    field: .sleep,
                    identifier: "morning-sleep-score"
                )
                if source == "other" {
                    scoreField(language.text("Recovery"), text: $recovery, field: .recovery, identifier: "morning-recovery-score")
                }
            }
            if !refused.isDisjoint(with: [.sleep, .recovery]) { refusal("Enter a score from 0 to 100.") }
            VStack(alignment: .leading, spacing: 5) {
                Text(language.text("Morning weight"))
                    .font(APEXFont.body(9, weight: .bold))
                StackingRow(spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 8) {
                            if !textSize.isAccessibilitySize {
                                Image(systemName: "scalemass")
                                    .foregroundStyle(APEXColor.cyan)
                            }
                            TextField(language.text("Weight"), text: $weight, prompt: textSize.isAccessibilitySize ? Text(verbatim: "0") : nil)
                                .keyboardType(.decimalPad)
                                .focused($focusedField, equals: .weight)
                                .accessibilityIdentifier("morning-weight")
                                .font(APEXFont.mono(15))
                            Text(weightUnit.suffix)
                                .font(APEXFont.mono(11, weight: .bold))
                                .fixedSize()
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                        .padding([.leading, .vertical], 11)
                        .tapFocusesField()
                        hideKeyboard(in: .weight)
                    }
                    .padding(.trailing, 11)
                    .background(.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 14))
                    .overlay { refusedOutline(.weight) }
                    HStack(spacing: 8) {
                        weightStep(up: false)
                        weightStep(up: true)
                    }
                }
                if weight.isEmpty { weightSource }
                if refused.contains(.weight) { refusal(MorningCheckLogic.weightRefusal(weightUnit)) }
            }
            Text(language.text(source == "other" ? "Enter the 0 to 100 score your own watch or app gives you. Apple Health context is still imported automatically." : "HealthKit exposes measured sleep duration and stages, but not Apple's Sleep Score to third-party apps. Enter the score shown in the Sleep app to use it in FITR MAX."))
                .font(APEXFont.body(9)).foregroundStyle(APEXColor.secondaryInk)
            Button(language.text("Save morning check")) {
                focusedField = nil
                save()
            }
                .disabled(saving)
                .accessibilityIdentifier("morning-save")
                .buttonStyle(.borderedProminent)
                .tint(APEXColor.green)
                .controlSize(.large)
                // A capsule on one line, but three lines of large text need straight corners.
                .buttonBorderShape(.roundedRectangle(radius: 25))
        }
    }
    /// The weight an empty field already has: measured, so nothing is left to do, or the last one, one tap away.
    @ViewBuilder
    private var weightSource: some View {
        switch dayWeight {
        case .measured(let kilograms):
            Label(language.format("%@ from Apple Health", weightWithUnit(kilograms)), systemImage: "heart.fill")
                .font(APEXFont.body(11, weight: .semibold))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("morning-weight-measured")
        case .last(let kilograms):
            Button {
                weight = MorningCheckLogic.weightText(kilograms: kilograms, unit: weightUnit, locale: language.language.locale)
            } label: {
                Text(language.format("Same as last time, %@", weightWithUnit(kilograms)))
                    .font(APEXFont.body(11, weight: .bold))
                    .foregroundStyle(APEXColor.violet)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("morning-weight-same")
        case .typed, nil: EmptyView()
        }
    }

    private func weightStep(up: Bool) -> some View {
        let next = steppedWeight(up: up)
        return Button {
            if let next { weight = next }
        } label: {
            Group { if up { Image(systemName: "plus") } else { MinusSymbol() } }
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(APEXColor.ink)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(next == nil)
        .accessibilityLabel(language.stepLabel("Weight", up: up))
        .accessibilityValue(weight.isEmpty ? "" : "\(weight) \(weightUnit.suffix)")
        .accessibilityIdentifier(up ? "morning-weight-up" : "morning-weight-down")
    }

    private func steppedWeight(up: Bool) -> String? {
        let start: Double? = switch dayWeight {
        case .typed(let kilograms), .measured(let kilograms), .last(let kilograms): kilograms
        case nil: nil
        }
        return MorningCheckLogic.steppedWeight(weight, up: up, from: start, unit: weightUnit, locale: language.language.locale)
    }

    @ViewBuilder
    private func hideKeyboard(in field: MorningCheckLogic.Field) -> some View {
        if focusedField == field {
            HideKeyboardButton { focusedField = nil }
                .padding(.vertical, -8) // the box keeps its height
                .accessibilityIdentifier("morning-keyboard-dismiss")
        }
    }
    private func scoreField(_ title: String, text: Binding<String>, field: MorningCheckLogic.Field, identifier: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(APEXFont.body(9, weight: .bold))
            HStack(spacing: 4) {
                TextField("%", text: text)
                    .keyboardType(.numberPad)
                    .focused($focusedField, equals: field)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier(identifier)
                    .font(APEXFont.mono(15))
                    .multilineTextAlignment(.center)
                    .padding([.leading, .vertical], 11)
                    .tapFocusesField()
                hideKeyboard(in: field)
            }
            .padding(.trailing, 11)
            .background(.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 14))
            .overlay { refusedOutline(field) }
        }
    }
    @ViewBuilder
    private func refusedOutline(_ field: MorningCheckLogic.Field) -> some View {
        if refused.contains(field) {
            RoundedRectangle(cornerRadius: 14).stroke(APEXColor.danger, lineWidth: 1.5)
        }
    }
    private func refusal(_ message: String) -> some View {
        Label(language.text(message), systemImage: "exclamationmark.triangle.fill")
            .font(APEXFont.body(11, weight: .semibold))
            .foregroundStyle(APEXColor.danger)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func load() {
        if let kilograms = session.data.dailyLogs.last(where: { $0.date == date.apexDateKey })?.weightKG {
            weight = MorningCheckLogic.weightText(
                kilograms: kilograms, unit: weightUnit, locale: language.language.locale
            )
        } else {
            weight = ""
        }
        let history = session.data.settings?.addons["recovery_history"]?.arrayValue ?? []
        guard let row = history.compactMap(\.objectValue).last(where: { $0["date"]?.stringValue == date.apexDateKey }) else {
            sleep = ""
            recovery = ""
            return
        }
        let sleepKey = source == "other" ? "sleep_pct" : "sleep_score"
        sleep = row[sleepKey]?.numberValue.map { String(Int($0)) } ?? ""
        recovery = row["recovery_pct"]?.numberValue.map { String(Int($0)) } ?? ""
    }
    private func save() {
        let measured = if case .measured = dayWeight { true } else { false }
        let entry = MorningCheckLogic.entry(
            sleep: sleep,
            recovery: recovery,
            weight: weight,
            source: source,
            weightUnit: weightUnit,
            weightIsMeasured: measured
        )
        refused = entry.refused
        guard entry.sleepScore != nil || entry.weightKG != nil else {
            expanded = !entry.refused.isEmpty
            return
        }
        guard let operation = session.accountOperationLease() else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                if let weightKG = entry.weightKG {
                    try await session.saveMorningWeight(
                        weightKG,
                        on: date,
                        operation: operation
                    )
                }
                if let sleepValue = entry.sleepScore {
                    try await session.updateSettings({ settings in
                        var rows = settings.addons["recovery_history"]?.arrayValue ?? []
                        rows.removeAll { $0.objectValue?["date"]?.stringValue == date.apexDateKey }
                        rows.append(.object([
                            "date": .string(date.apexDateKey),
                            "source": .string(source),
                            "sleep_score": source == "apple" ? .number(sleepValue) : .null,
                            "sleep_pct": source == "other" ? .number(sleepValue) : .null,
                            "recovery_pct": source == "other" ? (entry.recoveryScore.map(JSONValue.number) ?? .null) : .null,
                            "updated_at": .string(Date().ISO8601Format()),
                        ]))
                        settings.addons["recovery_history"] = .array(Array(rows.suffix(730)))
                    }, operation: operation)
                }
                expanded = !entry.refused.isEmpty
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }
}

private struct SimpleTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(APEXColor.secondaryInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .frame(minHeight: 48)
            .background(.white.opacity(configuration.isPressed ? 0.42 : 0.62), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.85)))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

/*
 * Picking a supplement from the catalogue instead of typing one.
 *
 * Typing a name in by hand meant remembering how it is spelled and guessing a
 * dose, and produced a stack full of near-duplicates: "Ashwaganda", "ashwa",
 * "Ashwagandha KSM-66". The catalogue gives one canonical name per supplement,
 * the sizes it is actually sold in, and a straight answer about how well
 * supported it is -- including for the ones that are not.
 */
private struct SupplementPickerSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State private var query = ""
    let onAdd: (SupplementCatalogue.Entry, Double) -> Void

    private var results: [SupplementCatalogue.Entry] {
        SupplementCatalogue.search(query, age: session.profile?.age ?? 0)
    }

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, results.count >= 2 {
                    Section(language.text("Core evidence")) {
                        ForEach(Array(results.prefix(2))) { entry in
                            pickerRow(entry)
                        }
                    }
                    Section(language.text("A to Z catalogue")) {
                        ForEach(Array(results.dropFirst(2))) { entry in
                            pickerRow(entry)
                        }
                    }
                } else {
                    ForEach(results) { entry in
                        pickerRow(entry)
                    }
                }

                if results.isEmpty {
                    Text(language.text("Nothing matches that. You can still add it by name from the full editor."))
                        .font(APEXFont.body(12))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(APEXBackground())
            .searchable(text: $query, prompt: Text(language.text("Search supplements")))
            .autocorrectionDisabled()
            .navigationTitle(language.text("Add supplement"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Close")) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func pickerRow(_ entry: SupplementCatalogue.Entry) -> some View {
        SupplementPickerRow(
            entry: entry,
            isFemale: (session.profile?.sex ?? "").lowercased().hasPrefix("f"),
            isUnderEighteen: (session.profile?.age ?? 0) > 0 && (session.profile?.age ?? 0) < 18,
            onAdd: { dose in
                onAdd(entry, dose)
                dismiss()
            }
        )
        .listRowBackground(Color.clear)
    }
}

/*
 * One supplement in the picker.
 *
 * Its own view because the row carries a lot: the name, an information icon,
 * a sex-specific caution where one is genuinely documented, two ready-made
 * doses and a third that takes whatever is printed on the tub.
 */
private struct SupplementPickerRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let entry: SupplementCatalogue.Entry
    let isFemale: Bool
    let isUnderEighteen: Bool
    let onAdd: (Double) -> Void

    @State private var showInfo = false
    @State private var showWarning = false
    @State private var chosen: Double?
    @State private var custom = ""
    @State private var typingCustom = false
    @FocusState private var customFocused: Bool

    private var warning: String? { isFemale ? entry.femaleWarning : nil }

    private var dose: Double {
        // Never the ready-made dose under a typed one: what is not a number leaves nothing to add.
        if typingCustom { return max(0, Double(typed: custom) ?? 0) }
        return chosen ?? entry.presetDoses.first ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            if showInfo { infoPanel }
            if showWarning, let warning { warningPanel(warning) }
            doseRow
            if typingCustom { customField }
        }
        .padding(.vertical, 5)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    WholeWordText(text: language.text(entry.name)).font(APEXFont.body(15, weight: .bold))
                    Text(language.text(entry.name)).font(APEXFont.body(15, weight: .bold, cap: 23))
                }
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.text(entry.category))
                    .font(APEXFont.body(10))
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            Button {
                showInfo.toggle()
            } label: {
                Image(systemName: showInfo ? "info.circle.fill" : "info.circle")
                    .font(.system(size: 17))
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.format("What %@ does", language.text(entry.name)))

            /* Shown only where there is a documented, sex-specific reason.
               Most supplements have none, and a warning on everything would
               be noise that teaches people to ignore the ones that matter. */
            if warning != nil {
                Button {
                    showWarning.toggle()
                } label: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.yellow)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("Caution for women"))
            }
            Spacer(minLength: 0)
        }
    }

    private var infoPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(language.text(entry.evidenceLabel))
                .font(APEXFont.mono(9))
                .tracking(1.1)
                .foregroundStyle(evidenceColor)
            Text(language.text(entry.summary))
                .font(APEXFont.body(12, cap: 27))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            if let note = entry.youthNote, isUnderEighteen {
                Text(language.text(note))
                    .font(APEXFont.body(11, weight: .semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 13))
    }

    private func warningPanel(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(language.text("Caution for women"))
                .font(APEXFont.mono(9))
                .tracking(1.1)
                .foregroundStyle(.orange)
            Text(language.text(text))
                .font(APEXFont.body(12, cap: 31))
                .foregroundStyle(APEXColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow.opacity(0.16), in: RoundedRectangle(cornerRadius: 13))
    }

    private var doseRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                dosePills
                Spacer(minLength: 0)
                addButton
            }
            VStack(alignment: .leading, spacing: 9) {
                FlowLayout(spacing: 7) { dosePills }
                addButton
            }
        }
    }

    @ViewBuilder
    private var dosePills: some View {
        ForEach(entry.presetDoses, id: \.self) { value in
            dosePill(
                label: SupplementCatalogue.localizedDose(entry.formattedDose(value), language: language),
                selected: !typingCustom && (chosen ?? entry.presetDoses.first) == value
            ) {
                chosen = value
                typingCustom = false
            }
        }
        /* The third pill is a way in rather than a size. Brands differ
           enough that a fixed list is always wrong for somebody, and
           asking for the brand name to get a number would be worse. */
        dosePill(
            label: typingCustom && !custom.isEmpty ? "\(custom) \(language.language.locale.noun(language.text(entry.unit), after: custom))" : language.text("Yours"),
            selected: typingCustom
        ) {
            typingCustom = true
            customFocused = true
        }
    }

    private var addButton: some View {
        Button {
            onAdd(dose)
        } label: {
            Text(language.text("Add"))
                .font(APEXFont.body(12, weight: .bold))
                .padding(.horizontal, 15)
                .padding(.vertical, 7)
                .background(APEXColor.green, in: Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(dose <= 0)
    }

    private var customField: some View {
        StackingRow(spacing: 8) {
            TextField(language.format("Amount in %@", language.text(entry.unit)), text: $custom)
                .keyboardType(.decimalPad)
                .focused($customFocused)
                .font(textSize >= .xxxLarge ? APEXFont.body(11, cap: 20) : APEXFont.mono(13))
                .padding(10)
                .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle()).onTapGesture { customFocused = true }
            Button(language.text("Clear")) {
                custom = ""
                typingCustom = false
                customFocused = false
            }
            .font(APEXFont.body(11, weight: .semibold))
            .buttonStyle(.plain)
            .foregroundStyle(APEXColor.secondaryInk)
        }
    }

    private func dosePill(label: String, selected: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(label)
                .font(APEXFont.mono(10))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    selected ? APEXColor.green.opacity(0.16) : .white.opacity(0.55),
                    in: Capsule()
                )
                .overlay(Capsule().stroke(
                    selected ? APEXColor.green.opacity(0.5) : APEXColor.ink.opacity(0.07)
                ))
                .foregroundStyle(selected ? APEXColor.green : APEXColor.secondaryInk)
        }
        .buttonStyle(.plain)
    }

    private var evidenceColor: Color {
        switch entry.evidence {
        case "strong": return APEXColor.green
        case "moderate": return APEXColor.ink
        case "limited": return APEXColor.secondaryInk
        default: return .orange
        }
    }
}

/// A readable prescription shared by the dashboard and its Training popup.
private struct DailyTrainingSessionPreviewCard: View {
    let item: SimpleHomeLogic.DailyGuidedSession
    let fullExercises: [Exercise]
    let lightExercises: [Exercise]
    let trainToday: Bool
    let fixedLite: Bool?
    let onOpen: (Bool) -> Void
    @State private var language = LanguageState.shared
    @State private var selectedLite = false

    private var lite: Bool { fixedLite ?? selectedLite }
    private var exercises: [Exercise] { lite ? lightExercises : fullExercises }
    private var completed: Bool { item.completedSessionID != nil }
    /// The same figures the Training popup shows: the authored length for the full day, the timeline's for the light one.
    private var minutes: Int {
        lite ? max(8, SimpleHomeLogic.estimatedMinutes(lightExercises))
            : item.day.estimatedMinutes > 0 ? item.day.estimatedMinutes : SimpleHomeLogic.estimatedMinutes(fullExercises)
    }
    private var actionTitle: String {
        if trainToday && !completed { return "\(language.text("Start")) · \(language.text("Today"))" }
        // "Completed" read as a status, so nobody found the sets behind it.
        return language.text(completed ? "View and edit sets" : item.statusLabel)
    }
    private var accent: Color { completed ? APEXColor.green : APEXColor.violet }
    private var identifier: String { item.id.uuidString.lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: completed ? "checkmark.circle.fill" : item.resumeLite != nil ? "play.circle.fill" : "figure.strengthtraining.traditional")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(language.text(item.day.name))
                        .font(APEXFont.body(17, weight: .bold, cap: 33))
                        .foregroundStyle(APEXColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    // A finished workout has its real duration on its receipt, so the estimate leaves.
                    Text("\(language.count(exercises.count, one: "1 exercise", many: "%d exercises")) · \(language.text("Sets")): \(exercises.reduce(0) { $0 + $1.sets })"
                         + (completed || exercises.isEmpty ? "" : " · " + language.format("~%d min", minutes).unbroken))
                        .accessibilityIdentifier("simple-training-summary-\(identifier)")
                        .font(APEXFont.body(12, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if fixedLite == nil && !lightExercises.isEmpty {
                StackingRow(spacing: 4) {
                    ForEach([false, true], id: \.self) { mode in
                        Button { selectedLite = mode } label: {
                            Text(language.text(mode ? "Minimum effective" : "Full session"))
                                .font(APEXFont.body(12, weight: .semibold))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(lite == mode ? accent : APEXColor.secondaryInk)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(lite == mode ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(lite == mode ? .isSelected : [])
                        .accessibilityIdentifier("simple-training-mode-\(identifier)-\(mode ? "light" : "full")")
                    }
                }
                .padding(4)
                .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 15))
            } else {
                Text(language.text(lite ? "Minimum effective" : "Full session"))
                    .font(APEXFont.body(12, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
            }

            GuidedExerciseLineup(exercises: exercises, accent: accent,
                                 prescription: prescription)
                .id(lite)

            Button { onOpen(lite) } label: {
                HStack(spacing: 8) {
                    Text(actionTitle)
                        .font(APEXFont.body(14, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: completed ? "square.and.pencil" : "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(accent, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(actionTitle): \(language.text(item.day.name))")
            .accessibilityIdentifier("simple-training-start-\(identifier)")
        }
        .padding(16)
        .background(
            LinearGradient(colors: [.white.opacity(0.96), .white.opacity(0.88), accent.opacity(0.05)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 23, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).stroke(accent.opacity(0.12)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("simple-training-session-\(identifier)")
    }

    private func prescription(_ exercise: Exercise) -> String {
        let range = exercise.repRange
        let target: String
        switch exercise.repUnit {
        case "check": target = language.text("DONE")
        case "max": target = language.text("MAX")
        default: target = "\(range) \(language.language.locale.noun(language.text(exercise.repUnit), after: range))"
        }
        var result = "\(exercise.sets) × \(target)"
        if exercise.perSide { result += " · " + language.text("per side") }
        if exercise.optional { result += " · " + language.text("optional") }
        return result
    }
}
