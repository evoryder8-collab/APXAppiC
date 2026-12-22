import Foundation

/// The timings a guided session actually runs on.
///
/// The native player inherited the web player's defect verbatim, comment and
/// all: side switches fired only for exercises whose *name* matched a regular
/// expression for split squats, and lasted a fixed three seconds. Everything
/// else single-sided -- single-arm rows, lunges, single-leg deadlifts, Pallof
/// presses, carries -- sent the follower straight from one side to the other
/// with no pause at all.
///
/// Each interval here is derived from the movement instead. The facts come from
/// the same library the web app uses, exported by
/// `Tools/generate-movement-timing.mts`, so neither side can drift.
enum MovementTiming {
    struct Movement: Decodable {
        let id: String
        let name: String
        let setupSeconds: Int
        let fatigueCost: Int
        let unilateral: Bool
        /// Kit that has to be moved, re-pinned or walked around before the
        /// second side can start.
        let repositioning: Bool
        /// How the movement is dosed: timed reps, a hold, a carry, ground
        /// contacts, breath-paced work, and so on.
        let prescriptionMode: String
        let loadable: Bool
        let entityType: String
        let disciplines: [String]
        let prescription: String
        let primaryMuscles: [String]?
        let coreCredit: CoreCredit
        /// The row of the pacing table for each training intent. Empty for cardio.
        var pacing: [String: Int] = [:]

        private enum CodingKeys: String, CodingKey {
            case id, name, unilateral, repositioning, loadable, pacing
            case setupSeconds = "setup_seconds"
            case fatigueCost = "fatigue_cost"
            case prescriptionMode = "prescription_mode"
            case entityType = "entity_type"
            case disciplines, prescription
            case primaryMuscles = "primary_muscles"
            case coreCredit = "core_credit"
        }

        /// Whether counting a rep cadence means anything here. A stretch flow,
        /// a plank, a carry and a jump are all dosed by something other than
        /// the tempo of a repetition.
        var countsReps: Bool { prescriptionMode == "tempo_reps" }

        /// Whether asking what was lifted makes sense afterwards. A mobility
        /// drill has no weight, and asking for one is noise at best.
        var recordsLoad: Bool { loadable && prescriptionMode != "breath" }

        /// What the unit of work is called, so the whole player can say it
        /// rather than calling everything a set. A stretch flow is held once,
        /// a carry is walked once, a jump is a round of ground contacts.
        var setNoun: String {
            switch prescriptionMode {
            case "hold", "carry": return "hold"
            case "breath", "quality": return "exercise"
            case "contacts", "interval": return "round"
            default: return "set"
            }
        }

        var setNounPlural: String {
            switch setNoun {
            case "hold": return "holds"
            case "exercise": return "exercises"
            case "round": return "rounds"
            default: return "sets"
            }
        }

        /// Whether the total is worth stating at all. "1 of 1" on something
        /// performed once is noise dressed as progress.
        var showsSetCount: Bool { prescriptionMode != "breath" }

        /// A mobility or yoga sequence, the row a person's own recovery routine uses. It is
        /// done or not done, like any other mobility work, and earns the same credit.
        var isMobilityFlow: Bool {
            entityType == "movement_sequence" && disciplines.contains { $0 == "mobility" || $0 == "yoga" }
        }

        var isStrengthWork: Bool {
            (entityType == "resistance_dynamic" || entityType == "resistance_isometric")
                && disciplines.contains { $0 == "strength" || $0 == "calisthenics" }
        }
    }

    /// What one set of this movement is called, in the counter and on the button that skips it.
    static func setNoun(of name: String, repUnit: String) -> String {
        movement(named: name)?.setNoun ?? fallbackNoun(repUnit: repUnit)
    }

    /// The noun for an exercise the library does not know, falling back to how
    /// the row itself is written rather than assuming repetitions.
    static func fallbackNoun(repUnit: String) -> String {
        switch repUnit {
        case "seconds", "minutes": return "hold"
        default: return "set"
        }
    }

    /// The unit of one amount of work: "1 round", "12 rounds".
    static func unit(_ plural: String, for amount: Int) -> String {
        guard amount == 1 else { return plural }
        switch plural {
        case "reps", "seconds", "minutes", "metres", "steps", "rounds", "contacts": return String(plural.dropLast())
        default: return plural
        }
    }

    /// Tempo and rest of one movement for one goal, decided on the website by `movementPacing`.
    struct Pacing: Decodable {
        let tempoDown: Double
        let tempoPause: Double
        let tempoUp: Double
        let tempoNote: String
        let restSeconds: Int

        private enum CodingKeys: String, CodingKey {
            case tempoDown = "tempo_down_s"
            case tempoPause = "tempo_pause_s"
            case tempoUp = "tempo_up_s"
            case tempoNote = "tempo_note"
            case restSeconds = "rest_sec"
        }
    }

    private struct Payload: Decodable {
        let pacings: [Pacing]
        let movements: [Movement]
        let aliases: [String: String]
        let transitionAliases: [String: String]
    }

    private static let payload: Payload = {
        guard let url = Bundle.main.url(forResource: "movement-timing", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Payload.self, from: data)
        else {
            return Payload(pacings: [], movements: [], aliases: [:], transitionAliases: [:])
        }
        return decoded
    }()

    private static let byID: [String: Movement] = Dictionary(
        uniqueKeysWithValues: payload.movements.map { ($0.id, $0) }
    )

    static var cataloguedMovements: [Movement] { payload.movements }

    static func pacing(of movement: Movement, intent: String) -> Pacing? {
        movement.pacing[intent].map { payload.pacings[$0] }
    }

    // Some canonical names differ only inside parentheses, e.g. Hip Thrust (Bodyweight).
    private static let byExactName = Dictionary(
        payload.movements.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { first, _ in first }
    )

    /// Programme rows carry their own authored names -- "Pull-Ups (different
    /// grip than Wed)", "Bulgarian Split Squat (backpack)" -- so resolving one
    /// has to survive the parenthetical.
    private static let byNormalisedName: [String: Movement] = {
        var map: [String: Movement] = [:]
        for movement in payload.movements {
            map[normalise(movement.name)] = movement
            map[normalise(movement.id)] = movement
        }
        return map
    }()

    private static let byNormalisedAlias: [String: Movement] = {
        var map: [String: Movement] = [:]
        for (alias, movementID) in payload.aliases {
            if let movement = byID[movementID] { map[normalise(alias)] = movement }
        }
        return map
    }()

    private static func normalise(_ value: String) -> String {
        var stripped = value
        while let open = stripped.firstIndex(of: "("),
              let close = stripped[open...].firstIndex(of: ")") {
            stripped.removeSubrange(open...close)
        }
        return stripped.lowercased().filter { $0.isLetter }
    }

    static func movement(named name: String, movementID: String? = nil) -> Movement? {
        if let movementID, let hit = byID[movementID] { return hit }
        if let exact = byExactName[name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] { return exact }
        if let aliased = payload.aliases[name], let hit = byID[aliased] { return hit }
        let key = normalise(name)
        return byNormalisedAlias[key] ?? byNormalisedName[key]
    }

    /// Attribution uses a saved catalogue ID and observed work. Names, body
    /// shape and stabilizer muscles never invent upper/lower training evidence.
    /// `current` applies the rules from the rules day on: trunk work feeds Core, and a skill or
    /// balance drill ticked done feeds the bar of its muscles. Earlier days keep the rules they were scored by.
    static func performedWorkoutTypes(for log: FBWorkoutLog, current: Bool = false) -> [FBDayType] {
        guard !log.skipped, let movementID = log.movementID,
              let movement = byID[movementID] else { return [] }
        let hasDistance = (log.distanceMeters?.isFinite ?? false) && (log.distanceMeters ?? 0) > 0
        switch movement.entityType {
        case "cardio_modality":
            return (log.durationSeconds ?? 0) > 0 && hasDistance ? [.cardio] : []
        case "mobility_drill", "yoga_pose":
            // The canonical logger permits an explicit completion checkmark;
            // this credits completion without manufacturing minutes or reps.
            return [.mobility]
        case "movement_sequence" where movement.isMobilityFlow:
            return [.mobility]
        case "conditioning_complex":
            return (log.rounds ?? 0) > 0 && (log.workSeconds ?? 0) > 0 ? [.cardio] : []
        // Drills log like mobility work, time or a done tick, so done is enough.
        case "balance_drill" where current:
            return [.balance]
        case "skill_drill" where current:
            break
        case "resistance_dynamic":
            guard (log.reps ?? 0) > 0 else { return [] }
        case "resistance_isometric":
            guard (log.durationSeconds ?? 0) > 0 || hasDistance else { return [] }
        case "plyometric":
            guard (log.contacts ?? 0) > 0 || (log.reps ?? 0) > 0 else { return [] }
        default: return []
        }
        var muscles = Set(movement.primaryMuscles ?? [])
        if current { muscles.formUnion(correctedMuscles[movement.id] ?? []) }
        let lower: Set<String> = ["hamstrings", "glutes", "quadriceps", "glute_medius", "calves", "soleus", "adductors", "hip_flexors", "tibialis"]
        var upper: Set<String> = ["chest", "front_delts", "triceps", "lats", "upper_back", "biceps", "forearms", "lower_traps", "traps", "side_delts", "rear_delts", "rotator_cuff", "mid_traps"]
        // From the rules day: the neck is upper-body work, the trunk feeds Core and the foot's arch feeds Joint.
        if current { upper.insert("neck") }
        var types: [FBDayType] = []
        if !muscles.isDisjoint(with: upper) { types.append(.upper) }
        if !muscles.isDisjoint(with: lower) { types.append(.legsA) }
        if current && movement.coreCredit == .direct { types.append(.core) }
        if current && muscles.contains("foot_intrinsics") { types.append(.balance) }
        return types
    }

    /// How a movement trains the trunk: a prime mover, held steady with nothing else holding it, or not at all.
    /// The website decides it from catalogue fields this bundle does not carry; generate-movement-timing.mts exports it.
    enum CoreCredit: String, Decodable, Sendable { case direct, indirect, none }

    static func coreCredit(of movementID: String?) -> CoreCredit {
        movementID.flatMap { byID[$0]?.coreCredit } ?? .none
    }

    // shortcut: the catalogue lists German Hang under "hips" only; it loads the shoulders, chest and biceps in
    // extension. Correct its muscles in tools/exercise_enrichment.py when the movement library is next regenerated.
    private static let correctedMuscles = ["german_hang": ["front_delts", "chest", "biceps"]]

    /// How long switching sides genuinely takes.
    ///
    /// Two things happen and only one of them is transition. The working limb
    /// has to be swapped over, which takes as long as the equipment makes it
    /// take -- resetting a rear foot on a bench is not the same as moving a
    /// dumbbell to the other hand. But on anything systemically hard the
    /// limiter is breathing rather than the limb, and a split squat leaves most
    /// people needing a moment before the second leg is worth training. Three
    /// seconds covered neither.
    static func sideSwitchSeconds(for movement: Movement?) -> Int {
        guard let movement else { return 10 }
        let repositioning = movement.repositioning ? 12 : 4
        let breather = movement.fatigueCost >= 4 ? 15 : movement.fatigueCost >= 3 ? 8 : 0
        return min(30, repositioning + breather)
    }

    /// Name-only plans can borrow a similar movement's timing without merging histories.
    static func transitionMovement(_ exercise: Exercise) -> Movement? {
        movement(named: exercise.name, movementID: exercise.movementID)
            ?? payload.transitionAliases[exercise.name].flatMap { byID[$0] }
    }

    /// How long the gap between two exercises should be.
    ///
    /// Positive rest between different strength movements starts at three
    /// minutes. Other positive rests keep the high-fatigue floor. Setup
    /// overlaps recovery, so the longer one wins even when recovery is zero.
    static func transitionSeconds(
        finished: Movement?,
        next: Movement?,
        authoredRest: Int,
        nextIsCheck: Bool = false
    ) -> Int {
        let setup = next?.setupSeconds ?? 30
        var recovery = max(0, authoredRest)
        if authoredRest > 0, let finished {
            if !nextIsCheck, let next, finished.id != next.id, finished.isStrengthWork, next.isStrengthWork {
                recovery = max(recovery, 180)
            } else if finished.fatigueCost >= 4 {
                recovery = max(recovery, 90)
            }
        }
        return max(recovery, setup)
    }
}
