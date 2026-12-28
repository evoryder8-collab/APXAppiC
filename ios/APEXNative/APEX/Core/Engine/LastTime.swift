import Foundation

/// The numbers a set starts with. They are a suggestion until the person confirms the set.
enum LastTime {
    // MARK: - What was done last time

    /// The sets of the newest finished workout with this movement, by set number. The exercise's own history comes
    /// first, then the movement's, the order the guided player looks for a weight in.
    static func sets(
        exerciseID: UUID?, name: String, movementID: String?, descriptor: ExerciseLoggingDescriptor,
        ownerID: UUID, through date: String, sessions: [WorkoutSession], logs: [WorkoutLog]
    ) -> [Int: WorkoutLog] {
        let finished = Dictionary(
            StrengthProgress.finishedWorkouts(of: ownerID, in: sessions).filter { $0.date <= date }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let probe = WorkoutLog(
            id: UUID(), userID: ownerID, sessionID: UUID(), exerciseID: exerciseID, exerciseName: name, setNumber: 1,
            weightKG: nil, reps: nil, rir: nil, movementID: movementID, skipped: false, overrideFlag: false, createdAt: ""
        )
        let kit = StrengthProgress.equipment(in: name)
        let done = logs.filter { log in
            guard !log.skipped, finished[log.sessionID] != nil, ProgressionEngine.sameLoggedMovement(log, probe) else { return false }
            // Historical aliases sometimes point different implements at the same movement.
            let used = StrengthProgress.equipment(in: log.exerciseName)
            guard kit.isEmpty || used.isEmpty || !kit.isDisjoint(with: used) else { return false }
            // 20 kg in a backpack are not 20 kg in each hand.
            guard ExerciseLogging.descriptor(for: log).loadIsPerDumbbell == descriptor.loadIsPerDumbbell else { return false }
            return ExerciseLogging.isValid(WorkoutReceipt.editInput(log), descriptor: descriptor)
                && (!descriptor.fields.contains(.completion) || (log.durationSeconds ?? 0) > 0)
        }
        // A lift or a carry without a weight was not fully typed, so the last one with a weight counts.
        let weighed = [.strength, .carry].contains(descriptor.kind) ? done.filter { $0.weightKG != nil } : []
        let known = weighed.isEmpty ? done : weighed
        let own = exerciseID.map { id in known.filter { $0.exerciseID == id } } ?? []
        let pool = own.isEmpty ? known : own
        func ended(_ session: WorkoutSession) -> (String, Date) {
            (session.date, ExternalWorkoutImport.parseTimestamp(session.completedAt ?? session.startedAt) ?? .distantPast)
        }
        let newest = Set(pool.map(\.sessionID)).compactMap { finished[$0] }.max { ended($0) < ended($1) }
        return Dictionary(
            pool.filter { $0.sessionID == newest?.id }.sorted { $0.createdAt < $1.createdAt }.map { ($0.setNumber, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    static func sets(
        for exercise: Exercise, ownerID: UUID, through date: String, sessions: [WorkoutSession], logs: [WorkoutLog]
    ) -> [Int: WorkoutLog] {
        guard exercise.repUnit != "check" else { return [:] }
        return sets(
            exerciseID: exercise.id, name: exercise.name, movementID: exercise.movementID,
            descriptor: ExerciseLogging.descriptor(for: exercise),
            ownerID: ownerID, through: date, sessions: sessions, logs: logs
        )
    }

    // MARK: - What a set starts with

    /// The weight of the same set last time. A set that last time did not have takes the weight of the set before it.
    static func weight(ofSet number: Int, in last: [Int: WorkoutLog]) -> Double? {
        (last.keys.filter { $0 <= number }.max() ?? last.keys.min()).flatMap { last[$0]?.weightKG }
    }

    /// The planned sets of one exercise: each starts with what was done in the same set last time, else with the
    /// plan's number. How hard a set was is never filled in, because nobody has reported it yet.
    static func start(_ exercise: Exercise, last: [Int: WorkoutLog]) -> [WorkoutSetInput] {
        let descriptor = ExerciseLogging.descriptor(for: exercise)
        return TrackedWorkout.setInputs(for: [exercise]).map { blank in
            guard exercise.repUnit != "check" else { return blank }
            if let log = last[blank.setNumber] {
                var input = WorkoutReceipt.editInput(log)
                input.rir = nil
                input.rirDefaulted = nil
                return numbers(of: ExerciseLogging.normalized(input, descriptor: descriptor), in: blank)
            }
            let timed = PlayerTimeline.timedSeconds(exercise)
            // The player counts an old Focus T25 row in seconds; nobody would confirm "1500 reps".
            guard timed == nil || !FocusT25.isFocusName(exercise.name) else { return blank }
            var input = GuidedWorkout.setInput(
                for: exercise, setNumber: blank.setNumber,
                measuredWork: timed ?? PlayerTimeline.repTarget(exercise) ?? 0, signedLoadKG: 0, skipped: false
            )
            if !last.isEmpty { input.weightKG = weight(ofSet: blank.setNumber, in: last) }
            return numbers(of: ExerciseLogging.normalized(input, descriptor: descriptor), in: blank)
        }
    }

    private static func numbers(of source: WorkoutSetInput, in blank: WorkoutSetInput) -> WorkoutSetInput {
        var input = blank
        input.reps = source.reps
        input.weightKG = source.weightKG
        input.durationSeconds = source.durationSeconds
        input.distanceMeters = source.distanceMeters
        input.contacts = source.contacts
        input.rounds = source.rounds
        input.workSeconds = source.workSeconds
        input.recoverySeconds = source.recoverySeconds
        return input
    }

    // MARK: - What the person decided

    /// No mark is a suggestion nobody touched. A skipped set says so itself.
    enum Mark: String, Codable, Sendable {
        case typed, done
    }

    static func isOpen(_ input: WorkoutSetInput, _ marks: [String: Mark]) -> Bool {
        !input.skipped && !(marks[TrackedWorkout.setKey(for: input)] == .done && ExerciseLogging.isValid(input))
    }

    /// The next set to do: the first open one after this one in the order of the workout, else the first open one.
    static func next(after key: String?, order: [String], inputs: [WorkoutSetInput], marks: [String: Mark]) -> String? {
        let open = Set(inputs.filter { isOpen($0, marks) }.map(TrackedWorkout.setKey(for:)))
        let start = key.flatMap(order.firstIndex(of:)).map { $0 + 1 } ?? 0
        return (order[min(start, order.count)...] + order).first(where: open.contains)
    }

    /// A weight changed in one set goes on to the later sets of that exercise nobody has touched.
    static func carryingWeight(of key: String, in inputs: [WorkoutSetInput], marks: [String: Mark]) -> [WorkoutSetInput] {
        guard let source = inputs.first(where: { TrackedWorkout.setKey(for: $0) == key }) else { return inputs }
        return inputs.map { input in
            guard input.exerciseID == source.exerciseID, input.exerciseName == source.exerciseName,
                  input.setNumber > source.setNumber, marks[TrackedWorkout.setKey(for: input)] == nil else { return input }
            var next = input
            next.weightKG = source.weightKG
            return next
        }
    }

    /// The rows a finished workout saves: only what was confirmed counts as done.
    static func finished(_ inputs: [WorkoutSetInput], marks: [String: Mark]) -> [WorkoutSetInput] {
        inputs.map { $0.skipped || isOpen($0, marks) ? ExerciseLogging.resolvingAsSkipped($0) : $0 }
    }

    /// A draft as it was left. Build 478 kept no marks, but every number in it was typed: a set it could have saved is
    /// done, a half-typed one keeps what was typed and stays open.
    static func restored(
        _ draft: PlayerTimeline.TrackedDraft, start: [WorkoutSetInput], blank: [WorkoutSetInput]
    ) -> (inputs: [WorkoutSetInput], marks: [String: Mark]) {
        if let marks = draft.marks { return (draft.setInputs, marks) }
        var marks: [String: Mark] = [:]
        let inputs = zip(draft.setInputs, zip(start, blank)).map { old, fresh -> WorkoutSetInput in
            let key = TrackedWorkout.setKey(for: old)
            guard !old.skipped else {
                var input = fresh.0
                input.skipped = true
                return input
            }
            guard old != fresh.1 else { return fresh.0 }
            if ExerciseLogging.isValid(old) {
                marks[key] = .done
                return old
            }
            marks[key] = .typed
            var input = old
            input.reps = old.reps ?? fresh.0.reps
            input.weightKG = old.weightKG ?? fresh.0.weightKG
            input.contacts = old.contacts ?? fresh.0.contacts
            input.rounds = old.rounds ?? fresh.0.rounds
            input.workSeconds = old.workSeconds ?? fresh.0.workSeconds
            input.recoverySeconds = old.recoverySeconds ?? fresh.0.recoverySeconds
            // A carry holds a time or a distance, never both.
            if old.durationSeconds == nil, old.distanceMeters == nil {
                input.durationSeconds = fresh.0.durationSeconds
                input.distanceMeters = fresh.0.distanceMeters
            }
            return input
        }
        return (inputs, marks)
    }

    // MARK: - Plus and minus

    /// One press beside a weight: the plan's own step, else 2.5 kg, and 1 kg for dumbbells up to 10 kg.
    static func weight(_ current: Double?, up: Bool, planned: Double, descriptor: ExerciseLoggingDescriptor) -> Double {
        let from = current ?? 0
        let light = planned <= 0 && descriptor.loadIsPerDumbbell
        let step = planned > 0 ? planned : light && (up ? from < 10 : from <= 10) ? 1 : 2.5
        var next = up ? from + step : from - step
        if light, !up, from > 10 { next = max(10, next) }
        // Below zero is help from a band or a machine, which only a bodyweight movement knows.
        if descriptor.loadTip != .bodyweight, from >= 0 { next = max(0, next) }
        return (next * 100).rounded() / 100
    }

    /// One press beside a distance: a carry moves by 5 metres, a run by 500.
    static func distance(_ current: Double?, up: Bool, long: Bool) -> Double {
        guard let current, current > 0 else { return long ? 1_000 : 20 }
        let near = up ? current : current - 1
        let step: Double = near < 100 ? 5 : near < 1_000 ? 50 : 500
        return up ? ((near / step).rounded(.down) + 1) * step : max(step == 5 ? 5 : step, (near / step).rounded(.down) * step)
    }
}
