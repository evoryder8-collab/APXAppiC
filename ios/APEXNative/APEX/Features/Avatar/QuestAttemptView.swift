import SwiftUI

struct QuestAttemptView: View {
    let attempt: ChallengeAttempt
    let drill: SkillMedals.Drill
    @State private var language = LanguageState.shared
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing: Bool
    @State private var raw = ""
    @State private var clockStart: ContinuousClock.Instant?
    @State private var seconds = 0
    @State private var saving = false
    @State private var failed = false
    @State private var result: Score?

    struct Score {
        let row: SkillMedals.Standing
        let earned: [SkillMedals.Level]
        let record: Bool
        let headline: String
        let submitted: String?
        let week: Int
        let chapters: [Int]
        /// Lies over the result until it is closed.
        var bigMoment: Celebration.Moment?
    }

    private var input: MedalQuest.Input { MedalQuest.input(drill) }
    private var valid: Bool { clockStart == nil && (input == .practice || ExerciseRanks.testReps(raw) != nil) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text(language.text(drill.name)).font(.title.bold()).multilineTextAlignment(.center)
                    if let result {
                        QuestVictory(score: result)
                    } else {
                        if !editing {
                            ChallengeDemo(id: drill.movementID, name: drill.name)
                            if let row = session.medalStandings(for: attempt.operation.ownerID).first(where: { $0.drill == drill }) {
                                let target = row.next?.level ?? (row.level == .gold ? SkillMedals.Level.gold : .bronze)
                                Text(language.text(target.name) + " · " + row.requirement(target, language))
                                    .font(.headline).foregroundStyle(target.metal.light)
                            }
                            if input == .seconds { timer }
                            else {
                                Text(language.text("Each practice day counts once, even with several sets."))
                                    .font(.body).multilineTextAlignment(.center)
                            }
                        }
                        if input != .practice && clockStart == nil {
                            let label = language.text(input == .seconds ? "Seconds held" : "Reps completed")
                            Text(label).font(.headline)
                            TextField("0", text: $raw)
                                .font(.largeTitle.bold()).monospacedDigit().keyboardType(.numberPad)
                                .multilineTextAlignment(.center).focused($editing)
                                .padding(10).background(.white.opacity(0.10), in: .rect(cornerRadius: 18))
                                .contentShape(Rectangle()).onTapGesture { editing = true }
                                .accessibilityLabel(label).accessibilityIdentifier("quest.value")
                            if !raw.isEmpty && !valid {
                                Text(language.text("Enter a whole number from 1 to 9,999.")).foregroundStyle(.orange)
                            }
                        }
                        if failed { Text(language.text("Couldn’t save the set. Try again.")).foregroundStyle(.orange) }
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                .disabled(saving)
                .padding(22)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                if clockStart == nil {
                    Button {
                        if result != nil { dismiss() } else { save() }
                    } label: {
                        Group {
                            if saving { ProgressView() }
                            else { Text(language.text(result != nil ? "Done" : input == .practice ? "Complete practice" : "Save result")) }
                        }
                        .font(.headline).foregroundStyle(rankBase)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(rankMint, in: .capsule)
                    }
                    .accessibilityIdentifier(result == nil ? "quest.submit" : "quest.done")
                    .disabled(saving || (result == nil && !valid))
                    .opacity(result == nil && !valid ? 0.45 : 1)
                    .padding(.horizontal, 22).padding(.vertical, 10).background(rankBase)
                }
            }
            .background(rankBase.ignoresSafeArea())
            .navigationTitle(language.text("Quest board"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if result == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(language.text("Cancel")) { dismiss() }.disabled(saving).accessibilityIdentifier("quest.cancel")
                    }
                }
            }
        }
        .bigMoment(result?.bigMoment, on: session.data.accountDay()) { result?.bigMoment = nil }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(saving)
        .onChange(of: phase) { _, state in if state == .background { stopTimer() } }
        .task(id: clockStart) {
            guard let start = clockStart else { return }
            while !Task.isCancelled {
                seconds = elapsed(start)
                if seconds >= 9999 { stopTimer(); return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private var timer: some View {
        VStack(spacing: 12) {
            if clockStart != nil {
                Text(seconds < 0 ? "\(abs(seconds))" : language.format("%d seconds", seconds))
                    .font(.largeTitle.bold()).monospacedDigit().foregroundStyle(seconds < 0 ? .orange : rankMint)
            } else {
                let sided = MovementTiming.movement(named: drill.name, movementID: drill.movementID)?.unilateral == true
                Text(language.text(sided ? "Try both sides. Save the shorter hold." : "Time one hold or enter your seconds below."))
                    .multilineTextAlignment(.center)
            }
            Button {
                if clockStart == nil {
                    seconds = -3
                    clockStart = ContinuousClock.now.advanced(by: .seconds(3))
                } else { stopTimer() }
            } label: {
                Label(language.text(clockStart == nil ? "Start timer" : "Stop"), systemImage: clockStart == nil ? "timer" : "stop.fill")
                    .font(.headline).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 50)
                    .background(.white.opacity(0.13), in: .capsule)
            }
            .accessibilityIdentifier("quest.timer")
        }
        .sensoryFeedback(.impact, trigger: seconds) { old, new in old < 0 && new >= 0 }
    }

    private func elapsed(_ start: ContinuousClock.Instant) -> Int {
        let time = start.duration(to: .now).components
        return Int(time.seconds) - (time.attoseconds < 0 ? 1 : 0)
    }

    private func stopTimer() {
        guard let start = clockStart else { return }
        let held = elapsed(start)
        if held > 0 { raw = String(min(held, 9999)) }
        clockStart = nil
    }

    private func save() {
        guard valid, !saving, result == nil else { return }
        let operation = attempt.operation
        let date = session.data.accountDay()
        let history = session.medalStandings(for: operation.ownerID)
        guard session.accountOperationIsCurrent(operation),
              let before = history.first(where: { $0.drill == drill }),
              let set = MedalQuest.draft(drill, value: ExerciseRanks.testReps(raw), setID: attempt.setID)
        else { failed = true; return }
        failed = false
        editing = false
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                let saved = try await session.countingTheDay {
                    try await session.saveManualWorkout(date: date, title: language.text("Challenge test") + " · " + language.text(drill.name),
                                                        exercises: [set], draftID: attempt.id, operation: operation)
                }
                guard saved, session.accountOperationIsCurrent(operation) else { failed = true; return }
                let rows = session.medalStandings(for: operation.ownerID)
                guard let row = rows.first(where: { $0.drill == drill }), row.practiceDates.contains(date)
                else { failed = true; return }
                let gains = SkillMedals.Level.allCases.filter { row.earned($0) != nil && before.earned($0) == nil }
                let record = input == .seconds && (row.bestHoldSeconds ?? 0) > (before.bestHoldSeconds ?? 0)
                let repeatDay = input != .seconds && before.practiceDates.contains(date)
                let headline = !gains.isEmpty ? "Quest complete" : record ? "New personal record" : repeatDay ? "Today already counts" : "Set saved"
                let submitted = ExerciseRanks.testReps(raw).map { value in
                    input == .reps ? (value == 1 ? language.text("1 rep") : language.format("%d reps", value)) : row.amount(value, language)
                }
                let chapters = Celebration.chapters(completedFrom: history, to: rows)
                let moment = Celebration.take(
                    chapters.map { .chapter($0) } + gains.map { .medal(movementID: drill.movementID, level: $0) },
                    today: date, ownerID: operation.ownerID, defaults: session.defaults
                )
                result = Score(row: row, earned: gains, record: record, headline: headline,
                               submitted: input == .seconds && row.bestHoldSeconds == ExerciseRanks.testReps(raw) ? nil : submitted,
                               week: session.questHistory(for: operation.ownerID).current.count,
                               chapters: chapters, bigMoment: moment?.isBig == true ? moment : nil)
            } catch { failed = true }
        }
    }
}

private struct QuestVictory: View {
    let score: QuestAttemptView.Score
    @State private var language = LanguageState.shared

    var body: some View {
        VStack(spacing: 18) {
            if score.earned.isEmpty {
                Image(systemName: score.record ? "trophy.fill" : "checkmark.circle.fill")
                    .font(.system(size: 58)).foregroundStyle(score.record ? Color.yellow : rankMint)
                    .modifier(EarnedLanding(earned: score.record))
                    .accessibilityHidden(true)
            } else {
                TileRow(spacing: 6) {
                    ForEach(score.earned, id: \.self) { level in
                        VStack {
                            MedalDisc(level: level, size: score.earned.count == 3 ? 76 : 104, movementID: score.row.drill.movementID)
                                .shadow(color: level.metal.mid.opacity(0.42), radius: 15)
                            Text(language.text(level.name)).font(.headline).foregroundStyle(level.metal.light)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("quest.medal.\(level.rawValue)")
                    }
                }
                .modifier(EarnedLanding(earned: score.bigMoment == nil))
            }
            Text(language.text(score.headline)).font(.title.bold())
            if let submitted = score.submitted { Text(submitted).font(.title.bold()) }
            Text(score.row.current(language)).font(.title3.bold()).foregroundStyle(rankMint)
            ForEach(score.chapters, id: \.self) { chapter in
                Label(chapter == 1 ? language.text("Chapter 2 unlocked") : language.format("Chapter %d complete", chapter),
                      systemImage: chapter == 1 ? "lock.open.fill" : "star.fill")
                    .font(.headline).foregroundStyle(.yellow)
            }
            if let next = score.row.next {
                MedalMeter(next: next)
                Text(score.row.progressLabel(next, language)).font(.headline).foregroundStyle(next.level.metal.light)
            }
            QuestTrail(count: score.week).padding(16).background(.white.opacity(0.06), in: .rect(cornerRadius: 22))
        }
        .multilineTextAlignment(.center)
    }
}
