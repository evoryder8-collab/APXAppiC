/*
 * FitnessBrainEngine input/output models. Pure, Sendable, Codable with
 * snake_case keys matching the web app's Supabase rows and the parity
 * fixtures. The engine layer never imports UI or networking.
 */
import Foundation

public enum FBPersona: String, Codable, Sendable {
    case constantine, june, matthew, iulian
}

public enum FBActivityLevel: String, Codable, Sendable, CaseIterable {
    case sedentary, light, moderate, very, extra
}

public enum FBGoal: String, Codable, Sendable {
    case recomp, maintain, bulk
}

public enum FBDayType: String, Codable, Sendable {
    case legsA = "legs_a"
    case legsB = "legs_b"
    case push, pull, upper, mobility, fix, t25, custom, cardio
    /// A dated strength session with no body-area category of its own: its performed movements earn the credit.
    case strength
    /// Trunk work and balance drills, credited from the account's rules day. No programme day carries them.
    case core, balance

    /// A domain used to bound custom-workout credit; not a measured capacity.
    var activityDomain: FBDayType? {
        switch self {
        case .push, .pull, .upper: return .upper
        case .legsA, .legsB: return .legsA
        case .mobility, .fix: return .mobility
        case .t25, .cardio: return .cardio
        case .core: return .core
        case .balance: return .balance
        case .custom, .strength: return nil
        }
    }
}

enum AvatarStartingPoints {
    static let domains = [
        ("health", "Health"), ("joint", "Joint Health Balance"), ("flexibility", "Body Flexibility"),
        ("endurance", "Endurance & VO₂ max"), ("strength_upper", "Upper Body Strength"),
        ("strength_lower", "Lower Body Strength")
    ]
    static let balanced = Dictionary(uniqueKeysWithValues: domains.map { ($0.0, 50) })

    static func stats(_ points: [String: Int]?) -> StatBlock? {
        guard let points, points.count == domains.count,
              points.values.allSatisfy({ (0...100).contains($0) }), points.values.reduce(0, +) == 300,
              let health = points["health"], let joint = points["joint"], let flexibility = points["flexibility"],
              let endurance = points["endurance"], let upper = points["strength_upper"],
              let lower = points["strength_lower"] else { return nil }
        return StatBlock(health: Double(health), joint: Double(joint), flexibility: Double(flexibility),
                         endurance: Double(endurance), strengthUpper: Double(upper), strengthLower: Double(lower))
    }
}

public struct FBProfile: Codable, Sendable {
    public var userID: String
    public var persona: FBPersona
    public var sex: String
    public var weightKG: Double
    public var bodyFatPct: Double?
    public var customBMR: Double?
    public var profileKind: String?
    public var bespokeProtocolID: String?
    public var bodyFatSource: String?
    public var heightCM: Double
    public var birthdate: String
    public var activityLevel: FBActivityLevel
    public var goal: FBGoal
    public var baselineDate: String
    public var avatarStartingPoints: [String: Int]?

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case persona, sex
        case weightKG = "weight_kg"
        case bodyFatPct = "body_fat_pct"
        case customBMR = "custom_bmr"
        case profileKind = "profile_kind"
        case bespokeProtocolID = "bespoke_protocol_id"
        case bodyFatSource = "body_fat_source"
        case heightCM = "height_cm"
        case birthdate
        case activityLevel = "activity_level"
        case goal
        case baselineDate = "baseline_date"
        case avatarStartingPoints = "avatar_starting_points"
    }

    public init(
        userID: String, persona: FBPersona, sex: String, weightKG: Double,
        bodyFatPct: Double?, customBMR: Double?, heightCM: Double, birthdate: String,
        activityLevel: FBActivityLevel, goal: FBGoal, baselineDate: String,
        profileKind: String? = nil, bespokeProtocolID: String? = nil,
        bodyFatSource: String? = nil
    ) {
        self.userID = userID
        self.persona = persona
        self.sex = sex
        self.weightKG = weightKG
        self.bodyFatPct = bodyFatPct
        self.customBMR = customBMR
        self.profileKind = profileKind
        self.bespokeProtocolID = bespokeProtocolID
        self.bodyFatSource = bodyFatSource
        self.heightCM = heightCM
        self.birthdate = birthdate
        self.activityLevel = activityLevel
        self.goal = goal
        self.baselineDate = baselineDate
    }
}

public struct FBProgramDayRef: Codable, Sendable {
    public var id: String
    public var dayType: FBDayType

    enum CodingKeys: String, CodingKey {
        case id
        case dayType = "day_type"
    }

    public init(id: String, dayType: FBDayType) {
        self.id = id
        self.dayType = dayType
    }
}

public struct FBExerciseRef: Codable, Sendable {
    public var id: String
    public var programDayID: String

    enum CodingKeys: String, CodingKey {
        case id
        case programDayID = "program_day_id"
    }

    public init(id: String, programDayID: String) {
        self.id = id
        self.programDayID = programDayID
    }
}

public struct FBWorkoutSession: Codable, Sendable {
    public var id: String
    public var date: String
    public var programDayID: String
    public var isDeload: Bool
    public var isEventRecovery: Bool
    public var completed: Bool
    public var qualityScore: Double
    public var notes: String?
    public var startedAt: String?
    public var completedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, date, completed, notes
        case programDayID = "program_day_id"
        case isDeload = "is_deload"
        case isEventRecovery = "is_event_recovery"
        case qualityScore = "quality_score"
        case startedAt = "started_at"
        case completedAt = "completed_at"
    }

    public init(
        id: String, date: String, programDayID: String, isDeload: Bool,
        isEventRecovery: Bool, completed: Bool, qualityScore: Double, notes: String? = nil,
        startedAt: String? = nil, completedAt: String? = nil
    ) {
        self.id = id
        self.date = date
        self.programDayID = programDayID
        self.isDeload = isDeload
        self.isEventRecovery = isEventRecovery
        self.completed = completed
        self.qualityScore = qualityScore
        self.notes = notes
        self.startedAt = startedAt
        self.completedAt = completedAt
    }
}

public struct FBWorkoutLog: Codable, Sendable {
    public var id: String
    public var sessionID: String
    public var exerciseID: String?
    public var exerciseName: String
    public var weightKG: Double?
    public var skipped: Bool
    public var overrideFlag: Bool
    public var movementID: String?
    public var reps: Int?
    public var durationSeconds: Int?
    public var distanceMeters: Double?
    public var contacts: Int?
    public var rounds: Int?
    public var workSeconds: Int?
    public var performedTypes: [FBDayType]?
    /// What the log trains by the rules from the rules day on: trunk work feeds Core, drills feed their bars.
    public var rulesDayTypes: [FBDayType]?
    /// How the performed work trained the trunk by the rules from the rules day; none when nothing was performed.
    var rulesDayCoreCredit = MovementTiming.CoreCredit.none

    enum CodingKeys: String, CodingKey {
        case id, skipped
        case sessionID = "session_id"
        case exerciseID = "exercise_id"
        case exerciseName = "exercise_name"
        case weightKG = "weight_kg"
        case overrideFlag = "override_flag"
        case movementID = "movement_id"
        case reps, contacts, rounds
        case durationSeconds = "duration_seconds"
        case distanceMeters = "distance_meters"
        case workSeconds = "work_seconds"
        case performedTypes = "performed_types"
    }

    public init(
        id: String, sessionID: String, exerciseID: String?, exerciseName: String,
        weightKG: Double?, skipped: Bool, overrideFlag: Bool,
        movementID: String? = nil, reps: Int? = nil, durationSeconds: Int? = nil,
        distanceMeters: Double? = nil, contacts: Int? = nil, rounds: Int? = nil,
        workSeconds: Int? = nil, performedTypes: [FBDayType]? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.weightKG = weightKG
        self.skipped = skipped
        self.overrideFlag = overrideFlag
        self.movementID = movementID
        self.reps = reps
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
        self.contacts = contacts
        self.rounds = rounds
        self.workSeconds = workSeconds
        self.performedTypes = performedTypes
    }

    var hasPerformedWork: Bool {
        !skipped && ((reps ?? 0) > 0 || (durationSeconds ?? 0) > 0
            || ((distanceMeters?.isFinite ?? false) && (distanceMeters ?? 0) > 0)
            || (contacts ?? 0) > 0 || ((rounds ?? 0) > 0 && (workSeconds ?? 0) > 0))
    }

    /// The body areas this log trained by the rules of its day.
    func types(current: Bool) -> [FBDayType] { (current ? rulesDayTypes : performedTypes) ?? [] }

    func hasRecordedWork(current: Bool) -> Bool {
        hasPerformedWork || (!skipped && !types(current: current).isEmpty)
    }

    /// Reads both rule sets from the movement catalogue; the engine picks one by the session's day.
    mutating func attributeMovements() {
        performedTypes = MovementTiming.performedWorkoutTypes(for: self)
        rulesDayTypes = MovementTiming.performedWorkoutTypes(for: self, current: true)
        rulesDayCoreCredit = rulesDayTypes?.isEmpty == false ? MovementTiming.coreCredit(of: movementID) : .none
    }
}

public struct FBDailyLog: Codable, Sendable {
    public var date: String
    public var kcal: Double?
    public var proteinG: Double?
    public var waterL: Double

    enum CodingKeys: String, CodingKey {
        case date, kcal
        case proteinG = "protein_g"
        case waterL = "water_l"
    }

    public init(date: String, kcal: Double?, proteinG: Double?, waterL: Double) {
        self.date = date
        self.kcal = kcal
        self.proteinG = proteinG
        self.waterL = waterL
    }
}

public struct FBHealthMetric: Codable, Sendable {
    public var date: String
    public var vo2max: Double?
    public var restingHR: Double?

    enum CodingKeys: String, CodingKey {
        case date, vo2max
        case restingHR = "resting_hr"
    }

    public init(date: String, vo2max: Double?, restingHR: Double?) {
        self.date = date
        self.vo2max = vo2max
        self.restingHR = restingHR
    }
}

public enum FBImportKind: String, Codable, Sendable {
    case strength, endurance, mobility
}

public struct FBImportedActivity: Codable, Sendable {
    public var date: String
    public var kind: FBImportKind
    public var durationMin: Double
    public var activeKcal: Double?

    enum CodingKeys: String, CodingKey {
        case date, kind
        case durationMin = "duration_min"
        case activeKcal = "active_energy_kcal"
    }

    public init(date: String, kind: FBImportKind, durationMin: Double, activeKcal: Double? = nil) {
        self.date = date
        self.kind = kind
        self.durationMin = durationMin
        self.activeKcal = activeKcal
    }
}

public enum FBCapacityCalibrationMetric: String, Codable, Sendable, Hashable {
    case cardiorespiratory
    case upperStrength = "upper_strength"
    case lowerStrength = "lower_strength"
    case flexibility
}

/* A deliberately narrow bridge from account-owned calibration evidence into
   the legacy presentation engine. These are broad 0...100 capacity anchors,
   not clinical measurements and never direct Overall/Health/Joint inputs. */
public struct FBCapacityCalibrationEvidence: Sendable {
    public var id: String
    public var userID: String
    public var metric: FBCapacityCalibrationMetric
    public var value: Double
    public var measuredOn: String
    public var importedAt: String
    public var coverage: Double
    public var supersedesID: String?
    /// The bottom of the answered band. A score already at or above it is not pulled.
    public var lowerBound: Double?

    public init(
        id: String,
        userID: String,
        metric: FBCapacityCalibrationMetric,
        value: Double,
        measuredOn: String,
        importedAt: String,
        coverage: Double,
        supersedesID: String?,
        lowerBound: Double? = nil
    ) {
        self.lowerBound = lowerBound
        self.id = id
        self.userID = userID
        self.metric = metric
        self.value = value
        self.measuredOn = measuredOn
        self.importedAt = importedAt
        self.coverage = coverage
        self.supersedesID = supersedesID
    }
}

public enum FBRecoverySource: String, Codable, Sendable {
    case apple, other
}

public struct FBRecoveryCheckin: Codable, Sendable {
    public var date: String
    public var source: FBRecoverySource
    public var sleepScore: Double?
    public var recoveryPct: Double?

    /// Apple supplies a sleep score. Other devices supply a recovery percentage.
    var recordedScore: Double? {
        guard let value = source == .apple ? sleepScore : recoveryPct, value.isFinite else { return nil }
        return max(0, min(100, value))
    }

    enum CodingKeys: String, CodingKey {
        case date, source
        case sleepScore = "sleep_score"
        case recoveryPct = "recovery_pct"
    }

    public init(date: String, source: FBRecoverySource, sleepScore: Double?, recoveryPct: Double?) {
        self.date = date
        self.source = source
        self.sleepScore = sleepScore
        self.recoveryPct = recoveryPct
    }
}

public enum FBMealRhythmVerdict: String, Codable, Sendable {
    case open
    case completeOnTime = "complete_on_time"
    case completeIrregular = "complete_irregular"
    case missedMeals = "missed_meals"
    case noMeals = "no_meals"
}

/* Raw meal-rhythm day as stored in settings JSON; normalized by the engine
   exactly like the web's normalizeMealRhythmHistory. */
public struct FBMealRhythmDayRaw: Codable, Sendable {
    public var finalized: Bool?
    public var expectedMeals: Double?
    public var loggedMeals: Double?
    public var completionScore: Double?
    public var rhythmScore: Double?
    public var verdict: String?

    enum CodingKeys: String, CodingKey {
        case finalized, verdict
        case expectedMeals = "expected_meals"
        case loggedMeals = "logged_meals"
        case completionScore = "completion_score"
        case rhythmScore = "rhythm_score"
    }

    public init(
        finalized: Bool?, expectedMeals: Double?, loggedMeals: Double?,
        completionScore: Double?, rhythmScore: Double?, verdict: String?
    ) {
        self.finalized = finalized
        self.expectedMeals = expectedMeals
        self.loggedMeals = loggedMeals
        self.completionScore = completionScore
        self.rhythmScore = rhythmScore
        self.verdict = verdict
    }
}

public struct FBAvatarCalibration: Codable, Hashable, Sendable {
    public struct Scores: Codable, Hashable, Sendable {
        public var joint: Double?
        public var flexibility: Double?
        public var endurance: Double?
    }

    public var scores: Scores? = nil
    public let date: String
    public let score: Double
    public let source: String
}

public struct FBEngineInput: Sendable {
    public var avatarCalibration: FBAvatarCalibration?
    /// The account's rules day. Days before it replay unchanged; nil, every day does.
    public var rulesFrom: String?
    public var profile: FBProfile
    public var trainingGoal: String?
    public var planWeeks: Int?
    public var programDays: [FBProgramDayRef]
    public var exercises: [FBExerciseRef]
    public var workoutSessions: [FBWorkoutSession]
    public var workoutLogs: [FBWorkoutLog]
    public var dailyLogs: [FBDailyLog]
    public var healthMetrics: [FBHealthMetric]
    public var importedActivities: [FBImportedActivity]
    public var capacityCalibrationEvidence: [FBCapacityCalibrationEvidence]
    /// Authoritative total-water progress (drink and food) and the goal for each logged day.
    public var hydrationByDay: [String: (totalML: Int, targetML: Int)] = [:]
    /// Nutrition targets that applied before each later change, oldest first. A day before
    /// `until` is graded against that entry; a day after every entry against today's targets.
    public var pastTargets: [(until: String, targets: FBTargets)] = []
    /// The Watch's whole-day steps and Apple exercise minutes, by day.
    public var watchActivityByDay: [String: (steps: Int, exerciseMinutes: Int)] = [:]
    /// Linked Watch time outside the receipt clock, with intensity applied only to Health.
    var linkedWatch: [String: (minutes: Double, byKind: [FBImportKind: Double], fallback: Double)] = [:]
    public var recoveryHistory: [FBRecoveryCheckin]
    /* keys are yyyy-MM-dd dates; order preserved from storage where relevant */
    public var mealRhythmHistory: [String: FBMealRhythmDayRaw]

    public init(
        profile: FBProfile,
        programDays: [FBProgramDayRef] = [],
        exercises: [FBExerciseRef] = [],
        workoutSessions: [FBWorkoutSession] = [],
        workoutLogs: [FBWorkoutLog] = [],
        dailyLogs: [FBDailyLog] = [],
        healthMetrics: [FBHealthMetric] = [],
        importedActivities: [FBImportedActivity] = [],
        capacityCalibrationEvidence: [FBCapacityCalibrationEvidence] = [],
        recoveryHistory: [FBRecoveryCheckin] = [],
        mealRhythmHistory: [String: FBMealRhythmDayRaw] = [:],
        trainingGoal: String? = nil,
        planWeeks: Int? = nil
    ) {
        self.profile = profile
        self.trainingGoal = trainingGoal
        self.planWeeks = planWeeks
        self.programDays = programDays
        self.exercises = exercises
        self.workoutSessions = workoutSessions
        self.workoutLogs = workoutLogs
        self.dailyLogs = dailyLogs
        self.healthMetrics = healthMetrics
        self.importedActivities = importedActivities
        self.capacityCalibrationEvidence = capacityCalibrationEvidence
        self.recoveryHistory = recoveryHistory
        self.mealRhythmHistory = mealRhythmHistory
    }
}

public struct FBSnapshot: Codable, Sendable, Equatable {
    public var date: String
    public var overall: Double
    public var health: Double
    public var joint: Double
    public var flexibility: Double
    public var endurance: Double
    public var strength: Double
    public var strengthUpper: Double
    public var strengthLower: Double
    /// From the rules day its own bar; before it, the mean of Upper and Lower.
    public var strengthCore: Double

    enum CodingKeys: String, CodingKey {
        case date, overall, health, joint, flexibility, endurance, strength
        case strengthUpper = "strength_upper"
        case strengthLower = "strength_lower"
        case strengthCore = "strength_core"
    }

    public init(
        date: String, overall: Double, health: Double, joint: Double, flexibility: Double,
        endurance: Double, strength: Double, strengthUpper: Double, strengthLower: Double,
        strengthCore: Double? = nil
    ) {
        self.date = date
        self.overall = overall
        self.health = health
        self.joint = joint
        self.flexibility = flexibility
        self.endurance = endurance
        self.strength = strength
        self.strengthUpper = strengthUpper
        self.strengthLower = strengthLower
        self.strengthCore = strengthCore ?? (strengthUpper + strengthLower) / 2
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            date: try c.decode(String.self, forKey: .date), overall: try c.decode(Double.self, forKey: .overall),
            health: try c.decode(Double.self, forKey: .health), joint: try c.decode(Double.self, forKey: .joint),
            flexibility: try c.decode(Double.self, forKey: .flexibility),
            endurance: try c.decode(Double.self, forKey: .endurance),
            strength: try c.decode(Double.self, forKey: .strength),
            strengthUpper: try c.decode(Double.self, forKey: .strengthUpper),
            strengthLower: try c.decode(Double.self, forKey: .strengthLower),
            strengthCore: try c.decodeIfPresent(Double.self, forKey: .strengthCore))
    }

    /// The stored row and its verified copy keep the nine legacy values; Core stays on the device.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(date, forKey: .date)
        try c.encode(overall, forKey: .overall)
        try c.encode(health, forKey: .health)
        try c.encode(joint, forKey: .joint)
        try c.encode(flexibility, forKey: .flexibility)
        try c.encode(endurance, forKey: .endurance)
        try c.encode(strength, forKey: .strength)
        try c.encode(strengthUpper, forKey: .strengthUpper)
        try c.encode(strengthLower, forKey: .strengthLower)
    }
}

public enum FBSynergyKind: String, Codable, Sendable {
    case skippedSession = "skipped_session"
    case proteinStrength = "protein_strength"
    case deficitStrength = "deficit_strength"
    case hydrationEndurance = "hydration_endurance"
    case mobilityAfterLegs = "mobility_after_legs"
    case recoverySignal = "recovery_signal"
    case mealRhythm = "meal_rhythm"
    case manualHealthCalibration = "manual_health_calibration"
    case vo2Anchor = "vo2_anchor"
    case importFeed = "import_feed"
    case deloadHonored = "deload_honored"
}

public struct FBSynergyEvent: Codable, Sendable, Equatable {
    public var date: String
    public var kind: FBSynergyKind
    public var label: String

    public init(date: String, kind: FBSynergyKind, label: String) {
        self.date = date
        self.kind = kind
        self.label = label
    }
}

public struct FBEngineResult: Sendable {
    public var snapshots: [FBSnapshot]
    public var synergies: [FBSynergyEvent]
    public var firstObserved: [String: String]
    /// The last seven days as Health reads them, once the rules day has come.
    public var week: FBWeekHabit?

    /// Stored legacy snapshots require every value. Publish only days on which all six
    /// component domains have evidence; individual estimates can be shown sooner.
    public var publishableSnapshots: [FBSnapshot] {
        let legacy = firstObserved.filter { $0.key != "core" }
        guard legacy.count == 6, let firstOverall = legacy.values.max() else { return [] }
        return snapshots.filter { $0.date >= firstOverall }
    }

    /// Core reads as the mean of Upper and Lower until trunk work feeds it.
    public var domainScores: [String: Double] {
        guard let s = snapshots.last else { return [:] }
        let values = ["health": s.health, "joint": s.joint, "flexibility": s.flexibility,
                      "endurance": s.endurance, "upper": s.strengthUpper, "lower": s.strengthLower,
                      "core": s.strengthCore]
        let known = firstObserved["core"] != nil || (firstObserved["upper"] != nil && firstObserved["lower"] != nil)
        return values.filter { firstObserved[$0.key] != nil || ($0.key == "core" && known) }
    }

    public init(snapshots: [FBSnapshot], synergies: [FBSynergyEvent], firstObserved: [String: String] = [:],
                week: FBWeekHabit? = nil) {
        self.firstObserved = firstObserved
        self.snapshots = snapshots
        self.synergies = synergies
        self.week = week
    }
}

/// The last seven days from the rules day: active days, active minutes (60 a day at most) and strength days.
public struct FBWeekHabit: Sendable, Equatable {
    public var activeDays: Int
    public var minutes: Double
    public var strengthDays: Int

    public enum Step: Equatable {
        case activeDays(Int), minutes(Int), strengthDays(Int)
    }

    /// The one habit that would lift Health most this week, with what is missing. Nil once three active
    /// days, 150 minutes and two strength days are in.
    public var nextStep: Step? {
        let gaps: [(lift: Double, step: Step)] = [
            (0.35 * (1 - min(1, Double(activeDays) / 3)), .activeDays(3 - activeDays)),
            (0.45 * 0.85 * (1 - min(1, minutes / 150)), .minutes(Int(((150 - minutes) / 5).rounded(.up)) * 5)),
            (0.2 * (1 - min(1, Double(strengthDays) / 2)), .strengthDays(2 - strengthDays)),
        ]
        guard let best = gaps.max(by: { $0.lift < $1.lift }), best.lift > 0 else { return nil }
        return best.step
    }
}

public struct FBTargets: Codable, Sendable, Equatable {
    public var bmrMifflin: Double
    public var bmrKatch: Double?
    public var tdee: Double
    public var kcal: Double
    public var proteinG: Double
    public var fatG: Double
    public var carbsG: Double
    public var waterL: Double

    public var isPublishable: Bool {
        [bmrMifflin, tdee, kcal, proteinG, fatG, carbsG, waterL]
            .allSatisfy(\.isFinite)
            && (bmrKatch?.isFinite ?? true)
            && tdee > 0
            && kcal > 0
            && proteinG > 0
            && fatG > 0
            && carbsG >= 0
            && proteinG * 4 + fatG * 9 + carbsG * 4 <= kcal
    }

    enum CodingKeys: String, CodingKey {
        case bmrMifflin, bmrKatch, tdee, kcal
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsG = "carbs_g"
        case waterL = "water_l"
    }

    public init(
        bmrMifflin: Double, bmrKatch: Double?, tdee: Double, kcal: Double,
        proteinG: Double, fatG: Double, carbsG: Double, waterL: Double
    ) {
        self.bmrMifflin = bmrMifflin
        self.bmrKatch = bmrKatch
        self.tdee = tdee
        self.kcal = kcal
        self.proteinG = proteinG
        self.fatG = fatG
        self.carbsG = carbsG
        self.waterL = waterL
    }
}
