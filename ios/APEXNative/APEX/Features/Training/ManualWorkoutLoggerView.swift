import SwiftUI

/*
 * Quick log: what you actually did, when it was not what was planned.
 *
 * A port of src/components/workout/ManualWorkoutLogger.tsx. Movements come from
 * the same catalogue the studio searches, sets carry reps and load, and a
 * treadmill entry records distance, incline and duration instead of sets.
 */
struct ManualWorkoutLoggerView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared

    let date: String
    var editing: WorkoutSession?
    var onSaved: () -> Void = {}

    @State private var title = ""
    @State private var day: String
    @State private var didLoad = false
    @State private var exercises: [ManualWorkout.ExerciseDraft] = []
    @State private var recent: [(item: ExerciseCatalogItem, last: [WorkoutLog])] = []
    /// What the sets of a picked movement were last time, as it was when they were filled in.
    @State private var lastTimeLines: [UUID: String] = [:]
    @State private var query = ""
    @State private var showSearch = false
    @State private var problem: String?
    @State private var draftReceiptID = UUID()
    @State private var isSaving = false
    @State private var receipt: FinishedSession?
    @State private var watchChoice: WearableLinkRequest = .automatic
    @State private var watchOffers = WatchOffers()

    init(date: String, editing: WorkoutSession? = nil, onSaved: @escaping () -> Void = {}) {
        self.date = date
        self.editing = editing
        self.onSaved = onSaved
        _day = State(initialValue: editing?.date ?? date)
    }

    private var canSave: Bool {
        !exercises.isEmpty && exercises.allSatisfy { draft in
            if let treadmill = draft.treadmill {
                return treadmill.durationMinutes > 0 && treadmill.distanceKM > 0
            }
            let descriptor = ExerciseLogging.descriptor(
                movementNamed: draft.name,
                movementID: draft.movementID
            )
            return descriptor.isSupported && !draft.sets.isEmpty && draft.sets.allSatisfy {
                ManualWorkout.hasFacts($0, descriptor: descriptor)
            }
        }
    }

    private var receiptID: UUID { editing?.id ?? draftReceiptID }

    /// The day's Watch recordings this workout can be, its kind first. None once it has a recording of its own.
    private func freshWatchOffers() -> WatchOffers {
        guard let ownerID = session.accountOperationLease()?.ownerID,
              !session.data.importedActivities.contains(where: { $0.userID == ownerID && $0.apexWorkoutSessionID == receiptID })
        else { return WatchOffers() }
        let logs = ManualWorkout.logs(userID: ownerID, sessionID: receiptID, exercises: exercises, base: .now)
        return WearableWorkoutLinking.suggestions(for: logs, on: day, sessionID: receiptID, in: session.data, ownerID: ownerID)
    }

    /// What the offers depend on. Finding them pairs the whole Watch history, so they are found again when one of these
    /// changes, not on every keystroke: the kinds the sets name, not the numbers typed into them. Unchanged rows compare
    /// by reference, so the check is cheap.
    private struct OfferInputs: Equatable {
        var ownerID: UUID
        var day: String
        var modes: Set<TrainingProfile90.Mode>
        var recordings: [ImportedActivity]
        var workouts: [WorkoutSession]
        var sets: [WorkoutLog]
        var exercises: [Exercise]
        var settings: UserSettings?
    }

    private var offerInputs: OfferInputs? {
        guard let ownerID = session.accountOperationLease()?.ownerID else { return nil }
        let logs = ManualWorkout.logs(userID: ownerID, sessionID: receiptID, exercises: exercises, base: .now)
        let units = TrainingProfile90.units(of: session.data.exercises, ownerID: ownerID)
        return OfferInputs(ownerID: ownerID, day: day, modes: TrainingProfile90.modes(of: logs, units: units),
                           recordings: session.data.importedActivities, workouts: session.data.workoutSessions,
                           sets: session.data.workoutLogs, exercises: session.data.exercises, settings: session.data.settings)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !watchOffers.all.isEmpty {
                        watchCard(watchOffers)
                    }

                    GlassCard(radius: 24, padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(language.text("QUICK LOG"))
                                .font(APEXFont.mono(9, weight: .bold))
                                .tracking(1.6)
                                .foregroundStyle(APEXColor.cyan)
                            TextField(language.text("Workout name"), text: $title)
                                .font(APEXFont.display(19, cap: 24))
                                .textInputAutocapitalization(.words)
                                .accessibilityIdentifier("manual-workout-title")
                            StackingRow {
                                Text(language.text("Date"))
                                    .font(APEXFont.body(13, weight: .semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityHidden(true)
                                DatePicker(
                                    language.text("Date"),
                                    selection: Binding(
                                        get: { ISO8601DateFormatter.apexDateOnly.date(from: day) ?? .now },
                                        set: { day = $0.apexDateKey }
                                    ),
                                    in: ...session.data.accountCalendarDate(),
                                    displayedComponents: .date
                                )
                                .labelsHidden()
                                .accessibilityIdentifier("manual-workout-date")
                                .accessibilityValue(day)
                            }
                        }
                    }

                    ForEach($exercises) { $draft in
                        exerciseCard($draft)
                    }

                    if exercises.isEmpty {
                        ForEach(recent, id: \.item.id) { recentRow($0.item, $0.last) }
                    }

                    Button {
                        showSearch = true
                    } label: {
                        Label(language.text("Add exercise"), systemImage: "plus.circle.fill")
                            .font(APEXFont.body(15, weight: .bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(.white)
                            .background(APEXColor.cyan.gradient, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("manual-workout-add")

                    if exercises.isEmpty {
                        Text(language.text("Nothing logged yet. Add the exercises you performed."))
                            .font(APEXFont.body(12, weight: .medium))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                }
                .padding(18)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(APEXBackground())
            .interactiveDismissDisabled(isSaving)
            .navigationTitle(language.text(editing == nil ? "Add Workout" : "Edit Workout"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("Save")) { save() }
                        .fontWeight(.bold)
                        .disabled(isSaving || !canSave)
                }
            }
            .sheet(isPresented: $showSearch) {
                MovementPicker(query: $query, recentIDs: recentExerciseIDs) { item in
                    add(item, lastTime(item))
                    if let ownerID = session.accountOperationLease()?.ownerID {
                        UserDefaults.standard.set(
                            ManualWorkout.rememberExercise(item.id, in: recentExerciseIDs),
                            forKey: ManualWorkout.recentExercisesKey(ownerID: ownerID)
                        )
                    }
                    query = ""
                    showSearch = false
                }
            }
            .alert(language.text(problem ?? ""), isPresented: Binding(
                get: { problem != nil }, set: { if !$0 { problem = nil } }
            )) {
                Button(language.text("OK"), role: .cancel) {}
            }
            .fullScreenCover(item: $receipt) { saved in
                WorkoutReceiptSheet(sessionID: saved.id, moment: saved.moment) {
                    receipt = nil
                    close()
                }
                .environment(session)
            }
            .onAppear(perform: load)
            .onChange(of: offerInputs, initial: true) { watchOffers = freshWatchOffers() }
        }
    }

    private func lastTime(_ item: ExerciseCatalogItem) -> [WorkoutLog] {
        guard let ownerID = session.accountOperationLease()?.ownerID else { return [] }
        return ManualWorkout.lastTime(
            item, ownerID: ownerID, through: day, sessions: session.data.workoutSessions, logs: session.data.workoutLogs
        )
    }

    private func add(_ item: ExerciseCatalogItem, _ last: [WorkoutLog]) {
        let draft = ManualWorkout.draft(picking: item, lastTime: last)
        lastTimeLines[draft.id] = last.isEmpty ? nil : line(last)
        exercises.insert(draft, at: 0)
    }

    /// "Last time 18 kg × 12, 18 kg × 11"
    private func line(_ last: [WorkoutLog]) -> String {
        language.format("Last time %@", last.map {
            ExerciseLogging.short(WorkoutReceipt.editInput($0), descriptor: ExerciseLogging.descriptor(for: $0), language: language)
        }.joined(separator: ", "))
    }

    /// A movement of the newest quick logs, one tap away with the numbers of last time.
    private func recentRow(_ item: ExerciseCatalogItem, _ last: [WorkoutLog]) -> some View {
        Button { add(item, last) } label: {
            GlassCard(radius: 20, padding: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text(item.name))
                            .font(APEXFont.body(16, weight: .bold, cap: 28))
                            .foregroundStyle(APEXColor.ink)
                        Text(line(last))
                            .font(APEXFont.body(13, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(APEXColor.cyan)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(language.text("Add exercise"))
        .accessibilityIdentifier("manual-workout-recent-\(item.id)")
    }

    private var recentExerciseIDs: [String] {
        guard let ownerID = session.accountOperationLease()?.ownerID else { return [] }
        return UserDefaults.standard.stringArray(forKey: ManualWorkout.recentExercisesKey(ownerID: ownerID)) ?? []
    }

    private func load() {
        // Returning from the movement picker must not erase the in-progress draft.
        guard !didLoad else { return }
        didLoad = true
        day = min(day, session.data.accountDay())
        guard let editing else {
            if let ownerID = session.accountOperationLease()?.ownerID {
                recent = ManualWorkout.recentMovements(
                    ownerID: ownerID, sessions: session.data.workoutSessions, logs: session.data.workoutLogs
                ).map { ($0, lastTime($0)) }.filter { !$0.1.isEmpty }
            }
            return
        }
        title = ManualWorkout.hasAutomaticTitle(editing.notes)
            ? ""
            : (ManualWorkout.title(fromNotes: editing.notes) ?? "")
        day = editing.date
        exercises = draft(for: editing)
    }

    /// Rebuilds the editable draft from the rows a previous save wrote.
    private func draft(for workout: WorkoutSession) -> [ManualWorkout.ExerciseDraft] {
        let logs = WorkoutLogOrder.performedOrder(session.data, sessionID: workout.id)
        return ManualWorkout.drafts(from: logs)
    }

    /// The Watch recording already attached, marked as coming from the Watch, with the day's others a tap away, its kind first.
    private func watchCard(_ offers: WatchOffers) -> some View {
        let attached = watchChoice.recording(among: offers)
        return GlassCard(radius: 24, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Label(language.text("FROM YOUR WATCH"), systemImage: "applewatch")
                    .font(APEXFont.mono(9, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(APEXColor.cyan)
                    .shadow(color: APEXColor.cyan.opacity(0.45), radius: 8)
                if let attached {
                    HStack(alignment: .top, spacing: 10) {
                        watchSummary(attached, prominent: true)
                        Button {
                            watchChoice = .none
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .frame(width: 30, height: 30)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(language.text("Remove"))
                        .accessibilityIdentifier("manual-workout-watch-remove")
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("manual-workout-watch-attached")
                }
                ForEach(offers.all.filter { $0.id != attached?.id }) { offer in
                    Button {
                        watchChoice = .activity(offer.id)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 17))
                                .foregroundStyle(APEXColor.cyan.gradient)
                            watchSummary(offer, prominent: false)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("manual-workout-watch-offer")
                }
            }
        }
    }

    private func watchSummary(_ recording: ImportedActivity, prominent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(language.workoutName(of: recording))
                .font(prominent ? APEXFont.display(18, cap: 31) : APEXFont.body(14, weight: .bold, cap: 32))
                .foregroundStyle(APEXColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let span = language.timeSpan(of: recording, timeZone: session.settingsTimeZone) {
                Text(span)
                    .font(APEXFont.mono(10, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .lineLimit(1)
            }
            HStack(spacing: 10) {
                Text(language.format("%d min", recording.durationMinutes)).fixedSize()
                if let energy = recording.activeEnergyKcal, energy.isFinite {
                    Text(language.format("%d kcal", Int(energy.rounded()))).fixedSize()
                }
            }
            .font(APEXFont.mono(9, weight: .bold))
            .foregroundStyle(APEXColor.cyan)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func exerciseCard(_ draft: Binding<ManualWorkout.ExerciseDraft>) -> some View {
        GlassCard(radius: 20, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                StackingRow {
                    Text(language.text(draft.wrappedValue.name))
                        .font(APEXFont.body(15, weight: .bold, cap: 26))
                    if !textSize.isAccessibilitySize { Spacer(minLength: 6) }
                    Button {
                        exercises.removeAll { $0.id == draft.wrappedValue.id }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(APEXColor.danger)
                            .frame(width: 26, height: 26)
                            .background(APEXColor.danger.opacity(0.1), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.format("Remove %@", language.text(draft.wrappedValue.name)))
                }
                if let line = lastTimeLines[draft.wrappedValue.id] {
                    Text(line)
                        .font(APEXFont.body(13, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .accessibilityIdentifier("manual-workout-last-time")
                }

                setFields(draft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func setFields(_ draft: Binding<ManualWorkout.ExerciseDraft>) -> some View {
        let descriptor = ExerciseLogging.descriptor(
            movementNamed: draft.wrappedValue.name,
            movementID: draft.wrappedValue.movementID
        )
        return VStack(spacing: 8) {
            ForEach(Array(draft.sets.enumerated()), id: \.element.id) { index, set in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(language.format("SET %d", index + 1))
                            .font(APEXFont.mono(9, weight: .bold))
                            .foregroundStyle(APEXColor.secondaryInk)
                        Spacer()
                        if draft.wrappedValue.sets.count > 1 {
                            Button {
                                draft.wrappedValue.sets.removeAll { $0.id == set.wrappedValue.id }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .font(.system(size: 18))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(language.text("Remove set"))
                        }
                    }
                    ExerciseFactFieldsView(
                        descriptor: descriptor,
                        values: factValues(set.wrappedValue),
                        weightStepKG: ExerciseCatalog.item(named: draft.wrappedValue.name)?.incrementKG ?? 0
                    )
                }
            }
            Button {
                var next = draft.wrappedValue.sets.last ?? ManualWorkout.SetDraft()
                next.id = UUID()
                next.rir = nil
                next.rirDefaulted = nil
                draft.wrappedValue.sets.append(next)
            } label: {
                Label(language.text("Add set"), systemImage: "plus")
                    .font(APEXFont.body(13, weight: .bold))
                    .foregroundStyle(APEXColor.cyan)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// Found by its id, not by its place in the list: a time field stores its number when it goes, and by then its
    /// set may be removed.
    private func factValues(_ shown: ManualWorkout.SetDraft) -> Binding<ExerciseFactValues> {
        let set = Binding<ManualWorkout.SetDraft>(
            get: { exercises.lazy.flatMap(\.sets).first { $0.id == shown.id } ?? shown },
            set: { next in
                for index in exercises.indices {
                    guard let place = exercises[index].sets.firstIndex(where: { $0.id == next.id }) else { continue }
                    exercises[index].sets[place] = next
                }
            }
        )
        return Binding(
            get: {
                ExerciseFactValues(
                    reps: set.wrappedValue.reps > 0 ? set.wrappedValue.reps : nil,
                    signedLoadKG: set.wrappedValue.weightKG,
                    rir: set.wrappedValue.rir,
                    durationSeconds: set.wrappedValue.durationSeconds,
                    distanceMeters: set.wrappedValue.distanceMeters,
                    contacts: set.wrappedValue.contacts,
                    rounds: set.wrappedValue.rounds,
                    workSeconds: set.wrappedValue.workSeconds,
                    recoverySeconds: set.wrappedValue.recoverySeconds,
                    rirDefaulted: set.wrappedValue.rirDefaulted
                )
            },
            set: { values in
                set.wrappedValue.reps = values.reps ?? 0
                set.wrappedValue.weightKG = values.signedLoadKG
                set.wrappedValue.rir = values.rir
                if values.rirWasEdited { set.wrappedValue.rirDefaulted = false }
                set.wrappedValue.durationSeconds = values.durationSeconds
                set.wrappedValue.distanceMeters = values.distanceMeters
                set.wrappedValue.contacts = values.contacts
                set.wrappedValue.rounds = values.rounds
                set.wrappedValue.workSeconds = values.workSeconds
                set.wrappedValue.recoverySeconds = values.recoverySeconds
            }
        )
    }

    private func close() {
        onSaved()
        dismiss()
    }

    private func save() {
        guard !isSaving, let operation = session.accountOperationLease() else { return }
        isSaving = true
        let offers = watchOffers
        let attached = watchChoice.recording(among: offers)
        let removed = watchChoice == .none
        // A field stores what was just typed when it lets go of the keyboard. Without it the suggestion would be saved.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task {
            defer { isSaving = false }
            do {
                try await Task.sleep(for: .milliseconds(50))
                let saved = try await session.countingTheDay {
                    try await session.saveManualWorkout(
                        date: day,
                        title: title,
                        exercises: exercises,
                        draftID: draftReceiptID,
                        editing: editing?.id,
                        recording: attached?.id,
                        operation: operation
                    )
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                if saved, removed, !offers.fitting.isEmpty {
                    // Removed by the person: none of these recordings is this workout, so none is paired with it later. One
                    // of another kind never is. A pick another workout took in the meantime separates nothing, as on the website.
                    try await session.separateWatchRecordings(offers.fitting.map(\.id), from: receiptID, operation: operation)
                }
                if saved {
                    // A correction of an old workout never celebrates.
                    if editing == nil,
                       let moment = await session.moment(after: receiptID, operation: operation, onlyIfEarned: true).value {
                        receipt = FinishedSession(id: receiptID, moment: moment)
                    } else {
                        close()
                    }
                } else {
                    problem = "Add reps or cardio time before saving."
                }
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                problem = AuthFailureCopy.key(for: error)
            }
        }
    }
}

/// The same movement library the studio searches, in a picker.
struct MovementPicker: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Binding var query: String
    let recentIDs: [String]
    @State private var language = LanguageState.shared
    let onPick: (ExerciseCatalogItem) -> Void

    var body: some View {
        NavigationStack {
            let results = ManualWorkout.rankExercises(
                ExerciseCatalog.search(query, category: "all", language: language.language), recentIDs: recentIDs
            )
            List {
                ForEach(results) { item in
                    Button {
                        onPick(item)
                    } label: {
                        StackingRow(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(language.text(item.name))
                                    .font(APEXFont.body(14, weight: .bold, cap: 25))
                                    .foregroundStyle(APEXColor.ink)
                                Text(item.detail(in: language))
                                    .font(APEXFont.mono(8))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                            if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                            Image(systemName: "plus.circle.fill")
                                .font(.title2)
                                .foregroundStyle(APEXColor.violet)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .accessibilityHint(language.text("Add exercise"))
                    .accessibilityIdentifier("movement-picker-item-\(item.id)")
                }
                if results.count == 1, let item = results.first,
                   GuidedArtwork.reference(item.movementID).previewSeconds != nil {
                    ChallengeDemo(id: item.movementID, name: language.text(item.name),
                                  onSelect: { onPick(item) })
                        .id(item.id)
                        .foregroundStyle(.white)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .searchable(text: $query, prompt: language.text("Search exercises"))
            .autocorrectionDisabled()
            .navigationTitle(language.text("Add exercise"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
