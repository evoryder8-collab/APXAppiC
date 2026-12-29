import SwiftUI

struct ChallengeAttempt: Identifiable {
    let id = UUID()
    let setID = UUID()
    let movementID: String
    let operation: AccountOperationLease
}

struct RankTestView: View {
    let attempt: ChallengeAttempt
    let row: ExerciseRanks.Standing
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State private var reps = ""
    @FocusState private var entering: Bool
    @State private var saving = false
    @State private var failed = false
    // The rank summary refreshes during a save and can rebuild the cover.
    @Binding var result: Score?

    struct Score {
        let row: ExerciseRanks.Standing
        let reps: Int
        let record: Bool
        let weekCount: Int
        /// Lies over the result until it is closed.
        var bigMoment: Celebration.Moment?
    }

    private var movement: String { rankMovementName(attempt.movementID, language) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Text(movement).font(.title.bold()).multilineTextAlignment(.center)
                    if let result {
                        RankTestScore(row: result.row, reps: result.reps, record: result.record, isStill: result.bigMoment != nil)
                        QuestTrail(count: result.weekCount)
                    } else {
                        if !entering {
                            ChallengeDemo(id: attempt.movementID, name: movement)
                            Text(language.text(row.track.days
                                ? "Each practice day counts once, even with several sets."
                                : "One unassisted set. Enter your reps when you finish."))
                                .font(.body.weight(.medium)).multilineTextAlignment(.center)
                            if row.value > 0 {
                                Text(language.text(row.track.days ? "Band Pull-Aparts" : "Personal record") + " · " + row.amount(row.value, language))
                                    .font(.headline).foregroundStyle(rankMint)
                            }
                        }
                        VStack(spacing: 6) {
                            Text(language.text("Reps completed")).font(.headline)
                            TextField("0", text: $reps)
                                .font(.system(.largeTitle, design: .rounded).weight(.black))
                                .monospacedDigit().multilineTextAlignment(.center)
                                .keyboardType(.numberPad).focused($entering)
                                .padding(12).background(.white.opacity(0.08), in: .rect(cornerRadius: 18))
                                .contentShape(Rectangle()).onTapGesture { entering = true }
                                .accessibilityLabel(language.text("Reps completed"))
                                .accessibilityIdentifier("ranks.reps")
                                .disabled(saving)
                            if !reps.isEmpty && ExerciseRanks.testReps(reps) == nil {
                                Text(language.text("Enter 1 to 9,999 reps.")).foregroundStyle(.orange)
                            }
                        }
                        if failed {
                            Text(language.text("Couldn’t save the set. Try again.")).foregroundStyle(.orange)
                        }
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                .padding(22)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Button {
                    if result != nil { dismiss() } else { save() }
                } label: {
                    Group {
                        if saving { ProgressView().tint(rankBase) }
                        else { Text(language.text(result == nil ? "Save result" : "Done")) }
                    }
                    .font(.headline).foregroundStyle(rankBase)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(rankMint, in: .capsule)
                }
                .accessibilityIdentifier(result == nil ? "ranks.submit" : "ranks.done")
                .disabled(saving || (result == nil && ExerciseRanks.testReps(reps) == nil))
                .opacity(result == nil && ExerciseRanks.testReps(reps) == nil ? 0.45 : 1)
                .padding(.horizontal, 22).padding(.vertical, 10)
                .background(rankBase)
            }
            .background(rankBase.ignoresSafeArea())
            .navigationTitle(language.text("Challenge test"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if result == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(language.text("Cancel")) { dismiss() }
                            .disabled(saving).accessibilityIdentifier("ranks.cancel")
                    }
                }
            }
        }
        .bigMoment(result?.bigMoment, on: session.data.accountDay()) { result?.bigMoment = nil }
        .interactiveDismissDisabled(saving)
        .preferredColorScheme(.dark)
    }

    private func save() {
        guard !saving, result == nil, let count = ExerciseRanks.testReps(reps) else { return }
        let operation = attempt.operation
        guard session.accountOperationIsCurrent(operation),
              let draft = ExerciseRanks.testDraft(movementID: attempt.movementID, reps: count, setID: attempt.setID),
              let before = session.exerciseRanks(for: operation.ownerID).ranks.first(where: { $0.id == row.id })
        else { failed = true; return }
        saving = true
        entering = false
        failed = false
        Task { @MainActor in
            defer { saving = false }
            do {
                let saved = try await session.countingTheDay {
                    try await session.saveManualWorkout(
                        date: session.data.accountDay(), title: language.text("Challenge test") + " · " + movement,
                        exercises: [draft], draftID: attempt.id, operation: operation
                    )
                }
                guard saved, session.accountOperationIsCurrent(operation),
                   var after = session.exerciseRanks(for: operation.ownerID).ranks.first(where: { $0.id == row.id })
                else { failed = true; return }
                after.previousTier = before.tier
                let moment = Celebration.take(after.promotions.map { .rank(track: after.id, tier: $0) },
                                              today: session.data.accountDay(), ownerID: operation.ownerID, defaults: session.defaults)
                let record = !after.track.days && count == after.value && after.value > before.value
                result = Score(row: after, reps: count, record: record,
                               weekCount: session.questHistory(for: operation.ownerID).current.count,
                               bigMoment: moment?.isBig == true ? moment : nil)
            } catch { failed = true }
        }
    }
}

private struct RankTestScore: View {
    let row: ExerciseRanks.Standing
    let reps: Int
    let record: Bool
    /// The big moment over it has shown the rank already.
    let isStill: Bool
    @State private var language = LanguageState.shared

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: record ? "trophy.fill" : "checkmark.circle.fill")
                .font(.largeTitle).foregroundStyle(record ? Color.yellow : rankMint)
                .modifier(EarnedLanding(earned: record && row.promotions.isEmpty))
                .accessibilityHidden(true)
            Text(language.text(record ? "New personal record" : "Set saved"))
                .font(.title2.bold()).multilineTextAlignment(.center)
                .accessibilityIdentifier("ranks.result")
            Text(reps == 1 ? language.text("1 rep") : language.format("%d reps", reps))
                .font(.system(.largeTitle, design: .rounded).weight(.heavy))
            if !row.promotions.isEmpty {
                RankPromotion(row: row).modifier(EarnedLanding(earned: !isStill))
            } else {
                RankBadge(tier: row.tier, size: 84)
                Text(language.text(row.title)).font(.title.bold())
            }
            if !row.track.days && reps < row.value {
                Text(language.text("Personal record") + " · " + row.amount(row.value, language))
                    .font(.headline)
            }
            if row.tier < ExerciseRanks.rankNames.count {
                Text(language.text("Next rank") + " · " + language.text(ExerciseRanks.rankNames[row.tier]))
                    .font(.headline).foregroundStyle(rankMint)
            }
            Text(row.progress(language)).font(.title3.bold())
        }
        .frame(maxWidth: .infinity)
    }
}
