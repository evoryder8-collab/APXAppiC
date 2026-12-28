import Foundation

/*
 * Logging a session that was not on the plan.
 *
 * A port of the parts of src/lib/manualWorkout.ts the native logger needs: the
 * marker that identifies a manual session and carries its title, the treadmill
 * encoding that keeps distance, incline and duration inside an exercise name,
 * and the reconciliation that lets an edit reuse the rows it is replacing.
 */
enum ManualWorkout {
    static let prefix = "APEX_MANUAL_V1"
    private static let automaticTitle = "__APEX_AUTOMATIC_TITLE__"

    static func receiptParents(in data: DashboardData, ownerID: UUID) -> (program: Program, day: ProgramDay) {
        let program = data.programs.first { $0.userID == ownerID && $0.slug == "custom" } ?? Program(
            id: APEXStableID.scopedUUID(namespace: "custom-workout-program", date: "custom", userID: ownerID),
            userID: ownerID, slug: "custom", name: "Custom workouts", description: "Your searchable exercise studio, saved privately."
        )
        let dayID = APEXStableID.scopedUUID(namespace: "quick-log-day", date: program.id.uuidString.lowercased(), userID: ownerID)
        // The receipt table requires a day FK, even for an unscheduled workout.
        let day = ProgramDay(id: dayID, userID: ownerID, programID: program.id, weekday: 1,
                             name: "Quick Log", dayType: "custom", estimatedMinutes: 0,
                             warmupNote: "", sortOrder: 0, isActive: false)
        return (program, day)
    }

    /// Earlier clients created an active empty template to hold each weekday's receipts.
    /// A user-authored template with exercises or non-manual history remains a prescription.
    static func isLegacyReceiptContainer(_ day: ProgramDay, in data: DashboardData) -> Bool {
        guard day.name == "Manual workout", day.dayType == "custom", day.scheduledDate == nil,
              data.programs.contains(where: { $0.id == day.programID && $0.userID == day.userID && $0.slug == "custom" }),
              !data.exercises.contains(where: { $0.programDayID == day.id && $0.userID == day.userID }) else { return false }
        let linked = data.workoutSessions.filter { $0.programDayID == day.id && $0.userID == day.userID }
        return !linked.isEmpty && linked.allSatisfy { title(fromNotes: $0.notes) != nil }
    }

    static func recentExercisesKey(ownerID: UUID) -> String {
        "fitr.quick-log.recents.v1.\(ownerID.uuidString.lowercased())"
    }

    static func rememberExercise(_ id: String, in recentIDs: [String]) -> [String] {
        var seen = Set<String>()
        return Array(([id] + recentIDs).filter { seen.insert($0).inserted }.prefix(64))
    }

    static func rankExercises<T: Identifiable>(_ matches: [T], recentIDs: [String]) -> [T] where T.ID == String {
        var ranks: [String: Int] = [:]
        for (index, id) in recentIDs.enumerated() where ranks[id] == nil { ranks[id] = index }
        return matches.enumerated().sorted {
            let left = ranks[$0.element.id] ?? Int.max
            let right = ranks[$1.element.id] ?? Int.max
            return left == right ? $0.offset < $1.offset : left < right
        }.map(\.element)
    }

    struct SetDraft: Identifiable, Hashable {
        var id: UUID
        var reps: Int
        var weightKG: Double?
        var rir: Int?
        var rirDefaulted: Bool?
        var durationSeconds: Int?
        var distanceMeters: Double?
        var contacts: Int?
        var rounds: Int?
        var workSeconds: Int?
        var recoverySeconds: Int?

        init(
            id: UUID = UUID(),
            reps: Int = 10,
            weightKG: Double? = nil,
            rir: Int? = nil,
            rirDefaulted: Bool? = nil,
            durationSeconds: Int? = nil,
            distanceMeters: Double? = nil,
            contacts: Int? = nil,
            rounds: Int? = nil,
            workSeconds: Int? = nil,
            recoverySeconds: Int? = nil
        ) {
            self.id = id
            self.reps = reps
            self.weightKG = weightKG
            self.rir = rir.map { max(0, $0) }
            self.rirDefaulted = rirDefaulted
            self.durationSeconds = durationSeconds
            self.distanceMeters = distanceMeters
            self.contacts = contacts
            self.rounds = rounds
            self.workSeconds = workSeconds
            self.recoverySeconds = recoverySeconds
        }
    }

    struct TreadmillDraft: Hashable {
        var distanceKM: Double = 0
        var inclineDegrees: Double = 0
        var durationMinutes: Int = 0
    }

    struct ExerciseDraft: Identifiable, Hashable {
        var id = UUID()
        var catalogID: String?
        var name: String
        var movementID: String?
        var sets: [SetDraft] = [SetDraft()]
        var treadmill: TreadmillDraft?
    }

    /// The movements of this person's newest quick logs, the ones most likely to be logged again.
    static func recentMovements(ownerID: UUID, sessions: [WorkoutSession], logs: [WorkoutLog], limit: Int = 3) -> [ExerciseCatalogItem] {
        let own = StrengthProgress.finishedWorkouts(of: ownerID, in: sessions)
            .filter { title(fromNotes: $0.notes) != nil }
            .sorted { ($0.date, $0.completedAt ?? "") > ($1.date, $1.completedAt ?? "") }
        let rows = Dictionary(grouping: logs.filter { $0.userID == ownerID && !$0.skipped }, by: \.sessionID)
        var seen = Set<String>()
        var recent: [ExerciseCatalogItem] = []
        for session in own {
            for log in (rows[session.id] ?? []).sorted(by: { $0.createdAt < $1.createdAt }) {
                guard let item = ExerciseCatalog.item(named: baseName(log.exerciseName)), seen.insert(item.id).inserted else { continue }
                recent.append(item)
                if recent.count == limit { return recent }
            }
        }
        return recent
    }

    /// The sets of a movement as they were done last time, whether from the plan or from a quick log.
    static func lastTime(
        _ item: ExerciseCatalogItem, ownerID: UUID, through date: String, sessions: [WorkoutSession], logs: [WorkoutLog]
    ) -> [WorkoutLog] {
        LastTime.sets(
            exerciseID: nil, name: item.name, movementID: item.movementID,
            descriptor: ExerciseLogging.descriptor(movementNamed: item.name, movementID: item.movementID),
            ownerID: ownerID, through: date, sessions: sessions, logs: logs
        ).sorted { $0.key < $1.key }.map(\.value)
    }

    /// A movement picked from the library. Its sets start as they were done last time, without how hard they were, else
    /// with one set of the library's suggestion.
    static func draft(picking item: ExerciseCatalogItem, lastTime: [WorkoutLog] = []) -> ExerciseDraft {
        let descriptor = ExerciseLogging.descriptor(movementNamed: item.name, movementID: item.movementID)
        if !lastTime.isEmpty {
            return ExerciseDraft(catalogID: item.id, name: item.name, movementID: item.movementID, sets: lastTime.map { log in
                SetDraft(
                    reps: log.reps ?? 0, weightKG: log.weightKG ?? (descriptor.kind == .bodyweight ? 0 : nil),
                    durationSeconds: log.durationSeconds, distanceMeters: log.distanceMeters, contacts: log.contacts,
                    rounds: log.rounds, workSeconds: log.workSeconds, recoverySeconds: log.recoverySeconds
                )
            })
        }
        let duration: Int? = descriptor.fields.contains(.duration)
            ? (item.unit == "minutes" ? item.reps * 60 : item.unit == "seconds" ? item.reps : nil)
            : nil
        return ExerciseDraft(
            catalogID: item.id,
            name: item.name,
            movementID: item.movementID,
            sets: [SetDraft(
                reps: descriptor.fields.contains(.reps) ? item.reps : 0,
                weightKG: descriptor.kind == .bodyweight ? 0 : nil,
                durationSeconds: duration,
                contacts: descriptor.fields.contains(.contacts) ? item.reps : nil,
                rounds: descriptor.fields.contains(.rounds) ? item.sets : nil,
                workSeconds: descriptor.fields.contains(.work) && item.unit == "seconds" ? item.reps : nil
            )],
            treadmill: nil
        )
    }

    static func drafts(from logs: [WorkoutLog]) -> [ExerciseDraft] {
        var drafts: [ExerciseDraft] = []
        for log in logs {
            if let treadmill = parseTreadmill(log.exerciseName) {
                drafts.append(
                    ExerciseDraft(
                        catalogID: nil,
                        name: treadmill.name,
                        movementID: MovementTiming.movement(named: treadmill.name)?.id,
                        sets: [SetDraft(
                            id: log.id,
                            reps: 0,
                            durationSeconds: treadmill.metrics.durationMinutes * 60,
                            distanceMeters: treadmill.metrics.distanceKM * 1_000
                        )],
                        treadmill: nil
                    )
                )
                continue
            }
            let descriptor = ExerciseLogging.descriptor(
                movementNamed: log.exerciseName,
                movementID: log.movementID
            )
            let set = SetDraft(
                id: log.id,
                reps: log.reps ?? 0,
                weightKG: log.weightKG ?? (descriptor.kind == .bodyweight ? 0 : nil),
                rir: log.rir,
                rirDefaulted: log.rirDefaulted,
                durationSeconds: log.durationSeconds,
                distanceMeters: log.distanceMeters,
                contacts: log.contacts,
                rounds: log.rounds,
                workSeconds: log.workSeconds,
                recoverySeconds: log.recoverySeconds
            )
            if let index = drafts.lastIndex(where: { $0.name == log.exerciseName && $0.treadmill == nil }),
               log.setNumber > drafts[index].sets.count {
                drafts[index].sets.append(set)
            } else {
                drafts.append(
                    ExerciseDraft(
                        catalogID: nil,
                        name: log.exerciseName,
                        movementID: log.movementID,
                        sets: [set],
                        treadmill: nil
                    )
                )
            }
        }
        return drafts
    }

    // MARK: - The manual marker

    static func notes(title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let value = trimmed.isEmpty ? automaticTitle : trimmed
        let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
        return "\(prefix)|\(encoded)"
    }

    static func title(fromNotes notes: String) -> String? {
        let notes = WorkoutReceipt.notesWithoutTimingMetadata(notes)
        guard notes.hasPrefix("\(prefix)|") else { return nil }
        let raw = String(notes.dropFirst(prefix.count + 1))
        guard let decoded = raw.removingPercentEncoding else { return "Workout" }
        return decoded.isEmpty || decoded == automaticTitle ? "Workout" : decoded
    }

    static func hasAutomaticTitle(_ notes: String) -> Bool {
        let notes = WorkoutReceipt.notesWithoutTimingMetadata(notes)
        guard notes.hasPrefix("\(prefix)|") else { return false }
        let raw = String(notes.dropFirst(prefix.count + 1))
        return raw.removingPercentEncoding == automaticTitle
    }

    // MARK: - Treadmill

    static func encodeTreadmill(name: String, metrics: TreadmillDraft) -> String {
        let distance = max(0, metrics.distanceKM)
        let incline = max(0, metrics.inclineDegrees)
        let duration = max(0, metrics.durationMinutes)
        return "\(name) · \(number(distance)) km · \(number(incline))° · \(duration) min"
    }

    static func parseTreadmill(_ value: String) -> (name: String, metrics: TreadmillDraft)? {
        let pattern = #"^(.+?) · ([\d.,]+) km · ([\d.,]+)° · ([\d.,]+) min$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: value, range: NSRange(value.startIndex..., in: value)
              ),
              match.numberOfRanges == 5
        else { return nil }
        func part(_ index: Int) -> String {
            guard let range = Range(match.range(at: index), in: value) else { return "" }
            return String(value[range])
        }
        let numbers = (2...4).map { Double(part($0).replacingOccurrences(of: ",", with: ".")) }
        guard numbers.allSatisfy({ $0 != nil }) else { return nil }
        return (
            part(1),
            TreadmillDraft(
                distanceKM: numbers[0]!,
                inclineDegrees: numbers[1]!,
                durationMinutes: Int(numbers[2]!.rounded())
            )
        )
    }

    /// The plain movement name, with any treadmill metrics stripped back off.
    static func baseName(_ value: String) -> String {
        parseTreadmill(value)?.name ?? value
    }

    // MARK: - Saved rows

    /// Turns the editable manual-workout draft into the rows persisted by
    /// AppSession. Reported RIR is optional: a blank control remains blank.
    static func logs(
        userID: UUID,
        sessionID: UUID,
        exercises: [ExerciseDraft],
        base: Date,
        defaultRIRZero: Bool = false,
        existing: [WorkoutLog] = []
    ) -> [WorkoutLog] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var output: [WorkoutLog] = []
        let previousByID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A movement picked twice keeps counting, so no set number repeats within the workout.
        var setsLogged: [String: Int] = [:]
        func nextSet(of name: String) -> Int {
            setsLogged[name, default: 0] += 1
            return setsLogged[name] ?? 1
        }

        for (index, draft) in exercises.enumerated() {
            let exerciseTime = base.timeIntervalSince1970 + Double(index) * 60
            let descriptor = ExerciseLogging.descriptor(
                movementNamed: draft.name,
                movementID: draft.movementID
            )
            if let treadmill = draft.treadmill {
                output.append(
                    WorkoutLog(
                        id: draft.id, userID: userID, sessionID: sessionID,
                        exerciseID: nil,
                        exerciseName: draft.name,
                        setNumber: nextSet(of: draft.name), weightKG: nil, reps: nil, rir: nil,
                        movementID: descriptorMovementID(draft),
                        durationSeconds: treadmill.durationMinutes * 60,
                        distanceMeters: treadmill.distanceKM * 1_000,
                        skipped: false, overrideFlag: false,
                        createdAt: formatter.string(from: Date(timeIntervalSince1970: exerciseTime))
                    )
                )
                continue
            }

            for (setIndex, set) in draft.sets.filter({ hasFacts($0, descriptor: descriptor) }).enumerated() {
                let input = ExerciseLogging.normalized(
                    setInput(set, name: draft.name, movementID: descriptorMovementID(draft)),
                    descriptor: descriptor
                )
                let log = WorkoutLog(
                    id: set.id, userID: userID, sessionID: sessionID,
                    exerciseID: nil, exerciseName: draft.name,
                    setNumber: nextSet(of: draft.name),
                    weightKG: input.weightKG,
                    reps: input.reps,
                    rir: input.rir,
                    rirDefaulted: input.rirDefaulted,
                    movementID: input.movementID,
                    durationSeconds: input.durationSeconds,
                    distanceMeters: input.distanceMeters,
                    contacts: input.contacts,
                    rounds: input.rounds,
                    workSeconds: input.workSeconds,
                    recoverySeconds: input.recoverySeconds,
                    skipped: false, overrideFlag: false,
                    createdAt: formatter.string(
                        from: Date(timeIntervalSince1970: exerciseTime + Double(setIndex) * 0.1)
                    )
                )
                output.append(ExerciseLogging.savedRIR(log, defaultToZero: defaultRIRZero, previous: previousByID[log.id]))
            }
        }
        return output
    }

    // MARK: - Reconciliation

    /*
     * An edit rewrites a session's rows. Matching each replacement to the row it
     * supersedes, by movement and set number, lets the write reuse existing ids
     * rather than deleting everything and inserting again, which would leave a
     * window where the workout looked empty.
     */
    static func reconcile(
        existing: [WorkoutLog],
        next: [WorkoutLog]
    ) -> (logs: [WorkoutLog], staleIDs: [UUID]) {
        var available: [String: [WorkoutLog]] = [:]
        let sorted = existing.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            if $0.setNumber != $1.setNumber { return $0.setNumber < $1.setNumber }
            return $0.id.uuidString < $1.id.uuidString
        }
        for log in sorted {
            let key = "\(baseName(log.exerciseName))\u{0}\(log.setNumber)"
            available[key, default: []].append(log)
        }

        let existingIDs = Set(existing.map(\.id))
        var reused = existingIDs.intersection(next.map(\.id))
        let logs = next.map { log -> WorkoutLog in
            if existingIDs.contains(log.id) { return log }
            let key = "\(baseName(log.exerciseName))\u{0}\(log.setNumber)"
            guard let match = available[key]?.first(where: { !reused.contains($0.id) }) else { return log }
            reused.insert(match.id)
            return WorkoutLog(
                id: match.id,
                userID: log.userID,
                sessionID: log.sessionID,
                exerciseID: log.exerciseID,
                exerciseName: log.exerciseName,
                setNumber: log.setNumber,
                weightKG: log.weightKG,
                reps: log.reps,
                rir: log.rir,
                rirDefaulted: log.rirDefaulted,
                movementID: log.movementID,
                durationSeconds: log.durationSeconds,
                distanceMeters: log.distanceMeters,
                contacts: log.contacts,
                rounds: log.rounds,
                workSeconds: log.workSeconds,
                recoverySeconds: log.recoverySeconds,
                skipped: log.skipped,
                overrideFlag: log.overrideFlag,
                createdAt: log.createdAt
            )
        }
        return (logs, existing.filter { !reused.contains($0.id) }.map(\.id))
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func hasFacts(
        _ set: SetDraft,
        descriptor: ExerciseLoggingDescriptor
    ) -> Bool {
        ExerciseLogging.isValid(
            setInput(set, name: "", movementID: nil),
            descriptor: descriptor
        )
    }

    private static func setInput(
        _ set: SetDraft,
        name: String,
        movementID: String?
    ) -> WorkoutSetInput {
        WorkoutSetInput(
            exerciseID: nil,
            exerciseName: name,
            setNumber: 1,
            weightKG: set.weightKG,
            reps: set.reps,
            rir: set.rir,
            rirDefaulted: set.rirDefaulted,
            movementID: movementID,
            durationSeconds: set.durationSeconds,
            distanceMeters: set.distanceMeters,
            contacts: set.contacts,
            rounds: set.rounds,
            workSeconds: set.workSeconds,
            recoverySeconds: set.recoverySeconds,
            skipped: false
        )
    }

    private static func descriptorMovementID(_ draft: ExerciseDraft) -> String? {
        MovementTiming.movement(named: draft.name, movementID: draft.movementID)?.id
    }
}
