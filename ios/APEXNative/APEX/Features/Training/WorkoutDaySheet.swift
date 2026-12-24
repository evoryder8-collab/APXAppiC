import SwiftUI

/*
 * One day, opened from the calendar.
 *
 * A port of src/components/DaySheet.tsx: what the planner prescribes for that
 * date, the Full/Light choice, the muscles it targets, water for the day, a
 * deload switch, and the way into the session itself. A finished day shows what
 * was actually lifted instead.
 */
struct WorkoutDaySheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var language = LanguageState.shared

    let date: String
    let slug: String
    let accent: Color

    @State private var lite = false
    @State private var selectedProgramDayID: UUID?
    @State private var showGuidedPlayer = false
    @State private var showTrackedWorkout = false
    @State private var showTrainTogether = false

    init(date: String, slug: String, accent: Color, initialProgramDayID: UUID? = nil) {
        self.date = date
        self.slug = slug
        self.accent = accent
        _selectedProgramDayID = State(initialValue: initialProgramDayID)
    }

    private var plans: [PlannedDay] {
        TrainingPlanEngine.programDays(session.data, slug: slug, date: date, lite: lite)
    }

    private var plan: PlannedDay {
        plans.first { $0.programDay?.id == selectedProgramDayID }
            ?? plans.first
            ?? TrainingPlanEngine.plan(
                session.data,
                slug: slug,
                date: date,
                lite: lite,
                programDayID: selectedProgramDayID
            )
    }

    private var calendarDay: TrainingCalendarDay {
        TrainingCalendarDay.resolve(
            session.data,
            slug: slug,
            date: date,
            userID: session.data.profile?.userID
        )
    }

    private var sessionExercises: [Exercise] {
        plan.exercises.map { row in
            var exercise = row.exercise
            exercise.sets = row.plannedSets
            return exercise
        }
    }

    private var recordedSession: WorkoutSession? {
        guard let dayID = plan.programDay?.id else { return nil }
        return session.data.workoutSessions
            .filter { $0.date == date && $0.completed && $0.programDayID == dayID
                && ManualWorkout.title(fromNotes: $0.notes) == nil }
            .sorted { ($0.completedAt ?? $0.startedAt ?? "") > ($1.completedAt ?? $1.startedAt ?? "") }
            .first
    }

    private var logs: [WorkoutLog] {
        guard let recordedSession else { return [] }
        let userID = session.data.profile?.userID
        return session.data.workoutLogs
            .filter { log in
                log.sessionID == recordedSession.id && (userID == nil || log.userID == userID)
            }
            .sorted { ($0.createdAt, $0.setNumber) < ($1.createdAt, $1.setNumber) }
    }

    private var isDeloadMarked: Bool {
        let userID = session.data.profile?.userID
        return (session.data.deloadMarks ?? []).contains { mark in
            mark.date == date && (userID == nil || mark.userID == userID)
        }
    }

    private var water: Double {
        let userID = session.data.profile?.userID
        return session.data.dailyLogs.first { row in
            row.date == date && (userID == nil || row.userID == userID)
        }?.waterL ?? 0
    }

    private var isPastOrToday: Bool { date <= session.data.accountDay() }

    private var heading: String {
        guard let date = ISO8601DateFormatter.apexDateOnly.date(from: date) else { return self.date }
        let formatter = DateFormatter()
        formatter.locale = language.language.locale
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter.string(from: date)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header

                    if plans.count > 1 {
                        sessionSelector
                    }

                    if plan.programDay == nil {
                        emptyState(
                            symbolName: "calendar.badge.exclamationmark",
                            description: "No programme was authored for this date."
                        )
                    } else if plan.exercises.isEmpty && recordedSession == nil {
                        emptyState(
                            symbolName: "moon.zzz.fill",
                            description: "Recovery is the prescription for this date."
                        )
                    } else {
                        if !plan.badges.isEmpty {
                            badgeStack
                        }

                        if let day = plan.programDay {
                            MuscleMapCard(
                                dayType: plan.isRecoveryMicro ? "mobility" : day.dayType,
                                sessionDate: date,
                                sessionDayID: day.id,
                                exerciseNames: plan.exercises.map(\.name),
                                height: 240,
                                accent: accent
                            )
                        }

                        if !plan.isRecoveryMicro && plan.programDay != nil {
                            Picker("Mode", selection: $lite) {
                                Text(language.text("Full")).tag(false)
                                Text(language.text("Light")).tag(true)
                            }
                            .pickerStyle(.segmented)
                        }

                        if !plan.warmup.isEmpty {
                            Text("\(language.text("Warm-up")): \(language.text(plan.warmup))")
                                .font(APEXFont.body(13, weight: .semibold, cap: 33))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 10)
                                .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                        }

                        ForEach(plan.exercises) { planned in
                            exerciseCard(planned)
                        }
                    }

                    if let recordedSession {
                        recordedCard(recordedSession)
                    }

                    dayControls

                    if recordedSession == nil, !plan.exercises.isEmpty,
                       let day = plan.programDay {
                        WorkoutSessionModeButtons(
                            preferred: session.workoutSessionMode(for: day),
                            accent: accent,
                            trainToday: !isPastOrToday
                        ) { mode in
                            session.rememberWorkoutSessionMode(mode)
                            switch mode {
                            case .guided: showGuidedPlayer = true
                            case .tracked: showTrackedWorkout = true
                            }
                        }
                        .accessibilityIdentifier("day-sheet-start")

                        TrainTogetherHostButton(accent: accent) { showTrainTogether = true }
                            .accessibilityIdentifier("day-sheet-train-together")
                    } else if recordedSession == nil, plan.programDay != nil, plan.hasWalkOnly {
                        Button {
                            showGuidedPlayer = true
                        } label: {
                            Label(language.text("Walking"), systemImage: "figure.walk")
                                .font(APEXFont.body(17, weight: .bold, cap: 45))
                        }
                        .buttonStyle(APEXPrimaryButtonStyle(color: accent))
                    }
                }
                .padding(18)
                .padding(.bottom, 24)
            }
            .background(APEXBackground())
            .navigationTitle(language.text("Calendar"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("Done")) { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showGuidedPlayer) {
                if let day = plan.programDay {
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
            }
            .fullScreenCover(isPresented: $showTrackedWorkout) {
                if let day = plan.programDay {
                    TrackedWorkoutView(day: day, exercises: sessionExercises, accent: accent, lite: lite, date: min(date, session.data.accountDay()))
                }
            }
            .trainTogetherHostFlow(
                isPresented: $showTrainTogether, day: plan.programDay, exercises: sessionExercises,
                warmupText: plan.warmup, warmupDuration: plan.warmupDuration,
                accent: accent, lite: lite, date: date
            )
        }
    }

    private func emptyState(symbolName: String, description: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbolName)
                .font(.system(size: 44, weight: .semibold))
            Text(language.text(description))
                .font(.body)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(APEXColor.secondaryInk)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading.uppercased(with: language.language.locale))
                .font(APEXFont.mono(10, weight: .bold))
                .tracking(1.5)
                .foregroundStyle(APEXColor.secondaryInk)
            Text(language.text(
                plan.isRecoveryMicro ? "Recovery micro-session" : (plan.programDay?.name ?? calendarDay.title)
            ))
            .font(APEXFont.display(26))
            Label(calendarDay.statusLabels.map(language.text).joined(separator: ", "), systemImage: calendarDay.state.symbolName)
                .font(APEXFont.mono(10, weight: .bold))
                .foregroundStyle(accent)
            if let day = plan.programDay, !plan.isRecoveryMicro {
                Text(language.format("~%d min", day.estimatedMinutes))
                    .font(APEXFont.body(12, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sessionSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(language.text("Sessions planned for this day").uppercased(with: language.language.locale))
                .font(APEXFont.mono(9, weight: .black))
                .tracking(1.2)
                .foregroundStyle(APEXColor.secondaryInk)
            ForEach(Array(plans.enumerated()), id: \.offset) { _, candidate in
                let active = candidate.programDay?.id == plan.programDay?.id
                Button {
                    selectedProgramDayID = candidate.programDay?.id
                } label: {
                    StackingRow(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language.text(candidate.programDay?.name ?? "Rest day"))
                                .font(APEXFont.body(14, weight: .black, cap: 36))
                                .foregroundStyle(APEXColor.ink)
                                .multilineTextAlignment(.leading)
                            Text(TrainingProgramView.dayLength(
                                minutes: candidate.programDay?.estimatedMinutes ?? 0,
                                exercises: candidate.exercises.count,
                                language: language
                            ))
                            .font(APEXFont.body(10, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                        }
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(active ? accent : APEXColor.secondaryInk.opacity(0.45))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(13)
                    .background(.white.opacity(active ? 0.82 : 0.48), in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var badgeStack: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(plan.badges, id: \.self) { badge in
                Text(language.text(badge))
                    .font(APEXFont.body(11, weight: .bold, cap: 29))
                    .foregroundStyle(tint(badge))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(tint(badge).opacity(0.12), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tint(_ badge: String) -> Color {
        if badge.hasPrefix("Deload") || badge.hasPrefix("Return") || badge.hasPrefix("Scheduled deload") {
            return APEXColor.teal
        }
        if badge.contains("Taper") || badge.contains("Championship") || badge.contains("recovery") {
            return APEXColor.amberDeep
        }
        return accent
    }

    private func exerciseCard(_ planned: PlannedExercise) -> some View {
        let exercise = planned.exercise
        let recommendation = exercise.incrementKG > 0
            ? ProgressionEngine.recommend(session.data, exercise: exercise)
            : nil
        let stacked = dynamicTypeSize >= .xxxLarge
        let titleRow = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        let detailRow = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 11))
        return GlassCard(radius: 20, padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                GuidedPreviewPhoto(exercise: exercise, height: 150)
                titleRow {
                    Text(language.text(exercise.name))
                        .font(APEXFont.body(14, weight: .bold, cap: 25))
                        .fixedSize(horizontal: false, vertical: true)
                    if exercise.optional {
                        Text(language.text("OPTIONAL"))
                            .font(APEXFont.mono(8, weight: .bold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    if planned.swapped {
                        Text(language.text("SWAP"))
                            .font(APEXFont.mono(8, weight: .bold))
                            .foregroundStyle(APEXColor.amberDeep)
                    }
                    if !stacked { Spacer(minLength: 6) }
                    Text(prescription(planned))
                        .font(APEXFont.mono(12, weight: .bold))
                        .foregroundStyle(accent)
                        .fixedSize()
                }
                detailRow {
                    if exercise.perSide { Text(language.text("per side")) }
                    if exercise.restSeconds > 0 {
                        Text(language.format("rest %ds", exercise.restSeconds))
                    }
                    if !exercise.tempoNote.isEmpty { Text(language.text(exercise.tempoNote)) }
                }
                .font(APEXFont.body(10, weight: .semibold))
                .foregroundStyle(APEXColor.secondaryInk)
                if !exercise.notes.isEmpty {
                    Text(ExerciseCatalog.localizedNote(exercise.notes, language: language))
                        .font(APEXFont.body(10, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let recommendation, let weight = recommendation.weight {
                    Text(recommendedText(weight: weight, recommendation: recommendation))
                        .font(APEXFont.mono(10, weight: .bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accent.opacity(0.1), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func recommendedText(weight: Double, recommendation: LoadRecommendation) -> String {
        let base = language.format("Recommended: %@ kg", number(weight))
        if let previous = recommendation.previous, weight > previous.weight {
            return base + language.format(" (was %@ kg)", number(previous.weight))
        }
        return base
    }

    private func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : language.decimal(String(format: "%.1f", value))
    }

    private func prescription(_ planned: PlannedExercise) -> String {
        let exercise = planned.exercise
        let reps: String
        switch exercise.repUnit {
        case "check": return language.text("Check")
        case "max": reps = "max"
        case "seconds": reps = "\(exercise.repMin)-\(exercise.repMax)s"
        case "minutes": reps = language.format("%d-%d min", exercise.repMin, exercise.repMax)
        default: reps = exercise.repMin == exercise.repMax ? "\(exercise.repMin)" : "\(exercise.repMin)-\(exercise.repMax)"
        }
        return "\(planned.plannedSets)x\(reps)"
    }

    private func recordedCard(_ workout: WorkoutSession) -> some View {
        GlassCard(radius: 20, padding: 15) {
            VStack(alignment: .leading, spacing: 9) {
                StackingRow {
                    Text(language.text(calendarDay.state.label))
                        .font(APEXFont.display(16))
                    if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                    Text(workout.completed
                         ? language.format("QUALITY %d%%", Int((workout.qualityScore * 100).rounded()))
                         : language.text("IN PROGRESS"))
                        .font(APEXFont.mono(9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(accent, in: Capsule())
                }
                ForEach(logs.prefix(14)) { log in
                    Text(logLine(log))
                        .font(APEXFont.mono(10, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                if logs.count > 14 {
                    Text(logs.count == 15
                         ? language.text("… 1 more set") : language.format("… %d more sets", logs.count - 14))
                        .font(APEXFont.mono(10, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func logLine(_ log: WorkoutLog) -> String {
        let prefix = "\(language.text(log.exerciseName)) · \(language.text("set")) \(log.setNumber): "
        if log.skipped { return prefix + language.text("skipped") }
        // A figure and its unit stay on one line at the large sizes.
        let gap = dynamicTypeSize >= .xxxLarge ? "\u{00A0}" : " "
        guard let reps = log.reps else {
            return prefix + ExerciseLogging.factSummary(log).map {
                ExerciseLogging.localized($0, language: language).split(separator: " ", maxSplits: 1).joined(separator: gap)
            }.joined(separator: " · ")
        }
        var body = ""
        if let weight = log.weightKG { body += "\(number(weight))\(gap)kg × " }
        body += "\(reps)\(gap)\(language.language.locale.noun(language.text(MovementTiming.unit("reps", for: reps)), after: "\(reps)"))"
        if let rir = log.rir { body += ", RIR\(gap)\(rir)" }
        return prefix + body
    }

    private var dayControls: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let row = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return VStack(alignment: .leading, spacing: 12) {
            Divider()
            row {
                VStack(alignment: .leading, spacing: 5) {
                    Label(language.text("Water · one record with Nutrition"), systemImage: "drop.fill")
                        .font(APEXFont.body(11, weight: .bold))
                        .foregroundStyle(APEXColor.cyan)
                    HStack(spacing: 8) {
                        stepButton("minus") {
                            adjust(-0.25)
                        }
                        Text(language.format("%.2f L", water))
                            .font(APEXFont.mono(13, weight: .bold))
                            .frame(minWidth: 62)
                        stepButton("plus") {
                            adjust(0.25)
                        }
                    }
                }
                if !stacked { Spacer(minLength: 0) }
                Button {
                    toggleDeload()
                } label: {
                    Text(language.text(isDeloadMarked ? "Deload day ✓" : "Mark deload"))
                        .font(APEXFont.body(12, weight: .bold))
                        .padding(.horizontal, 13)
                        .frame(minHeight: 40)
                        .foregroundStyle(isDeloadMarked ? .white : APEXColor.cyan)
                        .background(
                            isDeloadMarked
                                ? AnyShapeStyle(APEXColor.cyan.gradient)
                                : AnyShapeStyle(Color.white.opacity(0.6)),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("day-sheet-deload")
            }
        }
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 32, height: 32)
                .foregroundStyle(APEXColor.cyan)
                .background(APEXColor.cyan.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.stepLabel("Water", up: symbol == "plus"))
    }

    private func adjust(_ delta: Double) {
        guard let day = ISO8601DateFormatter.apexDateOnly.date(from: date),
              let operation = session.accountOperationLease() else { return }
        Task {
            do {
                _ = try await session.adjustWater(
                    deltaLiters: delta,
                    on: day,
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

    private func toggleDeload() {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.toggleDeload(on: date, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }
}
