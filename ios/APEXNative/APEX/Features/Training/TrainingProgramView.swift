import AVFoundation
import Combine
import SwiftUI
import UIKit

struct TrainingProgramView: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    let slug: String
    let accent: Color
    @State private var lite = false
    @State private var builderRequest: CustomWorkoutBuilderRequest?
    @State private var savedFromBuilder = false
    @State private var pendingWorkoutDeletion: ProgramDay?
    @State private var selectedDay: CalendarDaySelection?
    @State private var showManualLogger = false
    @State private var exportURL: ExportedReport?
    @State private var installedPlanBriefing: TrainingInduction.PlanBriefing?

    private var program: Program? {
        TrainingInduction.ownedProgram(in: session.data, slug: slug)
    }
    private var days: [ProgramDay] {
        TrainingInduction.visibleProgramDays(in: session.data, slug: slug)
            .filter { $0.scheduledDate == nil }
    }
    private var selectedDate: String { session.browsingDate.apexDateKey }
    private var isToday: Bool { selectedDate == session.data.accountDay() }
    private var schedule: SimpleHomeLogic.TrainingSchedule { session.trainingSchedule(on: selectedDate) }
    private var isAlternatePhase: Bool {
        (slug == "main" || slug == "transition") && schedule.hasPrimary && schedule.primary != slug
    }

    private var todayIsDeload: Bool {
        TrainingAdjustmentEngine.isDeload(
            on: selectedDate,
            marks: session.data.deloadMarks ?? []
        )
    }

    /// A skipped questionnaire leaves no generated rows, so the plan builder
    /// stays reachable regardless of experience mode. A marker alone is not a
    /// plan: it must still resolve to this account's rows for this phase. Once
    /// installed, the panel stays mounted so it can present and reopen the
    /// plan briefing instead of disappearing during the commit transition.
    private var showInduction: Bool {
        guard session.coachClientPolicy.canRebuildFitnessPlan,
              slug == "transition" || slug == "main" else { return false }
        return TrainingInduction.shouldOfferPlanBuilder(in: session.data, slug: slug)
            || session.data.settings?.addons["training_induction"]?.objectValue != nil
    }

    private var hasUsablePrescription: Bool {
        TrainingInduction.hasUsablePrescription(in: session.data, slug: slug)
    }

    #if DEBUG
    /// End-to-end UI evidence that the return builder's controls reached both
    /// server-shaped metadata and concrete plan rows. This exists only in
    /// debug UI-test launches and has no production rendering or authority.
    private var inductionInstallEvidence: String? {
        guard ProcessInfo.processInfo.arguments.contains("-apex-ui-test-first-run"),
              let settings = session.data.settings,
              let metadata = settings.addons["training_induction"]?.objectValue else {
            return nil
        }
        let persistedDayIDs = Set(
            session.data.programDays
                .filter { $0.userID == settings.userID }
                .map { $0.id.uuidString.lowercased() }
        )
        func values(_ key: String) -> [String] {
            metadata[key]?.arrayValue?.compactMap(\.stringValue).sorted() ?? []
        }
        func persistedCount(_ key: String) -> Int {
            values(key).filter { persistedDayIDs.contains($0.lowercased()) }.count
        }
        let sessions = Int(metadata["sessions_per_week"]?.numberValue ?? 0)
        let planWeeks = Int(metadata["plan_weeks"]?.numberValue ?? 12)
        return [
            "goal=\(metadata["goal"]?.stringValue ?? "")",
            "venue=\(metadata["venue"]?.stringValue ?? "")",
            "sessions=\(sessions)",
            "planWeeks=\(planWeeks)",
            "equipment=\(values("equipment").joined(separator: ","))",
            "pain=\(values("pain_areas").joined(separator: ","))",
            "transitionRows=\(persistedCount("transition_day_ids"))",
            "mainRows=\(persistedCount("main_day_ids"))",
        ].joined(separator: ";")
    }
    #endif

    private var todayPlans: [PlannedDay] {
        if slug == "custom" {
            return TrainingPlanEngine.programDays(session.data, slug: slug, date: selectedDate, lite: lite)
        }
        return schedule.plans(in: session.data, on: selectedDate, lite: lite)
    }

    private var todayPlan: PlannedDay { todayPlans.first ?? PlannedDay(programDay: nil) }

    private func dayTitle(_ plan: PlannedDay) -> String {
        if plan.isRecoveryMicro { return "Recovery micro-session" }
        if let day = plan.programDay { return day.name }
        let calendarDay = TrainingCalendarDay.resolve(session.data, slug: slug, date: selectedDate)
        return calendarDay.state == .rest ? "Rest day" : calendarDay.title
    }

    private var dailyHeading: String {
        let day = isToday ? language.text("TODAY") : language.dateKey(selectedDate)
        guard isAlternatePhase, let active = TrainingInduction.ownedProgram(in: session.data, slug: schedule.primary) else { return day }
        return day + " · " + language.text(active.name)
    }

    /// The hero, hologram and briefing must describe the same prescription.
    /// Looking up the weekly template independently allowed a generated rest
    /// day to keep an upper-body hologram and explanation.
    private var todayMuscleDayType: String {
        guard slug == "custom" ? hasUsablePrescription : schedule.hasPrescription else { return "none" }
        if todayPlan.programDay == nil,
           TrainingCalendarDay.resolve(session.data, slug: slug, date: selectedDate).state == .noPrescription {
            return "none"
        }
        if todayPlan.exercises.isEmpty { return "rest" }
        if todayPlan.isRecoveryMicro { return "mobility" }
        return todayPlan.programDay?.dayType ?? "rest"
    }

    private var todayExerciseNames: [String] {
        todayPlan.exercises.map(\.name)
    }

    /// Last night, if the watch had something to say about it.
    private var readiness: RecoveryAssessment.Verdict? {
        RecoveryAssessment.todaysCheckin(session.data, date: selectedDate)
            .map { RecoveryAssessment.verdict(for: $0, addons: session.data.settings?.addons) }
    }

    private func readinessTint(_ state: RecoveryAssessment.State) -> Color {
        switch state {
        case .strong: APEXColor.green
        case .normal: accent
        case .low: APEXColor.amberDeep
        case .veryLow: APEXColor.danger
        }
    }

    /// What today asks for, before anything else on the screen.
    private var todayHero: some View {
        let plan = todayPlan
        return GlassCard(radius: 26, padding: 17) {
            VStack(alignment: .leading, spacing: 9) {
                Text(dailyHeading)
                    .font(APEXFont.mono(9, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(APEXColor.secondaryInk)

                /* The watch already knew how the night went; this is where it
                   finally changes what the day asks for. */
                if let readiness {
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(readinessTint(readiness.state))
                            .frame(width: 7, height: 7)
                            .padding(.top, 5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language.text(readiness.title))
                                .font(APEXFont.body(12, weight: .bold, cap: 26))
                                .foregroundStyle(readinessTint(readiness.state))
                            Text(language.text(readiness.guidance))
                                .font(APEXFont.body(11, weight: .medium, cap: 26))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                            if !readiness.reasons.isEmpty {
                                Text(language.format(
                                    "Also counted today: %@",
                                    readiness.reasons.map { language.text($0) }.joined(separator: " · ")
                                ))
                                .font(APEXFont.body(10, weight: .semibold, cap: 26))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11)
                    .background(readinessTint(readiness.state).opacity(0.1), in: RoundedRectangle(cornerRadius: 15))
                    .accessibilityIdentifier("training-readiness")
                }
                Text(language.text(schedule.hasPrescription ? dayTitle(plan) : "No workout prescribed"))
                .font(APEXFont.display(21, cap: 38))
                .accessibilityIdentifier(schedule.hasPrescription ? "training-today-title" : "training-no-plan")
                if !schedule.hasPrescription {
                    Text(language.text("Build your plan above before FITR MAX labels any day as training or rest."))
                        .font(APEXFont.body(12, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                if schedule.hasPrescription {
                    if let day = plan.programDay, !plan.exercises.isEmpty {
                        Text(Self.dayLength(minutes: day.estimatedMinutes, exercises: plan.exercises.count, language: language))
                            .font(APEXFont.body(12, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    if plan.exercises.isEmpty && !plan.warmup.isEmpty {
                        Text(language.text(plan.warmup)).font(APEXFont.body(12, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    if !plan.badges.isEmpty && !plan.exercises.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(plan.badges.prefix(3), id: \.self) { badge in
                                Text(language.text(badge))
                                    .font(APEXFont.body(10, weight: .bold, cap: 26))
                                    .foregroundStyle(badgeTint(badge))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(badgeTint(badge).opacity(0.12), in: Capsule())
                            }
                        }
                    }
                    if !plan.exercises.isEmpty || plan.hasWalkOnly {
                        Button {
                            selectedDay = CalendarDaySelection(
                                date: selectedDate,
                                programDayID: plan.programDay?.id
                            )
                        } label: {
                            Label(language.text(plan.hasWalkOnly ? "Walking" : isToday ? "Open today" : "Open"), systemImage: "arrow.right")
                                .font(APEXFont.body(13, weight: .bold))
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(.white)
                                .background(accent.gradient, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("training-today-open")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var additionalTodayHeroes: some View {
        ForEach(Array(todayPlans.dropFirst().enumerated()), id: \.offset) { index, plan in
            GlassCard(radius: 26, padding: 17) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(language.text(index == 0 && isToday ? "LATER TODAY" : "ANOTHER SESSION"))
                        .font(APEXFont.mono(9, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(APEXColor.secondaryInk)
                    Text(language.text(dayTitle(plan)))
                        .font(APEXFont.display(21, cap: 38))
                        .fixedSize(horizontal: false, vertical: true)
                    if let day = plan.programDay {
                        Text(Self.dayLength(minutes: day.estimatedMinutes, exercises: plan.exercises.count, language: language))
                            .font(APEXFont.body(12, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    if !plan.exercises.isEmpty || plan.hasWalkOnly {
                        Button {
                            selectedDay = CalendarDaySelection(
                                date: selectedDate,
                                programDayID: plan.programDay?.id
                            )
                        } label: {
                            Label(language.text(plan.hasWalkOnly ? "Walking" : isToday ? "Open today" : "Open"), systemImage: "arrow.right")
                                .font(APEXFont.body(13, weight: .bold))
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(.white)
                                .background(accent.gradient, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("training-today-open-\(index + 2)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Teal for recovery, amber for anything that removes work, accent otherwise.
    private func badgeTint(_ badge: String) -> Color {
        if badge.hasPrefix("Deload") || badge.hasPrefix("Return") || badge.hasPrefix("Scheduled deload") {
            return APEXColor.teal
        }
        if badge.contains("Taper") || badge.contains("Championship") || badge.contains("recovery") {
            return APEXColor.amberDeep
        }
        return accent
    }

    /// Writes the Markdown report for the last ninety days and offers it to the
    /// share sheet, which is how a file leaves the phone.
    private func exportReport() {
        let today = session.data.accountDay()
        let markdown = ExportReport.build(
            session.data,
            slug: slug,
            from: ExportReport.lastNinetyDays(through: today).lowerBound,
            to: today
        )
        guard let url = try? ExportReport.writeTemporaryFile(
            markdown, filename: "apex-\(slug)-\(today).md"
        ) else { return }
        exportURL = ExportedReport(url: url, markdown: markdown)
    }

    /// The date this weekday lands on in the current week, so a plan for it can
    /// be resolved without asking the person to pick a date first.
    private func dateOfNext(weekday: Int) -> String {
        APEXDateMath.adding(days: weekday - APEXDateMath.isoWeekday(selectedDate), to: selectedDate)
    }

    private var fallbackTitle: String {
        switch slug {
        case "main": return "Main Phase"
        case "custom": return "Custom workouts"
        default: return "Transition Phase"
        }
    }

    private var headline: String {
        switch slug {
        case "main": return "It's time to transform, no excuses"
        case "custom": return "Your own sessions."
        default: return "Fitness initiation"
        }
    }

    private var fallbackDescription: String {
        if slug == "custom" {
            return "Search the movement library and assemble a session that belongs to you."
        }
        return hasUsablePrescription
            ? "Your programme is syncing from FITR MAX."
            : "No programme exists yet. Build your plan below."
    }

    var body: some View {
        ScrollView {
            /* Not lazy: the month grid is taller than the viewport, and a lazy
               stack never materialised the day cards below it, so scrolling
               stopped at the calendar and the sessions were unreachable. The
               same trap the nutrition page fell into. */
            VStack(spacing: 18) {
                APEXTopBar(profile: session.profile) {
                    session.openPortalDestination(.settings)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(((isAlternatePhase ? language.text("Training preview") + " · " : "") + language.text(program?.name ?? fallbackTitle)).uppercased(with: language.language.locale))
                        .font(APEXFont.mono(11))
                        .tracking(2)
                        .foregroundStyle(accent)
                    Text(language.text(headline))
                        .font(APEXFont.display(36))
                    Text(language.text(program?.description ?? fallbackDescription))
                        .font(APEXFont.body(15, weight: .medium, cap: 41))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)

                GroupWorkoutCard()

                #if DEBUG
                if let inductionInstallEvidence {
                    Text("Induction installed")
                        .font(.system(size: 1))
                        .frame(width: 1, height: 1)
                        .opacity(0.02)
                        .accessibilityIdentifier("induction-installed-state")
                        .accessibilityValue(inductionInstallEvidence)
                }
                #endif

                if showInduction && !hasUsablePrescription {
                    TrainingInductionPanel(slug: slug) { briefing in
                        installedPlanBriefing = briefing
                    }
                        .environment(session)
                }

                if slug != "custom" && schedule.hasPrescription {
                    MuscleMapCard(
                        dayType: todayMuscleDayType,
                        sessionDate: selectedDate,
                        sessionDayID: todayPlan.programDay?.id,
                        exerciseNames: todayExerciseNames,
                        height: 442,
                        accent: accent,
                        eyebrow: isToday ? language.text("TODAY'S SIGNAL") : language.dateKey(selectedDate),
                        focus: language.text(muscleFocus)
                    )
                }

                if slug != "custom" {
                    VStack(spacing: 10) {
                        todayHero
                        additionalTodayHeroes
                    }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("training-today-card")
                }

                if slug != "custom" && !todayPlan.exercises.isEmpty {
                    Picker("Mode", selection: $lite) {
                        Text(language.text("Full session")).tag(false)
                        Text(language.text("Minimum effective")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("training-session-mode")
                }

                /* The month, as on the web: every planned day carries its type,
                   and tapping one opens what that date actually prescribes. */
                if slug != "custom" && hasUsablePrescription {
                    GlassCard(radius: 26, padding: 16) {
                        TrainingCalendarView(slug: slug, accent: accent) { day in
                            session.browsingDate = ISO8601DateFormatter.apexDateOnly.date(from: day) ?? session.browsingDate
                            selectedDay = CalendarDaySelection(date: day, programDayID: nil)
                        }
                    }
                }

                CompletedWorkoutHistoryCards(date: session.browsingDate.apexDateKey, accent: accent)

                WorkoutInsightsCard(anchorDate: session.browsingDate.apexDateKey, accent: accent)

                if slug == "custom", session.coachClientPolicy.canCreateCustomWorkouts {
                    MuscleMapCard(
                        dayType: todayMuscleDayType,
                        sessionDate: session.data.accountDay(),
                        sessionDayID: todayPlan.programDay?.id,
                        exerciseNames: todayExerciseNames,
                        height: 442,
                        accent: accent,
                        eyebrow: language.text("TODAY'S SIGNAL"),
                        focus: language.text(muscleFocus)
                    )
                }

                /* Web parity: the studio opens from any training screen, not
                   only from the custom one, so a first session is reachable. */
                if session.coachClientPolicy.canCreateCustomWorkouts {
                    GlassCard(radius: 26, padding: 18) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(language.text("FITR MAX WORKOUT STUDIO"))
                                .font(APEXFont.mono(9, weight: .bold))
                                .tracking(1.6)
                                .foregroundStyle(APEXColor.violet)
                            Text(language.text("Create your own workout"))
                                .font(APEXFont.display(22))
                            Text(language.text("Search machines, free weights, calisthenics, street training, HIIT and mobility."))
                                .font(APEXFont.body(12, weight: .medium))
                                .foregroundStyle(APEXColor.secondaryInk)
                            Button {
                                builderRequest = CustomWorkoutBuilderRequest(editingDay: nil)
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                    Text(language.text("Build a workout"))
                                        .font(APEXFont.body(15, weight: .bold, cap: 39))
                                }
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundStyle(.white)
                                .background(APEXColor.violet.gradient, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(session.customWorkoutMutationIsActive)
                            .accessibilityIdentifier("custom-workout-build")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                TileRow(spacing: 10) {
                    if session.coachClientPolicy.canCreateCustomWorkouts {
                        Button {
                            showManualLogger = true
                        } label: {
                            Label(language.text("Quick log"), systemImage: "square.and.pencil")
                                .font(APEXFont.body(13, weight: .bold, cap: 33))
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .foregroundStyle(APEXColor.cyan)
                                .background(APEXColor.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("training-quick-log")
                    }

                    Button {
                        exportReport()
                    } label: {
                        Label(language.text("Export"), systemImage: "square.and.arrow.up")
                            .font(APEXFont.body(13, weight: .bold, cap: 33))
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(APEXColor.secondaryInk)
                            .background(.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 15))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("training-export")
                }

                if slug == "custom" && days.isEmpty {
                    Text(language.text("Saving another workout on the same weekday replaces that day's custom plan."))
                        .font(APEXFont.body(12, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if isToday && todayIsDeload {
                    GlassCard(radius: 22, padding: 14) {
                        StackingRow(spacing: 12) {
                            Image(systemName: "gauge.with.dots.needle.33percent")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(APEXColor.teal)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(language.text("DELOAD ACTIVE"))
                                    .font(APEXFont.mono(9))
                                    .tracking(1.2)
                                Text(language.text("One set removed from each exercise. Keep 3 to 4 reps in reserve and use lighter loads."))
                                    .font(APEXFont.body(12, weight: .medium))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                            Spacer()
                            Button {
                                toggleDeload()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .frame(width: 34, height: 34)
                                    .background(.white.opacity(0.72), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(language.text("Remove today's deload"))
                        }
                    }
                }

                if isAlternatePhase {
                    Text(language.text("Training preview") + " · " + language.text(program?.name ?? fallbackTitle))
                        .font(APEXFont.body(15, weight: .semibold, cap: 40)).frame(maxWidth: .infinity, alignment: .leading)
                }
                let activeDayIDs = isToday ? Set(todayPlans.compactMap { $0.programDay?.id }) : []
                ForEach(days) { day in
                    let activeToday = activeDayIDs.contains(day.id)
                    NavigationLink {
                        WorkoutDayView(
                            day: day,
                            accent: accent,
                            lite: lite,
                            isDeload: activeToday && todayIsDeload,
                            date: dateOfNext(weekday: day.weekday),
                            slug: slug
                        )
                    } label: {
                        DayCard(
                            day: day,
                            accent: accent,
                            isToday: activeToday,
                            isDeload: activeToday && todayIsDeload
                        )
                    }
                    .buttonStyle(.plain)
                    /* Its own name: the today hero repeats the same session
                       title, so the card needs to be addressable on its own. */
                    .accessibilityIdentifier("training-day-\(day.weekday)")
                    .contextMenu {
                        if slug == "custom", session.coachClientPolicy.canCreateCustomWorkouts {
                            Button {
                                builderRequest = CustomWorkoutBuilderRequest(editingDay: day)
                            } label: {
                                Label(language.shortText("Edit workout"), systemImage: "pencil")
                            }
                            .disabled(session.customWorkoutMutationIsActive)
                            Button(role: .destructive) {
                                pendingWorkoutDeletion = day
                            } label: {
                                Label(language.text("Delete workout"), systemImage: "trash")
                            }
                            .disabled(session.customWorkoutMutationIsActive)
                        }
                        if activeToday {
                            Button {
                                toggleDeload()
                            } label: {
                                Label(
                                    language.text(todayIsDeload ? "Remove today's deload" : "Mark today as deload"),
                                    systemImage: todayIsDeload ? "gauge.with.dots.needle.67percent" : "gauge.with.dots.needle.33percent"
                                )
                            }
                        }
                    }
                    if slug == "custom", session.coachClientPolicy.canCreateCustomWorkouts {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { customWorkoutActions(day) }
                            VStack(spacing: 10) { customWorkoutActions(day) }
                        }
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    }
                }

                if showInduction && hasUsablePrescription {
                    // training-plan-rebuild-bottom: keep plan controls beneath the working phase.
                    TrainingInductionPanel(slug: slug) { briefing in
                        installedPlanBriefing = briefing
                    }
                        .environment(session)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 28)
            .dockClearance()
        }
        .navigationTitle(language.text(program?.name ?? "Training"))
        .navigationBarTitleDisplayMode(.inline)
        #if DEBUG
        .fullScreenCover(isPresented: .constant(APEXRuntimeEnvironment.usesLocalUITestFixture()
            && ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-player"))) {
            if let day = days.first, let exercise = session.data.exercises.first(where: { $0.programDayID == day.id }) {
                WorkoutPlayerView(
                    day: day, exercises: [exercise], accent: accent, lite: false, date: selectedDate,
                    warmupText: "", warmupDuration: 0,
                    room: TrainTogetherRoom.uiTestRoom(day: day, exercise: exercise)
                )
            }
        }
        #endif
        .fullScreenCover(
            isPresented: Binding(
                get: { installedPlanBriefing != nil },
                set: { presented in
                    if !presented { installedPlanBriefing = nil }
                }
            )
        ) {
            if let installedPlanBriefing {
                PlanBriefingDeck(
                    briefing: installedPlanBriefing,
                    onDismiss: { self.installedPlanBriefing = nil },
                    onOpenPlan: {
                        guard let operation = session.accountOperationLease() else { return }
                        Task {
                            guard await session.prepareCommittedPlanForPortal(operation: operation),
                                  session.accountOperationIsCurrent(operation) else { return }
                            session.setInterfaceMode(.simple)
                            self.installedPlanBriefing = nil
                        }
                    }
                )
            }
        }
        .sheet(isPresented: $showManualLogger) {
            ManualWorkoutLoggerView(date: session.browsingDate.apexDateKey)
                .environment(session)
        }
        .sheet(item: $exportURL) { report in
            ExportPreviewSheet(report: report, accent: accent)
                .apexTransientSheet()
        }
        .sheet(item: $selectedDay) { selection in
            /* A day is something to look at before deciding, so it opens part
               height with the calendar still visible behind it. */
            WorkoutDaySheet(
                date: selection.date,
                slug: selection.programDayID.flatMap { id in
                    session.data.programDays.first { $0.id == id }.flatMap { day in
                        session.data.programs.first { $0.id == day.programID && $0.userID == day.userID }?.slug
                    }
                } ?? slug,
                accent: accent,
                initialProgramDayID: selection.programDayID
            )
                .environment(session)
                .apexTransientSheet()
        }
        .sheet(item: $builderRequest, onDismiss: {
            guard savedFromBuilder else { return }
            savedFromBuilder = false
            /* Saving from a prescribed programme lands on the custom section,
               where the new session lives. */
            if slug != "custom" { session.openPortalDestination(.customWorkouts) }
        }) { request in
            CustomWorkoutBuilder(
                didSave: $savedFromBuilder,
                editingDay: request.editingDay,
                data: session.data
            )
                .environment(session)
        }
        .confirmationDialog(
            language.text("Remove from your plan?"),
            isPresented: Binding(
                get: { pendingWorkoutDeletion != nil },
                set: { presented in if !presented { pendingWorkoutDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingWorkoutDeletion
        ) { day in
            Button(language.text("Delete workout"), role: .destructive) {
                archiveCustomWorkout(day)
            }
            .disabled(session.customWorkoutMutationIsActive)
            .accessibilityIdentifier("custom-workout-delete-confirm")
            Button(language.text("Keep"), role: .cancel) {}
        } message: { _ in
            Text(language.text("It stops appearing in your plan. Everything you have already logged is kept."))
        }
    }

    @ViewBuilder
    private func customWorkoutActions(_ day: ProgramDay) -> some View {
        Button {
            builderRequest = CustomWorkoutBuilderRequest(editingDay: day)
        } label: {
            Label(language.shortText("Edit workout"), systemImage: "pencil")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(session.customWorkoutMutationIsActive)
        .accessibilityIdentifier("custom-workout-edit-\(day.id.uuidString.lowercased())")
        Button(role: .destructive) {
            pendingWorkoutDeletion = day
        } label: {
            Label { WholeWordText(text: language.text("Delete workout")) } icon: { Image(systemName: "trash") }
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(session.customWorkoutMutationIsActive)
        .accessibilityIdentifier("custom-workout-delete-\(day.id.uuidString.lowercased())")
    }

    private func toggleDeload() {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.toggleDeload(on: selectedDate, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func archiveCustomWorkout(_ day: ProgramDay) {
        pendingWorkoutDeletion = nil
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                _ = try await session.archiveCustomWorkout(dayID: day.id, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private var muscleFocus: String {
        switch todayMuscleDayType {
        case "legs_a", "legs_b": "Glutes · Quads · Hamstrings"
        case "push": "Chest · Delts · Triceps"
        case "pull": "Back · Biceps · Grip"
        case "upper": "Chest · Back · Arms"
        case "mobility", "fix": "Mobility · Joint quality"
        case "t25": "Cardiovascular engine"
        case "rest": "Rest · Restore · Adapt"
        default: "Full-body readiness"
        }
    }
}

private struct DayCard: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let day: ProgramDay
    let accent: Color
    let isToday: Bool
    let isDeload: Bool

    var body: some View {
        let stacked = textSize >= .xxxLarge
        let titleRow = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout())
        GlassCard(radius: 27, padding: 17) {
            StackingRow(spacing: 14, from: .xxxLarge) {
                VStack(spacing: 2) {
                    Text(shortWeekday(day.weekday))
                        .font(APEXFont.mono(9))
                        .tracking(1)
                        .fixedSize()
                    Image(systemName: icon)
                        .font(.system(size: 23, weight: .semibold))
                }
                .foregroundStyle(isToday ? .white : accent)
                .padding(.horizontal, 3)
                .padding(.vertical, 6)
                .frame(minWidth: 58, minHeight: 62)
                .background(isToday ? accent : accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 19, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    titleRow {
                        Text(language.text(day.name))
                            .font(APEXFont.display(18, cap: 38))
                        if isToday {
                            Text(language.text("TODAY"))
                                .font(APEXFont.mono(8))
                                .tracking(1)
                                .foregroundStyle(accent)
                        }
                        if isDeload {
                            Text(language.text("DELOAD"))
                                .font(APEXFont.mono(8))
                                .tracking(1)
                                .foregroundStyle(APEXColor.teal)
                        }
                    }
                    Text(language.format("%d min · %@", day.estimatedMinutes, language.text(day.warmupNote)))
                        .font(APEXFont.body(12, weight: .medium, cap: 33))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                if !stacked {
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(APEXColor.secondaryInk)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var icon: String {
        switch day.dayType {
        case "legs_a", "legs_b": "figure.strengthtraining.traditional"
        case "push": "arrow.up.forward"
        case "pull": "arrow.down.to.line"
        case "mobility", "fix": "figure.cooldown"
        case "t25": "bolt.heart"
        default: "dumbbell"
        }
    }

    private func shortWeekday(_ weekday: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.language.locale
        let symbols = formatter.shortWeekdaySymbols ?? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let sundayFirstIndex = weekday == 7 ? 0 : weekday
        return symbols[sundayFirstIndex].uppercased(with: language.language.locale)
    }
}

extension TrainingProgramView {
    static func dayLength(minutes: Int, exercises: Int, language: LanguageState) -> String {
        exercises == 1
            ? language.format("~%d min · 1 exercise", minutes)
            : language.format("~%d min · %d exercises", minutes, exercises)
    }
}

/// A written report, wrapped so a sheet can key off it.
struct ExportedReport: Identifiable, Hashable {
    let url: URL
    let markdown: String
    var id: URL { url }
}

/// Shows what is about to leave the phone before it leaves.
private struct ExportPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    let report: ExportedReport
    let accent: Color

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(report.markdown)
                    .font(APEXFont.mono(10))
                    .foregroundStyle(APEXColor.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
            .background(APEXBackground())
            .navigationTitle(language.text("Training report"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Done")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    ShareLink(item: report.url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .tint(accent)
                }
            }
        }
    }
}

/// A date the calendar handed over, wrapped so a sheet can key off it.
struct CalendarDaySelection: Identifiable, Hashable {
    let date: String
    let programDayID: UUID?
    var id: String { "\(date)|\(programDayID?.uuidString ?? "default")" }
}

private struct CustomWorkoutBuilderRequest: Identifiable {
    let id = UUID()
    let editingDay: ProgramDay?
}

/// The two ways to complete a planned day stay visible together. The tint only
/// communicates the remembered/default choice; neither path is hidden or made
/// secondary.
struct WorkoutSessionModeButtons: View {
    let preferred: WorkoutSessionMode
    let accent: Color
    var trainToday = false
    let choose: (WorkoutSessionMode) -> Void
    @State private var language = LanguageState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(trainToday ? "\(language.text("Start")) · \(language.text("Today"))" : language.text("HOW WOULD YOU LIKE TO TRAIN?"))
                .font(APEXFont.mono(9, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(APEXColor.secondaryInk)
            TileRow(spacing: 9) {
                ForEach(WorkoutSessionMode.allCases, id: \.self) { mode in
                    Button {
                        choose(mode)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: mode == .guided ? "figure.strengthtraining.traditional" : "checklist")
                                .font(.system(size: 17, weight: .bold))
                            Text(language.text(mode == .guided ? "Guided" : "Tracked"))
                                .font(APEXFont.body(13, weight: .bold))
                            WholeWordText(text: language.text(mode == .guided ? "Follow along" : "Log each set"))
                                .font(APEXFont.body(10, weight: .medium))
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 92, maxHeight: .infinity)
                        .foregroundStyle(mode == preferred ? .white : APEXColor.ink)
                        .background(
                            mode == preferred ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(.white.opacity(0.7)),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workout-session-mode-\(mode.rawValue)")
                }
            }
        }
        .accessibilityIdentifier("workout-session-mode-choices")
    }
}

/// Turns the planner's already-adjusted rows into the same completion input
/// boundary that the guided player uses. RIR deliberately starts unreported.
enum TrackedWorkout {
    enum WorkUnit: String, Equatable {
        case reps
        case seconds
        case minutes
        case metres
        case steps
        case rounds
        case max
        case check
    }

    enum CheckDecision: String, Codable, Equatable {
        case completed
        case skipped
    }

    static func setInputs(for exercises: [Exercise]) -> [WorkoutSetInput] {
        exercises.flatMap { exercise in
            let descriptor = ExerciseLogging.descriptor(for: exercise)
            return (1...max(exercise.sets, 1)).map { set in
                WorkoutSetInput(
                    exerciseID: exercise.id,
                    exerciseName: exercise.name,
                    setNumber: set,
                    weightKG: descriptor.kind == .bodyweight
                        && descriptor.fields.contains(.signedLoad) ? 0 : nil,
                    reps: nil,
                    rir: nil,
                    movementID: exercise.movementID
                        ?? MovementTiming.movement(named: exercise.name)?.id,
                    repUnit: exercise.repUnit,
                    skipped: false
                )
            }
        }
    }

    static func workUnit(for exercise: Exercise) -> WorkUnit {
        switch exercise.repUnit {
        case "seconds": .seconds
        case "minutes": .minutes
        case "metres": .metres
        case "steps": .steps
        case "rounds": .rounds
        case "max": .max
        case "check": .check
        default: .reps
        }
    }

    static func plannedRange(for exercise: Exercise) -> ClosedRange<Int> {
        min(exercise.repMin, exercise.repMax)...max(exercise.repMin, exercise.repMax)
    }

    static func plannedWork(for exercise: Exercise) -> Int {
        plannedRange(for: exercise).upperBound
    }

    static func plannedTarget(for exercise: Exercise) -> String {
        switch workUnit(for: exercise) {
        case .max: return "MAX"
        case .check: return "Check"
        case .reps, .seconds, .minutes, .metres, .steps, .rounds:
            let range = plannedRange(for: exercise)
            return range.lowerBound == range.upperBound
                ? "\(range.lowerBound)"
                : "\(range.lowerBound)–\u{2060}\(range.upperBound)"
        }
    }

    static func setKey(for input: WorkoutSetInput) -> String {
        "\(input.exerciseID?.uuidString ?? input.exerciseName)-\(input.setNumber)"
    }

    static func applying(_ decision: CheckDecision, to input: WorkoutSetInput) -> WorkoutSetInput {
        WorkoutSetInput(
            exerciseID: input.exerciseID,
            exerciseName: input.exerciseName,
            setNumber: input.setNumber,
            weightKG: nil,
            // A finished check is one completion, as the web and the guided player save it.
            // Without a count the row is not a valid set and Finish discards the whole workout.
            reps: decision == .completed ? 1 : nil,
            rir: nil,
            movementID: input.movementID,
            repUnit: "check",
            skipped: decision == .skipped
        )
    }

    static func optionalWholeNumber(from text: String, maximum: Int) -> Int? {
        guard let value = Int(typed: text), (-maximum...maximum).contains(value) else {
            return nil
        }
        return value
    }

    static func optionalDecimal(from text: String, maximum: Double) -> Double? {
        guard let value = Double(typed: text), (0...maximum).contains(value) else {
            return nil
        }
        return value
    }

    static func allowsRIR(for exercise: Exercise) -> Bool {
        workUnit(for: exercise) == .reps
    }
}

enum GuidedWorkout {

    /// A workout saved as done without a single set opens with its planned sets; the player never saves one that way.
    static func opensWithPlannedSets(_ workout: WorkoutSession, in data: DashboardData) -> Bool {
        PlayerTimeline.WarmupOnly(notes: workout.notes) == nil
            && !data.workoutLogs.contains { $0.sessionID == workout.id }
    }

    /// The planned sets a finished workout holds no record of, ready to save and then correct.
    static func missingPlannedLogs(for workout: WorkoutSession, in data: DashboardData, now: String) -> [WorkoutLog] {
        let recorded = Set(data.workoutLogs.filter { $0.sessionID == workout.id }.compactMap(\.exerciseID))
        return data.exercises
            .filter {
                $0.userID == workout.userID && $0.programDayID == workout.programDayID
                    && $0.isLite == workout.isLite && !$0.optional && !recorded.contains($0.id)
            }
            .sorted { $0.sortOrder < $1.sortOrder }
            .flatMap { exercise in
                let last = LastTime.sets(
                    for: exercise, ownerID: workout.userID, through: workout.date,
                    sessions: data.workoutSessions, logs: data.workoutLogs
                )
                return (1...max(exercise.sets, 1)).map { set in
                    let input = setInput(
                        // A hold planned in minutes is recorded in seconds, as the player records it.
                        for: exercise, setNumber: set,
                        measuredWork: exercise.repUnit == "minutes" ? exercise.repMin * 60 : exercise.repMin,
                        signedLoadKG: LastTime.weight(ofSet: set, in: last) ?? 0,
                        skipped: false
                    ).normalizedForPersistence()
                    var log = WorkoutLog(
                        // The id the guided player gives the same set, so finishing it there later updates this row.
                        id: APEXStableID.scopedUUID(
                            namespace: "guided-workout-log",
                            date: "\(workout.id):\(exercise.id.uuidString):\(set)",
                            userID: workout.userID
                        ),
                        userID: workout.userID, sessionID: workout.id, exerciseID: exercise.id,
                        exerciseName: exercise.name, setNumber: set, weightKG: nil, reps: nil, rir: nil,
                        skipped: false, overrideFlag: false, createdAt: now
                    )
                    log = WorkoutReceipt.correctedLog(log, with: input)
                    return log
                }
            }
    }

    /// Whether a missed set's row saves with the workout's own Save button: only numbers the trainee typed do.
    /// A stretch counts as done with nothing typed, so it keeps needing its own Save or "skipped".
    static func savesWithTheWorkout(_ input: WorkoutSetInput) -> Bool {
        let descriptor = ExerciseLogging.descriptor(for: input)
        return !descriptor.fields.contains(.completion) && ExerciseLogging.isValid(input)
    }

    /// Going back to a set by its circle clears its result first. One that still holds a result was reopened
    /// on the way forward: only a new result, ended with Done, replaces what was recorded.
    static func recording(
        _ input: WorkoutSetInput, pressedDone: Bool, in recorded: [WorkoutSetInput]
    ) -> [WorkoutSetInput] {
        let isThisSet = { (set: WorkoutSetInput) in set.exerciseID == input.exerciseID && set.setNumber == input.setNumber }
        let earlier = recorded.last { isThisSet($0) && !$0.skipped && ExerciseLogging.isValid($0) }
        return recorded.filter { !isThisSet($0) } + [pressedDone && !input.skipped && ExerciseLogging.isValid(input) ? input : earlier ?? input]
    }

    static func setInput(
        for exercise: Exercise,
        setNumber: Int,
        measuredWork: Int,
        signedLoadKG: Double,
        skipped: Bool
    ) -> WorkoutSetInput {
        let descriptor = ExerciseLogging.descriptor(for: exercise)
        let timed = PlayerTimeline.timedSeconds(exercise) != nil
        // shortcut: a Focus T25 session is no known movement, so its seconds stay in the only count it has and the
        // workout can be saved; upgrade when those rows are planned as a done-check like the newer ones.
        let counted = !timed || FocusT25.isFocusName(exercise.name)
        return WorkoutSetInput(
            exerciseID: exercise.id,
            exerciseName: exercise.name,
            setNumber: setNumber,
            weightKG: !skipped && descriptor.fields.contains(.signedLoad)
                ? (descriptor.kind == .bodyweight || signedLoadKG != 0 ? signedLoadKG : nil)
                : nil,
            // Steps and rounds are manual-cadence strength targets, but their
            // measured count still belongs in the shared strength fact axis.
            reps: !skipped && counted && descriptor.fields.contains(.reps) ? measuredWork : nil,
            rir: nil,
            movementID: exercise.movementID ?? MovementTiming.movement(named: exercise.name)?.id,
            repUnit: exercise.repUnit,
            durationSeconds: !skipped && descriptor.fields.contains(.duration)
                && timed ? measuredWork : nil,
            distanceMeters: !skipped && descriptor.fields.contains(.distance)
                && exercise.repUnit == "metres" ? Double(measuredWork) : nil,
            contacts: !skipped && !timed && descriptor.fields.contains(.contacts) ? measuredWork : nil,
            rounds: !skipped && exercise.repUnit == "rounds" && descriptor.fields.contains(.rounds) ? measuredWork : nil,
            workSeconds: !skipped && timed && descriptor.fields.contains(.work) ? measuredWork : nil,
            skipped: skipped
        )
    }
}

struct TrackedWorkoutView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    let day: ProgramDay
    let exercises: [Exercise]
    let accent: Color
    let lite: Bool
    let date: String
    private let exerciseByID: [UUID: Exercise]
    private let descriptorByExerciseID: [UUID: ExerciseLoggingDescriptor]
    private let workGroupLabels: [UUID: String]
    /// The sets in the order they are done: linked exercises alternate round by round.
    private let setOrder: [String]

    @State private var setInputs: [WorkoutSetInput]
    @State private var marks: [String: LastTime.Mark] = [:]
    @State private var lastTime: [String: WorkoutLog] = [:]
    /// The set the buttons at the bottom belong to. None once every set is done or skipped.
    @State private var currentKey: String?
    @State private var hadProgress = false
    @State private var lastDecision = Date.distantPast
    /// The set that was confirmed last: its tick draws itself, and the hand feels it once.
    @State private var finishedKey: String?
    @State private var finishedSets = 0
    @State private var askOpenSets = false
    @State private var startedAt = Date()
    @State private var didRestoreDraft = false
    @State private var draftCleared = false
    @State private var showExit = false
    @State private var completionError = false
    @State private var isSaving = false
    @State private var completedSession: FinishedSession?
    @State private var watchWorkoutRequested = false
    @State private var watchWorkoutOperation: AccountOperationLease?
    @State private var watchWorkoutStartTask: Task<Void, Never>?
    @State private var watchWorkoutLaunchID: UUID?

    init(day: ProgramDay, exercises: [Exercise], accent: Color, lite: Bool, date: String) {
        self.day = day
        self.exercises = exercises
        self.accent = accent
        self.lite = lite
        self.date = date
        self.exerciseByID = Dictionary(
            exercises.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        self.descriptorByExerciseID = Dictionary(
            exercises.map { exercise in
                (
                    exercise.id,
                    ExerciseLogging.descriptor(for: exercise)
                )
            },
            uniquingKeysWith: { first, _ in first }
        )
        var labels: [UUID: String] = [:]
        let blank = TrackedWorkout.setInputs(for: exercises)
        self.setOrder = PlayerTimeline.workSequence(exercises).compactMap { position in
            let exercise = exercises[position.exerciseIndex]
            if let label = position.groupLabel { labels[exercise.id] = label }
            return blank.first { $0.exerciseID == exercise.id && $0.setNumber == position.setNumber }
                .map(TrackedWorkout.setKey(for:))
        }
        self.workGroupLabels = labels
        _setInputs = State(initialValue: blank)
        _currentKey = State(initialValue: setOrder.first)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(language.text("TRACKED SESSION"))
                                .font(APEXFont.mono(10, weight: .bold))
                                .tracking(1.4)
                                .foregroundStyle(accent)
                            Text(language.text(day.name))
                                .font(APEXFont.display(29))
                            Text(language.text("Tap Done when the numbers are right."))
                                .font(APEXFont.body(13, weight: .medium))
                                .foregroundStyle(APEXColor.secondaryInk)
                        }

                        ForEach(exercises) { exercise in
                            exerciseCard(exercise)
                        }

                        if currentKey != nil {
                            finishButton
                                .buttonStyle(.bordered)
                                .tint(accent)
                                .disabled(isSaving || !setInputs.contains { !LastTime.isOpen($0, marks) })
                        }
                    }
                    .padding(18)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) { currentSetBar }
                .onChange(of: currentKey) { _, key in
                    guard let key else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { page.scrollTo(key, anchor: .center) }
                }
            }
            .background(APEXBackground())
            .navigationTitle(language.text("Tracked"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Exit")) { if hasProgress { showExit = true } else { dismiss() } }
                        .accessibilityIdentifier("tracked-workout-exit")
                }
            }
        }
        .confirmationDialog(language.text("Leave this workout?"), isPresented: $showExit, titleVisibility: .visible) {
            Button(language.text("Leave workout")) { dismiss() }
            Button(language.text("Delete"), role: .destructive) {
                clearDraft()
                dismiss()
            }
            Button(language.text("Keep training"), role: .cancel) {}
        } message: {
            Text(language.text("Your progress is saved on this device."))
        }
        .alert(language.text("Workout"), isPresented: $completionError) {
            Button(language.text("OK"), role: .cancel) {}
        } message: {
            Text(language.text("Could not save workout. Your progress is saved on this device. Try again."))
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: finishedSets)
        .onChange(of: setInputs) { _, _ in persistDraft() }
        .onChange(of: marks) { _, _ in persistDraft() }
        .alert(
            language.count(openSets, one: "1 set is still open. Save it as skipped?", many: "%d sets are still open. Save them as skipped?"),
            isPresented: $askOpenSets
        ) {
            Button(language.text("Save as skipped")) { finishWorkout() }
            Button(language.text("Keep training"), role: .cancel) {}
        }
        .fullScreenCover(item: $completedSession) { finished in
            WorkoutReceiptSheet(sessionID: finished.id, moment: finished.moment) {
                completedSession = nil
                dismiss()
            }
            .environment(session)
        }
        .onAppear {
            session.openWorkoutScreens += 1
            restoreDraft()
            guard !watchWorkoutRequested,
                  let operation = session.accountOperationLease() else { return }
            let launchID = UUID()
            watchWorkoutRequested = true
            watchWorkoutOperation = operation
            watchWorkoutLaunchID = launchID
            watchWorkoutStartTask = Task {
                await session.startWatchWorkout(
                    day: day,
                    exercises: exercises,
                    launchID: launchID,
                    operation: operation
                )
            }
        }
        .onDisappear {
            session.openWorkoutScreens -= 1
            watchWorkoutStartTask?.cancel()
            watchWorkoutStartTask = nil
            if let operation = watchWorkoutOperation,
               let launchID = watchWorkoutLaunchID {
                session.stopWatchWorkout(launchID: launchID, operation: operation)
            }
            watchWorkoutOperation = nil
            watchWorkoutLaunchID = nil
        }
    }

    private var hasProgress: Bool {
        !marks.isEmpty || setInputs.contains(where: \.skipped)
    }

    private var draftOwnerID: UUID? { TrainingInduction.workoutOwnerID(in: session.data, day: day) }

    private func restoreDraft() {
        guard !didRestoreDraft, let ownerID = draftOwnerID else { return }
        didRestoreDraft = true
        var start: [WorkoutSetInput] = []
        for exercise in exercises {
            let last = LastTime.sets(
                for: exercise, ownerID: ownerID, through: date,
                sessions: session.data.workoutSessions, logs: session.data.workoutLogs
            )
            let sets = LastTime.start(exercise, last: last)
            for set in sets { lastTime[TrackedWorkout.setKey(for: set)] = last[set.setNumber] }
            start += sets
        }
        setInputs = start
        if let draft = PlayerTimeline.DraftStore.loadTracked(
            userID: ownerID, dayID: day.id, date: date, lite: lite, exercises: exercises
        ) {
            (setInputs, marks) = LastTime.restored(draft, start: start, blank: TrackedWorkout.setInputs(for: exercises))
            startedAt = draft.startedAt
        }
        currentKey = LastTime.next(after: nil, order: setOrder, inputs: setInputs, marks: marks)
    }

    private func persistDraft() {
        guard !draftCleared, let ownerID = draftOwnerID else { return }
        guard hasProgress else {
            // A draft that does not fit today's plan stays, in case the plan is changed back.
            if hadProgress { PlayerTimeline.DraftStore.clearTracked(userID: ownerID, dayID: day.id, date: date, lite: lite) }
            return
        }
        hadProgress = true
        PlayerTimeline.DraftStore.save(PlayerTimeline.TrackedDraft(
            userID: ownerID, dayID: day.id, date: date, lite: lite,
            setInputs: setInputs, startedAt: startedAt, marks: marks
        ))
    }

    private func clearDraft() {
        draftCleared = true
        guard let ownerID = draftOwnerID else { return }
        PlayerTimeline.DraftStore.clearTracked(userID: ownerID, dayID: day.id, date: date, lite: lite)
    }

    private func exerciseCard(_ exercise: Exercise) -> some View {
        let groupLabel = workGroupLabels[exercise.id]
        return GlassCard(radius: 22, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                StackingRow(from: .xxxLarge) {
                    if let groupLabel {
                        Text(groupLabel)
                            .font(APEXFont.mono(10, weight: .bold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(accent.opacity(0.1), in: Capsule())
                    }
                    Text(language.text(exercise.name))
                        .font(APEXFont.body(17, weight: .bold, cap: 28))
                }
                Text(plannedWorkLine(exercise))
                    .font(APEXFont.body(12, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                VStack(spacing: 4) {
                    ForEach(setInputs.filter { $0.exerciseID == exercise.id }, id: \.setNumber) { input in
                        let key = TrackedWorkout.setKey(for: input)
                        Group {
                            if key == currentKey {
                                currentSet(input, exercise: exercise)
                            } else {
                                setLine(input, exercise: exercise)
                            }
                        }
                        .id(key)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func setName(_ input: WorkoutSetInput) -> String {
        language.format(input.exerciseID.flatMap { workGroupLabels[$0] } == nil ? "SET %d" : "ROUND %d", input.setNumber)
    }

    /// The numbers of a set as they stand: a suggestion while it is open, the record once it is done.
    private func numbers(_ input: WorkoutSetInput) -> String {
        if input.skipped { return language.text("Skipped") }
        let open = LastTime.isOpen(input, marks)
        if input.repUnit == "check" { return open ? "" : language.text("Completed") }
        let descriptor = input.exerciseID.flatMap { descriptorByExerciseID[$0] } ?? ExerciseLogging.descriptor(for: input)
        // A stretch without a time is done or not done; "Completed" would be a claim.
        if open, descriptor.fields.contains(.completion), input.durationSeconds == nil { return "" }
        return ExerciseLogging.short(input, descriptor: descriptor, language: language)
    }

    private func setLine(_ input: WorkoutSetInput, exercise: Exercise) -> some View {
        let open = LastTime.isOpen(input, marks), stacked = textSize >= .xxxLarge
        return Button {
            currentKey = TrackedWorkout.setKey(for: input)
        } label: {
            HStack(spacing: 10) {
                if input.skipped, !open {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                } else {
                    FinishedSetTick(isDone: !open, draws: TrackedWorkout.setKey(for: input) == finishedKey, tint: accent)
                }
                StackingRow(from: .xxxLarge) {
                    Text(setName(input))
                        .font(APEXFont.mono(11, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                    if !stacked { Spacer(minLength: 8) }
                    Text(numbers(input))
                        .font(APEXFont.body(15, weight: open || input.skipped ? .medium : .bold))
                        .foregroundStyle(open || input.skipped ? APEXColor.secondaryInk : APEXColor.ink)
                }
                if stacked { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(language.text(exercise.name)), \(setName(input).lowercased(with: language.language.locale)), \(numbers(input))")
        .accessibilityValue(language.text(input.skipped ? "Skipped" : open ? "Not completed" : "Done"))
        .accessibilityIdentifier("tracked-set-\(setPosition(input))")
    }

    private func lastTimeText(_ log: WorkoutLog, _ exercise: Exercise) -> String {
        ExerciseLogging.short(
            WorkoutReceipt.editInput(log), descriptor: descriptorByExerciseID[exercise.id] ?? ExerciseLogging.descriptor(for: exercise),
            language: language
        )
    }

    /// "2-3" is the third set of the second exercise.
    private func setPosition(_ input: WorkoutSetInput) -> String {
        "\((exercises.firstIndex { $0.id == input.exerciseID } ?? 0) + 1)-\(input.setNumber)"
    }

    private func currentSet(_ input: WorkoutSetInput, exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            StackingRow(from: .xxxLarge) {
                Text(setName(input))
                    .font(APEXFont.mono(12, weight: .bold))
                    .foregroundStyle(accent)
                if textSize < .xxxLarge { Spacer(minLength: 8) }
                if let last = lastTime[TrackedWorkout.setKey(for: input)] {
                    Text(language.format("Last time %@", lastTimeText(last, exercise)))
                        .font(APEXFont.body(13, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .accessibilityIdentifier("tracked-set-last-time")
                }
            }
            if TrackedWorkout.workUnit(for: exercise) != .check {
                ExerciseFactFieldsView(
                    descriptor: descriptorByExerciseID[exercise.id] ?? ExerciseLogging.descriptor(for: exercise),
                    values: factValues(input),
                    weightStepKG: exercise.incrementKG
                )
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tracked-set-current")
    }

    /// One place for the thumb: it confirms the set that is open, and once none is left it finishes the workout.
    private var currentSetBar: some View {
        VStack(spacing: 8) {
            if let input = setInputs.first(where: { TrackedWorkout.setKey(for: $0) == currentKey }) {
                let spoken = "\(language.text(input.exerciseName)), \(setName(input).lowercased(with: language.language.locale))"
                Text("\(language.text(input.exerciseName)) · \(setName(input))")
                    .font(APEXFont.body(13, weight: .bold, cap: 22))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .multilineTextAlignment(.center)
                    .accessibilityHidden(true)
                // At the largest text the longest words need a line each.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        skipButton(input, spoken: spoken)
                        doneButton(input, spoken: spoken)
                    }
                    VStack(spacing: 8) {
                        doneButton(input, spoken: spoken)
                        skipButton(input, spoken: spoken, wide: true)
                    }
                }
            } else {
                finishButton
                    .buttonStyle(APEXPrimaryButtonStyle(color: accent))
                    .disabled(isSaving)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }

    private func skipButton(_ input: WorkoutSetInput, spoken: String, wide: Bool = false) -> some View {
        Button { decide(input, skipped: true) } label: {
            Text(language.text("Skip"))
                .font(APEXFont.body(15, weight: .bold, cap: 26))
                .foregroundStyle(APEXColor.ink)
                .padding(.horizontal, 18)
                .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 46 : 58)
                .background(APEXColor.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(language.text("Skip")), \(spoken)")
        .accessibilityIdentifier("tracked-set-skip")
    }

    private func doneButton(_ input: WorkoutSetInput, spoken: String) -> some View {
        Button { decide(input, skipped: false) } label: {
            Label(language.text("Done"), systemImage: "checkmark")
        }
        .buttonStyle(APEXPrimaryButtonStyle(color: accent))
        .disabled(!canConfirm(input))
        .accessibilityLabel("\(language.text("Done")), \(spoken), \(numbers(input))")
        .accessibilityIdentifier("tracked-set-done")
    }

    private var finishButton: some View {
        Button {
            guard Date().timeIntervalSince(lastDecision) > 0.4 else { return }
            if openSets > 0 { askOpenSets = true } else { finishWorkout() }
        } label: {
            if isSaving {
                ProgressView().tint(currentKey == nil ? .white : accent)
            } else {
                Label(language.text("Finish workout"), systemImage: "checkmark.circle.fill")
                    .font(APEXFont.body(17, weight: .bold, cap: 35))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .accessibilityIdentifier("tracked-workout-finish")
    }

    private var openSets: Int { setInputs.count { LastTime.isOpen($0, marks) } }

    private func canConfirm(_ input: WorkoutSetInput) -> Bool {
        guard let exercise = input.exerciseID.flatMap({ exerciseByID[$0] }) else { return false }
        if TrackedWorkout.workUnit(for: exercise) == .check { return true }
        var done = input
        done.skipped = false
        return ExerciseLogging.isValid(done)
    }

    private func decide(_ input: WorkoutSetInput, skipped: Bool) {
        // The buttons stay where they are, so a second tap of a shaky thumb would answer for the next set.
        guard !isSaving, Date().timeIntervalSince(lastDecision) > 0.4,
              let index = setInputs.firstIndex(where: { TrackedWorkout.setKey(for: $0) == TrackedWorkout.setKey(for: input) }) else { return }
        lastDecision = Date()
        let key = TrackedWorkout.setKey(for: input)
        if skipped {
            setInputs[index].skipped = true
            // Reopened later, a typed number is still a typed one.
            if marks[key] != nil { marks[key] = .typed }
        } else {
            if input.exerciseID.flatMap({ exerciseByID[$0] }).map(TrackedWorkout.workUnit(for:)) == .check {
                setInputs[index] = TrackedWorkout.applying(.completed, to: setInputs[index])
            }
            setInputs[index].skipped = false
            marks[key] = .done
            finishedKey = key
            finishedSets += 1
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
            currentKey = LastTime.next(after: key, order: setOrder, inputs: setInputs, marks: marks)
        }
    }

    private func plannedWorkLine(_ exercise: Exercise) -> String {
        let unit = TrackedWorkout.workUnit(for: exercise)
        let planned = TrackedWorkout.plannedTarget(for: exercise)
        if unit == .max || unit == .check {
            return language.format("Plan · %@", language.text(planned))
        }
        if let time = EffortTime.planned(exercise, language: language) { return language.format("Plan · %@", time) }
        return language.format(
            "Plan · %@ %@",
            planned,
            language.language.locale.noun(
                language.text(MovementTiming.unit(unit.rawValue, for: TrackedWorkout.plannedWork(for: exercise))), after: planned
            )
        )
    }

    /// The number fields of one set, found by its key: a field still commits after its set was closed.
    private func factValues(_ row: WorkoutSetInput) -> Binding<ExerciseFactValues> {
        let key = TrackedWorkout.setKey(for: row)
        func index() -> Int? { setInputs.firstIndex { TrackedWorkout.setKey(for: $0) == key } }
        return Binding(
            get: { (index().map { setInputs[$0] } ?? row).facts },
            set: { values in
                guard let index = index() else { return }
                var input = setInputs[index]
                input.facts = values
                guard input != setInputs[index] else { return }
                // Numbers typed into a skipped set that was opened again are a set that was done after all.
                if key == currentKey { input.skipped = false }
                let newWeight = input.weightKG != setInputs[index].weightKG
                if marks[key] == nil { marks[key] = .typed }
                setInputs[index] = input
                if newWeight { setInputs = LastTime.carryingWeight(of: key, in: setInputs, marks: marks) }
            }
        )
    }

    private func finishWorkout() {
        guard !isSaving,
              let operation = session.accountOperationLease() else { return }
        isSaving = true
        let sets = LastTime.finished(setInputs, marks: marks)
        Task {
            defer { isSaving = false }
            do {
                let finished = try await session.countingTheDay {
                    try await session.completeWorkout(
                        day: day,
                        setInputs: sets,
                        lite: lite,
                        startedAt: startedAt,
                        qualityScore: PlayerTimeline.completionQuality(exercises: exercises, recorded: sets),
                        completionDate: date,
                        operation: operation
                    )
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                guard let finished else {
                    completionError = true
                    return
                }
                let earned = session.moment(after: finished, operation: operation)
                clearDraft()
                watchWorkoutStartTask?.cancel()
                watchWorkoutStartTask = nil
                if let watchOperation = watchWorkoutOperation,
                   let launchID = watchWorkoutLaunchID {
                    session.stopWatchWorkout(launchID: launchID, operation: watchOperation)
                }
                watchWorkoutOperation = nil
                watchWorkoutLaunchID = nil
                await session.openReceipt(of: finished, with: earned, operation: operation, in: $completedSession)
            } catch is CancellationError {
                if session.accountOperationIsCurrent(operation) { completionError = true }
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                completionError = true
            }
        }
    }
}

struct WorkoutDayView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let day: ProgramDay
    let accent: Color
    let lite: Bool
    let isDeload: Bool
    /// Defaults to today; the calendar opens this view on any date.
    var date: String
    var slug: String = "main"
    @State private var showGuidedPlayer = false
    @State private var showTrackedWorkout = false
    @State private var showTrainTogether = false

    /* The planner decides what today actually prescribes: event tapers, the
       championship leg rule, scheduled and marked deloads, recovery micros. */
    private var plan: PlannedDay {
        TrainingPlanEngine.plan(session.data, slug: slug, date: date, lite: lite, programDayID: day.id)
    }

    private var exercises: [PlannedExercise] {
        let planned = plan
        guard planned.programDay?.id == day.id else {
            let source = session.data.exercises
                .filter { $0.programDayID == day.id && $0.isLite == lite }
                .sorted { $0.sortOrder < $1.sortOrder }
            return TrainingAdjustmentEngine.adjustedExercises(source, isDeload: isDeload)
                .map { PlannedExercise(exercise: $0, plannedSets: $0.sets, swapped: false) }
        }
        return planned.exercises
    }

    private var sessionExercises: [Exercise] {
        exercises.map { row in
            var exercise = row.exercise
            /* The player counts what the planner prescribed, not what the
               programme row says. */
            exercise.sets = row.plannedSets
            return exercise
        }
    }

    private var workGroupLabels: [UUID: String] {
        var labels: [UUID: String] = [:]
        for position in PlayerTimeline.workSequence(sessionExercises) {
            if let label = position.groupLabel {
                labels[sessionExercises[position.exerciseIndex].id] = label
            }
        }
        return labels
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 17) {
                MuscleMapCard(
                    dayType: exercises.isEmpty ? "rest" : day.dayType,
                    sessionDate: date,
                    sessionDayID: day.id,
                    exerciseNames: exercises.map(\.name),
                    height: 270,
                    accent: accent
                )

                VStack(alignment: .leading, spacing: 7) {
                    Text(language.text(exercises.isEmpty ? "Recovery day" : lite ? "MINIMUM EFFECTIVE" : "FULL SESSION"))
                        .font(APEXFont.mono(10))
                        .tracking(1.5)
                        .foregroundStyle(accent)
                    Text(language.text(day.name))
                        .font(APEXFont.display(31))
                    Text(language.text(day.warmupNote))
                        .font(APEXFont.body(14, weight: .medium, cap: 37))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                /* What the planner decided, in its own words: tapers, the
                   championship rule, benchmark weeks, layoff deloads. */
                if !plan.badges.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(plan.badges, id: \.self) { badge in
                            HStack(alignment: .top, spacing: 8) {
                                Circle()
                                    .fill(badgeTint(badge))
                                    .frame(width: 6, height: 6)
                                    .padding(.top, 5)
                                Text(language.text(badge))
                                    .font(APEXFont.body(12, weight: .semibold, cap: 28))
                                    .foregroundStyle(APEXColor.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityIdentifier("workout-day-badges")
                }

                if isDeload {
                    Label(
                        language.text("Deload prescription: one fewer set, lighter load, 3 to 4 reps in reserve."),
                        systemImage: "gauge.with.dots.needle.33percent"
                    )
                    .font(APEXFont.body(12, weight: .semibold, cap: 33))
                    .foregroundStyle(APEXColor.teal)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(APEXColor.teal.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                ForEach(exercises) { planned in
                    let exercise = planned.exercise
                    let stacked = textSize >= .xxxLarge
                    GlassCard(radius: 24, padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            GuidedPreviewPhoto(exercise: exercise, height: 150)
                            StackingRow(alignment: .top, from: .xxxLarge) {
                                VStack(alignment: .leading, spacing: 6) {
                                    StackingRow(spacing: 7, from: .xxxLarge) {
                                        if let groupLabel = workGroupLabels[exercise.id] {
                                            Text(groupLabel)
                                                .font(APEXFont.mono(9, weight: .bold))
                                                .foregroundStyle(accent)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 4)
                                                .background(accent.opacity(0.1), in: Capsule())
                                        }
                                        Text(language.text(exercise.name))
                                            .font(APEXFont.display(18, cap: 25))
                                        if planned.swapped {
                                            Text(language.text("SWAP"))
                                                .font(APEXFont.mono(8, weight: .bold))
                                                .foregroundStyle(APEXColor.amberDeep)
                                        }
                                        if exercise.optional {
                                            Text(language.text("OPTIONAL"))
                                                .font(APEXFont.mono(8, weight: .bold))
                                                .foregroundStyle(APEXColor.secondaryInk)
                                        }
                                    }
                                    Text(prescription(planned))
                                        .font(APEXFont.mono(11))
                                        .foregroundStyle(accent)
                                    if !exercise.notes.isEmpty {
                                        Text(ExerciseCatalog.localizedNote(exercise.notes, language: language))
                                            .font(APEXFont.body(12, weight: .medium))
                                            .foregroundStyle(APEXColor.secondaryInk)
                                    }
                                }
                                if !stacked { Spacer() }
                                Text(EffortTime.text(exercise.restSeconds, language: language))
                                    .font(APEXFont.mono(10))
                                    .padding(8)
                                    .background(accent.opacity(0.1), in: Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading) // without a photo the card is as wide as the others
                    }
                }

                if !sessionExercises.isEmpty {
                    WorkoutSessionModeButtons(
                        preferred: session.workoutSessionMode(for: day),
                        accent: accent,
                        trainToday: date > session.data.accountDay()
                    ) { mode in
                        session.rememberWorkoutSessionMode(mode)
                        switch mode {
                        case .guided: showGuidedPlayer = true
                        case .tracked: showTrackedWorkout = true
                        }
                    }
                    .accessibilityIdentifier("workout-start-session")

                    TrainTogetherHostButton(accent: accent) { showTrainTogether = true }
                        .accessibilityIdentifier("workout-train-together")
                } else if plan.hasWalkOnly {
                    Button {
                        showGuidedPlayer = true
                    } label: {
                        Label(language.text("Walking"), systemImage: "figure.walk")
                            .font(APEXFont.body(17, weight: .bold, cap: 45))
                    }
                    .buttonStyle(APEXPrimaryButtonStyle(color: accent))
                    .accessibilityIdentifier("workout-start-walk")
                }

            }
            .padding(18)
            .padding(.bottom, 24)
            .dockClearance()
        }
        .navigationTitle(language.text(day.name))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showGuidedPlayer) {
            WorkoutPlayerView(
                day: day,
                exercises: sessionExercises,
                accent: accent,
                lite: lite,
                date: min(date, session.data.accountDay()),
                warmupText: plan.warmup,
                warmupDuration: plan.warmupDuration
            )
        }
        .trainTogetherHostFlow(
            isPresented: $showTrainTogether, day: day, exercises: sessionExercises,
            warmupText: plan.warmup, warmupDuration: plan.warmupDuration,
            accent: accent, lite: lite, date: date
        )
        .fullScreenCover(isPresented: $showTrackedWorkout) {
            TrackedWorkoutView(day: day, exercises: sessionExercises, accent: accent, lite: lite, date: min(date, session.data.accountDay()))
        }
        // This day's date is counted from the shared date, which a Sunday midnight would move a week on under an open workout.
        .onChange(of: showGuidedPlayer || showTrackedWorkout) { _, open in session.holdBrowsingDate(open) }
    }

    /// Teal for recovery, amber for anything that removes work, accent otherwise,
    /// matching how the web colours the same chips.
    private func badgeTint(_ badge: String) -> Color {
        if badge.hasPrefix("Deload") || badge.hasPrefix("Return") || badge.hasPrefix("Scheduled deload") {
            return APEXColor.teal
        }
        if badge.contains("Taper") || badge.contains("Championship") || badge.contains("recovery") {
            return APEXColor.amberDeep
        }
        return accent
    }

    /// Reads the planned set count, which a taper or deload may have reduced.
    private func prescription(_ planned: PlannedExercise) -> String {
        Self.prescription(planned.exercise, sets: planned.plannedSets, language: language)
    }

    /// "8–12", "45s", "10 min" or "MAX", for the short lists of a day.
    static func shortReps(_ exercise: Exercise, language: LanguageState) -> String {
        switch exercise.repUnit {
        case "max": language.text("MAX")
        case "seconds": EffortTime.planned(exercise, language: language) ?? "\(exercise.repRange)s"
        case "minutes":
            exercise.repMin == exercise.repMax
                ? language.format("%d min", exercise.repMax)
                : language.format("%d-%d min", exercise.repMin, exercise.repMax)
        default: exercise.repRange
        }
    }

    static func prescription(_ exercise: Exercise, sets: Int, language: LanguageState) -> String {
        let time = EffortTime.planned(exercise, language: language)?.uppercased(with: language.language.locale)
        let reps = time ?? (exercise.repUnit == "max" ? language.text("MAX") : exercise.repRange)
        let unit = language.language.locale.noun(
            language.text(MovementTiming.unit(exercise.repUnit, for: max(exercise.repMin, exercise.repMax))), after: reps
        ).uppercased(with: language.language.locale)
        let movement = MovementTiming.movement(named: exercise.name)
        let noun = language.text(
            (sets == 1
                ? movement?.setNoun
                : movement?.setNounPlural)
            ?? MovementTiming.fallbackNoun(repUnit: exercise.repUnit) + (sets == 1 ? "" : "s")
        ).uppercased(with: language.language.locale)
        // Something performed once does not need a count in front of it.
        let lead = sets == 1 && movement?.showsSetCount == false
            ? noun
            : "\(sets) \(noun)"
        if exercise.repUnit == "max" || time != nil {
            return language.format("%@ · %@", lead, reps)
                + (exercise.perSide ? " / " + language.text("side").uppercased(with: language.language.locale) : "")
        }
        return exercise.perSide
            ? language.format("%@ · %@ %@ / SIDE", lead, reps, unit)
            : language.format("%@ · %@ %@", lead, reps, unit)
    }
}

/// The tick of a set. The one just finished draws itself as its row appears; an older one stands there done.
private struct FinishedSetTick: View {
    let isDone: Bool
    let tint: Color
    @State private var drawn: Bool

    init(isDone: Bool = true, draws: Bool = true, tint: Color) {
        self.isDone = isDone
        self.tint = tint
        _drawn = State(initialValue: !draws)
    }

    var body: some View {
        DrawnTick(isOn: isDone && drawn, tint: tint, size: 24)
            .onAppear { drawn = true }
    }
}

private enum WorkoutPlayerPhase: String, Codable {
    case warmup
    case active
    case sideSwitch
    case rest
    case review
    case complete
}

private struct WorkoutSetHelp: View {
    let message: String
    @State private var showingHelp = false

    var body: some View {
        Button {
            showingHelp = true
        } label: {
            Image(systemName: "info.circle")
                .font(.title3)
                .foregroundStyle(APEXColor.violet)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(message)
        .accessibilityIdentifier("workout-set-help")
        .popover(isPresented: $showingHelp) {
            Text(message)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .padding()
                .frame(idealWidth: 270, maxWidth: 300, alignment: .leading)
                .presentationCompactAdaptation(.popover)
        }
    }
}

struct WorkoutPlayerView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var restRingDiameter: CGFloat = 116
    @ScaledMetric(relativeTo: .caption) private var holdRingDiameter: CGFloat = 80
    @State private var language = LanguageState.shared
    let day: ProgramDay
    let exercises: [Exercise]
    let accent: Color
    let lite: Bool
    let date: String
    let warmupText: String
    let warmupDuration: Int

    @State private var phase: WorkoutPlayerPhase
    @State private var currentIndex = 0
    @State private var currentSet = 1
    @State private var keyboardUp = false
    @State private var actualReps = 0
    @State private var currentWeight = 0.0
    /// The sets of each exercise as they were last time, looked up once: the rest card is drawn every second.
    @State private var lastTime: [UUID: [Int: WorkoutLog]] = [:]
    @State private var timerRemaining: Int
    @State private var timerTotal: Int
    @State private var paused = false
    @State private var setInputs: [WorkoutSetInput] = []
    @State private var startedAt = Date()
    @State private var showExit = false
    @State private var isSaving = false
    @State private var completedSession: FinishedSession?
    @State private var watchWorkoutRequested = false
    @State private var watchWorkoutOperation: AccountOperationLease?
    @State private var watchWorkoutStartTask: Task<Void, Never>?
    @State private var watchWorkoutLaunchID: UUID?
    @State private var didInitialize = false
    @State private var draftCleared = false
    @State private var completionError = false
    @State private var completionReviewInputs: [WorkoutSetInput] = []
    @State private var performedFinish: Date?
    @State private var reviewedCompletionRows: Set<Int> = []
    @State private var lastClockTick = Date()
    /// When the buttons at the bottom last changed their meaning, in seconds since the phone was started.
    @State private var controlsChangedAt: TimeInterval = 0
    @State private var suspendedAt: Date?
    @State private var lastDraftSave = Date.distantPast
    @State private var showAlreadyFinished = false
    @State private var choosingWearableActivity = false
    @State private var selectedWearableActivityID: UUID?
    @State private var pausedBeforeAlreadyFinished = false
    @State private var finishingExternalSession = false
    @State private var refreshingWearableActivities = false

    /* Automatic rep cadence, ported from the web player (playerTimeline.ts):
       APEX counts and paces every rep from the exercise's prescribed tempo.
       Nobody taps buttons mid-set. */
    @State private var repElapsed: Double = 0
    @AppStorage("guided-show-elapsed") private var showElapsed = true
    @AppStorage("guided-alternate-lunges") private var alternateLunges = true
    @State private var announcedRep = 0
    @State private var subSecond: Double = 0
    @State private var setExecution = GuidedSetExecution(perSide: false)
    @State private var cadenceGate = GuidedCadenceGate()
    @State private var announcementFallback: Task<Void, Never>?
    /// Sets this phone saw being finished, a skipped one left out: the hand feels each once.
    @State private var finishedSets = 0

    /* Train together: when a room is attached, roomTick shows where the room
       is and presses go to the room instead of moving this player. */
    @State private var room: TrainTogetherRoom?
    @State private var lastRoomStep: TrainTogether.Step?
    @State private var roomMuted = false
    @State private var shareMySets = false

    private let timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    init(
        day: ProgramDay,
        exercises: [Exercise],
        accent: Color,
        lite: Bool,
        date: String,
        warmupText: String,
        warmupDuration: Int,
        room: TrainTogetherRoom? = nil
    ) {
        self.day = day
        self.exercises = exercises
        self.accent = accent
        self.lite = lite
        self.date = date
        self.warmupText = warmupText
        self.warmupDuration = warmupDuration
        let warmup = PlayerTimeline.warmupCountdownSeconds(
            text: warmupText,
            duration: warmupDuration
        )
        _phase = State(initialValue: warmup == nil ? .active : .warmup)
        _room = State(initialValue: room)
        _timerRemaining = State(initialValue: warmup ?? 0)
        _timerTotal = State(initialValue: warmup ?? 0)
    }

    private var current: Exercise? {
        exercises.indices.contains(currentIndex) ? exercises[currentIndex] : nil
    }

    private var workSequence: [PlayerTimeline.WorkPosition] {
        PlayerTimeline.workSequence(exercises)
    }

    private var currentWorkOffset: Int? {
        workSequence.firstIndex {
            $0.exerciseIndex == currentIndex && $0.setNumber == currentSet
        }
    }

    private var currentWorkPosition: PlayerTimeline.WorkPosition? {
        currentWorkOffset.map { workSequence[$0] }
    }

    private var nextWorkPosition: PlayerTimeline.WorkPosition? {
        guard let offset = currentWorkOffset, offset + 1 < workSequence.count else { return nil }
        return workSequence[offset + 1]
    }

    private var currentBreakPlan: PlayerTimeline.BreakPlan? {
        guard let currentWorkPosition, let nextWorkPosition else { return nil }
        return PlayerTimeline.breakPlan(
            after: currentWorkPosition,
            before: nextWorkPosition,
            exercises: exercises
        )
    }

    private var workoutOwnerID: UUID? {
        TrainingInduction.workoutOwnerID(in: session.data, day: day)
    }

    private var wearableActivityCandidates: [ImportedActivity] {
        guard let ownerID = workoutOwnerID else { return [] }
        return WearableWorkoutLinking.candidatesForDay(
            activities: session.data.importedActivities,
            ownerID: ownerID,
            date: date
        )
    }

    private var reconciliationBlock: PlayerTimeline.Block? {
        switch phase {
        case .warmup:
            return .warmup(text: warmupText, duration: timerTotal)
        case .active:
            guard let current else { return nil }
            return .set(
                exerciseIndex: currentIndex,
                setNumber: currentSet,
                totalSets: current.sets,
                side: setExecution.side.flatMap { PlayerTimeline.Side(rawValue: $0.rawValue) },
                resultKey: "\(currentIndex)-\(currentSet)",
                targetReps: targetReps(current),
                repDuration: PlayerTimeline.repDuration(current),
                timed: timedSeconds(current).map(Int.init)
            )
        case .sideSwitch:
            return .sideSwitch(exerciseIndex: currentIndex, setNumber: currentSet, duration: timerTotal)
        case .rest:
            return .rest(
                exerciseIndex: currentIndex,
                afterSet: currentSet,
                duration: timerTotal,
                nextLabel: currentBreakPlan?.nextLabel ?? "",
                captureLoad: false,
                reviewExercise: false
            )
        case .review, .complete:
            return nil
        }
    }

    /* Web parity: target is the middle of the rep range; "max" sets count up */
    private func targetReps(_ exercise: Exercise) -> Int? {
        exercise.repUnit == "max"
            ? nil
            : Int((Double(exercise.repMin + exercise.repMax) / 2).rounded(.toNearestOrAwayFromZero))
    }

    /* Timed holds and video blocks: dead hangs, stretches, T25 */
    private func timedSeconds(_ exercise: Exercise) -> Double? {
        PlayerTimeline.timedSeconds(exercise).map(Double.init)
    }

    /* What governs this set, or nothing at all.
     *
     * This used to always claim "FITR MAX paces you: 1s up, 2s down", which is
     * true of a barbell row and meaningless on an eleven minute stretch flow,
     * a plank, a loaded carry or a box jump. None of those have a repetition
     * whose halves can be timed, and printing a cadence on them is worse than
     * printing nothing: it tells the follower to do something the movement
     * does not contain. */
    /* What this movement's unit of work is called, so the controls stop
       saying "set" for things that have none. */
    /* "SET 1 OF 1" above something performed once is noise dressed as
       progress, and "SET" is the wrong word for a hold or a flow anyway. */
    /* Counting "total reps" across a session that included a stretch flow, a
       plank and a carry reported a number none of them contributed to. Only
       what was actually counted is summarised. */
    private var warmupOnly: PlayerTimeline.WarmupOnly? {
        guard exercises.isEmpty, setInputs.isEmpty else { return nil }
        return PlayerTimeline.WarmupOnly(total: timerTotal, remaining: timerRemaining, text: warmupText)
    }

    private var completionSummary: String {
        if let warmupOnly { return "\(language.text(warmupOnly.title)) · \(clock(warmupOnly.seconds))" }
        let recorded = setInputs.filter { !$0.skipped && ExerciseLogging.isValid($0) }
        // A set recorded per side counts both sides, as every total does.
        let reps = recorded.reduce(0) { total, set in
            let movement = MovementTiming.movement(named: set.exerciseName, movementID: set.movementID)
            let perSide = exercises.first { $0.id == set.exerciseID }?.perSide ?? false
            return total + StrengthProgress.moved(loggedName: set.exerciseName, movement: movement, perSide: perSide).reps(set.reps ?? 0)
        }
        if reps > 0 {
            return reps == 1
                ? language.format("%d recorded · 1 total rep", recorded.count)
                : language.format("%d recorded · %d total reps", recorded.count, reps)
        }
        return language.format("%d recorded", recorded.count)
    }

    private func setCounterLine(_ exercise: Exercise) -> String? {
        setCounterLine(exercise, set: currentSet, label: currentWorkPosition?.groupLabel)
    }

    private func setCounterLine(_ exercise: Exercise, set: Int, label: String?) -> String? {
        if let label {
            return "\(label) · \(language.text("ROUND")) \(set) \(language.text("OF")) \(exercise.sets)"
        }
        let movement = MovementTiming.movement(named: exercise.name)
        if movement?.showsSetCount == false && exercise.sets <= 1 { return nil }
        let noun = setNoun(exercise).uppercased(with: language.language.locale)
        return language.format("%@ %d OF %d", noun, set, exercise.sets)
    }

    private func setNoun(_ exercise: Exercise) -> String {
        language.text(MovementTiming.setNoun(of: exercise.name, repUnit: exercise.repUnit))
    }

    private func tempoLine(_ exercise: Exercise) -> String? {
        if !exercise.tempoNote.isEmpty { return language.text(exercise.tempoNote) }
        let movement = MovementTiming.movement(named: exercise.name)
        guard movement?.countsReps ?? (exercise.repUnit == "reps") else { return nil }
        let up = exercise.tempoUp.formatted(.number.precision(.fractionLength(0...1)).locale(language.language.locale))
        let down = exercise.tempoDown.formatted(.number.precision(.fractionLength(0...1)).locale(language.language.locale))
        return language.format("FITR MAX paces you: %@s up, %@s down", up, down)
    }

    private var voiceOn: Bool {
        !session.isDeveloperSandbox && (room.map { $0.state.voice && !roomMuted } ?? (session.data.settings?.voiceOn ?? true))
    }
    private var ticksOn: Bool {
        !session.isDeveloperSandbox && (room.map { $0.state.sound && !roomMuted } ?? (session.data.settings?.ticksOn ?? true))
    }

    private var showsFinishAction: Bool {
        room == nil && !exercises.isEmpty && phase != .complete && completedSession == nil && !keyboardUp
    }

    private var showingActiveSet: Bool {
        phase == .active && room?.state.phase != .lobby
    }

    private var showsActiveSetControls: Bool {
        showingActiveSet && (canPress || circuit != nil) && current != nil && !keyboardUp
    }
    /// Continue stays in sight on a small phone. While typing and at accessibility sizes it follows the fields instead.
    private var pinsRestActions: Bool {
        phase == .rest && canPress && !keyboardUp && !dynamicTypeSize.isAccessibilitySize
    }

    @ViewBuilder
    private var activeSetControls: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                advanceButton
                HStack(spacing: 8) {
                    previousMovementButton
                    pauseButton(maxWidth: .infinity)
                }
            }
        } else {
            HStack(spacing: 12) {
                pauseButton()
                previousMovementButton
                advanceButton
            }
        }
    }

    /// A circuit has a small arrow beside its buttons, so its whole row is 44 points high.
    private var activeButtonHeight: CGFloat? { circuit == nil ? nil : 30 }

    @ViewBuilder
    private func pauseButton(maxWidth: CGFloat? = nil) -> some View {
        if canPress {
            Button {
                press(paused ? .resume : .pause) { paused.toggle() }
            } label: {
                Text(language.text(paused ? "Resume" : "Pause"))
                    .frame(maxWidth: maxWidth, minHeight: activeButtonHeight)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("workout-pause-set")
        }
    }

    /// Ends the set. Within a circuit round it first leads through the movements, each at the athlete's own pace.
    @ViewBuilder
    private var advanceButton: some View {
        let next = circuitStep.flatMap { step in circuit.flatMap { step + 1 < $0.steps.count ? step + 1 : nil } }
        if canPress || next != nil {
            Button {
                if let next {
                    // Between the movements a fast tap counts, but the first Next lies where Continue was.
                    if next > 1 || controlsSettled { showCircuitStep(next) }
                } else {
                    press(.advance) { endCurrentSet(skipped: false) }
                }
            } label: {
                Label(language.text(next == nil ? "Done" : "Next"), systemImage: next == nil ? "checkmark" : "arrow.right")
                    .frame(maxWidth: .infinity, minHeight: activeButtonHeight)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .accessibilityIdentifier(next == nil ? "workout-end-set" : "workout-next-movement")
        }
    }

    @ViewBuilder
    private var previousMovementButton: some View {
        if let circuitStep {
            Button { showCircuitStep(circuitStep - 1) } label: {
                Image(systemName: "chevron.left").frame(minWidth: 24, minHeight: activeButtonHeight)
            }
                .buttonStyle(.bordered)
                .disabled(circuitStep == 0)
                .accessibilityLabel(language.text("Previous"))
                .accessibilityIdentifier("workout-previous-movement")
        }
    }

    /// The circuit this set is one round of. Its movements change when the athlete says so, never by the clock.
    private var circuit: ExerciseCatalog.CircuitExample? {
        guard let current, let circuit = ExerciseCatalog.postureCircuit,
              ExerciseCatalog.artworkMovementID(for: current) == circuit.stem,
              timedSeconds(current) == nil, !PlayerTimeline.usesAutomaticCadence(for: current) else { return nil }
        return circuit
    }

    private var circuitStep: Int? {
        circuit.map { min(max(0, setExecution.circuitStep ?? 0), $0.steps.count - 1) }
    }

    private func showCircuitStep(_ step: Int) {
        guard let circuit else { return }
        cancelAnnouncement()
        setExecution.circuitStep = step
        if step > 0 { controlsChangedAt = ProcessInfo.processInfo.systemUptime }
        if room == nil {
            // A shared workout keeps the room's clock and its pause.
            repElapsed = 0
            lastClockTick = .now
            paused = false
        }
        persistDraft()
        // VoiceOver says the name itself, with the amount.
        WorkoutAudioCoach.shared.speak([.exercise(spoken: language.text(circuit.steps[step].name))],
                                       enabled: voiceOn && !UIAccessibility.isVoiceOverRunning)
        UIAccessibility.post(notification: .announcement, argument:
            "\(circuit.caption(at: step, language: language)), \(circuit.steps[step].amount) \(circuit.dose(at: step, language: language))")
    }

    private var finishAction: some View {
        Button {
            openAlreadyFinished()
        } label: {
            Label(language.shortText("Already finished?"), systemImage: "checkmark.circle")
                .font(APEXFont.body(11, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 3) // more would cover the name of the exercise at the largest text
                .frame(minHeight: 44)
                .background(accent.gradient, in: Capsule())
                .shadow(color: accent.opacity(0.24), radius: 10, y: 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.text("Already finished?"))
        .accessibilityHint(language.text("Pause this follow-along and finish with an external wearable activity."))
        .accessibilityIdentifier("workout-already-finished")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: showingActiveSet && dynamicTypeSize.isAccessibilitySize ? 6 : 16) {
                        playerHeader
                        if let room, room.state.phase == .lobby {
                            TrainTogetherLobby(room: room, exercises: exercises, accent: accent, shareMySets: $shareMySets)
                        } else {
                            progressStrip
                            if let room {
                                TrainTogetherBanner(room: room, accent: accent) { detachFromRoom(leaving: false) }
                            }
                            phaseContent(proxy)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, phase == .complete ? 30 : 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .clipped()
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
                    // At the accessibility sizes the buttons are so far below the fields that this would hide the field in use.
                    guard phase == .rest, canPress, !dynamicTypeSize.isAccessibilitySize else { return }
                    proxy.scrollTo("rest-controls", anchor: .bottom)
                }
            }
            if showsActiveSetControls || pinsRestActions || showsFinishAction {
                VStack(spacing: 8) {
                    if showsActiveSetControls {
                        activeSetControls
                    }
                    if pinsRestActions {
                        restActions
                    }
                    if showsFinishAction {
                        finishAction
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            }
        }
        .background { APEXBackground() }
        .interactiveDismissDisabled()
        .onReceive(timer) { _ in tick() }
        .sensoryFeedback(.impact(weight: .medium), trigger: finishedSets)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .onAppear {
            session.openWorkoutScreens += 1
            initializePlayer()
            syncScreenLock()
            if voiceOn {
                var names = exercises.map { (name: $0.name, spoken: language.text($0.name)) }
                if let circuit = ExerciseCatalog.postureCircuit,
                   let row = exercises.first(where: { ExerciseCatalog.artworkMovementID(for: $0) == circuit.stem }) {
                    // The server voices only what belongs to an exercise of the person's own plan.
                    names += circuit.steps.map { (name: row.name, spoken: language.text($0.name)) }
                }
                let code = language.language.rawValue
                Task { await WorkoutVoiceNames.prefetch(names, language: code) }
            }
            if !exercises.isEmpty, phase != .complete, !watchWorkoutRequested,
               let operation = session.accountOperationLease() {
                let launchID = UUID()
                watchWorkoutRequested = true
                watchWorkoutOperation = operation
                watchWorkoutLaunchID = launchID
                persistDraft()
                watchWorkoutStartTask = Task {
                    await session.startWatchWorkout(
                        day: day,
                        exercises: exercises,
                        launchID: launchID,
                        operation: operation
                    )
                }
            }
        }
        .onDisappear {
            session.openWorkoutScreens -= 1
            UIApplication.shared.isIdleTimerDisabled = false
            if let room { Task { await room.close(leaving: false) } }
            persistDraft()
            WorkoutLockScreen.shared.show(nil)
            cancelAnnouncement()
            WorkoutAudioCoach.shared.end()
            stopWatchSession()
        }
        .onChange(of: scenePhase) { _, next in
            handleScenePhase(next)
        }
        // Without a rest one set follows the other in the same phase, and a lobby can lead straight into the first.
        .onChange(of: [phase.rawValue, String(currentIndex), String(currentSet), String(showingActiveSet)]) { _, _ in
            controlsChangedAt = ProcessInfo.processInfo.systemUptime
        }
        .onChange(of: phase) { _, next in
            syncScreenLock()
            if next == .complete {
                stopWatchSession()
                persistDraft()
            }
        }
        .onChange(of: setInputs) { _, _ in
            persistDraft()
            publishRoomPresence()
        }
        .onChange(of: shareMySets) { _, _ in publishRoomPresence() }
        .onChange(of: paused) { _, next in
            syncScreenLock()
            if next { cancelAnnouncement() }
            persistDraft()
        }
        .onChange(of: voiceOn) { _, enabled in
            if !enabled { cancelAnnouncement() }
        }
        .onChange(of: currentWeight) { _, _ in persistDraft() }
        .confirmationDialog(language.text("Leave this workout?"), isPresented: $showExit, titleVisibility: .visible) {
            Button(language.text("Leave workout")) {
                persistDraft()
                if room != nil {
                    // A joiner's sets live only here, so leaving goes to the save, not away.
                    detachFromRoom(leaving: true)
                    performedFinish = performedFinish ?? .now
                    phase = .complete
                } else {
                    dismiss()
                }
            }
            if room?.isHost == true, room?.ended == false {
                Button(language.text("End for everyone"), role: .destructive) {
                    if let room { Task { await room.endForEveryone() } }
                }
            }
            Button(language.text("Delete"), role: .destructive) {
                clearDraft()
                dismiss()
            }
            Button(language.text("Keep training"), role: .cancel) {}
        } message: {
            Text(language.text("Your progress is saved on this device."))
        }
        .sheet(isPresented: $showAlreadyFinished, onDismiss: restorePauseAfterAlreadyFinished) {
            alreadyFinishedSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert(language.text("Workout"), isPresented: $completionError) {
            Button(language.text("OK"), role: .cancel) {}
        } message: {
            Text(language.text("Could not save workout. Your progress is saved on this device. Try again."))
        }
        /* The receipt is the task now, not a glance, so it takes the screen
           and closing it closes the finished session with it. */
        .fullScreenCover(item: $completedSession) { finished in
            WorkoutReceiptSheet(sessionID: finished.id, moment: finished.moment) {
                completedSession = nil
                dismiss()
            }
            .environment(session)
        }
    }

    private var alreadyFinishedSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(language.text("Session recovery").uppercased(with: language.language.locale))
                        .font(APEXFont.mono(9, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(accent)
                    Text(language.text("Did you finish this planned workout on your own?"))
                        .font(APEXFont.display(24, cap: 36))
                    Text(language.text("FITR MAX has paused the follow-along. Keep only the facts you already recorded here, then optionally attach the wearable effort that belongs to this session."))
                        .font(APEXFont.body(13, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)

                    if choosingWearableActivity {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(language.text("Choose the wearable activity that matches this workout"))
                                    .font(APEXFont.body(14, weight: .bold))
                                Spacer()
                                Button {
                                    guard let operation = session.accountOperationLease() else { return }
                                    Task {
                                        guard session.accountOperationIsCurrent(operation) else { return }
                                        refreshingWearableActivities = true
                                        await session.refreshExternalWorkouts(operation: operation)
                                        if session.accountOperationIsCurrent(operation) {
                                            refreshingWearableActivities = false
                                        }
                                    }
                                } label: {
                                    if refreshingWearableActivities {
                                        ProgressView()
                                    } else {
                                        Label(language.text("Refresh workouts"), systemImage: "arrow.clockwise")
                                    }
                                }
                                .buttonStyle(.bordered)
                                .disabled(refreshingWearableActivities || finishingExternalSession)
                            }

                            if wearableActivityCandidates.isEmpty {
                                Text(language.text("No wearable workouts were found for this day. Refresh after the activity reaches Apple Health, or finish without one."))
                                    .font(APEXFont.body(12, weight: .medium))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(APEXColor.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                            } else {
                                ForEach(wearableActivityCandidates) { activity in
                                    wearableActivityChoice(activity)
                                }
                            }
                        }

                        Button {
                            guard let selectedWearableActivityID else { return }
                            finishAlreadyCompletedWorkout(linkedActivityID: selectedWearableActivityID)
                        } label: {
                            if finishingExternalSession {
                                ProgressView().tint(.white)
                            } else {
                                Text(language.text("Use this activity and finish"))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(APEXPrimaryButtonStyle(color: accent))
                        .disabled(selectedWearableActivityID == nil || finishingExternalSession)
                        .accessibilityIdentifier("workout-already-finished-confirm-wearable")

                        Button(language.text("Finish without a wearable")) {
                            finishAlreadyCompletedWorkout(linkedActivityID: nil)
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .disabled(finishingExternalSession)
                    } else {
                        Button {
                            choosingWearableActivity = true
                        } label: {
                            Label(language.text("Yes, choose wearable activity"), systemImage: "applewatch")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(APEXPrimaryButtonStyle(color: accent))
                        .accessibilityIdentifier("workout-already-finished-choose-wearable")

                        Button(language.text("Finished without a wearable")) {
                            finishAlreadyCompletedWorkout(linkedActivityID: nil)
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("workout-already-finished-without-wearable")

                        Button(language.text("No, keep training")) {
                            showAlreadyFinished = false
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(APEXColor.secondaryInk)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("workout-already-finished-cancel")
                    }
                }
                .padding(20)
            }
            .navigationTitle(language.text("Already finished?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAlreadyFinished = false
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .disabled(finishingExternalSession)
                    .accessibilityLabel(language.text("Close"))
                }
            }
        }
        .interactiveDismissDisabled(finishingExternalSession)
    }

    private func wearableActivityChoice(_ activity: ImportedActivity) -> some View {
        let selected = selectedWearableActivityID == activity.id
        let title = language.language == .english
            ? activity.activity
            : language.text(activity.workoutNameKey ?? activity.activity)
        let moment = WorkoutReceipt.externalDateText(
            activity.startedAt ?? activity.date,
            locale: language.language.locale
        )
        let metrics = [
            language.format("%d min", activity.durationMinutes),
            activity.activeEnergyKcal.map { language.format("%d kcal", Int($0.rounded())) },
            activity.distanceKM.map { language.format("%.2f km", $0) },
        ].compactMap { $0 }.joined(separator: " · ")

        return Button {
            selectedWearableActivityID = activity.id
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(selected ? accent : APEXColor.secondaryInk)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(APEXFont.body(14, weight: .bold))
                        .foregroundStyle(APEXColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text([moment, activity.source].filter { $0.isEmpty == false }.joined(separator: " · "))
                        .font(APEXFont.mono(8, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(metrics)
                        .font(APEXFont.mono(9, weight: .bold))
                        .foregroundStyle(APEXColor.cyan)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? accent.opacity(0.10) : .white.opacity(0.7), in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(selected ? accent.opacity(0.40) : APEXColor.ink.opacity(0.07), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workout-wearable-choice-\(activity.id.uuidString.lowercased())")
        .accessibilityValue(language.text(selected ? "Selected" : "Not selected"))
    }

    private func openAlreadyFinished() {
        pausedBeforeAlreadyFinished = paused
        paused = true
        choosingWearableActivity = false
        selectedWearableActivityID = nil
        finishingExternalSession = false
        showAlreadyFinished = true
        persistDraft()
    }

    private func restorePauseAfterAlreadyFinished() {
        guard finishingExternalSession == false else { return }
        paused = pausedBeforeAlreadyFinished
        persistDraft()
    }

    private func finishAlreadyCompletedWorkout(linkedActivityID: UUID?) {
        guard !isSaving,
              !finishingExternalSession,
              let operation = session.accountOperationLease() else { return }
        let recordedInputs = setInputs
            .map { $0.normalizedForPersistence() }
            .filter { $0.skipped || ExerciseLogging.isValid($0) }
        let linkRequest = linkedActivityID.map(WearableLinkRequest.activity) ?? .none
        paused = true
        isSaving = true
        finishingExternalSession = true
        Task {
            do {
                let finished = try await session.countingTheDay {
                    try await session.completeWorkout(
                        day: day,
                        setInputs: recordedInputs,
                        lite: lite,
                        startedAt: startedAt,
                        wearableLinkRequest: linkRequest,
                        completionDate: date,
                        operation: operation
                    )
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                isSaving = false
                if let finished {
                    let earned = session.moment(after: finished, operation: operation)
                    clearDraft()
                    watchWorkoutStartTask?.cancel()
                    watchWorkoutStartTask = nil
                    if let watchOperation = watchWorkoutOperation,
                       let launchID = watchWorkoutLaunchID {
                        session.stopWatchWorkout(launchID: launchID, operation: watchOperation)
                    }
                    watchWorkoutOperation = nil
                    watchWorkoutLaunchID = nil
                    showAlreadyFinished = false
                    await session.openReceipt(of: finished, with: earned, operation: operation, in: $completedSession)
                } else {
                    finishingExternalSession = false
                    showAlreadyFinished = false
                    completionError = true
                }
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                isSaving = false
                finishingExternalSession = false
                showAlreadyFinished = false
                completionError = true
            }
        }
    }

    private var exitButton: some View {
        Button {
            showExit = true
        } label: {
            Label(language.text("Exit"), systemImage: "arrow.left")
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
    }

    // Leave room for one full line of the exercise above the pinned controls.
    private var tightSetHeader: Bool {
        showingActiveSet && dynamicTypeSize == .accessibility5
    }

    /// Named as in Settings, and spoken as the switch it is.
    private func soundButton(_ symbol: String, _ name: String, on: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            Image(systemName: symbol)
                .padding(dynamicTypeSize.isAccessibilitySize ? 12 : 0)
                .frame(minWidth: 35, minHeight: 35)
                .background(.white.opacity(0.7), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(language.text(name), isOn: Binding(get: { on }, set: { _ in toggle() }))
        }
    }

    private var playerHeader: some View {
        let accessible = dynamicTypeSize.isAccessibilitySize
        let controls = accessible ? AnyLayout(FlowLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(spacing: tightSetHeader ? 5 : 13) {
            if accessible {
                exitButton.frame(maxWidth: .infinity, alignment: .leading)
            }
            controls {
                if !accessible {
                    exitButton
                    Spacer()
                    Text(language.text(day.name))
                        .font(APEXFont.display(17, cap: .infinity))
                        .lineLimit(1)
                    Spacer()
                }

                if let room {
                    TrainTogetherHeaderButtons(room: room, muted: $roomMuted, accent: accent)
                } else {
                    soundButton(voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill", "Voice announcements", on: voiceOn) {
                        updateSettings { $0.voiceOn.toggle() }
                    }
                    soundButton(ticksOn ? "metronome.fill" : "metronome", "Cadence ticks", on: ticksOn) {
                        updateSettings { $0.ticksOn.toggle() }
                    }
                }
            }

            if accessible {
                Text(language.text(day.name))
                    .font(APEXFont.display(17, cap: .infinity))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(APEXColor.ink.opacity(0.08), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: progressFraction)
                        .stroke(accent.gradient, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .snappy, value: progressFraction)
                }
                .frame(width: 26, height: 26)
                Text("\(Int((progressFraction * 100).rounded()))%")
                    .font(APEXFont.mono(13, weight: .bold))
                    .monospacedDigit()
                Spacer()
                if showElapsed {
                    // Wall-clock time since the start, pauses included: the duration the receipt will record,
                    // so it stops with the last set.
                    Group {
                        if let performedFinish {
                            Text(timerInterval: startedAt...max(startedAt, performedFinish),
                                 pauseTime: performedFinish, countsDown: false)
                        } else {
                            Text(startedAt, style: .timer)
                        }
                    }
                        .font(APEXFont.mono(13, weight: .bold))
                        .monospacedDigit()
                        .accessibilityIdentifier("guided-elapsed-time")
                }
                Toggle(isOn: $showElapsed) {
                    Image(systemName: showElapsed ? "clock.fill" : "clock")
                        .frame(minWidth: 35, minHeight: 35)
                        .background(.white.opacity(0.7), in: Circle())
                }
                .toggleStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("Elapsed"))
                .accessibilityIdentifier("guided-elapsed-toggle")
            }
            .foregroundStyle(APEXColor.ink)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("guided-progress")
        }
    }

    private func updateSettings(_ transform: @escaping (inout UserSettings) -> Void) {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.updateSettings(transform, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    /* The strip used to only report where you were. If the doorbell went and
       the set ran on without you, there was no way back to it -- the workout
       simply carried on past. Every pill is now a way in, so anything already
       reached can be returned to and redone. */
    private var progressStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    progressPill(
                        label: String(language.text("Warm-up").prefix(1)),
                        selected: phase == .warmup,
                        complete: phase != .warmup,
                        accessibilityName: language.text("Warm-up")
                    ) { press(.backToWarmup) { returnToWarmup() } }
                        .id("warmup")

                    ForEach(Array(workSequence.enumerated()), id: \.offset) { offset, position in
                            let exerciseIndex = position.exerciseIndex
                            let exercise = exercises[exerciseIndex]
                            let set = position.setNumber
                            let done = setInputs.contains { $0.exerciseID == exercise.id && $0.setNumber == set }
                            let noun = setNoun(exercise)
                            progressPill(
                                label: position.groupLabel.map { "\($0)·\(set)" }
                                    ?? (exercise.perSide ? "\(exerciseIndex + 1)·\(set)" : "\(exerciseIndex + 1)\(set > 1 ? ".\(set)" : "")"),
                                selected: phase != .warmup && exerciseIndex == currentIndex && set == currentSet,
                                complete: done,
                                accessibilityName: position.groupLabel.map {
                                    "\($0), \(language.text(exercise.name)), \(language.text("Round")) \(set)"
                                } ?? language.format("%@, %@ %d", language.text(exercise.name), noun, set)
                            ) { press(.jump(position: offset)) { jump(toExercise: exerciseIndex, set: set) } }
                                .accessibilityIdentifier(done ? "workout-position-recorded" : "workout-position-open")
                                .id("\(exerciseIndex)-\(set)")
                    }
                }
                .padding(.vertical, 2)
            }
            .onChange(of: currentIndex) { _, _ in scrollToCurrent(proxy) }
            .onChange(of: currentSet) { _, _ in scrollToCurrent(proxy) }
        }
        .disabled(!canPress)
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo("\(currentIndex)-\(currentSet)", anchor: .center) }
    }

    /// Go back to a set that was missed, or forward to one being skipped.
    ///
    /// Anything already recorded for the destination is cleared, because
    /// returning to a set means doing it again rather than viewing it: leaving
    /// the old numbers would silently double-count it on completion.
    private func jump(toExercise index: Int, set: Int) {
        guard exercises.indices.contains(index) else { return }
        let exercise = exercises[index]
        guard set >= 1, set <= max(1, exercise.sets) else { return }
        guard phase != .complete else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        setInputs.removeAll { $0.exerciseID == exercise.id && $0.setNumber == set }
        currentIndex = index
        currentSet = set
        beginActiveSet()
    }

    private func returnToWarmup() {
        guard phase != .complete else { return }
        guard let seconds = PlayerTimeline.warmupCountdownSeconds(
            text: warmupText,
            duration: warmupDuration
        ) else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        cancelAnnouncement()
        paused = false
        performedFinish = nil
        timerRemaining = seconds
        timerTotal = seconds
        subSecond = 0
        phase = .warmup
        persistDraft()
    }

    @ViewBuilder
    private func phaseContent(_ proxy: ScrollViewProxy) -> some View {
        switch phase {
        case .warmup:
            warmupCard
        case .active:
            activeSetCard(proxy)
        case .sideSwitch:
            sideSwitchCard
        case .rest:
            VStack(spacing: 10) {
                restCard
                if canPress && !pinsRestActions { restActions.padding(.bottom, 4).id("rest-controls") }
            }
        case .review:
            finalSetReviewCard
        case .complete:
            completionCard
        }
    }

    private var warmupCard: some View {
        GlassCard(radius: 34, padding: 24) {
            VStack(spacing: 22) {
                Text(language.text("WARM-UP"))
                    .font(APEXFont.mono(12))
                    .tracking(2)
                    .foregroundStyle(APEXColor.secondaryInk)
                Text(language.text(warmupText))
                    .font(APEXFont.display(23, cap: 29))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                Text(clock(timerRemaining))
                    .font(APEXFont.mono(54))
                    .foregroundStyle(accent)
                    .contentTransition(.numericText())
                if canPress {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 8) {
                            Button {
                                press(.advance) { beginActiveSet() }
                            } label: {
                                Text(language.text("Skip"))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                            .accessibilityIdentifier("workout-skip-warmup")

                            Button {
                                press(paused ? .resume : .pause) { paused.toggle() }
                            } label: {
                                Text(language.text(paused ? "Resume" : "Pause"))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    } else {
                        HStack(spacing: 12) {
                            Button(language.text(paused ? "Resume" : "Pause")) { press(paused ? .resume : .pause) { paused.toggle() } }
                                .buttonStyle(.bordered)
                            Button(language.text("Skip")) { press(.advance) { beginActiveSet() } }
                                .buttonStyle(.borderedProminent)
                                .tint(accent)
                                .accessibilityIdentifier("workout-skip-warmup")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-phase-warmup")
    }

    private struct SetSkipButton: View {
        let title: String
        let proxy: ScrollViewProxy
        let skip: () -> Void
        @Environment(\.dynamicTypeSize) private var typeSize
        @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
        @State private var clearBounds: CGRect?
        private let id = "workout-skip-active-set"

        var body: some View {
            Group {
                if typeSize.isAccessibilitySize && !voiceOver {
                    Text(title)
                        .contentShape(Rectangle())
                        .onGeometryChange(for: CGRect?.self) { geometry in
                            guard let viewport = geometry.bounds(of: .scrollView) else { return nil }
                            let frame = geometry.frame(in: .scrollView)
                            guard CGRect(origin: .zero, size: viewport.size).contains(frame),
                                  frame.maxY + 24 <= viewport.height else { return nil }
                            return CGRect(origin: .zero, size: geometry.size)
                        } action: { clearBounds = $0 }
                        .onTapGesture { point in
                            // iOS can deliver touches from beyond the label, just above Done.
                            guard let clearBounds else {
                                proxy.scrollTo(id, anchor: .center)
                                return
                            }
                            if clearBounds.contains(point) { skip() }
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { skip() }
                        .id(id)
                } else {
                    Button(title, action: skip).buttonStyle(.plain)
                }
            }
            .foregroundStyle(APEXColor.secondaryInk)
            .accessibilityIdentifier(id)
        }
    }

    /// As large as its longest word allows, so that no exercise name breaks inside a word.
    private func wholeWords(_ text: String, size: CGFloat, smallest: CGFloat) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach([CGFloat.infinity, 54, 40, 30, 26, 20, 17].filter { $0 > smallest }, id: \.self) { cap in
                WholeWordText(text: text).font(APEXFont.display(min(size, cap), cap: cap))
            }
            WholeWordText(text: text).font(APEXFont.display(smallest, cap: smallest))
        }
    }

    private func activeSetCard(_ proxy: ScrollViewProxy) -> some View {
        let compact = dynamicTypeSize.isAccessibilitySize
        let setHeader = compact ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8)) : AnyLayout(HStackLayout())
        return GlassCard(radius: 34, padding: compact ? 16 : 22) {
            VStack(spacing: compact ? 10 : 17) {
                if let current {
                    // In a circuit the movement and its amount matter more than the name of the circuit.
                    let name = wholeWords(language.text(current.name), size: circuit == nil ? 32 : 24, smallest: 24)
                        .multilineTextAlignment(.center)
                    setHeader {
                        if let counter = setCounterLine(current) {
                            Text(counter)
                                .font(APEXFont.mono(12))
                                .tracking(2)
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                        if compact {
                            name.frame(maxWidth: .infinity)
                        } else {
                            Spacer()
                        }
                        /* "Skip set" is wrong on a stretch flow you hold once
                           and on a carry you walk once. The movement says what
                           its unit of work is called. */
                        SetSkipButton(title: language.format("Skip %@", setNoun(current)), proxy: proxy) {
                            if room != nil { skipMyRoomSet() } else if controlsSettled { endCurrentSet(skipped: true) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    if !compact { name }

                    if let getReady = roomLeadInLeft {
                        Text(language.format("Get ready · %d", getReady))
                            .font(APEXFont.mono(14, weight: .bold))
                            .foregroundStyle(accent)
                            .contentTransition(.numericText())
                    }

                    if let left = alternatingLeg.map({ $0.side == .left }) ?? setExecution.side.map({ $0 == .left }) {
                        // One row, so the choice costs a lunge set no height.
                        HStack(spacing: 12) {
                            Text(language.text(left ? "Left side" : "Right side"))
                                .font(APEXFont.body(15, weight: .bold))
                                .foregroundStyle(accent)
                                .accessibilityIdentifier("workout-current-side")
                            if room == nil, PlayerTimeline.canAlternateSides(current) {
                                Toggle(isOn: Binding(
                                    // What this set is doing: one restored from before the switch existed runs one leg at a time.
                                    get: { alternatingLeg != nil },
                                    // A set cannot change its leg order half way, so it starts over.
                                    set: { alternateLunges = $0; beginActiveSet() }
                                )) {
                                    Text(language.text("Alternate legs"))
                                        .font(APEXFont.body(14, weight: .semibold))
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                }
                                .tint(accent)
                                .accessibilityIdentifier("workout-leg-order")
                            }
                        }
                    }

                    if let artwork = GuidedArtwork.movement(current) {
                        GuidedArtworkView(
                            artwork: artwork, exercise: current, elapsed: repElapsed,
                            advancing: cadenceGate.allowsTick(paused: paused, foreground: scenePhase == .active) && roomLeadInLeft == nil,
                            inLeadIn: roomLeadInLeft != nil,
                            mediaMaxHeight: compact ? 108 : nil,
                            side: setExecution.side.flatMap { PlayerTimeline.Side(rawValue: $0.rawValue) },
                            strides: alternatingLeg == nil ? nil : PlayerTimeline.repTarget(current).map { $0 * 2 },
                            circuitStep: circuitStep
                        )
                        .id(current.id)
                        .frame(height: compact ? nil : 174)
                    }

                    VStack(spacing: compact ? 10 : 17) {
                        if let hold = timedSeconds(current) {
                            holdCountdown(hold)
                            Text(language.text("Remaining"))
                                .font(APEXFont.mono(13))
                                .foregroundStyle(APEXColor.secondaryInk)
                        } else if let circuit, let circuitStep {
                            // Close together, so "per side" stays above the buttons on the smallest phone.
                            VStack(spacing: 2) {
                                Text(circuit.steps[circuitStep].amount)
                                    .font(APEXFont.mono(56, cap: 72))
                                    .foregroundStyle(accent)
                                Text(circuit.dose(at: circuitStep, language: language))
                                    .font(APEXFont.mono(15, cap: 44))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                    .multilineTextAlignment(.center)
                            }
                        } else if !PlayerTimeline.usesAutomaticCadence(for: current) {
                            Text("\(actualReps)")
                                .font(APEXFont.mono(72))
                                .foregroundStyle(accent)
                            Text(language.format(
                                "%@ target · tap Done when completed",
                                language.text(CustomWorkoutBuilder.workLabel(for: current.repUnit))
                            ))
                                .font(APEXFont.mono(13))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .multilineTextAlignment(.center)
                        } else {
                            /* Auto-paced rep counter */
                            Text("\(alternatingLeg?.rep ?? actualReps)")
                                .font(APEXFont.mono(84))
                                .foregroundStyle(accent)
                                .contentTransition(.numericText())
                            if let target = targetReps(current) {
                                Text(language.format("of %d · counted for you", target))
                                    .font(APEXFont.mono(13))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            } else {
                                Text(language.text("to failure · tap done when you stop"))
                                    .font(APEXFont.mono(13))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                        }
                    }
                    .id("set-number")

                    if let line = tempoLine(current) {
                        Text(line)
                            .font(APEXFont.body(10, weight: .medium))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .task(id: [currentIndex, currentSet, circuitStep ?? 0]) {
            // On a small phone the number would lie behind the buttons. Where it is in sight nothing moves.
            guard !compact else { return }
            // Not quite the bottom, which leaves a few points of air above them.
            proxy.scrollTo("set-number", anchor: UnitPoint(x: 0.5, y: 0.98))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-phase-active")
    }

    private var sideSwitchCard: some View {
        GlassCard(radius: 34, padding: 22) {
            VStack(spacing: 18) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.title2)
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text(language.text("Right side"))
                    .font(APEXFont.display(28, cap: .infinity))
                    .multilineTextAlignment(.center)
                if let current {
                    Text(language.text(current.name))
                        .font(APEXFont.body(16, weight: .semibold, cap: 25))
                        .multilineTextAlignment(.center)
                }
                Text("\(timerRemaining)")
                    .font(APEXFont.mono(56))
                    .foregroundStyle(accent)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("workout-side-switch-countdown")
                if canPress {
                    StackingRow(spacing: 12) {
                        Button(language.text(paused ? "Resume" : "Pause")) { press(paused ? .resume : .pause) { paused.toggle() } }
                            .buttonStyle(.bordered)
                        Button(language.text("Continue")) { press(.advance) { beginActiveSet(continuingRightSide: true) } }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                            .accessibilityIdentifier("workout-continue-right-side")
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-phase-side-switch")
    }

    /// One row while its words fit, and one below the other where a word would break.
    private var restActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { restButtons }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) { restButtons }
            }
        }
    }

    @ViewBuilder
    private var restButtons: some View {
        if room != nil {
            Button(language.text(paused ? "Resume" : "Pause")) { press(paused ? .resume : .pause) {} }
                .buttonStyle(.bordered)
        }
        Button(language.text("+30s")) {
            press(.addTime(30)) {
                timerRemaining += 30
                timerTotal += 30
                persistDraft()
            }
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("workout-extend-rest")
        Button(language.text(room == nil ? "Continue" : "Next set")) { press(.advance) { advanceAfterRest() } }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(room == nil && !lastSetResolved)
            .accessibilityIdentifier("workout-skip-rest")
    }

    private var setHelp: some View {
        WorkoutSetHelp(message: language.text("Complete the required facts or mark this set skipped."))
    }

    private var skipSetActions: some View {
        HStack(spacing: 8) {
            Button(language.text("Mark set skipped")) { resolveLastSetAsSkipped() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("workout-mark-set-skipped")
            Spacer(minLength: 0)
            if !lastSetResolved { setHelp }
        }
    }

    private func countdownRing(_ progress: CGFloat, _ seconds: some View, diameter: CGFloat) -> some View {
        ZStack {
            Circle().stroke(APEXColor.ink.opacity(0.08), lineWidth: 12)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(accent.gradient, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
            seconds.fixedSize()
        }
        .frame(width: diameter, height: diameter)
    }

    /// 170 pt up to XXXL. The accessibility sizes outgrow that, so the ring widens with the number
    /// and, where the screen is too narrow for it, gives way to a bar.
    private func holdCountdown(_ hold: Double) -> some View {
        let left = max(0, hold - repElapsed)
        let progress = hold == 0 ? 0 : CGFloat(left / hold)
        let growth: CGFloat = hold >= 1000 ? 1.75 : hold >= 100 ? 1.35 : 1
        let diameter = dynamicTypeSize.isAccessibilitySize ? max(170, holdRingDiameter * growth) : 170
        func seconds(_ size: CGFloat) -> some View {
            Text("\(Int(left.rounded(.up)))")
                .font(APEXFont.mono(size))
                .foregroundStyle(accent)
                .contentTransition(.numericText())
        }
        return ViewThatFits(in: .horizontal) {
            countdownRing(progress, seconds(48), diameter: diameter)
            VStack {
                seconds(hold >= 1000 ? 36 : 48)
                ProgressView(value: progress).tint(accent).accessibilityHidden(true)
            }
        }
    }

    private var restCountdown: some View {
        let progress = timerTotal == 0 ? 0 : CGFloat(timerRemaining) / CGFloat(timerTotal)
        let diameter = restRingDiameter * (timerTotal >= 1000 ? 1.3 : 1)
        let seconds = Text("\(timerRemaining)")
            .font(APEXFont.mono(48))
            .foregroundStyle(accent)
            .contentTransition(.numericText())
            .accessibilityIdentifier("workout-rest-countdown")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                if let artwork = GuidedArtwork.waterBreak {
                    GuidedArtworkView(artwork: artwork)
                        .frame(minWidth: 64, idealWidth: 90, maxWidth: 170)
                        .frame(height: 124)
                }
                countdownRing(progress, seconds, diameter: diameter)
            }
            VStack {
                seconds
                ProgressView(value: progress).tint(accent).accessibilityHidden(true)
            }
        }
    }

    private var restCard: some View {
        GlassCard(radius: 34, padding: 22) {
            VStack(spacing: 18) {
                Text(language.text(restHeading))
                    .font(APEXFont.mono(12))
                    .tracking(2)
                    .foregroundStyle(APEXColor.secondaryInk)

                restCountdown

                if let lastIndex = setInputs.indices.last, !setInputs[lastIndex].skipped {
                    let last = setInputs[lastIndex]
                    let movement = MovementTiming.movement(
                        named: last.exerciseName,
                        movementID: last.movementID
                    )
                    let noun = movement?.setNoun ?? MovementTiming.fallbackNoun(
                        repUnit: exercises.first { $0.id == last.exerciseID }?.repUnit ?? ""
                    )
                    VStack(alignment: .leading, spacing: 13) {
                        Text(language.text("LOG THIS SET DURING THE BREAK"))
                            .font(APEXFont.mono(10))
                            .tracking(1.5)
                            .foregroundStyle(APEXColor.violet)
                        // The set these numbers belong to leads its form, with its own picture.
                        HStack(spacing: 12) {
                            if let exercise = exercises.first(where: { $0.id == last.exerciseID }),
                               let artwork = GuidedArtwork.movement(exercise) {
                                GuidedArtworkView(artwork: artwork, exercise: exercise)
                                    .frame(width: 64, height: 64)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                wholeWords(language.text(last.exerciseName), size: 23, smallest: 15)
                                // Beside the short line: next to the name it would take the width its size depends on.
                                HStack(spacing: 8) {
                                    Text("\(language.text(noun).capitalized) \(last.setNumber)")
                                        .font(APEXFont.body(14, weight: .bold))
                                        .foregroundStyle(APEXColor.secondaryInk)
                                    FinishedSetTick(tint: accent)
                                }
                                if let before = last.exerciseID.flatMap({ lastTime[$0]?[last.setNumber] }) {
                                    Text(language.format("Last time %@", ExerciseLogging.short(
                                        WorkoutReceipt.editInput(before), descriptor: ExerciseLogging.descriptor(for: last), language: language
                                    )))
                                        .font(APEXFont.body(13, weight: .semibold))
                                        .foregroundStyle(APEXColor.secondaryInk)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("workout-rest-logged-set")
                        ExerciseFactFieldsView(
                            descriptor: ExerciseLogging.descriptor(for: last),
                            values: guidedFactValues($setInputs, last), guided: true, weightStepKG: weightStep(last)
                        )
                        if !lastSetResolved { skipSetActions }
                    }
                    .padding(16)
                    .background(.white.opacity(0.54), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                }

                if let room { TrainTogetherRestLines(room: room, position: lastRoomStep?.position ?? 0) }

                if let next = nextWorkDescription {
                    Text(language.format("Next: %@", next))
                        .font(APEXFont.body(12, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("workout-rest-next")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-phase-rest")
    }

    private var finalSetReviewCard: some View {
        GlassCard(radius: 34, padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(language.text("REVIEW FINAL SET"))
                        .font(APEXFont.mono(10, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(APEXColor.violet)
                    if setInputs.last?.skipped == false {
                        Spacer(minLength: 0)
                        FinishedSetTick(tint: accent)
                    }
                }
                if let lastIndex = setInputs.indices.last {
                    let last = setInputs[lastIndex]
                    wholeWords(language.format(
                        "%@ · SET %d",
                        language.text(last.exerciseName),
                        last.setNumber
                    ), size: 21, smallest: 21)
                    if last.skipped {
                        Text(language.text("This set is explicitly skipped and will store no measurements."))
                            .font(APEXFont.body(11, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    } else {
                        ExerciseFactFieldsView(
                            descriptor: ExerciseLogging.descriptor(for: last),
                            values: guidedFactValues($setInputs, last), guided: true, weightStepKG: weightStep(last)
                        )
                        skipSetActions
                    }
                    Button(language.text("Finish review")) {
                        guard lastSetResolved else { return }
                        phase = .complete
                    }
                    .buttonStyle(APEXPrimaryButtonStyle(color: accent))
                    .disabled(!lastSetResolved)
                    .accessibilityIdentifier("workout-finish-set-review")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-phase-review")
    }

    private var completionCard: some View {
        GlassCard(radius: 34, padding: 24) {
            VStack(spacing: 18) {
                Text(language.text(exercises.isEmpty ? (warmupOnly?.title ?? "Rest") : "Check and save"))
                    .font(APEXFont.display(31))
                    .multilineTextAlignment(.center)
                if !exercises.isEmpty || warmupOnly != nil {
                    Text(completionSummary)
                        .font(APEXFont.body(13, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                completionReview
                Button {
                    if exercises.isEmpty && setInputs.isEmpty && warmupOnly == nil {
                        clearDraft()
                        stopWatchSession()
                        dismiss()
                    } else {
                        finishWorkout()
                    }
                } label: {
                    if isSaving {
                        HStack {
                            ProgressView().tint(.white)
                            Text(language.text("Saving…"))
                        }
                    } else {
                        Label(language.text(exercises.isEmpty && setInputs.isEmpty && warmupOnly == nil ? "Done" : "Save workout"), systemImage: "checkmark")
                    }
                }
                .buttonStyle(APEXPrimaryButtonStyle(color: accent))
                .disabled(isSaving)
                .accessibilityIdentifier("workout-save")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-phase-complete")
    }

    private var completionReview: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(completionReviewInputs.indices, id: \.self) { index in
                if !reviewedCompletionRows.contains(index) {
                    let input = completionReviewInputs[index]
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(language.format("%@ · %@ %d", language.text(input.exerciseName), language.text("Set"), input.setNumber))
                                .font(APEXFont.body(15, weight: .bold))
                            Spacer(minLength: 0)
                            setHelp
                        }
                        ExerciseFactFieldsView(
                            descriptor: ExerciseLogging.descriptor(for: input),
                            values: guidedFactValues($completionReviewInputs, input), guided: true, weightStepKG: weightStep(input)
                        )
                        HStack {
                            Button(language.text("Mark set skipped")) { commitCompletionReview(index, skipped: true) }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("workout-completion-skip-\(index)")
                            Button(language.text("Save")) { commitCompletionReview(index, skipped: false) }
                                .buttonStyle(.borderedProminent)
                                .disabled(!ExerciseLogging.isResolved(input))
                                .accessibilityIdentifier("workout-completion-confirm-\(index)")
                        }
                    }
                    .padding(14)
                    .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                    // The list is rebuilt when rows are saved: a field being typed in must not pass to the next set.
                    .id(TrackedWorkout.setKey(for: input))
                }
            }
        }
    }

    private func commitCompletionReview(_ index: Int, skipped: Bool) {
        guard completionReviewInputs.indices.contains(index) else { return }
        let input = skipped
            ? ExerciseLogging.resolvingAsSkipped(completionReviewInputs[index])
            : completionReviewInputs[index].normalizedForPersistence()
        guard ExerciseLogging.isResolved(input) else { return }
        if let existing = setInputs.firstIndex(where: {
            $0.exerciseID == input.exerciseID && $0.setNumber == input.setNumber
        }) {
            setInputs[existing] = input
        } else {
            setInputs.append(input)
        }
        reviewedCompletionRows.insert(index)
        persistDraft()
    }

    /// Sets recorded out of sets planned: nothing before the first set is in, everything once the last one is.
    private var progressFraction: CGFloat {
        let total = max(1, exercises.reduce(0) { $0 + max(1, $1.sets) })
        return min(1, CGFloat(setInputs.count) / CGFloat(total))
    }

    private var suggestedWeight: Double {
        current.map { suggestedWeight(for: $0, set: currentSet) } ?? 0
    }

    private func suggestedWeight(for exercise: Exercise, set: Int) -> Double {
        Self.startingWeight(for: exercise, set: set, recorded: setInputs, last: lastTime[exercise.id] ?? [:])
    }

    /// A locked phone pauses the set and silences the rest cues, so a running workout keeps the screen on.
    static func keepsScreenOn(finished: Bool, paused: Bool) -> Bool { !finished && !paused }

    private func syncScreenLock() {
        UIApplication.shared.isIdleTimerDisabled = Self.keepsScreenOn(finished: phase == .complete, paused: paused)
    }

    /// The load a set starts with: that of the same set last time. A weight changed in this workout goes on to its
    /// later sets instead, as on the tracked page.
    static func startingWeight(
        for exercise: Exercise, set: Int, recorded: [WorkoutSetInput], last: [Int: WorkoutLog]
    ) -> Double {
        var changed: Double?
        for done in recorded where done.exerciseID == exercise.id && !done.skipped {
            // Saved with no load is a change too: zero, not what history suggests.
            let load = done.weightKG ?? 0
            if load != changed ?? LastTime.weight(ofSet: done.setNumber, in: last) ?? 0 { changed = load }
        }
        return changed ?? LastTime.weight(ofSet: set, in: last) ?? 0
    }

    private func weightStep(_ input: WorkoutSetInput) -> Double {
        exercises.first { $0.id == input.exerciseID }?.incrementKG ?? 0
    }

    private var restHeading: String {
        switch currentBreakPlan?.kind {
        case .groupTransition: "NEXT IN GROUP"
        case .groupRecovery: "REST AFTER ROUND"
        default: "REST"
        }
    }

    private var nextWorkDescription: String? {
        guard let nextWorkPosition else { return nil }
        let next = exercises[nextWorkPosition.exerciseIndex]
        if let label = nextWorkPosition.groupLabel {
            return "\(label) · \(language.text(next.name)) · \(language.text("Round")) \(nextWorkPosition.setNumber)"
        }
        return language.text(next.name)
    }

    private func progressPill(
        label: String,
        selected: Bool,
        complete: Bool,
        accessibilityName: String,
        tap: @escaping () -> Void
    ) -> some View {
        Button(action: tap) {
            Text(label)
                .font(APEXFont.mono(10))
                .foregroundStyle(selected ? .white : complete ? accent : APEXColor.secondaryInk)
                .frame(minWidth: 38, minHeight: 38)
                .background(selected ? accent : complete ? accent.opacity(0.12) : .white.opacity(0.55), in: Circle())
                .overlay(Circle().stroke(complete ? accent.opacity(0.3) : APEXColor.ink.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityName)
        .accessibilityHint(language.text("Go to this part of the session"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func stopWatchSession() {
        watchWorkoutStartTask?.cancel()
        watchWorkoutStartTask = nil
        if let operation = watchWorkoutOperation,
           let launchID = watchWorkoutLaunchID {
            session.stopWatchWorkout(launchID: launchID, operation: operation)
        }
        watchWorkoutOperation = nil
        watchWorkoutLaunchID = nil
    }

    private func initializePlayer() {
        guard !didInitialize else { return }
        didInitialize = true
        let now = Date()
        lastClockTick = now
        if let ownerID = workoutOwnerID {
            for exercise in exercises {
                lastTime[exercise.id] = LastTime.sets(
                    for: exercise, ownerID: ownerID, through: date,
                    sessions: session.data.workoutSessions, logs: session.data.workoutLogs
                )
            }
        }
        currentWeight = suggestedWeight

        if room != nil {
            // Only this person's own sets come back; the room says where it is.
            let restored = workoutOwnerID.flatMap { ownerID in
                PlayerTimeline.DraftStore.load(
                    userID: ownerID, dayID: day.id, date: date, lite: lite, exerciseIDs: exercises.map(\.id)
                )
            }.map { restore($0, now: now) } ?? false
            if !restored { startedAt = now }
            publishRoomPresence()
            return
        }

        if let ownerID = workoutOwnerID,
           let draft = PlayerTimeline.DraftStore.load(
                userID: ownerID,
                dayID: day.id,
                date: date,
                lite: lite,
                exerciseIDs: exercises.map(\.id)
           ),
           restore(draft, now: now) {
            return
        }

        startedAt = now
        if PlayerTimeline.warmupCountdownSeconds(
            text: warmupText,
            duration: warmupDuration
        ) != nil {
            WorkoutAudioCoach.shared.speak([.line("cue.warmup", fallback: language.text("Warm-up started"))], enabled: voiceOn)
        } else {
            beginActiveSet()
        }
        persistDraft()
    }

    @discardableResult
    private func restore(_ draft: PlayerTimeline.SessionDraft, now: Date) -> Bool {
        guard let restoredPhase = WorkoutPlayerPhase(rawValue: draft.phase),
              PlayerTimeline.WarmupOnly.canRestore(phase: draft.phase, index: draft.currentIndex, set: draft.currentSet, exercises: exercises) else {
            return false
        }
        if let oldLaunchID = draft.watchLaunchID, let operation = session.accountOperationLease() {
            // The interrupted player alone owns this Watch handoff. Ignore independently started workouts.
            session.stopWatchWorkout(launchID: oldLaunchID, operation: operation)
        }
        phase = restoredPhase
        currentIndex = draft.currentIndex
        currentSet = draft.currentSet
        actualReps = max(0, draft.actualReps)
        currentWeight = draft.currentWeight.isFinite ? draft.currentWeight : 0
        timerRemaining = max(0, draft.timerRemaining)
        timerTotal = max(0, draft.timerTotal)
        paused = draft.paused
        setInputs = draft.setInputs
        startedAt = draft.startedAt
        performedFinish = ExternalWorkoutImport.parseTimestamp(draft.performedFinish)
        repElapsed = max(0, draft.repElapsed.isFinite ? draft.repElapsed : 0)
        announcedRep = max(0, draft.announcedRep)
        setExecution = draft.setExecution ?? GuidedSetExecution(perSide: current.map(PlayerTimeline.usesSides) ?? false)

        reconcileTimers(persistedAt: draft.persistedAt, now: now)
        lastDraftSave = now
        return true
    }

    /// What the lock screen says now. Nothing in a shared room: its clock goes on where this phone cannot follow asleep.
    private var lockScreen: WorkoutActivity.ContentState? {
        guard room == nil, phase != .complete, !session.isDeveloperSandbox else { return nil }
        let coming = phase == .rest ? nextWorkPosition : nil
        let over = language.text("Rest over.").uppercased(with: language.language.locale)
        let exercise = coming.map { exercises[$0.exerciseIndex] } ?? current
        var state = WorkoutActivity.ContentState(exercise: language.text(exercise?.name ?? "Warm-up"))
        if phase != .warmup, let exercise {
            state.detail = coming.map { setCounterLine(exercise, set: $0.setNumber, label: $0.groupLabel) } ?? setCounterLine(exercise)
        }
        switch phase {
        case .warmup: state.heading = exercise == nil ? nil : language.text("WARM-UP")
        case .rest: state.heading = timerRemaining > 0 ? language.text(restHeading) : over
        case .sideSwitch: state.heading = language.text("Right side").uppercased(with: language.language.locale)
        case .review: state.heading = language.text("REVIEW FINAL SET")
        case .active, .complete: break
        }
        state.isPaused = paused
        if paused { state.heading = language.text("PAUSED") }
        guard [.warmup, .rest, .sideSwitch].contains(phase), timerRemaining > 0 else { return state }
        if paused {
            state.standing = timerRemaining
        } else {
            // The second that is running has already lost `subSecond` of itself at the last tick.
            let end = lastClockTick.addingTimeInterval(Double(timerRemaining) - subSecond)
            state.countdown = end.addingTimeInterval(-Double(max(1, timerTotal))) ... end
            state.over = phase == .rest ? over : nil
        }
        return state
    }

    private func persistDraft(persistedAt: Date = .now) {
        guard didInitialize, !draftCleared, let ownerID = workoutOwnerID else { return }
        WorkoutLockScreen.shared.show(lockScreen, asleep: scenePhase == .background)
        PlayerTimeline.DraftStore.save(
            PlayerTimeline.SessionDraft(
                userID: ownerID,
                dayID: day.id,
                date: date,
                lite: lite,
                exerciseIDs: exercises.map(\.id),
                phase: phase.rawValue,
                currentIndex: currentIndex,
                currentSet: currentSet,
                actualReps: actualReps,
                currentWeight: currentWeight,
                timerRemaining: timerRemaining,
                timerTotal: timerTotal,
                paused: paused,
                setInputs: setInputs,
                startedAt: startedAt,
                repElapsed: repElapsed,
                announcedRep: announcedRep,
                persistedAt: persistedAt.ISO8601Format(),
                setExecution: setExecution,
                performedFinish: performedFinish?.ISO8601Format(),
                watchLaunchID: watchWorkoutLaunchID
            )
        )
        lastDraftSave = .now
    }

    private func persistDraftIfNeeded(at now: Date) {
        guard now.timeIntervalSince(lastDraftSave) >= 5 else { return }
        persistDraft(persistedAt: now)
    }

    private func clearDraft() {
        guard let ownerID = workoutOwnerID else { return }
        draftCleared = true
        WorkoutLockScreen.shared.show(nil)
        PlayerTimeline.DraftStore.clear(
            userID: ownerID,
            dayID: day.id,
            date: date,
            lite: lite
        )
    }

    private func handleScenePhase(_ next: ScenePhase) {
        guard didInitialize else { return }
        let now = Date()
        // A room never pauses for one phone; coming back reads where it is now.
        if let room {
            if next == .active {
                lastClockTick = now
                Task { await room.refresh() }
            }
            persistDraft()
            return
        }
        if next == .active {
            if suspendedAt != nil {
                // From the last tick, to the fraction of a second: the lock screen went on from there.
                let fraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
                let since = lastClockTick.addingTimeInterval(-subSecond).ISO8601Format(fraction)
                if !paused, let start = ExternalWorkoutImport.parseTimestamp(since) {
                    subSecond = max(0, now.timeIntervalSince(start)).truncatingRemainder(dividingBy: 1)
                }
                reconcileTimers(persistedAt: since, now: now)
                self.suspendedAt = nil
            }
            lastClockTick = now
            persistDraft()
            return
        }

        if suspendedAt == nil { suspendedAt = now }
        cancelAnnouncement()
        if phase == .active { paused = true }
        persistDraft(persistedAt: suspendedAt ?? now)
    }

    private func reconcileTimers(persistedAt: String, now: Date) {
        let priorRemaining = timerRemaining
        let reconciled = PlayerTimeline.reconcileCountdown(
            block: reconciliationBlock, remaining: priorRemaining,
            paused: paused, persistedAt: persistedAt, now: now
        )
        timerRemaining = reconciled.remaining
        paused = reconciled.paused
        if phase == .warmup, exercises.isEmpty, !paused, timerRemaining == 0,
           let resumedFrom = ExternalWorkoutImport.parseTimestamp(persistedAt) {
            performedFinish = min(now, resumedFrom.addingTimeInterval(TimeInterval(priorRemaining)))
        }
        resolveExpiredCountdown()
    }

    private func resolveExpiredCountdown() {
        guard timerRemaining == 0, !paused else { return }
        if phase == .warmup {
            beginActiveSet()
        } else if phase == .sideSwitch {
            beginActiveSet(continuingRightSide: true)
        } else if phase == .rest, lastSetResolved, !keyboardUp {
            // The break never ends under someone still typing the set's numbers.
            advanceAfterRest()
        }
    }

    private func tick() {
        guard didInitialize, scenePhase == .active else { return }
        if let room {
            roomTick(room)
            return
        }
        let now = Date()
        let wallDelta = max(0, now.timeIntervalSince(lastClockTick))
        lastClockTick = now
        defer { persistDraftIfNeeded(at: now) }
        guard !paused else { return }
        switch phase {
        case .active:
            if cadenceGate.allowsTick(paused: paused, foreground: scenePhase == .active) {
                cadenceTick(delta: min(wallDelta, 0.25))
            }
        case .warmup, .rest, .sideSwitch:
            guard timerRemaining > 0 else {
                resolveExpiredCountdown()
                return
            }
            subSecond += wallDelta
            let wholeSeconds = Int(subSecond)
            guard wholeSeconds > 0 else { return }
            subSecond -= Double(wholeSeconds)
            let previous = timerRemaining
            timerRemaining = max(0, timerRemaining - wholeSeconds)
            if previous > 30, timerRemaining <= 30 {
                    WorkoutAudioCoach.shared.speak([.line("cue.thirty", fallback: language.text("30 seconds"))], enabled: voiceOn)
            }
            resolveExpiredCountdown()
        case .review, .complete:
            break
        }
    }

    /* The friction killer: reps announce themselves on the prescribed tempo
       and the set advances on its own when the target is reached. */
    private func cadenceTick(delta: Double) {
        guard let current else { return }
        repElapsed += max(0, delta)

        if let hold = timedSeconds(current) {
            // Counted as it goes, so a hold ended early keeps the seconds it lasted.
            actualReps = Int(min(hold, repElapsed))
            if repElapsed >= hold {
                endCurrentSet(skipped: false, ranOut: true)
            }
            return
        }

        guard PlayerTimeline.usesAutomaticCadence(for: current) else { return }

        let alternating = alternatingLeg != nil
        if let rep = PlayerTimeline.countedRep(after: repElapsed, for: current, alternating: alternating), rep != announcedRep {
            announcedRep = rep
            if alternating {
                let leg = PlayerTimeline.alternatingLeg(stride: rep)
                actualReps = leg.done
                // The number is called once for the pair, as the left leg starts it.
                announceRep(leg.rep, target: targetReps(current), spoken: leg.side == .left)
            } else {
                actualReps = rep
                announceRep(rep, target: targetReps(current))
            }
        }
        if let seconds = PlayerTimeline.countedSetSeconds(current, alternating: alternating), repElapsed >= seconds {
            endCurrentSet(skipped: false, ranOut: true)
        }
    }

    /// Legs swap every rep in the set on screen. A shared room keeps everyone on the same leg, so it never does.
    private func alternatesLegs(_ exercise: Exercise) -> Bool {
        room == nil && alternateLunges && PlayerTimeline.canAlternateSides(exercise)
    }

    /// A set that began one leg at a time finishes that way, so only a set with no side of its own alternates.
    private var alternatingLeg: (side: PlayerTimeline.Side, rep: Int, done: Int)? {
        guard setExecution.side == nil, let current, alternatesLegs(current) else { return nil }
        return PlayerTimeline.alternatingLeg(stride: announcedRep)
    }

    private func announceRep(_ rep: Int, target: Int?, spoken: Bool = true) {
        if ticksOn {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            WorkoutAudioCoach.shared.tick()
        }
        if voiceOn, spoken {
            // The last two reps of a set are called with more push.
            let push = target.map { $0 >= 4 && rep >= $0 - 1 } ?? false
            WorkoutAudioCoach.shared.speak([.line(push ? "count.\(rep).push" : "count.\(rep)", fallback: "\(rep)")], enabled: true)
        }
    }


    private func cancelAnnouncement() {
        announcementFallback?.cancel()
        announcementFallback = nil
        cadenceGate.cancel()
        WorkoutAudioCoach.shared.stop()
    }

    private func releaseAnnouncement(_ token: UUID) {
        guard cadenceGate.finish(token) else { return }
        announcementFallback?.cancel()
        announcementFallback = nil
        // Time spent hearing the instruction is not exercise time.
        repElapsed = 0
        lastClockTick = .now
    }

    private func beginActiveSet(continuingRightSide: Bool = false) {
        guard let exercise = current else {
            phase = .complete
            if warmupOnly != nil, performedFinish == nil { performedFinish = .now }
            persistDraft()
            return
        }
        cancelAnnouncement()
        performedFinish = nil
        if continuingRightSide {
            setExecution.beginRightSide()
        } else {
            setExecution = GuidedSetExecution(perSide: PlayerTimeline.usesSides(exercise) && !alternatesLegs(exercise))
        }
        paused = false
        actualReps = timedSeconds(exercise) == nil && !PlayerTimeline.usesAutomaticCadence(for: exercise)
            ? (targetReps(exercise) ?? 0)
            : 0
        repElapsed = 0
        announcedRep = 0
        if !continuingRightSide { currentWeight = suggestedWeight }
        phase = .active
        lastClockTick = .now
        persistDraft()
        var parts = setIntroduction(exercise, groupLabel: currentWorkPosition?.groupLabel, setNumber: currentSet)
        if voiceOn, !continuingRightSide,
           let kind = BoostKind.forSet(currentSet, of: exercise.sets, firstOfWorkout: currentWorkOffset == 0, lastOfWorkout: nextWorkPosition == nil),
           let boost = VoicePart.boost(kind) {
            parts.append(boost)
        }
        let token = cadenceGate.begin(voiceEnabled: voiceOn)
        WorkoutAudioCoach.shared.speak(parts, enabled: voiceOn) {
            if let token { releaseAnnouncement(token) }
        }
        if let token {
            // Mirrors the web's bounded speech fail-safe, without starting
            // repetitions while a functioning voice is giving instructions.
            // The first line also waits for the sound to start.
            let expected = 2_000 + WorkoutAudioCoach.expectedMilliseconds(parts)
            let milliseconds = min(20_000, max(2_500, expected))
            announcementFallback = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(milliseconds)) }
                catch { return }
                releaseAnnouncement(token)
            }
        }
    }

    /// What the coach says as a set starts: group, exercise, set count, side.
    private func setIntroduction(_ exercise: Exercise, groupLabel: String?, setNumber: Int) -> [VoicePart] {
        let noun = groupLabel == nil
            ? MovementTiming.setNoun(of: exercise.name, repUnit: exercise.repUnit)
            : "round"
        let setText = groupLabel == nil
            ? "\(language.text(noun).capitalized) \(setNumber) \(language.text("of")) \(exercise.sets)."
            : "\(language.text("Round")) \(setNumber) \(language.text("of")) \(exercise.sets)."
        var parts: [VoicePart] = []
        if let groupLabel { parts.append(.line("group.\(groupLabel)", fallback: groupLabel)) }
        parts.append(.exercise(spoken: language.text(exercise.name)))
        parts.append(.line("set.\(noun).\(setNumber).\(exercise.sets)", fallback: setText))
        if let side = setExecution.side {
            parts.append(side == .left ? .line("cue.left", fallback: language.text("Left side"))
                : .line("cue.right", fallback: language.text("Right side")))
        }
        if let circuit, let circuitStep { parts.append(.exercise(spoken: language.text(circuit.steps[circuitStep].name))) }
        return parts
    }

    private func endCurrentSet(skipped: Bool, ranOut: Bool = false) {
        guard phase == .active, let current else { return }
        cancelAnnouncement()
        let measuredWork: Int
        let recordSkipped: Bool
        switch setExecution.finish(work: actualReps, skipped: skipped) {
        case .switchSide:
            let movement = MovementTiming.movement(named: current.name, movementID: current.movementID)
            timerRemaining = MovementTiming.sideSwitchSeconds(for: movement)
            timerTotal = timerRemaining
            subSecond = 0
            lastClockTick = .now
            paused = false
            phase = .sideSwitch
            persistDraft()
            WorkoutAudioCoach.shared.speak([.line("cue.right", fallback: language.text("Right side"))], enabled: voiceOn)
            return
        case .record(let work, let skipped):
            measuredWork = work
            recordSkipped = skipped
        }
        let input = GuidedWorkout.setInput(
            for: current,
            setNumber: currentSet,
            measuredWork: measuredWork,
            signedLoadKG: currentWeight,
            skipped: recordSkipped
        )
        setInputs = GuidedWorkout.recording(input, pressedDone: !ranOut, in: setInputs)
        if !recordSkipped { finishedSets += 1 }

        let finalSet = nextWorkPosition == nil
        subSecond = 0
        if finalSet {
            performedFinish = .now
            phase = .review
            persistDraft()
            WorkoutAudioCoach.shared.speak([.line("cue.review", fallback: language.text("Review the final set"))], enabled: voiceOn)
        } else {
            let rest = currentBreakPlan
            timerRemaining = PlayerTimeline.restCountdownSeconds(
                rest,
                fallback: current.restSeconds
            )
            timerTotal = timerRemaining
            paused = false
            phase = .rest
            persistDraft()
            if timerRemaining == 0, lastSetResolved {
                advanceAfterRest()
            } else {
                WorkoutAudioCoach.shared.speak([.line("cue.rest", fallback: language.text("Rest"))], enabled: voiceOn)
            }
        }
    }

    private func advanceAfterRest() {
        guard current != nil else {
            phase = .complete
            return
        }
        guard let next = nextWorkPosition else {
            phase = .complete
            return
        }
        currentIndex = next.exerciseIndex
        currentSet = next.setNumber
        beginActiveSet()
    }

    private var lastSetResolved: Bool {
        guard let last = setInputs.last else { return false }
        return ExerciseLogging.isResolved(last)
    }

    private var canSaveWorkout: Bool {
        warmupOnly != nil || !setInputs.isEmpty && PlayerTimeline.completionReviewInputs(
            exercises: exercises, recorded: setInputs
        ).isEmpty
    }

    private func resolveLastSetAsSkipped() {
        guard let lastIndex = setInputs.indices.last else { return }
        setInputs[lastIndex] = ExerciseLogging.resolvingAsSkipped(setInputs[lastIndex])
        persistDraft()
    }

    /// The number fields of one set, found by exercise and set number on every read and write. A field
    /// still commits after its set is gone (a pill tapped while typing); bound by position, that crashed.
    private func guidedFactValues(
        _ inputs: Binding<[WorkoutSetInput]>, _ row: WorkoutSetInput
    ) -> Binding<ExerciseFactValues> {
        func index() -> Int? {
            inputs.wrappedValue.firstIndex { $0.exerciseID == row.exerciseID && $0.setNumber == row.setNumber }
        }
        return Binding(
            get: { (index().map { inputs.wrappedValue[$0] } ?? row).facts },
            set: { values in
                guard let index = index() else { return }
                var input = inputs.wrappedValue[index]
                input.facts = values
                inputs.wrappedValue[index] = input
            }
        )
    }

    /* The session used to save and vanish. Showing the receipt is the only
       moment the work reported during the workout is handed back. */
    private func finishWorkout() {
        guard !isSaving else { return }
        // Numbers typed into a missed set's row count without its own Save: they are on the screen.
        for index in completionReviewInputs.indices
        where !reviewedCompletionRows.contains(index) && GuidedWorkout.savesWithTheWorkout(completionReviewInputs[index]) {
            commitCompletionReview(index, skipped: false)
        }
        guard canSaveWorkout else {
            let pending = completionReviewInputs.enumerated().compactMap { index, input in
                reviewedCompletionRows.contains(index) ? nil : input
            }
            completionReviewInputs = PlayerTimeline.completionReviewInputs(exercises: exercises, recorded: setInputs).map { missing in
                pending.first {
                    $0.exerciseID == missing.exerciseID && $0.setNumber == missing.setNumber
                } ?? missing
            }
            reviewedCompletionRows = []
            persistDraft()
            if completionReviewInputs.isEmpty { completionError = true }
            return
        }
        guard let operation = session.accountOperationLease() else {
            persistDraft()
            completionError = true
            return
        }
        persistDraft()
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let finished = try await session.countingTheDay {
                    try await session.completeWorkout(
                        day: day,
                        setInputs: setInputs,
                        lite: lite,
                        startedAt: startedAt,
                        finishedAt: performedFinish,
                        qualityScore: PlayerTimeline.completionQuality(exercises: exercises, recorded: setInputs),
                        warmupOnly: warmupOnly,
                        completionDate: date,
                        operation: operation
                    )
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                if let finished {
                    let earned = session.moment(after: finished, operation: operation)
                    clearDraft()
                    stopWatchSession()
                    let moment = await session.openReceipt(of: finished, with: earned, operation: operation, in: $completedSession)
                    // A big moment has a sound of its own. Closed already, the receipt needs no word any more.
                    if completedSession != nil, moment?.isBig != true, setInputs.contains(where: { !$0.skipped }) {
                        let praise = voiceOn ? VoicePart.boost(.done) : nil
                        WorkoutAudioCoach.shared.speak([.line("cue.complete", fallback: language.text("Session complete"))] + [praise].compactMap { $0 },
                                                       enabled: voiceOn)
                    }
                } else {
                    completionError = true
                }
            } catch is CancellationError {
                if session.accountOperationIsCurrent(operation) { completionError = true }
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                completionError = true
            }
        }
    }

    private func clock(_ seconds: Int) -> String {
        String(format: "%02d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
    }

    // MARK: - Train together

    private var canPress: Bool { room?.canControl ?? true }

    private var controlsSettled: Bool { ProcessInfo.processInfo.systemUptime - controlsChangedAt > 0.6 }

    private func press(_ action: TrainTogether.Action, otherwise solo: () -> Void) {
        switch action {
        case .advance, .addTime:
            // Done, Next and the buttons of the rest share one place: a double tap must not press the one that follows.
            guard controlsSettled else { return }
            // The screen follows a shared workout with the next tick. A tap is meant for the step it shows.
            if let room, let shown = lastRoomStep, !room.step().isSameStep(as: shown) { return }
        default: break
        }
        if let room { room.send(action) } else { solo() }
    }

    private var roomLeadInLeft: Int? {
        guard let room, let step = lastRoomStep, step.phase == .work else { return nil }
        let left = room.timeline.leadIn(step.side) - step.elapsed
        return left > 0 ? Int(left.rounded(.up)) : nil
    }

    /// Shows where the room is. A set this phone saw end is recorded in its own
    /// person's list, just as the solo player records it.
    private func roomTick(_ room: TrainTogetherRoom) {
        let now = Date()
        lastClockTick = now
        defer { persistDraftIfNeeded(at: now) }
        if room.ended {
            finishEndedRoom(room)
            return
        }
        // The final review and the save are each person's own.
        guard phase != .review, phase != .complete else { return }
        let step = room.step()
        let previous = lastRoomStep
        lastRoomStep = step
        // The lobby is drawn from the room itself; nothing moves until Start.
        guard step.phase != .lobby else { return }
        let changed = previous.map { !$0.isSameStep(as: step) } ?? true
        if changed, let previous {
            for (offset, passed) in room.timeline.workPassed(from: previous, to: step).enumerated() {
                closeRoomWork(position: passed.position, side: passed.side, room: room,
                              lastSeen: offset == 0 && previous.phase == .work ? previous : nil)
            }
        }
        // The same round, opened again after the app was closed, goes on with its movement.
        let reopened = previous == nil && phase == .active && currentWorkOffset == step.position
            && setExecution.side?.rawValue == step.side?.rawValue
        if workSequence.indices.contains(step.position) {
            currentIndex = workSequence[step.position].exerciseIndex
            currentSet = workSequence[step.position].setNumber
        }
        let remainingBefore = timerRemaining
        paused = step.paused
        timerTotal = Int((step.duration ?? 0).rounded())
        timerRemaining = Int((step.remaining ?? 0).rounded(.up))
        if changed, previous?.phase == .lobby { startedAt = now }
        switch step.phase {
        case .lobby:
            break
        case .warmup:
            if changed { WorkoutAudioCoach.shared.speak([.line("cue.warmup", fallback: language.text("Warm-up started"))], enabled: voiceOn) }
            phase = .warmup
        case .work:
            if changed { enterRoomWork(step, circuitStep: reopened ? setExecution.circuitStep : nil) }
            phase = .active
            guard let current else { break }
            repElapsed = max(0, step.elapsed - room.timeline.leadIn(step.side))
            if timedSeconds(current) != nil || PlayerTimeline.usesAutomaticCadence(for: current) {
                let reps = room.timeline.counted(at: step.position, side: step.side, elapsed: step.elapsed).reps
                if PlayerTimeline.usesAutomaticCadence(for: current), reps > announcedRep, !step.paused {
                    announcedRep = reps
                    announceRep(reps, target: targetReps(current))
                }
                actualReps = reps
            }
        case .sideSwitch:
            if changed { WorkoutAudioCoach.shared.speak([.line("cue.right", fallback: language.text("Right side"))], enabled: voiceOn) }
            phase = .sideSwitch
        case .rest:
            if changed {
                WorkoutAudioCoach.shared.speak([.line("cue.rest", fallback: language.text("Rest"))], enabled: voiceOn)
            } else if remainingBefore > 30, timerRemaining <= 30 {
                WorkoutAudioCoach.shared.speak([.line("cue.thirty", fallback: language.text("30 seconds"))], enabled: voiceOn)
            }
            phase = .rest
        case .review:
            performedFinish = performedFinish ?? .now
            phase = setInputs.isEmpty ? .complete : .review
            WorkoutAudioCoach.shared.speak([.line("cue.review", fallback: language.text("Review the final set"))], enabled: voiceOn)
        }
    }

    private func enterRoomWork(_ step: TrainTogether.Step, circuitStep: Int?) {
        cancelAnnouncement()
        guard workSequence.indices.contains(step.position) else { return }
        let position = workSequence[step.position]
        let exercise = exercises[position.exerciseIndex]
        if step.side == .right {
            setExecution.beginRightSide()
        } else {
            setExecution = GuidedSetExecution(perSide: step.side != nil)
            currentWeight = suggestedWeight
        }
        setExecution.circuitStep = circuitStep
        actualReps = timedSeconds(exercise) == nil && !PlayerTimeline.usesAutomaticCadence(for: exercise)
            ? (targetReps(exercise) ?? 0)
            : 0
        repElapsed = 0
        announcedRep = 0
        performedFinish = nil
        // The fixed lead-in, not the speech, starts the reps, so every phone counts together.
        WorkoutAudioCoach.shared.speak(
            setIntroduction(exercise, groupLabel: position.groupLabel, setNumber: position.setNumber),
            enabled: voiceOn
        )
    }

    /// Records one set the room finished. `lastSeen` is the step this phone was
    /// showing; a set it slept through ran its full course.
    private func closeRoomWork(position index: Int, side: TrainTogether.Side?, room: TrainTogetherRoom, lastSeen: TrainTogether.Step?) {
        guard workSequence.indices.contains(index) else { return }
        let position = workSequence[index]
        let exercise = exercises[position.exerciseIndex]
        if lastSeen == nil {
            if side == .right {
                setExecution.beginRightSide()
            } else {
                setExecution = GuidedSetExecution(perSide: side != nil)
                currentWeight = suggestedWeight(for: exercise, set: position.setNumber)
            }
        }
        let fullCourse = room.timeline.duration(.work, index, side, extra: 0)
        // A set that ran its course counts every rep; one ended by a press counts what was shown.
        let elapsed: TimeInterval = lastSeen.map { step in
            let ranOut = step.duration.map { step.start.addingTimeInterval($0) <= room.serverNow } ?? false
            return ranOut ? (step.duration ?? step.elapsed) : step.elapsed
        } ?? fullCourse ?? 0
        let measured = room.timeline.counted(at: index, side: side, elapsed: elapsed).reps
        guard case let .record(work, skipped) = setExecution.finish(work: measured, skipped: false),
              !setInputs.contains(where: { $0.exerciseID == exercise.id && $0.setNumber == position.setNumber }) else { return }
        setInputs.append(GuidedWorkout.setInput(
            for: exercise, setNumber: position.setNumber, measuredWork: work,
            signedLoadKG: currentWeight, skipped: skipped
        ))
        if !skipped, lastSeen != nil { finishedSets += 1 }
    }

    /// Skipping is this person's own; the room carries on.
    private func skipMyRoomSet() {
        guard let current else { return }
        let skipped = GuidedWorkout.setInput(
            for: current, setNumber: currentSet, measuredWork: 0, signedLoadKG: currentWeight, skipped: true
        )
        setInputs = GuidedWorkout.recording(skipped, pressedDone: false, in: setInputs)
    }

    private func finishEndedRoom(_ room: TrainTogetherRoom) {
        if phase != .review && phase != .complete {
            if let step = lastRoomStep, step.phase == .work {
                closeRoomWork(position: step.position, side: step.side, room: room, lastSeen: step)
            }
            performedFinish = performedFinish ?? .now
            phase = .complete
        }
        detachFromRoom(leaving: false)
    }

    /// From here on this phone is a normal solo workout.
    private func detachFromRoom(leaving: Bool) {
        guard let room else { return }
        Task { await room.close(leaving: leaving) }
        self.room = nil
        lastRoomStep = nil
        lastClockTick = .now
        subSecond = 0
    }

    private func publishRoomPresence() {
        guard let room else { return }
        room.publish(TrainTogetherPresence(setInputs: setInputs, sharing: shareMySets && room.info.kind == .friends))
    }

}
