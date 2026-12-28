import SwiftUI

/// Identifies the session a receipt belongs to. A named type rather than
/// conforming UUID itself, which would be a retroactive conformance on a
/// standard library type.
struct FinishedSession: Identifiable, Hashable, Sendable {
    let id: UUID
}

/*
 * The end-of-workout receipt, matching the web's WorkoutStatsSheet.
 *
 * Until now a finished session on iOS saved and vanished, so the work done
 * was never shown back. This is the moment the kilograms actually reported
 * during the session become a number worth seeing, alongside what changed
 * since the last time the same movements were trained.
 */
struct WorkoutReceiptSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let sessionID: UUID
    /// Shown straight after the workout was finished, the one moment a new medal is announced.
    var justFinished = false
    var onClose: () -> Void = {}
    @State private var showTimingEditor = false
    @State private var timingSaved = false
    @State private var isAddingPlannedSets = false
    @State private var isAddingSet = false
    @State private var pendingSetRemoval: WorkoutLog?
    @State private var beforeSkip: [UUID: WorkoutSetInput] = [:]
    @State private var pendingSetEdits: [UUID: WorkoutSetInput] = [:]
    @State private var retypedUnits: [UUID: String] = [:]
    @State private var isSavingSetEdits = false
    @State private var plannedSetsAdded = false
    @State private var showMovementPicker = false
    @State private var movementQuery = ""

    private var ownedReceipt: WorkoutSession? {
        guard let owner = session.accountOperationLease()?.ownerID else { return nil }
        return session.data.workoutSessions.first { $0.id == sessionID && $0.userID == owner && $0.completed }
    }

    private var workoutName: String? {
        guard let receipt = ownedReceipt, PlayerTimeline.WarmupOnly(notes: receipt.notes) == nil else { return nil }
        return session.data.programDays.first { $0.id == receipt.programDayID }.map { language.text($0.name) }
    }

    private var timeZone: TimeZone { session.settingsTimeZone }

    @ViewBuilder
    private func appTiming(_ receipt: WorkoutSession, linked: Bool) -> some View {
        let duration = WorkoutInsights.validDurationMinutes(
            startedAt: receipt.startedAt, completedAt: receipt.completedAt
        ).map(language.receiptDuration)
        if linked {
            if let span = WearableWorkoutLinking.ownTime(of: receipt) {
                let label = ["FITR MAX", duration].compactMap { $0 }.joined(separator: " · ")
                let range = language.timeSpan(span, timeZone: timeZone)
                ViewThatFits(in: .horizontal) {
                    Text([label, range].joined(separator: " · ")).fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label)
                        Text(range)
                    }
                }
            }
        } else if PlayerTimeline.WarmupOnly(notes: receipt.notes) == nil {
            Text("\(language.text("Duration")): \(duration ?? language.text("Not recorded"))")
                .accessibilityIdentifier("workout-receipt-duration")
        }
    }

    private var logs: [WorkoutLog] {
        WorkoutLogOrder.performedOrder(session.data, sessionID: sessionID)
    }

    private var summary: WorkoutReceipt.Summary {
        let body = ownedReceipt.flatMap { WorkoutReceipt.bodyKG(ownerID: $0.userID, data: session.data, on: $0.date) }
        return WorkoutReceipt.summarize(logs, exercises: session.data.exercises, bodyKG: body)
    }

    /// Medals this workout raised. A medal held before it, earned before this build included, is never new here.
    private var newMedals: [SkillMedals.Award] {
        guard justFinished, session.portalDestinationIsAllowed(.avatar), let receipt = ownedReceipt else { return [] }
        return SkillMedals.raised(by: receipt.id, ownerID: receipt.userID, sessions: session.data.workoutSessions,
                                  logs: session.data.workoutLogs, exercises: session.data.exercises)
    }

    private var newRanks: [ExerciseRanks.Standing] {
        guard justFinished, session.portalDestinationIsAllowed(.avatar), let receipt = ownedReceipt else { return [] }
        return ExerciseRanks.raised(by: receipt.id, ownerID: receipt.userID, data: session.data)
    }

    private var insights: [StrengthProgress.SessionInsight] {
        StrengthProgress.sessionInsights(
            sessions: session.data.workoutSessions,
            logs: session.data.workoutLogs,
            sessionID: sessionID
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                let medals = newMedals
                if !medals.isEmpty {
                    NewMedalsCard(medals: medals)
                }
                ForEach(newRanks) { rank in
                    RankPromotion(row: rank)
                }
                if let receipt = ownedReceipt {
                    let watch = WearableWorkoutLinking.receiptRecordings(of: receipt, in: session.data)
                    ReceiptWatchSummary(workoutID: receipt.id, recordings: watch.linked,
                                        available: watch.available, editable: true)
                    Button {
                        timingSaved = false
                        showTimingEditor = true
                    } label: {
                        StackingRow(spacing: 12, from: .xxxLarge) {
                            Image(systemName: "calendar.badge.clock")
                            VStack(alignment: .leading, spacing: 4) {
                                Text(language.text("Workout date and time"))
                                    .font(APEXFont.body(14, weight: .bold, cap: 39))
                                Text(WorkoutReceipt.externalDateText(receipt.date, locale: language.language.locale, timeZone: timeZone))
                                    .font(APEXFont.body(12))
                                appTiming(receipt, linked: !watch.linked.isEmpty)
                                    .font(APEXFont.body(12, weight: .semibold))
                            }
                            if textSize < .xxxLarge { Spacer(minLength: 8) }
                            Text(language.text("Edit"))
                                .font(APEXFont.body(13, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(APEXColor.violet)
                        .padding(16)
                        .background(APEXColor.violet.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workout-edit-timing")
                }
                if timingSaved {
                    Label(language.text("Workout date and time saved."), systemImage: "checkmark.circle.fill")
                        .font(APEXFont.body(12, weight: .semibold))
                        .foregroundStyle(APEXColor.green)
                        .accessibilityIdentifier("workout-timing-saved")
                }
                if let receipt = ownedReceipt, let warmup = PlayerTimeline.WarmupOnly(notes: receipt.notes) {
                    Label("\(language.text(warmup.title)) · \(String(format: "%d:%02d", warmup.seconds / 60, warmup.seconds % 60))", systemImage: "timer")
                        .font(APEXFont.display(24))
                        .accessibilityIdentifier("workout-warmup-duration")
                } else {
                    metrics
                    if !insights.isEmpty { signal }
                    missingSets
                    if plannedSetsAdded {
                        Label(language.text("These sets come from the plan. Change any set to what was really done."), systemImage: "info.circle")
                            .font(APEXFont.body(12, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .accessibilityIdentifier("workout-planned-sets-added")
                    }
                    breakdown
                }
                Button(action: onClose) {
                    Text(language.text("Done"))
                        .font(APEXFont.body(15, weight: .bold))
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.white)
                        .background(APEXColor.violet.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout-receipt-done")
            }
            .padding(18)
        }
        .background(APEXBackground())
        .confirmationDialog(
            pendingSetRemoval.map {
                "\(language.text("Remove set")) · \(language.text($0.exerciseName)) · \(language.format("SET %d", $0.setNumber))"
            } ?? "",
            isPresented: Binding(get: { pendingSetRemoval != nil }, set: { if !$0 { pendingSetRemoval = nil } }),
            titleVisibility: .visible,
            presenting: pendingSetRemoval
        ) { log in
            Button(language.text("Remove"), role: .destructive) {
                guard let operation = session.accountOperationLease() else { return }
                Task {
                    do {
                        _ = try await session.removeWorkoutSet(id: log.id, operation: operation)
                    } catch is CancellationError {
                        return
                    } catch {
                        guard session.accountOperationIsCurrent(operation) else { return }
                        session.showAlert(for: error)
                    }
                }
            }
            Button(language.text("Cancel"), role: .cancel) { pendingSetRemoval = nil }
        }
        .task {
            // Opening a workout saved as done with no sets shows what was planned, ready to correct.
            guard let receipt = ownedReceipt, GuidedWorkout.opensWithPlannedSets(receipt, in: session.data) else { return }
            await addPlannedSets()
            plannedSetsAdded = !logs.isEmpty
        }
        .sheet(isPresented: $showTimingEditor) {
            if let receipt = ownedReceipt {
                WorkoutTimingEditor(receipt: receipt, timeZone: timeZone) {
                    timingSaved = true
                    showTimingEditor = false
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(language.text("WORKOUT RECEIPT").uppercased())
                .font(APEXFont.mono(9))
                .tracking(1.6)
                .foregroundStyle(APEXColor.amberDeep)
            Text(workoutName ?? language.text("Stats at a glance"))
                .font(APEXFont.display(24))
                .foregroundStyle(APEXColor.ink)
            Text(language.text("Every measured set stays editable here. Conditioning episodes carry no load to report."))
                .font(APEXFont.body(11))
                .foregroundStyle(APEXColor.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metrics: some View {
        VStack(alignment: .leading, spacing: 6) {
            TileRow(spacing: 9) {
                metric(language.text("Loaded volume"), value: volumeText)
                metric(language.text("Working sets"), value: String(summary.workingSets))
                metric(language.text("Movements"), value: String(summary.movements))
            }
            if summary.partialVolume {
                Text(language.text("Volume sums each recorded load × reps. An asterisk marks incomplete records."))
                    .font(APEXFont.body(10))
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            // The sets below show one dumbbell and one side, so a volume beyond their product says why.
            if summary.volumeBeyondTyped {
                Text(language.text("Each dumbbell and each side counts."))
                    .font(APEXFont.body(10))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .accessibilityIdentifier("workout-receipt-moved-note")
            }
            // Push-ups carry no added weight, so their work is shown beside the loaded volume and never inside it.
            if let work = summary.bodyweightWorkKG {
                VStack(alignment: .leading, spacing: 4) {
                    StackingRow(alignment: .firstTextBaseline) {
                        Text(language.text("Bodyweight work").uppercased())
                            .font(APEXFont.mono(8))
                            .tracking(0.9)
                            .foregroundStyle(APEXColor.secondaryInk)
                        if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
                        Text("≈ " + kilograms(work))
                            .font(APEXFont.display(19))
                            .foregroundStyle(APEXColor.ink)
                    }
                    Text(summary.bodyweightReps == 1
                         ? language.text("1 push-up rep, estimated from body weight. Not counted in loaded volume.")
                         : language.format("%d push-up reps, estimated from body weight. Not counted in loaded volume.", summary.bodyweightReps))
                        .font(APEXFont.body(10))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("workout-receipt-bodyweight-work")
            }
        }
    }

    private func kilograms(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return (formatter.string(from: NSNumber(value: value.rounded())) ?? "0") + " kg"
    }

    private var volumeText: String {
        summary.volumeUnknown ? "—" : kilograms(summary.loadedVolumeKG) + summary.volumeMarker
    }

    private func metric(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            WholeWordText(text: label.uppercased())
                .font(APEXFont.mono(8))
                .tracking(0.9)
                .foregroundStyle(APEXColor.secondaryInk)
                .lineLimit(2...)
            Text(value)
                .font(APEXFont.display(19))
                .foregroundStyle(APEXColor.ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /* The same three-line ceiling the web uses: a receipt is a glance, not a
       report, and the fourth movement never changes the decision. */
    private var signal: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Circle().fill(APEXColor.green).frame(width: 7, height: 7)
                Text(language.text("FITR MAX strength signal").uppercased())
                    .font(APEXFont.mono(8))
                    .tracking(1.4)
                    .foregroundStyle(.white.opacity(0.66))
            }
            ForEach(
                WorkoutReceipt.distinctInsightTexts(insights, language: language),
                id: \.self
            ) { text in
                Text(text)
                    .font(APEXFont.body(11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(Color(red: 0.03, green: 0.07, blue: 0.11), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var breakdown: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(WorkoutReceipt.grouped(logs), id: \.name) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(language.text(group.name))
                        .font(APEXFont.body(13, weight: .bold, cap: 26))
                        .foregroundStyle(APEXColor.ink)
                    ForEach(group.logs) { log in
                        VStack(alignment: .leading, spacing: 7) {
                            StackingRow {
                                Text(language.format("SET %d", log.setNumber))
                                    .font(APEXFont.mono(9, weight: .bold))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                if !textSize.isAccessibilitySize { Spacer() }
                                Toggle(language.text("Completed"), isOn: completed(log))
                                    .font(APEXFont.body(13, weight: .semibold, cap: 31))
                                    .tint(APEXColor.teal)
                                    .fixedSize()
                            }
                            if !(currentLog(log.id)?.skipped ?? log.skipped) {
                                ExerciseFactFieldsView(
                                    descriptor: ExerciseLogging.descriptor(for: log, plannedUnit: plannedUnit(log)),
                                    values: factValues(log),
                                    weightStepKG: session.data.exercises.first { $0.id == log.exerciseID }?.incrementKG ?? 0
                                )
                                if let current = currentLog(log.id),
                                   let progress = ProgressionEngine.latestProgress(session.data, current: current) {
                                    Text(language.text(progressLabel(progress)))
                                        .font(APEXFont.mono(9, weight: .bold))
                                        .foregroundStyle(APEXColor.secondaryInk)
                                }
                            } else {
                                Text(language.text("This set is excluded from volume and progression."))
                                    .font(APEXFont.body(10, weight: .semibold))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                        }
                        .padding(10)
                        .background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    // A new set starts from the last one that was done, so only what differed needs typing.
                    if let template = group.logs.last(where: { !(currentLog($0.id)?.skipped ?? $0.skipped) }) ?? group.logs.last {
                        StackingRow(spacing: 8) {
                            Button {
                                // A second tap before the first set is saved would take the same set number.
                                guard !isAddingSet, let operation = session.accountOperationLease() else { return }
                                isAddingSet = true
                                Task {
                                    defer { isAddingSet = false }
                                    do {
                                        _ = try await session.addWorkoutSet(after: template.id, operation: operation)
                                    } catch is CancellationError {
                                        return
                                    } catch {
                                        guard session.accountOperationIsCurrent(operation) else { return }
                                        session.showAlert(for: error)
                                    }
                                }
                            } label: {
                                Label(language.text("Add set"), systemImage: "plus")
                                    .font(APEXFont.body(13, weight: .bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(APEXColor.violet)
                                    .background(APEXColor.violet.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(language.text("Add set")): \(language.text(group.name))")
                            .accessibilityIdentifier("workout-add-set")
                            if let last = WorkoutReceipt.removableSet(ofTheExerciseOf: template, in: logs) {
                                Button { pendingSetRemoval = last } label: {
                                    Label(language.text("Remove set"), systemImage: "minus")
                                        .font(APEXFont.body(13, weight: .bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .foregroundStyle(APEXColor.danger)
                                        .background(APEXColor.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(language.text("Remove set")): \(language.text(group.name)), \(language.format("SET %d", last.setNumber))")
                                .accessibilityIdentifier("workout-remove-set")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            // Work done beyond the plan: pick the movement, then its sets are edited like any other.
            Button { showMovementPicker = true } label: {
                Label(language.text("Add exercise"), systemImage: "plus.circle.fill")
                    .font(APEXFont.body(14, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(APEXColor.violet)
                    .background(APEXColor.violet.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workout-add-exercise")
        }
        .sheet(isPresented: $showMovementPicker) {
            MovementPicker(query: $movementQuery, recentIDs: recentExerciseIDs) { item in
                movementQuery = ""
                showMovementPicker = false
                guard !isAddingSet, let operation = session.accountOperationLease() else { return }
                UserDefaults.standard.set(
                    ManualWorkout.rememberExercise(item.id, in: recentExerciseIDs),
                    forKey: ManualWorkout.recentExercisesKey(ownerID: operation.ownerID)
                )
                isAddingSet = true
                Task {
                    defer { isAddingSet = false }
                    do {
                        _ = try await session.addWorkoutExercise(item, sessionID: sessionID, operation: operation)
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

    private var recentExerciseIDs: [String] {
        guard let ownerID = session.accountOperationLease()?.ownerID else { return [] }
        return UserDefaults.standard.stringArray(forKey: ManualWorkout.recentExercisesKey(ownerID: ownerID)) ?? []
    }

    private func addPlannedSets() async {
        guard !isAddingPlannedSets, let operation = session.accountOperationLease() else { return }
        isAddingPlannedSets = true
        defer { isAddingPlannedSets = false }
        do {
            _ = try await session.addMissingPlannedWorkoutLogs(sessionID: sessionID, operation: operation)
        } catch is CancellationError {
            return
        } catch {
            guard session.accountOperationIsCurrent(operation) else { return }
            session.showAlert(for: error)
        }
    }

    /// A partly recorded workout offers its remaining planned sets; one with no sets gets them on opening.
    @ViewBuilder private var missingSets: some View {
        if !isAddingPlannedSets, let receipt = ownedReceipt,
           !GuidedWorkout.missingPlannedLogs(for: receipt, in: session.data, now: "").isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(language.text("Some planned sets have no record."))
                    .font(APEXFont.body(14, weight: .bold))
                    .foregroundStyle(APEXColor.ink)
                Text(language.text("They start from the plan. Change any set to what was really done."))
                    .font(APEXFont.body(11))
                    .foregroundStyle(APEXColor.secondaryInk)
                Button {
                    Task { await addPlannedSets() }
                } label: {
                    Label(language.text("Add the planned sets"), systemImage: "plus.circle.fill")
                        .font(APEXFont.body(14, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(.white)
                        .background(APEXColor.violet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout-add-planned-sets")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func currentLog(_ id: UUID) -> WorkoutLog? {
        guard let log = session.data.workoutLogs.first(where: { $0.id == id }) else { return nil }
        return pendingSetEdits[id].map { WorkoutReceipt.correctedLog(log, with: $0) } ?? log
    }

    private func completed(_ log: WorkoutLog) -> Binding<Bool> {
        Binding(
            get: { !(currentLog(log.id)?.skipped ?? log.skipped) },
            set: { completed in
                let next = !completed
                guard let current = currentLog(log.id) else { return }
                if next, !current.skipped { beforeSkip[current.id] = WorkoutReceipt.editInput(current) }
                let draft = WorkoutReceipt.skipInput(for: current, skipped: next, remembered: beforeSkip[current.id])
                saveSetEdit(current.id, draft: draft)
            }
        )
    }

    private func plannedUnit(_ log: WorkoutLog) -> String? {
        retypedUnits[log.id] ?? session.data.exercises.first { $0.id == log.exerciseID }?.repUnit
    }

    private func factValues(_ log: WorkoutLog) -> Binding<ExerciseFactValues> {
        Binding(
            get: {
                let current = currentLog(log.id) ?? log
                return ExerciseFactValues(
                    reps: current.reps,
                    signedLoadKG: current.weightKG,
                    rir: current.rir,
                    durationSeconds: current.durationSeconds,
                    distanceMeters: current.distanceMeters,
                    contacts: current.contacts,
                    rounds: current.rounds,
                    workSeconds: current.workSeconds,
                    recoverySeconds: current.recoverySeconds,
                    rirDefaulted: current.rirDefaulted
                )
            },
            set: { values in
                guard let current = currentLog(log.id) else { return }
                var draft = WorkoutReceipt.editInput(current, plannedUnit: plannedUnit(current))
                // Emptying a time or a count to type a new one keeps its field.
                retypedUnits[log.id] = draft.repUnit ?? "reps"
                draft.reps = values.reps
                draft.weightKG = values.signedLoadKG
                draft.rir = values.rir
                if values.rirWasEdited { draft.rirDefaulted = false }
                draft.durationSeconds = values.durationSeconds
                draft.distanceMeters = values.distanceMeters
                draft.contacts = values.contacts
                draft.rounds = values.rounds
                draft.workSeconds = values.workSeconds
                draft.recoverySeconds = values.recoverySeconds
                saveSetEdit(current.id, draft: draft)
            }
        )
    }

    private func saveSetEdit(_ id: UUID, draft: WorkoutSetInput) {
        guard let operation = session.accountOperationLease() else { return }
        pendingSetEdits[id] = draft
        guard !isSavingSetEdits else { return }
        isSavingSetEdits = true
        Task {
            defer {
                pendingSetEdits.removeAll()
                isSavingSetEdits = false
            }
            do {
                // Each save writes the whole set. Keep the newest edit visible while older edits finish.
                while let (id, draft) = pendingSetEdits.first {
                    _ = try await session.updateWorkoutLog(id: id, draft: draft, operation: operation)
                    if pendingSetEdits[id] == draft { pendingSetEdits.removeValue(forKey: id) }
                }
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func progressLabel(_ progress: ExerciseProgress) -> String {
        switch progress {
        case .improved: return "Improved from last time"
        case .maintained: return "Matched last time"
        case .regressed: return "Below last time"
        case .adherence: return "Completed"
        case .incomparable: return "Needs matching facts to compare"
        }
    }
}

private struct WorkoutTimingEditor: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    let receipt: WorkoutSession
    let timeZone: TimeZone
    let onSaved: () -> Void
    @State private var workoutDay: Date
    @State private var start: Date
    @State private var finish: Date
    @State private var includeStart: Bool
    @State private var isSaving = false
    @State private var errorKey: String?

    init(receipt: WorkoutSession, timeZone: TimeZone, onSaved: @escaping () -> Void) {
        self.receipt = receipt
        self.timeZone = timeZone
        self.onSaved = onSaved
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.date(from: receipt.date) ?? .now
        let recordedStart = ExternalWorkoutImport.parseTimestamp(receipt.startedAt)
        let recordedFinish = ExternalWorkoutImport.parseTimestamp(receipt.completedAt)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // No time on record: propose now for today, else midday, so a typed duration stays inside the workout's day.
        let unrecorded = calendar.isDateInToday(day) ? Date() : calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        let anchor = recordedStart ?? recordedFinish ?? unrecorded
        let delta = calendar.dateComponents([.day], from: calendar.startOfDay(for: anchor), to: calendar.startOfDay(for: day)).day ?? 0
        let proposedStart = calendar.date(byAdding: .day, value: delta, to: recordedStart ?? recordedFinish ?? unrecorded) ?? day
        let proposedFinish = calendar.date(byAdding: .day, value: delta, to: recordedFinish ?? recordedStart ?? unrecorded) ?? day
        _workoutDay = State(initialValue: day)
        _start = State(initialValue: proposedStart)
        _finish = State(initialValue: proposedFinish)
        _includeStart = State(initialValue: recordedStart != nil)
    }

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = timeZone
        return value
    }

    private var dateKey: String {
        let parts = calendar.dateComponents([.year, .month, .day], from: workoutDay)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private var daySelection: Binding<Date> {
        Binding(get: { workoutDay }, set: { next in
            let delta = calendar.dateComponents([.day], from: calendar.startOfDay(for: workoutDay), to: calendar.startOfDay(for: next)).day ?? 0
            start = calendar.date(byAdding: .day, value: delta, to: start) ?? start
            finish = calendar.date(byAdding: .day, value: delta, to: finish) ?? finish
            workoutDay = includeStart ? start : finish
            errorKey = nil
        })
    }

    private var startSelection: Binding<Date> {
        Binding(get: { start }, set: { next in
            start = next
            workoutDay = next
            errorKey = nil
        })
    }

    private var finishSelection: Binding<Date> {
        Binding(get: { finish }, set: { next in
            finish = next
            if !includeStart { workoutDay = next }
            errorKey = nil
        })
    }

    /// The workout's length in minutes, typed directly: it places the start that long before the finish.
    private var durationMinutes: Binding<String> {
        Binding(get: {
            guard includeStart, finish > start else { return "" }
            return String(max(1, Int((finish.timeIntervalSince(start) / 60).rounded())))
        }, set: { next in
            errorKey = nil
            if let begun = WorkoutReceipt.start(finishing: finish, afterMinutes: Int(typed: next.filter(\.isNumber)) ?? 0) {
                includeStart = true
                start = begun
                workoutDay = begun
            } else {
                includeStart = false
                workoutDay = finish
            }
        })
    }

    private var startIncluded: Binding<Bool> {
        Binding(get: { includeStart }, set: { next in
            includeStart = next
            workoutDay = next ? start : finish
            errorKey = nil
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(language.text("Workout date"), selection: daySelection, in: ...Date(), displayedComponents: .date)
                        .accessibilityIdentifier("workout-timing-date")
                    LabeledContent(language.text("Duration")) {
                        HStack(spacing: 6) {
                            TextField("0", text: durationMinutes)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 90)
                                .accessibilityLabel(language.text("Duration"))
                                .accessibilityIdentifier("workout-timing-duration")
                            Text(language.text("min"))
                        }
                    }
                    Toggle(language.text("Include start time"), isOn: startIncluded)
                    if includeStart {
                        DatePicker(language.text("Started"), selection: startSelection, displayedComponents: [.date, .hourAndMinute])
                            .accessibilityIdentifier("workout-timing-start")
                    }
                    DatePicker(language.text("Finished"), selection: finishSelection, displayedComponents: [.date, .hourAndMinute])
                        .accessibilityIdentifier("workout-timing-finish")
                } footer: {
                    Text(language.text("Times use your Settings time zone.") + " " + timeZone.identifier)
                }
                if receipt.completedAt == nil {
                    Text(language.text("Finish time was not recorded. Enter it to correct this receipt."))
                        .font(APEXFont.body(13, cap: 36))
                }
                if let errorKey {
                    Text(language.text(errorKey))
                        .foregroundStyle(APEXColor.danger)
                        .accessibilityIdentifier("workout-timing-error")
                }
            }
            .disabled(isSaving)
            // Past this size "Trainingsdatum" and "entrenamiento" are wider than a row.
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .navigationTitle(language.text("Workout"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text(isSaving ? "Saving…" : "Save")) { save() }
                        .disabled(isSaving)
                        .accessibilityIdentifier("workout-timing-save")
                }
            }
        }
        .environment(\.timeZone, timeZone)
        .environment(\.locale, language.language.locale)
    }

    private func save() {
        guard !isSaving else { return }
        guard finish <= Date().addingTimeInterval(60), !includeStart || start <= finish else {
            errorKey = "Choose a valid workout date and time."
            return
        }
        guard let operation = session.accountOperationLease(), operation.ownerID == receipt.userID else {
            errorKey = "Could not save the workout time. Try again."
            return
        }
        isSaving = true
        errorKey = nil
        Task { @MainActor in
            defer { isSaving = false }
            do {
                let saved = try await session.updateCompletedWorkoutTiming(
                    id: receipt.id, date: dateKey, startedAt: includeStart ? start : nil,
                    completedAt: finish, operation: operation
                )
                guard session.accountOperationIsCurrent(operation) else { return }
                if saved { onSaved() }
                else { errorKey = "Choose a valid workout date and time." }
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                errorKey = "Could not save the workout time. Try again."
            }
        }
    }
}

/// A permanent, date-owned trail of finished work. The compact card is the
/// visual receipt; expanding it exposes the full receipt and corrections.
extension AppSession {
    /// The time zone chosen in Settings, else the phone's.
    var settingsTimeZone: TimeZone {
        data.accountTimeZone
    }
}

extension LanguageState {
    func receiptDuration(_ minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(rest) \(shortText("min"))" }
        let wholeHours = "\(hours)\(shortText("h"))"
        return rest == 0 ? wholeHours : "\(wholeHours) \(rest)\(shortText("min"))"
    }

    /// A recording's own type name, as the Watch named it.
    func workoutName(of recording: ImportedActivity) -> String {
        language == .english ? recording.activity : text(recording.workoutNameKey ?? recording.activity)
    }

    /// A recording's start and finish, as "12:10 – 12:35" in the reader's language.
    func timeSpan(of recording: ImportedActivity, timeZone: TimeZone) -> String? {
        guard let start = ExternalWorkoutImport.parseTimestamp(recording.startedAt),
              let end = ExternalWorkoutImport.parseTimestamp(recording.endedAt), end > start else { return nil }
        return timeSpan(DateInterval(start: start, end: end), timeZone: timeZone)
    }

    func timeSpan(_ interval: DateInterval, timeZone: TimeZone) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = language.locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: interval.start, to: interval.end)
    }
}

/// Both the Dayline receipt and Finished Workouts read this same Watch summary.
/// Keep the saved FITR MAX interval in the timing editor, separate from recorded minutes.
private struct ReceiptWatchSummary: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var saving = false
    @State private var failed = false
    let workoutID: UUID
    let recordings: [ImportedActivity]
    var available: [ImportedActivity] = []
    var editable = false

    var body: some View {
        if !recordings.isEmpty || !available.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if let first = recordings.first {
                    summary
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("linked-wearable-evidence-\(first.id.uuidString.lowercased())")
                }
                if editable && !available.isEmpty {
                    Menu {
                        ForEach(available, id: \.id) { item in
                            Button([language.workoutName(of: item), details(item), item.source].joined(separator: " · ")) {
                                change(item, attach: true)
                            }
                        }
                    } label: {
                        Label(language.text("FROM YOUR WATCH"), systemImage: "plus.circle.fill")
                            .font(APEXFont.body(13, weight: .bold))
                            .foregroundStyle(APEXColor.violet)
                            .frame(minHeight: 40)
                    }
                    .accessibilityIdentifier("workout-receipt-add-watch")
                }
                if failed {
                    Text(language.text("Could not save the workout time. Try again."))
                        .font(APEXFont.body(12, weight: .bold))
                        .foregroundStyle(APEXColor.amberDeep)
                }
            }
            .disabled(saving)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(APEXColor.cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).stroke(APEXColor.cyan.opacity(0.18)) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workout-receipt-watch-time")
        }
    }

    private var summary: some View {
        let totals = WearableWorkoutLinking.totals(of: recordings)
        return VStack(alignment: .leading, spacing: 8) {
            Label(language.text("FROM YOUR WATCH"), systemImage: "applewatch")
                .font(APEXFont.mono(10, weight: .bold))
                .foregroundStyle(APEXColor.cyan)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { metrics(totals) }
                VStack(alignment: .leading, spacing: 8) { metrics(totals) }
            }
            ForEach(recordings, id: \.id) { item in
                Divider()
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.workoutName(of: item))
                            .font(APEXFont.body(13, weight: .bold, cap: 30))
                        Text(details(item))
                            .font(APEXFont.mono(11, weight: .semibold))
                        Text(item.source)
                            .font(APEXFont.body(11))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if editable {
                        Spacer(minLength: 0)
                        Menu {
                            Button(language.text("Not this workout")) { change(item, attach: false) }
                                .accessibilityIdentifier("workout-receipt-not-this-workout")
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(APEXColor.violet)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(language.text("Not this workout") + " · " + details(item))
                    }
                }
            }
            Text(language.text("Device metrics are read-only and are not added to HealthKit energy twice."))
                .font(APEXFont.body(10, weight: .semibold))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(APEXColor.ink)
    }

    @ViewBuilder
    private func metrics(_ totals: WearableWorkoutLinking.Totals) -> some View {
        metric("Duration", language.receiptDuration(totals.durationMinutes))
            .accessibilityIdentifier("workout-receipt-duration")
        if let energy = totals.activeEnergyKcal {
            metric("Active energy", language.format("%d kcal", Int(energy.rounded())))
        }
        if let distance = totals.distanceKM {
            metric("Distance", language.format("%.2f km", distance))
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(language.text(title)).font(APEXFont.body(11, weight: .semibold))
                .foregroundStyle(APEXColor.secondaryInk)
            Text(value).font(APEXFont.display(20))
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func details(_ item: ImportedActivity) -> String {
        [language.timeSpan(of: item, timeZone: session.settingsTimeZone),
         language.receiptDuration(item.durationMinutes),
         item.activeEnergyKcal.map { language.format("%d kcal", Int($0.rounded())) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func change(_ item: ImportedActivity, attach: Bool) {
        guard !saving, let operation = session.accountOperationLease() else { return }
        saving = true
        failed = false
        Task {
            defer { saving = false }
            do {
                if attach {
                    let saved = try await session.attachWatchRecording(item.id, to: workoutID, operation: operation)
                    failed = !saved
                } else {
                    try await session.separateWatchRecordings([item.id], from: workoutID, operation: operation)
                }
            } catch {
                failed = session.accountOperationIsCurrent(operation)
            }
        }
    }
}

struct CompletedWorkoutHistoryCards: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var expanded: Set<UUID> = []
    @State private var receipt: FinishedSession?
    @State private var pendingDeletion: WorkoutReceipt.HistoryItem?
    @State private var pendingHide: ImportedActivity?
    @State private var revealedSessionID: UUID?
    @State private var swipingSessionID: UUID?
    @State private var liveRevealOffset: CGFloat = 0

    let date: String?
    var accent: Color = APEXColor.teal
    var limit: Int? = nil
    private let revealWidth: CGFloat = 82

    private var history: [WorkoutReceipt.FinishedHistoryItem] {
        WorkoutReceipt.finishedHistory(
            sessions: session.data.workoutSessions,
            days: session.data.programDays,
            importedActivities: session.data.importedActivities,
            logs: session.data.workoutLogs,
            exercises: session.data.exercises,
            separations: session.profile.map {
                WearableWorkoutLinking.separations(in: session.data.settings, ownerID: $0.userID)
            } ?? [:],
            date: date,
            ownerID: session.profile?.userID,
            limit: limit
        )
    }

    var body: some View {
        if !history.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                StackingRow {
                    Text(language.text("FINISHED WORKOUTS"))
                        .font(APEXFont.mono(9, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(APEXColor.green)
                    if !textSize.isAccessibilitySize { Spacer() }
                    Text(history.count == 1 ? language.text("1 session") : language.format("%d sessions", history.count))
                        .font(APEXFont.mono(8, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                .padding(.horizontal, 4)

                ForEach(history) { item in
                    switch item {
                    case let .apex(apex):
                        apexHistoryCard(apex)
                    case let .external(external):
                        externalHistoryCard(external)
                    }
                }
            }
            .sheet(item: $receipt) { finished in
                WorkoutReceiptSheet(sessionID: finished.id) { receipt = nil }
                    .environment(session)
            }
            .alert(
                language.text("Delete this finished workout?"),
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                presenting: pendingDeletion
            ) { item in
                Button(language.text("Delete workout"), role: .destructive) {
                    guard let operation = session.accountOperationLease() else { return }
                    pendingDeletion = nil
                    Task {
                        do {
                            guard try await session.deleteCompletedWorkoutSession(
                                id: item.id,
                                operation: operation
                            ) else { return }
                            guard session.accountOperationIsCurrent(operation) else { return }
                            revealedSessionID = nil
                            expanded.remove(item.id)
                        } catch is CancellationError {
                            return
                        } catch {
                            guard session.accountOperationIsCurrent(operation) else { return }
                            session.showAlert(for: error)
                        }
                    }
                }
                Button(language.text("Cancel"), role: .cancel) { pendingDeletion = nil }
            } message: { _ in
                Text(language.text("Its receipt and recorded sets will be removed from your history and progression."))
            }
            .alert(
                language.text("Hide this Apple Health workout from FITR MAX?"),
                isPresented: Binding(
                    get: { pendingHide != nil },
                    set: { if !$0 { pendingHide = nil } }
                ),
                presenting: pendingHide
            ) { item in
                Button(language.text("Hide from FITR MAX"), role: .destructive) {
                    guard let operation = session.accountOperationLease() else { return }
                    pendingHide = nil
                    Task {
                        do {
                            guard try await session.hideExternalWorkoutFromAPEX(
                                id: item.id,
                                operation: operation
                            ) else { return }
                            guard session.accountOperationIsCurrent(operation) else { return }
                            expanded.remove(item.id)
                            revealedSessionID = nil
                        } catch is CancellationError {
                            return
                        } catch {
                            guard session.accountOperationIsCurrent(operation) else { return }
                            session.showAlert(for: error)
                        }
                    }
                }
                Button(language.text("Cancel"), role: .cancel) { pendingHide = nil }
            } message: { _ in
                Text(language.text("The original workout stays in Apple Health."))
            }
        }
    }

    private func revealOffset(for id: UUID) -> CGFloat {
        if swipingSessionID == id { return liveRevealOffset }
        return revealedSessionID == id ? -revealWidth : 0
    }

    private func updateReveal(id: UUID, translation: CGSize, expanded: Bool) {
        guard !expanded, abs(translation.width) > abs(translation.height) else { return }
        let base: CGFloat = revealedSessionID == id ? -revealWidth : 0
        swipingSessionID = id
        liveRevealOffset = max(-revealWidth, min(0, base + translation.width))
    }

    private func finishReveal(id: UUID, translation: CGSize, expanded: Bool) {
        guard !expanded, abs(translation.width) > abs(translation.height) else {
            swipingSessionID = nil
            liveRevealOffset = 0
            return
        }
        let base: CGFloat = revealedSessionID == id ? -revealWidth : 0
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            revealedSessionID = base + translation.width < -revealWidth / 3 ? id : nil
            swipingSessionID = nil
            liveRevealOffset = 0
        }
    }

    private func apexHistoryCard(_ item: WorkoutReceipt.HistoryItem) -> some View {
        let isExpanded = expanded.contains(item.id)
        let logs = WorkoutLogOrder.performedOrder(session.data, sessionID: item.id)
        let summary = WorkoutReceipt.summarize(logs, exercises: session.data.exercises)
        // A workout without its own time shows when its Watch recording says it was done.
        let watchTime = item.linkedWearables.count == 1 && WearableWorkoutLinking.ownTime(of: item.session) == nil
            ? item.linkedWearable.flatMap { language.timeSpan(of: $0, timeZone: session.settingsTimeZone) } : nil
        let time = watchTime ?? item.session.completedAt.flatMap { Self.timeText($0, timeZone: session.settingsTimeZone) }
        let currentRevealOffset = revealOffset(for: item.id)

        return ZStack(alignment: .trailing) {
            if WorkoutReceipt.collapsedDeleteTrayVisible(
                isExpanded: isExpanded,
                revealOffset: currentRevealOffset
            ) {
                Button {
                    pendingDeletion = item
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .black))
                        Text(language.text("DELETE"))
                            .font(APEXFont.mono(7, weight: .bold, cap: 16))
                    }
                    .foregroundStyle(.white)
                    .frame(width: revealWidth)
                    .frame(maxHeight: .infinity)
                    .background(APEXColor.danger)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("completed-workout-delete-\(item.id.uuidString.lowercased())")
            }

            VStack(spacing: 0) {
            Button {
                withAnimation(.snappy) {
                    if revealedSessionID == item.id {
                        revealedSessionID = nil
                    } else if isExpanded {
                        expanded.remove(item.id)
                    } else {
                        expanded.insert(item.id)
                    }
                }
            } label: {
                StackingRow(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(APEXColor.green, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text(item.isQuickLog ? "QUICK LOG COMPLETE" : "TRACKED WORKOUT COMPLETE"))
                            .font(APEXFont.mono(8, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(APEXColor.green)
                        Text(language.text(item.title))
                            .font(APEXFont.display(17, cap: 37))
                            .foregroundStyle(APEXColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text([
                            language.dateKey(item.session.date),
                            time,
                            summary.workingSets == 1
                                ? language.text("1 working set") : language.format("%d working sets", summary.workingSets),
                            summary.movements == 1
                                ? language.text("1 movement") : language.format("%d movements", summary.movements),
                            item.linkedWearable == nil ? nil : language.shortText("Wearable linked"),
                        ].compactMap { $0?.split(separator: " ", maxSplits: 1).joined(separator: "\u{00A0}") }.joined(separator: " · "))
                            .font(APEXFont.mono(8, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    if !textSize.isAccessibilitySize { Spacer(minLength: 4) }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(APEXColor.green)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(
                "completed-workout-\(isExpanded ? "expanded-" : "")\(item.id.uuidString.lowercased())"
            )
            .accessibilityValue(language.text(isExpanded ? "Expanded" : "Collapsed"))

            if isExpanded {
                Divider().overlay(.white.opacity(0.9))
                HStack(alignment: .top, spacing: 8) {
                    TileRow(spacing: 8) {
                        historyMetric("Loaded volume", value: summary.volumeUnknown ? "—" : language.format("%.0f kg", summary.loadedVolumeKG.rounded()) + summary.volumeMarker)
                        historyMetric("Working sets", value: String(summary.workingSets))
                        historyMetric("Movements", value: String(summary.movements))
                    }
                    Button {
                        pendingDeletion = item
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .black))
                            .foregroundStyle(APEXColor.danger)
                            .frame(width: 38, height: 38)
                            .background(APEXColor.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(APEXColor.danger.opacity(0.20), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("Delete workout"))
                    .accessibilityIdentifier("completed-workout-expanded-delete-\(item.id.uuidString.lowercased())")
                }
                .padding(.horizontal, 15)
                .padding(.top, 12)

                // As on the receipt, the sets below show one dumbbell and one side.
                if summary.volumeBeyondTyped {
                    Text(language.text("Each dumbbell and each side counts."))
                        .font(APEXFont.body(10))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 15)
                        .padding(.top, 6)
                        .accessibilityIdentifier("completed-workout-moved-note")
                }

                if !item.linkedWearables.isEmpty {
                    ReceiptWatchSummary(workoutID: item.id, recordings: item.linkedWearables)
                        .padding(.horizontal, 15)
                        .padding(.top, 10)
                }

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(WorkoutReceipt.grouped(logs), id: \.name) { group in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(language.text(group.name))
                                .font(APEXFont.body(13, weight: .bold, cap: 23))
                                .foregroundStyle(APEXColor.ink)
                            ForEach(group.logs) { log in
                                StackingRow(alignment: .top, spacing: 10) {
                                    Text(language.format("SET %d", log.setNumber))
                                        .font(APEXFont.mono(8, weight: .bold))
                                        .foregroundStyle(APEXColor.secondaryInk)
                                    // A figure and its unit stay on one line at the large sizes.
                                    Text(ExerciseLogging.factSummary(log).map {
                                        ExerciseLogging.localized($0, language: language).split(separator: " ", maxSplits: 1)
                                            .joined(separator: textSize >= .xxxLarge ? "\u{00A0}" : " ")
                                    }.joined(separator: " · "))
                                        .font(APEXFont.mono(9, weight: .semibold))
                                        .foregroundStyle(APEXColor.ink)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.white.opacity(0.68), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top, 2)

                Button {
                    receipt = FinishedSession(id: item.id)
                } label: {
                    Text(language.text("View and edit sets"))
                        .font(APEXFont.body(12, weight: .bold))
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .foregroundStyle(.white)
                        .background(accent.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(15)
                .padding(.top, -4)
            }
        }
        .background(
            LinearGradient(
                colors: [APEXColor.green.opacity(0.10), .white.opacity(0.76), APEXColor.cyan.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 25, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .stroke(.white.opacity(0.9), lineWidth: 1)
        }
        .overlay(alignment: .bottom) {
            if !isExpanded {
                LinearGradient(colors: [.clear, APEXColor.cyan.opacity(0.12)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 18)
                    .clipShape(.rect(bottomLeadingRadius: 25, bottomTrailingRadius: 25))
                    .allowsHitTesting(false)
            }
        }
        .offset(x: isExpanded ? 0 : currentRevealOffset)
        }
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .highPriorityGesture(
            DragGesture(minimumDistance: 16)
                .onChanged { value in
                    updateReveal(id: item.id, translation: value.translation, expanded: isExpanded)
                }
                .onEnded { value in
                    finishReveal(id: item.id, translation: value.translation, expanded: isExpanded)
                }
        )
    }

    private func externalHistoryCard(_ item: ImportedActivity) -> some View {
        let isExpanded = expanded.contains(item.id)
        let title = language.workoutName(of: item)
        let dateText = WorkoutReceipt.externalDateText(
            item.startedAt ?? item.date,
            locale: language.language.locale,
            timeZone: session.settingsTimeZone
        )
        let metadata = [
            item.source,
            dateText,
            language.receiptDuration(item.durationMinutes),
        ].filter { $0.isEmpty == false }.joined(separator: " · ")
        let currentRevealOffset = revealOffset(for: item.id)

        return ZStack(alignment: .trailing) {
            if WorkoutReceipt.collapsedDeleteTrayVisible(
                isExpanded: isExpanded,
                revealOffset: currentRevealOffset
            ) {
                Button {
                    pendingHide = item
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "eye.slash.fill")
                            .font(.system(size: 14, weight: .black))
                        Text(language.shortText("Hide from FITR MAX"))
                            .font(APEXFont.mono(6, weight: .bold, cap: 13))
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.white)
                    .frame(width: revealWidth)
                    .frame(maxHeight: .infinity)
                    .background(APEXColor.cyan)
                }
                .buttonStyle(.plain)
                .accessibilityHint(language.text("The original workout stays in Apple Health."))
                .accessibilityIdentifier("external-workout-swipe-hide-\(item.id.uuidString.lowercased())")
            }

            VStack(spacing: 0) {
            Button {
                withAnimation(.snappy) {
                    if revealedSessionID == item.id { revealedSessionID = nil }
                    else if isExpanded { expanded.remove(item.id) }
                    else { expanded.insert(item.id) }
                }
            } label: {
                StackingRow(alignment: .top, spacing: 12) {
                    Image(systemName: "heart.text.square.fill")
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(APEXColor.cyan.gradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.shortText("APPLE HEALTH"))
                            .font(APEXFont.mono(8, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(APEXColor.cyan)
                        Text(title)
                            .font(APEXFont.display(17, cap: 36))
                            .foregroundStyle(APEXColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(metadata)
                            .font(APEXFont.mono(8, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !textSize.isAccessibilitySize { Spacer(minLength: 4) }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(APEXColor.cyan)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(
                "external-workout-\(isExpanded ? "expanded-" : "")\(item.id.uuidString.lowercased())"
            )
            .accessibilityLabel(title)
            .accessibilityValue(language.text(isExpanded ? "Expanded" : "Collapsed"))

            if isExpanded {
                Divider().overlay(.white.opacity(0.9))
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 200 : 92), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    historyMetric("Duration", value: language.receiptDuration(item.durationMinutes))
                    if let energy = item.activeEnergyKcal {
                        historyMetric("Active energy", value: language.format("%d kcal", Int(energy.rounded())))
                    }
                    if let distance = item.distanceKM {
                        historyMetric("Distance", value: language.format("%.2f km", distance))
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top, 12)

                VStack(alignment: .leading, spacing: 5) {
                    Text(language.text("READ-ONLY RECEIPT"))
                        .font(APEXFont.mono(8, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(APEXColor.cyan)
                    Text(language.text("Imported from Apple Health. This receipt is read-only in FITR MAX."))
                        .font(APEXFont.body(12))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15)
                .padding(.top, 12)

                Button {
                    pendingHide = item
                } label: {
                    Text(language.shortText("Hide from FITR MAX"))
                        .font(APEXFont.body(12, weight: .bold))
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .foregroundStyle(APEXColor.danger)
                        .background(
                            APEXColor.danger.opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityHint(language.text("The original workout stays in Apple Health."))
                .accessibilityIdentifier("external-workout-hide-\(item.id.uuidString.lowercased())")
                .padding(15)
                .padding(.top, -4)
            }
        }
        .background(
            LinearGradient(
                colors: [APEXColor.cyan.opacity(0.11), .white.opacity(0.78), APEXColor.teal.opacity(0.07)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 25, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .stroke(.white.opacity(0.9), lineWidth: 1)
        }
        .offset(x: isExpanded ? 0 : currentRevealOffset)
        }
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .highPriorityGesture(
            DragGesture(minimumDistance: 16)
                .onChanged { value in
                    updateReveal(id: item.id, translation: value.translation, expanded: isExpanded)
                }
                .onEnded { value in
                    finishReveal(id: item.id, translation: value.translation, expanded: isExpanded)
                }
        )
    }

    private func historyMetric(_ label: String, value: String) -> some View {
        VStack(spacing: 3) {
            WholeWordText(text: language.text(label).uppercased())
                .font(APEXFont.mono(7, weight: .bold))
                .foregroundStyle(APEXColor.secondaryInk)
                .lineLimit(2...)
            Text(value)
                .font(APEXFont.mono(12, weight: .bold))
                .foregroundStyle(APEXColor.ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(.white.opacity(0.68), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// The finish time as the trainee's clock read it; the saved stamp is UTC.
    static func timeText(_ iso: String, timeZone: TimeZone) -> String? {
        guard let finished = ExternalWorkoutImport.parseTimestamp(iso) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: finished)
    }

}

/// The reward moment on a fresh receipt: each medal the workout earned lands once, with a gleam across the metal.
/// Reduce Motion shows the same medals still.
private struct NewMedalsCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var landed = false
    @State private var gleam: CGFloat = -1
    let medals: [SkillMedals.Award]

    private var top: SkillMedals.Level { medals.compactMap { $0.gained.last }.max() ?? .bronze }

    var body: some View {
        // A medal's name never breaks inside a word: when it does not fit beside its disc, every disc sits above,
        // and at the largest text sizes, where "Bronzemedaille" is wider than any phone, the metal alone is named.
        ViewThatFits(in: .horizontal) {
            rows(AnyLayout(HStackLayout(spacing: 16)), name: \.medalName)
            rows(AnyLayout(VStackLayout(alignment: .leading, spacing: 10)), name: \.medalName)
            rows(AnyLayout(VStackLayout(alignment: .leading, spacing: 10)), name: \.name)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MedalGlass(glow: top.metal.mid, cornerRadius: 28))
        .accessibilityIdentifier("workout-receipt-new-medals")
        .sensoryFeedback(.success, trigger: landed)
        .onAppear {
            guard !reduceMotion else {
                landed = true
                return
            }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.6)) { landed = true }
            withAnimation(.easeInOut(duration: 0.9).delay(0.45)) { gleam = 1 }
        }
    }

    private func rows(_ row: AnyLayout, name: KeyPath<SkillMedals.Level, String>) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(medals, id: \.standing.drill.movementID) { award in
                let medal = award.standing
                if let level = award.gained.last {
                    row {
                        VStack(spacing: -5) {
                            MedalDisc(level: level, size: 76, movementID: medal.drill.movementID)
                                .overlay {
                                    LinearGradient(colors: [.clear, .white.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                                        .frame(width: 22)
                                        .rotationEffect(.degrees(18))
                                        .offset(x: gleam * 76)
                                        .frame(width: 76, height: 76)
                                        .mask(Circle())
                                        .blendMode(.plusLighter)
                                }
                                .scaleEffect(landed ? 1 : 0.5)
                                .opacity(landed ? 1 : 0)
                            if award.gained.count > 1 {
                                HStack(spacing: -3) {
                                    ForEach(award.gained.dropLast(), id: \.self) { tier in
                                        MedalDisc(level: tier, size: 30)
                                    }
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text(level[keyPath: name]))
                                .font(APEXFont.display(22))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel(language.text(level.medalName))
                            if award.gained.count > 1 {
                                Text("+ " + award.gained.dropLast().map { language.text($0.name) }.joined(separator: " · "))
                                    .font(APEXFont.body(14, weight: .bold))
                                    .foregroundStyle(level.metal.light)
                            }
                            Text((medal.drill.bronze == nil ? "" : language.text("Chapter 2") + " · ") + language.text(medal.drill.name))
                                .font(APEXFont.body(16, weight: .bold))
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                            Text(medal.current(language))
                                .font(APEXFont.body(14, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.74))
                                .fixedSize(horizontal: false, vertical: true)
                                // Wraps in the width left, so only the medal's name picks the layout.
                                .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
