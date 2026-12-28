import Foundation

enum ExerciseLoggingKind: String, CaseIterable, Sendable {
    case strength
    case bodyweight
    case isometric
    case carry
    case cardio
    case mobility
    case interval
    case circuit
}

enum ExerciseLoggingField: String, Sendable {
    case reps
    case signedLoad
    case rir
    case duration
    case distance
    case contacts
    case completion
    case rounds
    case work
    case recovery
}

enum ExerciseLoadTip: String, Sendable {
    case pair, single, barbell, machine, bodyweight, general

    var message: String {
        switch self {
        case .pair: "Enter the weight of one dumbbell, not both together."
        case .single: "Enter the weight of one dumbbell. Use 0 without it."
        case .barbell: "Enter the total weight of the bar and plates."
        case .machine: "Enter the weight selected on the machine."
        case .bodyweight: "Enter 0 for bodyweight or just the added weight. Use a negative number for assistance."
        case .general: "Negative load means supported; zero means bodyweight; positive means added load."
        }
    }

    func firstUse(owner: UUID, defaults: UserDefaults = .standard) -> Bool {
        let key = ["exerciseLoadTip", owner.uuidString, rawValue].joined(separator: ".")
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        return true
    }
}

struct ExerciseLoggingDescriptor: Equatable, Sendable {
    let kind: ExerciseLoggingKind
    let fields: [ExerciseLoggingField]
    let isSupported: Bool
    var loadTip: ExerciseLoadTip = .general
    var loadIsPerDumbbell = false

    /// Below zero is help from a band or a counterweight. A bar, a dumbbell or a stack only adds.
    var loadMayBeNegative: Bool { loadTip == .bodyweight || loadTip == .general }
}

enum ExerciseProgress: Equatable, Sendable {
    case improved
    case maintained
    case regressed
    case adherence
    case incomparable
}

enum ExerciseLogging {
    /// `repUnit` is the plan's: a name the catalogue does not know, planned for a time, logs that time.
    static func descriptor(
        movementNamed name: String,
        movementID: String? = nil,
        repUnit: String? = nil
    ) -> ExerciseLoggingDescriptor {
        let movement = MovementTiming.movement(named: name, movementID: movementID)
        let resolved = descriptor(for: movement, loggedName: name)
        // A Focus T25 session is confirmed, not measured, so its minutes are no hold.
        guard movement == nil, repUnit == "seconds" || repUnit == "minutes", !FocusT25.isFocusName(name) else {
            return resolved
        }
        return ExerciseLoggingDescriptor(
            kind: .isometric, fields: [.duration, .signedLoad], isSupported: true, loadTip: resolved.loadTip
        )
    }

    static func descriptor(for exercise: Exercise) -> ExerciseLoggingDescriptor {
        descriptor(movementNamed: exercise.name, movementID: exercise.movementID, repUnit: exercise.repUnit)
    }

    /// A count typed before a timed set asked for its time is still that set's record.
    static func descriptor(for input: WorkoutSetInput) -> ExerciseLoggingDescriptor {
        descriptor(
            movementNamed: input.exerciseName, movementID: input.movementID,
            repUnit: input.reps == nil ? input.repUnit : nil
        )
    }

    /// A saved row keeps no unit: one without a count was timed when it holds a time, or when its plan is.
    static func repUnit(of log: WorkoutLog, planned: String? = nil) -> String? {
        log.reps != nil ? nil : log.durationSeconds != nil ? "seconds" : planned
    }

    static func descriptor(for log: WorkoutLog, plannedUnit: String? = nil) -> ExerciseLoggingDescriptor {
        descriptor(
            movementNamed: log.exerciseName, movementID: log.movementID,
            repUnit: repUnit(of: log, planned: plannedUnit)
        )
    }

    static func descriptor(for movement: MovementTiming.Movement?, loggedName: String? = nil) -> ExerciseLoggingDescriptor {
        var descriptor = fieldDescriptor(for: movement)
        let name = loggedName ?? movement?.name ?? ""
        let kit = StrengthProgress.equipment(in: name)
        if kit.contains("barbell") {
            descriptor.loadTip = .barbell
        } else if let movement, kit.isSubset(of: ["dumbbell"]),
                  movement.id == "flying_lunge" || ExerciseCatalog.usesDumbbells(movementID: movement.id) {
            // Flying Lunges can be unweighted. The tip still explains the optional single dumbbell.
            descriptor.loadIsPerDumbbell = ExerciseCatalog.usesDumbbells(movementID: movement.id)
            let count = StrengthProgress.moved(loggedName: name, movement: movement, perSide: false).dumbbells
            descriptor.loadTip = count == 2 ? .pair : .single
        } else if descriptor.kind == .bodyweight {
            descriptor.loadTip = .bodyweight
        } else if !kit.isDisjoint(with: ["machine", "cable"]) {
            descriptor.loadTip = .machine
        }
        return descriptor
    }

    private static func fieldDescriptor(for movement: MovementTiming.Movement?) -> ExerciseLoggingDescriptor {
        let kind = kind(for: movement)
        switch kind {
        case .strength, .bodyweight:
            if movement?.prescriptionMode == "contacts" {
                return ExerciseLoggingDescriptor(
                    kind: kind,
                    fields: [.contacts],
                    isSupported: true
                )
            }
            return ExerciseLoggingDescriptor(
                kind: kind,
                fields: [.reps, .signedLoad, .rir],
                isSupported: true
            )
        case .isometric:
            return ExerciseLoggingDescriptor(
                kind: kind,
                fields: [.duration, .signedLoad],
                isSupported: true
            )
        case .carry:
            return ExerciseLoggingDescriptor(
                kind: kind,
                fields: [.duration, .distance, .signedLoad],
                isSupported: true
            )
        case .cardio:
            return ExerciseLoggingDescriptor(
                kind: kind,
                fields: [.duration, .distance],
                isSupported: true
            )
        case .mobility:
            return ExerciseLoggingDescriptor(
                kind: kind,
                fields: [.duration, .completion],
                isSupported: true
            )
        case .interval:
            return ExerciseLoggingDescriptor(
                kind: kind,
                fields: [.rounds, .work, .recovery],
                isSupported: true
            )
        case .circuit:
            return ExerciseLoggingDescriptor(kind: kind, fields: [], isSupported: false)
        }
    }

    static func derivedPaceSecondsPerKilometre(
        distanceMeters: Double,
        durationSeconds: Int
    ) -> Double? {
        guard distanceMeters > 0, durationSeconds > 0 else { return nil }
        return Double(durationSeconds) * 1_000 / distanceMeters
    }

    /// Clear irrelevant observations and make unassisted bodyweight an explicit zero.
    static func normalized(_ input: WorkoutSetInput) -> WorkoutSetInput {
        normalized(input, descriptor: descriptor(for: input))
    }

    static func normalized(
        _ input: WorkoutSetInput,
        descriptor: ExerciseLoggingDescriptor
    ) -> WorkoutSetInput {
        let clear = input.skipped || !descriptor.isSupported
        let has: (ExerciseLoggingField) -> Bool = { descriptor.fields.contains($0) }
        let load: Double? = {
            guard !clear, has(.signedLoad) else { return nil }
            if let weight = input.weightKG, weight.isFinite { return weight }
            return descriptor.kind == .bodyweight ? 0 : nil
        }()
        let effort: Int? = {
            guard !clear, has(.rir), let rir = input.rir, rir >= 0, Int32(exactly: rir) != nil else { return nil }
            return rir
        }()
        return WorkoutSetInput(
            exerciseID: input.exerciseID,
            exerciseName: input.exerciseName,
            setNumber: input.setNumber,
            weightKG: load,
            reps: !clear && has(.reps) ? positive(input.reps) : nil,
            rir: effort,
            rirDefaulted: effort == 0 || input.rirDefaulted == false ? input.rirDefaulted : nil,
            movementID: input.movementID,
            repUnit: input.repUnit,
            durationSeconds: !clear && has(.duration) ? positive(input.durationSeconds) : nil,
            distanceMeters: !clear && has(.distance) ? positive(input.distanceMeters) : nil,
            contacts: !clear && has(.contacts) ? positive(input.contacts) : nil,
            rounds: !clear && has(.rounds) ? positive(input.rounds) : nil,
            workSeconds: !clear && has(.work) ? positive(input.workSeconds) : nil,
            recoverySeconds: !clear && has(.recovery) ? positive(input.recoverySeconds) : nil,
            skipped: input.skipped
        )
    }

    static func savedRIR(
        _ log: WorkoutLog, defaultToZero: Bool, repUnit: String? = nil, previous: WorkoutLog? = nil
    ) -> WorkoutLog {
        var result = log
        if let previous {
            // A retry can still hold the blank draft that produced the persisted value.
            if !log.skipped, log.rir == nil, log.rirDefaulted == nil {
                result.rir = previous.rir
                result.rirDefaulted = previous.rirDefaulted
            }
        } else if defaultToZero, log.rir == nil, !log.skipped, (log.reps ?? 0) > 0,
                  repUnit == nil || repUnit == "reps" || repUnit == "max",
                  !FocusT25.isFocusName(log.exerciseName) {
            let descriptor = descriptor(movementNamed: log.exerciseName, movementID: log.movementID)
            if (descriptor.kind == .strength || descriptor.kind == .bodyweight),
               descriptor.fields.contains(.reps), descriptor.fields.contains(.rir) {
                result.rir = 0
                result.rirDefaulted = true
            }
        }
        result.rirDefaulted = result.rir == 0 && result.rirDefaulted == true
        return result
    }

    /// A completed row is valid only when its kind's measured facts are complete.
    static func isValid(_ input: WorkoutSetInput) -> Bool {
        isValid(input, descriptor: descriptor(for: input))
    }

    static func isResolved(_ input: WorkoutSetInput) -> Bool {
        input.skipped || isValid(input)
    }

    static func resolvingAsSkipped(_ input: WorkoutSetInput) -> WorkoutSetInput {
        var skipped = input
        skipped.skipped = true
        return normalized(skipped)
    }

    static func isValid(
        _ input: WorkoutSetInput,
        descriptor: ExerciseLoggingDescriptor
    ) -> Bool {
        guard descriptor.isSupported else { return false }
        let value = normalized(input, descriptor: descriptor)
        switch descriptor.kind {
        case .strength, .bodyweight:
            return descriptor.fields.contains(.contacts)
                ? value.contacts != nil
                : value.reps != nil
        case .isometric:
            return value.durationSeconds != nil
        case .carry:
            return (value.durationSeconds != nil) != (value.distanceMeters != nil)
        case .cardio:
            return value.durationSeconds != nil
        case .mobility:
            return true
        case .interval:
            return value.rounds != nil && value.workSeconds != nil && value.recoverySeconds != nil
        case .circuit:
            return false
        }
    }

    static func hasPrimaryFacts(
        descriptor: ExerciseLoggingDescriptor,
        reps: Int?,
        durationSeconds: Int?,
        distanceMeters: Double?,
        contacts: Int?,
        rounds: Int?,
        workSeconds: Int?,
        recoverySeconds: Int? = nil
    ) -> Bool {
        guard descriptor.isSupported else { return false }
        if descriptor.fields.contains(.completion) { return true }
        if descriptor.fields.contains(.contacts) { return (contacts ?? 0) > 0 }
        if descriptor.fields.contains(.rounds) || descriptor.fields.contains(.work) {
            return (rounds ?? 0) > 0 && (workSeconds ?? 0) > 0 && (recoverySeconds ?? 0) > 0
        }
        if descriptor.fields.contains(.reps) { return (reps ?? 0) > 0 }
        if descriptor.fields.contains(.duration) || descriptor.fields.contains(.distance) {
            return (durationSeconds ?? 0) > 0 || (distanceMeters ?? 0) > 0
        }
        return false
    }

    static func factSummary(_ log: WorkoutLog) -> [String] {
        log.skipped ? ["Not completed"] : factSummary(WorkoutReceipt.editInput(log), descriptor: descriptor(for: log))
    }

    static func factSummary(_ log: WorkoutSetInput, descriptor: ExerciseLoggingDescriptor) -> [String] {
        var facts: [String] = []
        if descriptor.fields.contains(.reps), let reps = log.reps { facts.append("\(reps) reps") }
        if descriptor.fields.contains(.signedLoad), let load = log.weightKG {
            facts.append("\(number(load)) kg")
        }
        if descriptor.fields.contains(.rir), let rir = log.rir { facts.append("RIR \(rir)") }
        if descriptor.fields.contains(.duration), let duration = log.durationSeconds {
            facts.append(EffortTime.text(duration))
        }
        if descriptor.fields.contains(.distance), let distance = log.distanceMeters {
            facts.append("\(number(distance)) m")
        }
        if descriptor.fields.contains(.contacts), let contacts = log.contacts {
            facts.append("\(contacts) contacts")
        }
        if descriptor.fields.contains(.rounds), let rounds = log.rounds {
            facts.append("\(rounds) rounds")
        }
        if descriptor.fields.contains(.work), let work = log.workSeconds {
            facts.append("\(EffortTime.text(work)) work")
        }
        if descriptor.fields.contains(.recovery), let recovery = log.recoverySeconds {
            facts.append("\(EffortTime.text(recovery)) recovery")
        }
        if descriptor.fields.contains(.completion), facts.isEmpty { facts.append("Completed") }
        if descriptor.kind == .cardio,
           let distance = log.distanceMeters,
           let duration = log.durationSeconds,
           let pace = derivedPaceSecondsPerKilometre(
            distanceMeters: distance,
            durationSeconds: duration
           ) {
            let rounded = Int(pace.rounded())
            facts.append(String(format: "%d:%02d /km", rounded / 60, rounded % 60))
        }
        return facts
    }

    private static func number(_ value: Double) -> String {
        // 41.25 kg is what a pair of the smallest plates makes, not 41.2.
        NumericFactDraft.display((value * 100).rounded() / 100)
    }

    private static func positive(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return value
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private static func kind(for movement: MovementTiming.Movement?) -> ExerciseLoggingKind {
        guard let movement else { return .strength }
        switch movement.entityType {
        case "cardio_modality":
            return .cardio
        case "movement_sequence":
            return movement.isMobilityFlow ? .mobility : .circuit
        case "conditioning_complex":
            return .interval
        case "balance_drill", "mobility_drill", "skill_drill", "yoga_pose":
            return .mobility
        case "resistance_isometric":
            return movement.prescriptionMode == "carry" ? .carry : .isometric
        case "plyometric":
            return .bodyweight
        case "resistance_dynamic":
            let bodyweight = !movement.loadable
                || movement.disciplines.contains("calisthenics")
                || movement.id == "assisted_pull_up_machine"
            return bodyweight ? .bodyweight : .strength
        default:
            return .strength
        }
    }
}

// MARK: - Skill and balance medals

/// Every skill and balance drill earns Bronze, Silver and Gold, worked out from the finished workouts each time
/// they are read. Nothing is stored, so a person who practised before this build already holds what they earned.
enum SkillMedals {
    enum Level: Int, CaseIterable, Comparable, Sendable {
        case bronze = 1, silver, gold

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }

        var name: String {
            switch self {
            case .bronze: "Bronze"
            case .silver: "Silver"
            case .gold: "Gold"
            }
        }

        var medalName: String {
            switch self {
            case .bronze: "Bronze medal"
            case .silver: "Silver medal"
            case .gold: "Gold medal"
            }
        }
    }

    /// What Silver and Gold ask for: the longest single timed hold, or the days the drill was done.
    enum Measure: String, Decodable, Sendable { case holdSeconds, practiceDays }

    struct Drill: Equatable, Decodable, Sendable {
        let movementID: String
        let measure: Measure
        let silver: Int
        let gold: Int
        var bronze: Int? = nil

        func goal(_ level: Level) -> Int {
            switch level {
            case .bronze: bronze ?? 1
            case .silver: silver
            case .gold: gold
            }
        }

        var name: String { MovementTiming.movement(named: movementID, movementID: movementID)?.name ?? movementID }
    }

    /// In Chapter 1, Bronze is the first time a drill is done, and a done tick without a time counts.
    /// Holds are in seconds of one hold; a one-sided hold is recorded as its weaker side. Other drills count days.
    static let drills: [Drill] = [
        Drill(movementID: "l_sit", measure: .holdSeconds, silver: 10, gold: 30),
        Drill(movementID: "open_tuck_l_sit", measure: .holdSeconds, silver: 20, gold: 45),
        Drill(movementID: "straddle_l_sit", measure: .holdSeconds, silver: 10, gold: 20),
        Drill(movementID: "v_sit_hold", measure: .holdSeconds, silver: 5, gold: 15),
        Drill(movementID: "manna_progression_hold", measure: .holdSeconds, silver: 5, gold: 10),
        Drill(movementID: "wall_handstand_hold", measure: .holdSeconds, silver: 30, gold: 60),
        Drill(movementID: "crow_pose", measure: .holdSeconds, silver: 15, gold: 30),
        Drill(movementID: "planche_lean", measure: .holdSeconds, silver: 20, gold: 45),
        Drill(movementID: "tuck_planche_hold", measure: .holdSeconds, silver: 10, gold: 20),
        Drill(movementID: "front_lever_tuck_hold", measure: .holdSeconds, silver: 10, gold: 20),
        Drill(movementID: "front_lever_advanced_tuck", measure: .holdSeconds, silver: 8, gold: 15),
        Drill(movementID: "back_lever_tuck_hold", measure: .holdSeconds, silver: 15, gold: 30),
        Drill(movementID: "back_lever_full_hold", measure: .holdSeconds, silver: 5, gold: 15),
        Drill(movementID: "german_hang", measure: .holdSeconds, silver: 30, gold: 60),
        Drill(movementID: "human_flag_progression", measure: .holdSeconds, silver: 5, gold: 15),
        Drill(movementID: "muscle_up_practice", measure: .practiceDays, silver: 6, gold: 18),
        Drill(movementID: "planche_push_up", measure: .practiceDays, silver: 6, gold: 18),
        Drill(movementID: "one_arm_pull_up_assisted", measure: .practiceDays, silver: 6, gold: 18),
        Drill(movementID: "skin_the_cat", measure: .practiceDays, silver: 6, gold: 18),
        Drill(movementID: "turkish_get_up", measure: .practiceDays, silver: 8, gold: 24),
        Drill(movementID: "short_foot", measure: .practiceDays, silver: 10, gold: 30),
        Drill(movementID: "single_leg_stand", measure: .holdSeconds, silver: 30, gold: 60),
        Drill(movementID: "eyes_closed_balance", measure: .holdSeconds, silver: 10, gold: 30),
        Drill(movementID: "tandem_stance", measure: .holdSeconds, silver: 30, gold: 60),
        Drill(movementID: "airplane_balance", measure: .holdSeconds, silver: 15, gold: 30),
        Drill(movementID: "heel_toe_walk", measure: .practiceDays, silver: 10, gold: 30),
        Drill(movementID: "single_leg_reach", measure: .practiceDays, silver: 8, gold: 24),
        Drill(movementID: "single_leg_balance_reach", measure: .practiceDays, silver: 8, gold: 24),
        Drill(movementID: "step_down_control", measure: .practiceDays, silver: 8, gold: 24),
    ]

    static let chapterTwo: [Drill] = {
        guard let url = Bundle.main.url(forResource: "medal-chapter-two", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([Drill].self, from: data), rows.count == drills.count else { return [] }
        return rows
    }()
    static let total = drills.count * Level.allCases.count

    /// Where one person stands on one drill.
    struct Standing: Equatable, Sendable {
        let drill: Drill
        let level: Level?
        /// The longest single timed hold; nil until a hold is timed.
        let bestHoldSeconds: Int?
        let practiceDays: Int
        /// First qualifying calendar day for Bronze, then Silver and Gold. One hold can earn all three.
        let earnedOn: [String]
        var practiceDates: [String] = []

        func earned(_ level: Level) -> String? {
            earnedOn.count >= level.rawValue ? earnedOn[level.rawValue - 1] : nil
        }
    }

    /// The unlock nearest to done.
    struct Next: Equatable, Sendable {
        let drill: Drill
        let level: Level
        /// Seconds or days still missing; nil for a hold that has only ever been ticked as done.
        let missing: Int?
    }

    /// One standing per drill, in the table's order.
    static func standings(ownerID: UUID, sessions: [WorkoutSession], logs: [WorkoutLog], exercises: [Exercise]) -> [Standing] {
        standings(ownerID: ownerID, finished: StrengthProgress.finishedWorkouts(of: ownerID, in: sessions),
                  logs: logs, exercises: exercises)
    }

    private static let originalIDs = Set(drills.map(\.movementID))
    private static let challengeIDs = originalIDs.union(chapterTwo.map(\.movementID))

    private struct Effort {
        let day: String
        let time: Int64
        let seconds: Int

        func earlier(than other: Effort) -> Bool {
            (day, time) < (other.day, other.time)
        }
    }

    private static func standings(ownerID: UUID, finished: [WorkoutSession], logs: [WorkoutLog],
                                  exercises: [Exercise]) -> [Standing] {
        let sessions = Dictionary(finished.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let plannedUnit = Dictionary(exercises.filter { $0.userID == ownerID }.map { ($0.id, $0.repUnit) },
                                     uniquingKeysWith: { first, _ in first })
        var history: [String: [Effort]] = [:]
        for log in logs where log.userID == ownerID && !log.skipped {
            guard let session = sessions[log.sessionID], !session.date.isEmpty,
                  let movement = MovementTiming.movement(named: log.exerciseName, movementID: log.movementID),
                  challengeIDs.contains(movement.id) else { continue }
            if !originalIDs.contains(movement.id), movement.entityType == "resistance_dynamic", (log.reps ?? 0) <= 0 { continue }
            // Early players saved a hold planned in seconds as its reps.
            let legacy = log.exerciseID.flatMap { plannedUnit[$0] } == "seconds" ? log.reps : nil
            let time = ExternalWorkoutImport.parseTimestamp(session.completedAt ?? session.startedAt)
            history[movement.id, default: []].append(Effort(day: session.date,
                time: time.map { Int64(($0.timeIntervalSince1970 * 1_000).rounded()) } ?? .max,
                seconds: log.durationSeconds ?? legacy ?? 0))
        }

        var unlock: Effort?
        func standing(_ drill: Drill, after: Effort? = nil) -> Standing {
            let events = (history[drill.movementID] ?? []).filter { e in
                guard let after else { return true }
                return e.day > after.day || (e.day == after.day && e.time != .max && e.time > after.time)
            }.sorted { $0.earlier(than: $1) }
            var seen = Set<String>()
            let practice = events.filter { seen.insert($0.day).inserted }
            var earnedOn: [String] = []
            for tier in Level.allCases {
                let goal = drill.goal(tier)
                let hit: Effort?
                if tier == .bronze && drill.bronze == nil {
                    hit = events.first
                } else if drill.measure == .holdSeconds {
                    hit = events.first { $0.seconds >= goal }
                } else {
                    hit = practice.count >= goal ? practice[goal - 1] : nil
                }
                guard let hit else { break }
                earnedOn.append(hit.day)
                if after == nil, tier == .gold, unlock?.earlier(than: hit) ?? true { unlock = hit }
            }
            let best = events.map(\.seconds).max() ?? 0
            return Standing(drill: drill, level: Level(rawValue: earnedOn.count),
                            bestHoldSeconds: best > 0 ? best : nil, practiceDays: practice.count, earnedOn: earnedOn, practiceDates: practice.map(\.day))
        }
        let first = drills.map { standing($0) }
        // A later workout on the same day qualifies only when its timestamp proves the order.
        guard let unlock, first.allSatisfy({ $0.level == .gold }) else { return first }
        return first + chapterTwo.map { standing($0, after: unlock) }
    }

    static func earned(_ standings: [Standing]) -> Int {
        standings.reduce(0) { $0 + ($1.level?.rawValue ?? 0) }
    }

    /// Among drills already started, the next level closest to done. A hold never timed counts as not begun,
    /// because its seconds are unknown.
    static func next(in standings: [Standing]) -> Next? {
        let candidates = standings.enumerated().compactMap { order, standing -> (Next, Double, Int, Int)? in
            guard standing.practiceDays > 0, let target = Level(rawValue: (standing.level?.rawValue ?? 0) + 1) else { return nil }
            let drill = standing.drill
            let needed = drill.goal(target)
            let have = drill.measure == .holdSeconds ? standing.bestHoldSeconds : standing.practiceDays
            let next = Next(drill: drill, level: target, missing: have.map { needed - $0 })
            return (next, Double(have ?? 0) / Double(needed), standing.practiceDays, order)
        }
        return candidates.max { lhs, rhs in
            (lhs.1, lhs.2, -lhs.3) < (rhs.1, rhs.2, -rhs.3)
        }?.0
    }

    struct Award: Sendable {
        let standing: Standing
        let gained: [Level]
    }

    /// The drills a finished workout raised, each at the level it reached. A workout that only repeats what
    /// other workouts already earned raises nothing.
    static func raised(by sessionID: UUID, ownerID: UUID, sessions: [WorkoutSession], logs: [WorkoutLog],
                       exercises: [Exercise]) -> [Award] {
        let finished = StrengthProgress.finishedWorkouts(of: ownerID, in: sessions)
        guard finished.contains(where: { $0.id == sessionID }) else { return [] }
        let before = standings(ownerID: ownerID, finished: finished.filter { $0.id != sessionID },
                               logs: logs, exercises: exercises)
        let after = standings(ownerID: ownerID, finished: finished, logs: logs, exercises: exercises)
        return zip(before, after).compactMap { old, new in
            let gained = Level.allCases.filter { new.earned($0) != nil && old.earned($0) == nil }
            return gained.isEmpty ? nil : Award(standing: new, gained: gained)
        }
    }
}

extension ExerciseLogging {
    /// A line of `factSummary` in the person's language: its figure stays, its unit follows the amount.
    @MainActor
    static func localized(_ fact: String, language: LanguageState) -> String {
        if let time = EffortTime.read(fact) {
            let shown = EffortTime.text(time.seconds, language: language)
            switch time.kind {
            case "work": return language.format("%@ work", shown)
            case "recovery": return language.format("%@ recovery", shown)
            default: return shown
            }
        }
        let parts = fact.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, let amount = Double(parts[0]) else { return language.text(fact) }
        let unit = language.text(MovementTiming.unit(parts[1], for: amount == 1 ? 1 : 0))
        return "\(language.decimal(parts[0])) \(language.language.locale.noun(unit, after: parts[0]))"
    }

    /// One set in a few words, without how hard it was: "40 kg × 10", "12 reps", "30 min · 2500 m".
    @MainActor
    static func short(_ input: WorkoutSetInput, descriptor: ExerciseLoggingDescriptor, language: LanguageState) -> String {
        var input = input
        input.rir = nil
        if input.weightKG == 0 { input.weightKG = nil }
        if descriptor.fields.contains(.reps), let reps = input.reps, let load = input.weightKG {
            return localized("\(number(load)) kg", language: language) + " × \(reps)"
        }
        return factSummary(input, descriptor: descriptor)
            .filter { !$0.hasSuffix("/km") }
            .map { localized($0, language: language) }
            .joined(separator: " · ")
    }
}

extension SkillMedals {
    /// The next step in the words a coach would use, with the missing amount in the drill's own unit.
    @MainActor
    static func nextStep(_ next: Next, language: LanguageState) -> String {
        let name = language.text(next.drill.name)
        let level = language.text(next.level.name)
        // The amount is one piece so a line never breaks between a figure and its unit.
        func amount(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "\u{00A0}") }
        switch (next.drill.measure, next.missing) {
        case (.holdSeconds, nil):
            let needed = next.drill.goal(next.level)
            return language.format("Time your next %@. %@ starts at %@.", name, level,
                                   amount(language.format("%d seconds", needed)))
        case let (.holdSeconds, seconds?):
            let missing = seconds == 1 ? language.text("1 more second") : language.format("%d more seconds", seconds)
            return language.format("%@ on your %@ for %@", amount(missing), name, level)
        case let (.practiceDays, days):
            let count = days ?? 0
            let missing = count == 1 ? language.text("1 more day") : language.format("%d more days", count)
            return language.format("%@ of %@ for %@", amount(missing), name, level)
        }
    }
}
