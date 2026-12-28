import Foundation

/*
 * Port of src/lib/strengthProgress.ts.
 *
 * Turns completed sets into a strength history: an estimated one-rep max per
 * exercise per session, what changed since last time, and what the weekly
 * joint check-in says about whether to keep pushing.
 */
enum StrengthProgress {
    enum JointRegion: String, Sendable, CaseIterable {
        case arms, core, legs
    }

    enum DeloadState: String, Sendable {
        case clear
        case watch
        case regionalDeload = "regional_deload"
        case wholeDeload = "whole_deload"
        case stopAndReview = "stop_and_review"
    }

    struct Point: Hashable, Sendable {
        let sessionID: UUID
        let date: String
        let topWeight: Double
        let estimated1RM: Double
        let volume: Double
        let setWeights: [Int: Double]
        var topReps: Int? = nil
    }

    struct Series: Hashable, Sendable {
        let key: String
        let exerciseID: UUID?
        let name: String
        let points: [Point]
    }

    enum BodyRegion: String, CaseIterable, Sendable {
        case lower = "Lower body"
        case upper = "Upper body"
        case core = "Core"
        case other = "Other"

        init(primaryMuscle: String?) {
            switch primaryMuscle {
            case "adductors", "ankle_stabilisers", "calves", "foot_intrinsics", "glute_medius",
                 "glutes", "hamstrings", "hip_flexors", "hips", "quadriceps", "soleus", "tibialis":
                self = .lower
            case "biceps", "chest", "deep_neck_flexors", "forearms", "front_delts", "lats",
                 "lower_traps", "mid_traps", "neck", "rear_delts", "rotator_cuff", "side_delts",
                 "traps", "triceps", "upper_back":
                self = .upper
            case "core", "erectors", "obliques", "spinal_erectors":
                self = .core
            default:
                self = .other
            }
        }
    }

    struct LifetimeTotals: Sendable {
        private(set) var sets = 0
        private(set) var reps = 0
        private(set) var loadedReps = 0
        private(set) var volumeKG = 0.0
        private(set) var missingReps = false
        private(set) var missingVolume = false
        /// A per-side set added both sides to `reps`.
        private(set) var repsBeyondTyped = false
        /// A set added more than its typed load × reps to the volume: both dumbbells or both sides.
        private(set) var volumeBeyondTyped = false

        var recordedReps: Int? { reps > 0 ? reps : nil }
        var liftedVolumeKG: Double? { loadedReps > 0 ? volumeKG : nil }
        /// The load moved per rep, so reps × this is the volume.
        var averageLoadKG: Double? { liftedVolumeKG.map { $0 / Double(loadedReps) } }

        mutating func record(_ log: WorkoutLog, measuresReps: Bool, measuresLoad: Bool, moved: Moved = Moved()) {
            sets += 1
            guard measuresReps else { return }
            guard let typed = log.reps, typed > 0 else {
                missingReps = true
                if measuresLoad { missingVolume = true }
                return
            }
            let count = moved.reps(typed)
            reps += count
            repsBeyondTyped = repsBeyondTyped || count != typed
            guard measuresLoad else { return }
            guard let load = log.weightKG, load.isFinite, load > 0 else {
                missingVolume = true
                return
            }
            loadedReps += count
            volumeKG += moved.kg(perRep: load) * Double(count)
            volumeBeyondTyped = volumeBeyondTyped || moved != Moved()
        }

        mutating func add(_ other: Self) {
            sets += other.sets
            reps += other.reps
            loadedReps += other.loadedReps
            volumeKG += other.volumeKG
            missingReps = missingReps || other.missingReps
            missingVolume = missingVolume || other.missingVolume
            repsBeyondTyped = repsBeyondTyped || other.repsBeyondTyped
            volumeBeyondTyped = volumeBeyondTyped || other.volumeBeyondTyped
        }
    }

    /// What the body moved in one logged set. The load typed is one dumbbell's and the reps typed are one side's;
    /// totals count every dumbbell and both sides, while set fields, records and load suggestions keep the typed figures.
    struct Moved: Equatable, Sendable {
        var dumbbells = 1
        var sides = 1
        func kg(perRep typed: Double) -> Double { typed * Double(dumbbells) }
        func reps(_ typed: Int) -> Int { typed * sides }
    }

    /// Preserve an explicitly logged implement count separately from the number of working limbs.
    static func oneDumbbellBase(_ name: String) -> String? {
        // The other hand holds the support.
        if name == "Supported Split Squat" { return "Split Squat" }
        guard let option = ExerciseCatalog.hingeOption(named: name), option.id != option.movementID else { return nil }
        return "Single-Leg Romanian Deadlift"
    }

    /// The one rule every total reads. A movement the catalogue does not know moves what was typed; a name that
    /// brings other kit (a barbell, a backpack) carries the whole load, so its dumbbell count does not apply.
    static func moved(loggedName: String, movement: MovementTiming.Movement?, perSide: Bool) -> Moved {
        let dumbbells = movement.flatMap { movement in
            oneDumbbellBase(loggedName) == nil && equipment(in: loggedName).isSubset(of: ["dumbbell"])
                ? ExerciseCatalog.dumbbellsPerRep(movementID: movement.id) : nil
        }
        return Moved(dumbbells: dumbbells ?? 1, sides: perSide || movement?.unilateral == true ? 2 : 1)
    }

    struct PushUpLoadGuide: Decodable {
        let bodyweightFraction: Double
        let addedWeightFraction: Double
        let maxStudiedAddedKg: Double
        let floorNames: [String]
        let floorReferenceNames: [String]
        let floorMovementIDs: [String]
        let feetElevatedNames: [String]
        let feetElevatedMovementIDs: [String]
        struct Elevation: Decodable {
            let heightCm: Double
            let bodyweightFraction: Double
        }
        let feetElevatedReferences: [Elevation]
        let feetElevatedStaticReferences: [Elevation]
        let narrowGripNames: [String]
        let narrowGripMovementIDs: [String]
        let narrowGripBodyweightFraction: Double

        enum Position: Sendable { case floor, levelFloorReference, elevated, narrowGrip }

        static let shared: Self? = {
            guard let url = Bundle.main.url(forResource: "push-up-load-guide", withExtension: "json"),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(Self.self, from: data)
        }()

        private static func normalized(_ name: String) -> String {
            name.lowercased().filter { $0.isLetter || $0.isNumber }
        }

        private static let positionsByName: [String: Position] = {
            guard let guide = shared else { return [:] }
            var names: [String: Position] = [:]
            for name in guide.floorNames { names[normalized(name)] = .floor }
            for name in guide.floorReferenceNames { names[normalized(name)] = .levelFloorReference }
            for name in guide.feetElevatedNames { names[normalized(name)] = .elevated }
            for name in guide.narrowGripNames { names[normalized(name)] = .narrowGrip }
            return names
        }()

        func position(for log: WorkoutLog) -> Position? {
            guard let position = Self.positionsByName[Self.normalized(log.exerciseName)] else { return nil }
            if let id = log.movementID {
                let allowed: [String]
                switch position {
                case .floor, .levelFloorReference: allowed = floorMovementIDs
                case .elevated: allowed = feetElevatedMovementIDs
                case .narrowGrip: allowed = narrowGripMovementIDs
                }
                guard allowed.contains(id) else { return nil }
            }
            return position
        }
    }

    struct SessionTotals: Sendable {
        let sessionID: UUID
        let date: String
        let time: Date?
        var totals = LifetimeTotals()
        /// The session's working load. Reps are nil when the load was saved with its reps cleared.
        var heaviestSet: (kg: Double, reps: Int?)?
        var bestSingleKG: Double?
        var pushUp: (addedKG: Double?, position: PushUpLoadGuide.Position)?
        var bodyweightPushUpSets = 0
        var bodyweightPushUpReps = 0
        /// Push-up reps with the share of body weight the hands carry and any assistance taken off it (zero or negative kg).
        var pushUpWork: [(fraction: Double, assistKG: Double, reps: Int)] = []
        var pushUpReps: Int { pushUpWork.reduce(0) { $0 + $1.reps } }

        /// Kilograms of the body moved across those reps. Added weight is loaded volume and is not repeated here.
        func bodyweightWorkKG(bodyKG: Double) -> Double {
            pushUpWork.reduce(0) { $0 + max(0, bodyKG * $1.fraction + $1.assistKG) * Double($1.reps) }
        }

        init(_ session: WorkoutSession) {
            sessionID = session.id
            date = session.date
            time = ExternalWorkoutImport.parseTimestamp(session.startedAt) ?? ExternalWorkoutImport.parseTimestamp(session.completedAt)
        }

        static func chronological(_ lhs: Self, _ rhs: Self) -> Bool {
            (lhs.date, lhs.time ?? .distantPast, lhs.sessionID.uuidString)
                < (rhs.date, rhs.time ?? .distantPast, rhs.sessionID.uuidString)
        }
    }

    /// One session's working load: its heaviest recorded set.
    struct WorkingLoad: Hashable, Sendable {
        let sessionID: UUID
        let date: String
        let kg: Double
        let reps: Int?
    }

    /// The record among working loads: the heaviest, then the most reps at it; the earliest wins an exact tie.
    static func recordIndex(_ loads: [(kg: Double, reps: Int?)]) -> Int? {
        loads.indices.max { (loads[$0].kg, loads[$0].reps ?? 0, -$0) < (loads[$1].kg, loads[$1].reps ?? 0, -$1) }
    }

    struct ExerciseHistory: Sendable {
        let key: String
        let name: String
        let region: BodyRegion
        let sessions: [SessionTotals]
        let familyKey: String
        let familyName: String?
        let familyRegion: BodyRegion
        let totals: LifetimeTotals
        var sessionCount: Int { sessions.count }
        let lastPerformed: String
        let points: [Point]

        /// Each session's working load, oldest first: the one series the screen and the report read First, Latest,
        /// Best and Change from. A session logged at 0 kg counts; the series is empty until one carries a load.
        var workingLoads: [WorkingLoad] {
            let loads = sessions.compactMap { row in
                row.heaviestSet.map { WorkingLoad(sessionID: row.sessionID, date: row.date, kg: $0.kg, reps: $0.reps) }
            }
            return loads.contains { $0.kg > 0 } ? loads : []
        }

        var loadGain: Double? {
            let loads = workingLoads
            guard loads.count >= 2, let first = loads.first, let last = loads.last else { return nil }
            return round1(last.kg - first.kg)
        }

        @MainActor
        func titleParts(_ language: LanguageState) -> (main: String, variation: String?) {
            let full = language.text(name)
            guard let familyName else { return (full, nil) }
            let main = language.text(familyName)
            guard main.localizedCaseInsensitiveCompare(full) != .orderedSame else { return (full, nil) }
            for suffix in [" " + main, " " + main + "s"] {
                if let match = full.range(of: suffix, options: [.backwards, .anchored, .caseInsensitive]),
                   match.lowerBound != full.startIndex {
                    return (main, String(full[..<match.lowerBound]))
                }
            }
            return (main, full)
        }
    }

    struct RankedFamily {
        let key: String
        let name: String
        let sessions: [SessionTotals]
        var sessionCount: Int { sessions.count }
        let lastPerformed: String
        let region: BodyRegion
        let totals: LifetimeTotals
        let variants: [ExerciseHistory]

        var showsVariants: Bool {
            variants.count > 1 || variants.first?.name.caseInsensitiveCompare(name) != .orderedSame
        }
    }

    private struct FamilyDefinition: Decodable {
        let id: String
        let name: String
        let movementIDs: [String]
        let aliases: [String]
        let equivalentLabels: [String: [String]]?
        let region: String

        var bodyRegion: BodyRegion {
            switch region {
            case "lower": .lower
            case "upper": .upper
            case "core": .core
            default: .other
            }
        }

        static func normalized(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }

        static let index: (movement: [String: Self], alias: [String: Self], equivalentMovement: [String: String]) = {
            guard let url = Bundle.main.url(forResource: "exercise-frequency-families", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let families = try? JSONDecoder().decode([Self].self, from: data) else { return ([:], [:], [:]) }
            var movements: [String: Self] = [:], aliases: [String: Self] = [:]
            var equivalentMovement: [String: String] = [:]
            for family in families {
                for (id, labels) in family.equivalentLabels ?? [:] {
                    for label in labels { equivalentMovement[label.lowercased()] = id }
                }
                for id in family.movementIDs { movements[id] = family }
                for label in family.aliases { aliases[normalized(label)] = family }
            }
            return (movements, aliases, equivalentMovement)
        }()

    }

    static func isKnownFamilyAlias(_ name: String) -> Bool {
        FamilyDefinition.index.alias[FamilyDefinition.normalized(name)] != nil
    }

    static func rankedFamilies(_ history: [ExerciseHistory]) -> [RankedFamily] {
        Dictionary(grouping: history, by: \.familyKey).compactMap { key, variants -> RankedFamily? in
            guard let first = variants.first else { return nil }
            var bySession = [UUID: SessionTotals]()
            for variant in variants {
                for point in variant.sessions {
                    if bySession[point.sessionID] == nil { bySession[point.sessionID] = point }
                    else { bySession[point.sessionID]?.totals.add(point.totals) }
                }
            }
            let sessions = bySession.values.sorted(by: SessionTotals.chronological)
            return RankedFamily(key: key, name: first.familyName ?? first.name,
                                sessions: sessions, lastPerformed: variants.map(\.lastPerformed).max() ?? "",
                                region: first.familyRegion, totals: variants.reduce(into: LifetimeTotals()) { $0.add($1.totals) },
                                variants: variants)
        }.sorted {
            if $0.sessionCount != $1.sessionCount { return $0.sessionCount > $1.sessionCount }
            if $0.lastPerformed != $1.lastPerformed { return $0.lastPerformed > $1.lastPerformed }
            if $0.name.lowercased() != $1.name.lowercased() { return $0.name.lowercased() < $1.name.lowercased() }
            return $0.key < $1.key
        }
    }

    struct SessionInsight: Hashable, Sendable {
        let key: String
        let name: String
        let current: Point
        let previous: Point?
        /// The point the comparison is made against, preferring 30-90 days back.
        let reference: Point?
        let daysCompared: Int?
        let loadDelta: Double?
        let estimated1RMDelta: Double?

        /// The same weight for more reps is progress, which "held steady" would deny.
        var gainedReps: Bool { loadDelta == 0 && (current.topReps ?? 0) > (reference?.topReps ?? .max) }
    }

    struct JointCheckin: Hashable, Sendable {
        let date: String
        let arms: Int
        let core: Int
        let legs: Int

        subscript(region: JointRegion) -> Int {
            switch region {
            case .arms: arms
            case .core: core
            case .legs: legs
            }
        }

        /// A region rated 4 or more: the level the briefing and the morning verdict both act on.
        var isElevated: Bool { max(arms, core, legs) >= 4 }
    }

    struct JointAssessment: Hashable, Sendable {
        let state: DeloadState
        let affected: [JointRegion]
        let average: Double
        let highest: Int
        let rising: [JointRegion]
    }

    // MARK: - Helpers

    /// JavaScript's Math.round rounds half up; Swift rounds half away from
    /// zero. Deltas here can be negative, so the JS rule is kept exactly.
    private static func roundJS(_ value: Double) -> Double {
        (value + 0.5).rounded(.down)
    }

    private static func round1(_ value: Double) -> Double {
        roundJS(value * 10) / 10
    }

    private static func exerciseKey(_ log: WorkoutLog) -> String {
        if let movement = MovementTiming.movement(
            named: log.exerciseName,
            movementID: log.movementID
        ) {
            // One dumbbell of 20 kg and two of 10 kg are two series, as in the records.
            return "movement:\(movement.id.lowercased())" + (oneDumbbellBase(log.exerciseName) == nil ? "" : ":one")
        }
        return "name:\(log.exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private static func daysBetween(_ earlier: String, _ later: String) -> Int {
        guard let start = APEXDateMath.date(from: earlier), let end = APEXDateMath.date(from: later) else { return 0 }
        return max(0, Int(roundJS(end.timeIntervalSince(start) / 86_400)))
    }

    // MARK: - Estimated one-rep max

    static func estimatedOneRepMax(weight: Double, reps: Int?) -> Double {
        guard weight.isFinite, weight > 0 else { return 0 }
        guard let reps, reps > 1 else { return roundJS(weight * 10) / 10 }
        /* Epley is capped at 15 reps on purpose: higher-rep sets estimate a
           maximum poorly and would manufacture spectacular fake gains. */
        let bounded = Double(min(15, reps))
        return roundJS(weight * (1 + bounded / 30) * 10) / 10
    }

    // MARK: - Series

    static func buildSeries(sessions allSessions: [WorkoutSession], logs: [WorkoutLog]) -> [Series] {
        var sessions: [UUID: WorkoutSession] = [:]
        for session in allSessions where session.completed { sessions[session.id] = session }

        struct Group {
            var exerciseID: UUID?
            var name: String
            var sessions: [UUID: [WorkoutLog]] = [:]
            var order: [UUID] = []
        }
        var grouped: [String: Group] = [:]
        var groupOrder: [String] = []

        for log in logs {
            let descriptor = ExerciseLogging.descriptor(
                movementNamed: log.exerciseName,
                movementID: log.movementID
            )
            guard descriptor.kind == .strength,
                  !log.skipped,
                  let weight = log.weightKG,
                  weight > 0,
                  sessions[log.sessionID] != nil else { continue }
            let key = exerciseKey(log)
            if grouped[key] == nil {
                grouped[key] = Group(exerciseID: log.exerciseID, name: log.exerciseName)
                groupOrder.append(key)
            }
            if grouped[key]?.sessions[log.sessionID] == nil { grouped[key]?.order.append(log.sessionID) }
            grouped[key]?.sessions[log.sessionID, default: []].append(log)
        }

        return groupOrder.compactMap { key -> Series? in
            guard let group = grouped[key] else { return nil }
            let points = group.order.compactMap { sessionID -> Point? in
                guard let session = sessions[sessionID], let logs = group.sessions[sessionID] else { return nil }
                return loadPoint(session: session, logs: logs)
            }.sorted {
                $0.date == $1.date
                    ? $0.sessionID.uuidString.lowercased() < $1.sessionID.uuidString.lowercased()
                    : $0.date < $1.date
            }
            guard !points.isEmpty else { return nil }
            return Series(key: key, exerciseID: group.exerciseID, name: group.name, points: points)
        }.sorted { $0.name < $1.name }
    }

    private static func loadPoint(session: WorkoutSession, logs: [WorkoutLog]) -> Point? {
        guard let top = logs.compactMap(\.weightKG).max() else { return nil }
        let best = logs.map { estimatedOneRepMax(weight: $0.weightKG ?? 0, reps: $0.reps) }.max() ?? top
        let volume = logs.reduce(0.0) { $0 + ($1.weightKG ?? 0) * Double(max(0, $1.reps ?? 0)) }
        var setWeights: [Int: Double] = [:]
        for log in logs { setWeights[log.setNumber] = log.weightKG }
        return Point(
            sessionID: session.id, date: session.date, topWeight: top, estimated1RM: best,
            volume: volume, setWeights: setWeights,
            topReps: logs.filter { $0.weightKG == top }.compactMap(\.reps).filter { $0 > 0 }.max()
        )
    }

    static func equipment(in label: String) -> Set<String> {
        Set(label.lowercased().split(whereSeparator: { !$0.isLetter }).compactMap { word in
            switch word {
            case "barbell", "barbells", "bb", "bbs": "barbell"
            case "dumbbell", "dumbbells", "db", "dbs": "dumbbell"
            case "kettlebell", "kettlebells", "kb", "kbs": "kettlebell"
            case "cable", "cables": "cable"
            case "machine", "machines": "machine"
            case "backpack", "backpacks": "backpack"
            case "smith": "smith"
            case "band", "bands", "banded": "band"
            default: nil
            }
        })
    }

    private static let legacyVideoNames = Set([
        "FocusT25 session (Shaun T), Alpha or Beta cycle", "Any 10-min HIIT video", "Functional stretch flow (saved YouTube favorite)"
    ].map { $0.lowercased() })

    private static let catalogRepUnits = Dictionary(
        ExerciseCatalog.all.map { ($0.movementID, $0.unit) }, uniquingKeysWith: { first, _ in first }
    )

    /// One person's finished workouts, a replayed receipt once: the list a workout count reads.
    static func finishedWorkouts(of ownerID: UUID, in sessions: [WorkoutSession]) -> [WorkoutSession] {
        withoutReplays(sessions.filter { $0.userID == ownerID && $0.completed })
    }

    private static func replayKey(_ session: WorkoutSession) -> String {
        let started = session.startedAt?.trimmingCharacters(in: .whitespaces) ?? ""
        let original = WorkoutReceipt.replayReceiptID(session.notes)
        guard session.completed, !started.isEmpty || original != nil else { return session.id.uuidString }
        // Quick Logs share one programme day. Only a saved receipt ID links distinct rows.
        if original == nil && session.notes.hasPrefix("\(ManualWorkout.prefix)|") { return session.id.uuidString }
        return [session.userID.uuidString, session.programDayID.uuidString, started, original?.uuidString ?? ""]
            .joined(separator: "|")
    }

    static func workoutCopies(of session: WorkoutSession, in sessions: [WorkoutSession]) -> [WorkoutSession] {
        let key = replayKey(session)
        return sessions.filter { $0.userID == session.userID && $0.completed && replayKey($0) == key }
    }

    /// A client that replays a finished draft saves the same performance again under a new ID.
    static func withoutReplays(_ sessions: [WorkoutSession]) -> [WorkoutSession] {
        var kept: [String: WorkoutSession] = [:]
        var order: [String] = []
        for session in sessions {
            let key = replayKey(session)
            guard let existing = kept[key] else {
                kept[key] = session
                order.append(key)
                continue
            }
            // Keep the receipt that was finished first; the replay arrives later.
            let original = WorkoutReceipt.replayReceiptID(session.notes)
            let earlier = (session.completedAt ?? "~", session.id.uuidString) < (existing.completedAt ?? "~", existing.id.uuidString)
            if session.id == original || (existing.id != original && earlier) {
                kept[key] = session
            }
        }
        return order.compactMap { kept[$0] }
    }

    static func exerciseHistory(
        ownerID: UUID, sessions: [WorkoutSession], logs: [WorkoutLog], exercises: [Exercise] = []
    ) -> [ExerciseHistory] {
        let ownedExercises = exercises.filter { $0.userID == ownerID }
        let units = Dictionary(ownedExercises.map { ($0.id, $0.repUnit) }, uniquingKeysWith: { first, _ in first })
        let perSide = Dictionary(ownedExercises.map { ($0.id, $0.perSide) }, uniquingKeysWith: { first, _ in first })
        let unitsByName = Dictionary(ownedExercises.map {
            ($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), $0.repUnit)
        }, uniquingKeysWith: { first, next in first == next ? first : "ambiguous" })
        // Older clients saved some receipts without a movement ID; the same name logged later carries it.
        func nameKey(_ name: String) -> String {
            name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        let movementByName = Dictionary(logs.compactMap { log -> (String, String)? in
            guard log.userID == ownerID, let id = log.movementID, !id.isEmpty else { return nil }
            return (nameKey(log.exerciseName), id)
        }, uniquingKeysWith: { first, next in first == next ? first : "" }).filter { !$0.value.isEmpty }

        let completed = finishedWorkouts(of: ownerID, in: sessions)
        let sessionByID = Dictionary(completed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        struct Group {
            var name: String
            let region: BodyRegion
            let family: FamilyDefinition?
            var sessions = [UUID: SessionTotals]()
            var lastPerformed = ""
            var loads: [UUID: [WorkoutLog]] = [:]
        }
        var groups: [String: Group] = [:]
        var seen = Set<UUID>()
        for var log in logs where log.userID == ownerID && !log.skipped {
            guard let session = sessionByID[log.sessionID], seen.insert(log.id).inserted else { continue }
            if log.movementID?.isEmpty ?? true { log.movementID = movementByName[nameKey(log.exerciseName)] }
            let treadmill = log.exerciseName.contains(" · ") ? ManualWorkout.parseTreadmill(log.exerciseName) : nil
            let name = (treadmill?.name ?? log.exerciseName).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let normalized = name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let equivalentID = FamilyDefinition.index.equivalentMovement[normalized]
            let single = oneDumbbellBase(name)
            let base = single ?? ExerciseCatalog.pairedHingeName(name)
            let movement = MovementTiming.movement(named: base, movementID: log.movementID ?? equivalentID)
                ?? ExerciseCatalog.movementID(matchingName: base).flatMap { MovementTiming.movement(named: base, movementID: $0) }
            let displayName = movement.flatMap { $0.id == equivalentID ? $0.name : nil } ?? name
            let descriptor = ExerciseLogging.descriptor(for: movement)
            let isComposite = normalized.contains("+") || normalized.contains("/")
                || normalized.split(whereSeparator: { !$0.isLetter }).contains("or")
            let loggedEquipment = equipment(in: ExerciseCatalog.pairedHingeName(name))
            let canonicalEquipment = movement.map { equipment(in: $0.name + " " + $0.id) } ?? []
            let aliasFamily = FamilyDefinition.index.alias[FamilyDefinition.normalized(name)]
            let movementFamily = movement.flatMap { FamilyDefinition.index.movement[$0.id] }
            let family = aliasFamily ?? (isComposite ? nil : movementFamily)
            let substitute = aliasFamily != nil && movementFamily != nil && aliasFamily?.id != movementFamily?.id
            let explicitLoad = log.weightKG?.isFinite == true && (log.weightKG ?? 0) > 0
            let usesBodyweight = descriptor.kind == .bodyweight || (family?.id == "push_up" && movement == nil)
            let exactName = name.lowercased()
            let storedUnit = log.exerciseID.flatMap { units[$0] } ?? unitsByName[exactName]
            // Programme revisions used both checkmarks and minutes for Focus T25 episodes.
            let episode = exactName.hasPrefix("Focus T25".lowercased() + " · ") || Self.legacyVideoNames.contains(exactName)
            let catalogUnit = movement.flatMap { catalogRepUnits[$0.id] }
            let measuresReps = !episode && descriptor.fields.contains(.reps) && treadmill == nil
                && [storedUnit, catalogUnit].compactMap { $0 }.allSatisfy { $0 == "reps" || $0 == "max" }
            // A recorded mass still measures a same-implement set when the log leaves its stance unspecified.
            let pushPosition = PushUpLoadGuide.shared?.position(for: log)
            let loadedPushUp = log.movementID == "weighted_push_up" && aliasFamily?.id == "push_up"
            let comparableMass = !isComposite || loadedPushUp || pushPosition == .narrowGrip || ["hip_thrust", "biceps_curl", "calf_raise"].contains(aliasFamily?.id ?? "")
            let assisted = (normalized + " " + (movement?.id ?? "")).split(whereSeparator: { !$0.isLetter })
                .contains { ["assisted", "counterweight", "counterweighted"].contains($0) }
            let recordsExternalWeight = measuresReps && comparableMass && !substitute && !assisted
                && !loggedEquipment.contains("band") && !canonicalEquipment.contains("band")
                && (descriptor.kind == .strength || descriptor.kind == .bodyweight)
            let measuresExternalLoad = recordsExternalWeight
                && (usesBodyweight ? explicitLoad : log.weightKG != 0 && (log.weightKG ?? 0) >= 0)
            let hasLoad = measuresExternalLoad && !usesBodyweight && explicitLoad
            var facts = WorkoutReceipt.editInput(log)
            if let treadmill {
                facts.distanceMeters = facts.distanceMeters ?? treadmill.metrics.distanceKM * 1_000
                facts.durationSeconds = facts.durationSeconds ?? treadmill.metrics.durationMinutes * 60
            }
            let timed = storedUnit == "seconds" || storedUnit == "minutes"
                || ((storedUnit == nil || storedUnit == "max") && descriptor.kind == .isometric && catalogUnit == "seconds")
            // Early players stored the completed quantity in reps, including seconds and checkmarks.
            let historicalQuantity = episode || storedUnit == "check"
                || (timed && [.strength, .bodyweight, .isometric].contains(descriptor.kind))
            // A walk saves on its time alone, but cardio counts as training only with its distance, as the credit rule has it.
            let performed = historicalQuantity ? (log.durationSeconds ?? log.reps ?? 0) > 0
                : (descriptor.kind != .cardio || (facts.distanceMeters ?? 0) > 0)
                    && ExerciseLogging.isValid(facts, descriptor: descriptor)
            guard performed || (hasLoad && log.reps == nil) else { continue }
            // Historical aliases sometimes point different implements at the same movement ID.
            let key = movement.flatMap { single == nil && !isComposite && !substitute && loggedEquipment.isSubset(of: canonicalEquipment) ? "movement:" + $0.id : nil }
                ?? "name:" + normalized
            if groups[key] == nil {
                let region = BodyRegion(primaryMuscle: movement?.primaryMuscles?.first)
                groups[key] = Group(name: displayName, region: region == .other ? family?.bodyRegion ?? region : region,
                                    family: family)
            }
            groups[key]?.sessions[session.id, default: SessionTotals(session)].totals.record(
                log, measuresReps: measuresReps, measuresLoad: measuresExternalLoad,
                moved: Self.moved(loggedName: name, movement: movement, perSide: log.exerciseID.flatMap { perSide[$0] } ?? false)
            )
            if measuresReps, let reps = log.reps, reps > 0, let position = pushPosition, let guide = PushUpLoadGuide.shared,
               log.weightKG?.isFinite ?? true {
                // Feet-elevated height is not recorded, so that stance counts at the level-floor share, its lower bound.
                let fraction = position == .narrowGrip ? guide.narrowGripBodyweightFraction : guide.bodyweightFraction
                groups[key]?.sessions[session.id]?.pushUpWork.append((fraction, min(log.weightKG ?? 0, 0), reps))
            }
            // A plain bodyweight movement saved without a weight carried no added load; a weighted one stays unknown.
            let impliesLoad = (normalized + " " + (log.movementID ?? "")).contains("weighted")
            let loggedKG = log.weightKG ?? (usesBodyweight && !impliesLoad ? 0 : nil)
            if measuresReps, (log.reps ?? 0) > 0, loggedKG.map({ $0.isFinite && $0 >= 0 }) ?? true,
               let position = pushPosition {
                if loggedKG == 0, let reps = log.reps {
                    groups[key]?.sessions[session.id]?.bodyweightPushUpSets += 1
                    groups[key]?.sessions[session.id]?.bodyweightPushUpReps += reps
                }
                let existing = groups[key]?.sessions[session.id]?.pushUp
                if existing == nil || (loggedKG ?? -1) > (existing?.addedKG ?? -1) {
                    groups[key]?.sessions[session.id]?.pushUp = (loggedKG, position)
                }
            }
            // A load saved with its reps cleared is still that session's working load; only its reps are unknown.
            let reps = log.reps.flatMap { $0 > 0 ? $0 : nil }
            if recordsExternalWeight,
               let kg = loggedKG, kg.isFinite, kg >= 0, reps != nil || (hasLoad && log.reps == nil) {
                let previous = groups[key]?.sessions[session.id]?.heaviestSet
                if previous.map({ (kg, reps ?? 0) > ($0.kg, $0.reps ?? 0) }) ?? true {
                    groups[key]?.sessions[session.id]?.heaviestSet = (kg, reps)
                }
                if reps == 1, kg > 0 {
                    let previous = groups[key]?.sessions[session.id]?.bestSingleKG ?? 0
                    groups[key]?.sessions[session.id]?.bestSingleKG = max(kg, previous)
                }
            }
            if let current = groups[key], session.date > current.lastPerformed
                || (session.date == current.lastPerformed && displayName < current.name) {
                groups[key]?.lastPerformed = session.date
                groups[key]?.name = displayName
            }
            if hasLoad {
                groups[key]?.loads[session.id, default: []].append(log)
            }
        }

        return groups.map { key, group in
            let sessions = group.sessions.values.sorted(by: SessionTotals.chronological)
            let points = sessions.compactMap { point -> Point? in
                guard let rows = group.loads[point.sessionID], let session = sessionByID[point.sessionID] else { return nil }
                return loadPoint(session: session, logs: rows)
            }
            return ExerciseHistory(key: key, name: group.name, region: group.region,
                                   sessions: sessions, familyKey: group.family.map { "family:" + $0.id } ?? key,
                                   familyName: group.family?.name, familyRegion: group.family?.bodyRegion ?? group.region,
                                   totals: sessions.reduce(into: LifetimeTotals()) { $0.add($1.totals) },
                                   lastPerformed: group.lastPerformed, points: points)
        }.sorted {
            if $0.sessionCount != $1.sessionCount { return $0.sessionCount > $1.sessionCount }
            if $0.lastPerformed != $1.lastPerformed { return $0.lastPerformed > $1.lastPerformed }
            if $0.name.lowercased() != $1.name.lowercased() { return $0.name.lowercased() < $1.name.lowercased() }
            return $0.key < $1.key
        }
    }

    // MARK: - Session insights

    static func sessionInsights(
        sessions: [WorkoutSession],
        logs: [WorkoutLog],
        sessionID: UUID
    ) -> [SessionInsight] {
        guard let current = sessions.first(where: { $0.id == sessionID }) else { return [] }

        return buildSeries(sessions: sessions, logs: logs).compactMap { series -> SessionInsight? in
            guard let point = series.points.first(where: { $0.sessionID == sessionID }) else { return nil }
            let prior = series.points.filter { $0.date < current.date }
            let previous = prior.last
            /* Prefer a meaningful 30-90 day comparison. When history is newer,
               the earliest prior point is still more honest than inventing a
               horizon that does not exist. */
            let withinNinety = prior.filter { daysBetween($0.date, current.date) <= 90 }
            let reference = withinNinety.first ?? previous
            return SessionInsight(
                key: series.key,
                name: series.name,
                current: point,
                previous: previous,
                reference: reference,
                daysCompared: reference.map { daysBetween($0.date, current.date) },
                loadDelta: reference.map { round1(point.topWeight - $0.topWeight) },
                estimated1RMDelta: reference.map { round1(point.estimated1RM - $0.estimated1RM) }
            )
        }.sorted { ($0.loadDelta ?? -.infinity) > ($1.loadDelta ?? -.infinity) }
    }

    // MARK: - Joint check-ins

    static func assess(_ current: JointCheckin, previous: JointCheckin? = nil) -> JointAssessment {
        let regions = JointRegion.allCases
        let scores = regions.map { current[$0] }
        let affected = regions.filter { current[$0] >= 5 }
        let rising = previous.map { prior in regions.filter { current[$0] - prior[$0] >= 2 } } ?? []
        let highest = scores.max() ?? 0
        let average = roundJS(Double(scores.reduce(0, +)) / Double(scores.count) * 10) / 10
        let severe = regions.filter { current[$0] >= 9 }
        let high = regions.filter { current[$0] >= 7 }
        let elevated = regions.filter { current[$0] >= 6 }

        var state: DeloadState = .clear
        if !severe.isEmpty { state = .stopAndReview }
        else if high.count >= 2 || elevated.count >= 2 || average >= 7 { state = .wholeDeload }
        else if high.count == 1 { state = .regionalDeload }
        else if !affected.isEmpty || !rising.isEmpty { state = .watch }

        return JointAssessment(
            state: state,
            affected: severe.isEmpty ? affected : severe,
            average: average,
            highest: highest,
            rising: rising
        )
    }

    static func checkinDue(_ checkins: [JointCheckin], today: String, intervalDays: Int = 7) -> Bool {
        guard let latest = checkins.max(by: { $0.date < $1.date }) else { return true }
        return daysBetween(latest.date, today) >= intervalDays
    }

    /// Check-ins live in settings addons, the same place the web keeps them. The single object an
    /// older iPhone build saved is read as well; the list wins for a date both hold.
    static func checkins(from addons: [String: JSONValue]?) -> [JointCheckin] {
        func checkin(_ row: JSONValue?) -> JointCheckin? {
            guard let fields = row?.objectValue, let date = fields["date"]?.stringValue else { return nil }
            func score(_ key: String) -> Int {
                guard let value = fields[key]?.numberValue else { return 0 }
                return max(0, min(10, Int(value)))
            }
            return JointCheckin(date: date, arms: score("arms"), core: score("core"), legs: score("legs"))
        }
        var rows = (addons?["joint_checkins"]?.arrayValue ?? []).compactMap(checkin)
        if let legacy = checkin(addons?["avatar_joint_check"]), !rows.contains(where: { $0.date == legacy.date }) {
            rows.append(legacy)
        }
        return rows
    }

    /// The stored list after a check-in, as the web writes it: one row per date, oldest first, two years kept.
    static func checkinRows(_ addons: [String: JSONValue], adding checkin: JointCheckin) -> [JSONValue] {
        func date(_ row: JSONValue) -> String { row.objectValue?["date"]?.stringValue ?? "" }
        let kept = (addons["joint_checkins"]?.arrayValue ?? []).filter { date($0) != checkin.date }
        let row = JSONValue.object([
            "id": .string(UUID().uuidString.lowercased()), "date": .string(checkin.date),
            "arms": .number(Double(checkin.arms)), "core": .number(Double(checkin.core)),
            "legs": .number(Double(checkin.legs)),
        ])
        return Array((kept + [row]).sorted { date($0) < date($1) }.suffix(104))
    }

    /// The check-in that speaks for a day: the latest from the two weeks up to it. An older one
    /// says nothing about how the joints are now.
    static func currentCheckin(_ checkins: [JointCheckin], on date: String) -> JointCheckin? {
        checkins.filter { $0.date <= date && daysBetween($0.date, date) <= 14 }.max { $0.date < $1.date }
    }
}

// Session IDs preserve separate workouts; the performed date controls horizontal distance.
struct WorkoutChartCalendar {
    let first: Date
    let last: Date
    let ticks: [Date]

    init?(from start: String, to end: String, intervals: Int = 4) {
        guard let first = APEXDateMath.date(from: start), let last = APEXDateMath.date(from: end),
              first <= last else { return nil }
        self.init(first: first, last: last, intervals: intervals)
    }

    init(first: Date, last: Date, intervals: Int = 4) {
        self.first = first
        self.last = last
        let calendar = APEXDateMath.calendar
        let days = calendar.dateComponents([.day], from: first, to: last).day ?? 0
        let count = min(days, max(1, intervals))
        if count == 0 { ticks = [first]; return }
        // Short spans step in whole days so labels stay evenly spaced and never crowd the last date.
        if days < max(1, intervals) * 3 {
            let step = Int((Double(days) / Double(count)).rounded(.up))
            var offsets = Array(stride(from: 0, to: days, by: step))
            if offsets.count > 1, let last = offsets.last, days - last < step { offsets.removeLast() }
            ticks = (offsets + [days]).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
            return
        }
        ticks = (0...count).compactMap { i in
            let offset = Int((Double(days * i) / Double(count)).rounded())
            return calendar.date(byAdding: .day, value: offset, to: first)
        }
    }

    func position(_ date: Date) -> Double {
        let span = last.timeIntervalSince(first)
        return span > 0 ? date.timeIntervalSince(first) / span : 0.5
    }

    /// Keep separate workouts on a shared date visible within their nearest date ticks.
    func positions(for dates: [Date]) -> [Double] {
        var result = dates.map(position)
        var start = 0
        while start < dates.count {
            var end = start + 1
            while end < dates.count && dates[end] == dates[start] { end += 1 }
            if end - start > 1 {
                let center = position(dates[start])
                let left = start == 0 ? 0 : (position(dates[start - 1]) + center) / 2
                let right = end == dates.count ? 1 : (center + position(dates[end])) / 2
                let spread = min(0.08, Double(end - start - 1) * 0.015)
                let low = max(left, center - spread), high = min(right, center + spread)
                for i in start..<end {
                    result[i] = low + (high - low) * Double(i - start) / Double(end - start - 1)
                }
            }
            start = end
        }
        return result
    }

    func label(_ date: Date, locale: Locale) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: APEXDateMath.calendar, timeZone: .gmt)
            .month(.abbreviated).day()
        if APEXDateMath.calendar.component(.year, from: first) != APEXDateMath.calendar.component(.year, from: last) {
            style = style.year(.twoDigits)
        }
        return date.formatted(style)
    }
}
