import Foundation

/// Supabase string values shared with the web client. The cross-platform
/// fixture treats this as data so a spelling change must land on both clients
/// and in the database contract together.
enum SupabaseEnumContract {
    static let values: [String: [String]] = [
        "persona": ["june", "matthew", "iulian", "constantine"],
        "activity_level": ["sedentary", "light", "moderate", "very", "extra"],
        "goal": ["recomp", "maintain", "bulk"],
        "supplement_timing": ["clock", "training"],
        "program_slug": ["transition", "main", "custom", "coach"],
        "day_type": ["legs_a", "legs_b", "push", "pull", "upper", "mobility", "fix", "t25", "custom", "coach"],
        "session_mode": ["guided", "tracked"],
        "rep_unit": ["reps", "seconds", "minutes", "metres", "steps", "rounds", "max", "check"],
        "activity_input_style": ["count", "duration", "distance", "steps", "watch_kcal"],
        "daily_activity_mode": ["quick", "precise"],
        "activity_log_source": ["manual", "workout_module", "event_prefill", "orbit"],
        "event_type": ["filming_championship", "travel", "other"],
        "recovery_data_source": ["apple", "other"],
        "imported_activity_kind": ["strength", "endurance", "mobility"],
        "meal_slot": ["breakfast", "lunch", "dinner", "snack"],
        "food_unit": ["g", "ml", "serving", "piece"],
        "nutrition_basis": ["per_100g", "per_100ml"],
        "preparation_state": ["dry", "cooked", "prepared", "drained", "as_sold", "unknown"],
        "food_source": ["open_food_facts", "private", "apex_cache"],
        "logged_as": ["planned", "changed", "custom"],
        "adjustment_role": ["carb", "protein", "energy", "none"],
        "progress_pose": ["front", "side", "back"],
        "hydration_kind": ["water", "coffee", "tea", "juice", "shake", "other", "food", "external", "legacy"],
        "hydration_preset_kind": ["water", "coffee", "tea", "juice", "shake", "other"],
        "hydration_source": ["iphone", "watch", "web", "food", "healthkit_external", "legacy"],
        "hydration_target_mode": ["automatic", "custom"],
        "hydration_display_unit": ["liters", "gallons"],
        "hydration_motion_intensity": ["off", "subtle", "full"],
        "orbit_route_shape": ["loop", "out_back", "point_to_point"],
        "orbit_route_terrain": ["flat", "rolling", "hilly"],
        "orbit_route_surface": ["road", "path", "trail", "mixed"],
        "orbit_navigation_complexity": ["low", "moderate", "high"],
        "orbit_induction_outcome": ["ready", "foundation", "more_information", "professional_review"],
        "orbit_campaign_family": ["foundation_first", "first_finish", "first_performance", "personal_best", "hybrid"],
        "orbit_campaign_phase": ["foundation", "aerobic_build", "durability", "marathon_specific", "peak", "taper", "race_week", "post_marathon"],
        "orbit_campaign_status": ["active", "paused", "completed", "review_required"],
        "orbit_session_status": ["planned", "completed", "missed", "skipped"],
        "orbit_run_status": ["completed", "discarded"],
        "orbit_run_mission": [
            "recovery", "easy", "aerobic_base", "long_run", "run_walk", "progression",
            "tempo", "threshold", "intervals", "hills", "marathon_pace", "exploration",
            "performance_test", "free_run",
        ],
        "orbit_poster_style": ["map", "constellation", "elevation", "minimal"],
    ]
}

enum Persona: String, Codable, CaseIterable, Identifiable, Sendable {
    case iulian
    case june
    case matthew
    case constantine

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .iulian: "Iulian-Andrei"
        case .june: "June"
        case .matthew: "Matthew Hua"
        case .constantine: "Constantine"
        }
    }

    var subtitle: String {
        switch self {
        case .iulian: "Natural strength · Precision · Durability"
        case .june: "Strength · Grace · Growth"
        case .matthew: "Endurance · Clarity · Mastery"
        case .constantine: "Performance · Vision · Evolution"
        }
    }

    var portraitName: String { rawValue }
}

enum ActivityLevel: String, Codable, CaseIterable, Sendable {
    case sedentary
    case light
    case moderate
    case very
    case extra

    var title: String {
        switch self {
        case .sedentary: "Sedentary"
        case .light: "Lightly active"
        case .moderate: "Moderately active"
        case .very: "Very active"
        case .extra: "Extra active"
        }
    }

    var multiplier: Double {
        switch self {
        case .sedentary: 1.2
        case .light: 1.375
        case .moderate: 1.55
        case .very: 1.725
        case .extra: 1.9
        }
    }
}

enum Goal: String, Codable, CaseIterable, Sendable {
    case recomp
    case maintain
    case bulk

    var title: String {
        switch self {
        case .recomp: "Lean recomp"
        case .maintain: "Maintain"
        case .bulk: "Lean bulk"
        }
    }

    var factor: Double {
        switch self {
        case .recomp: 0.89
        case .maintain: 1
        case .bulk: 1.07
        }
    }
}

struct CalibrationHistoryEntry: Codable, Hashable, Sendable {
    let appliedAt: String
    let previousK: Double
    let nextK: Double
    let observedTDEE: Double
    let predictedTDEE: Double
    let sampleDays: Int

    enum CodingKeys: String, CodingKey {
        case appliedAt = "applied_at"
        case previousK = "previous_k"
        case nextK = "next_k"
        case observedTDEE = "observed_tdee"
        case predictedTDEE = "predicted_tdee"
        case sampleDays = "sample_days"
    }
}

struct Profile: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var persona: Persona
    var profileKind: ProfileIntegrityPolicy.Kind? = nil
    var bespokeProtocolID: ProfileIntegrityPolicy.ProtocolID? = nil
    var displayName: String
    var sex: String
    var weightKG: Double
    var bodyFatPercent: Double?
    var bodyFatSource: ProfileIntegrityPolicy.BodyFatSource? = nil
    var bodyFatMeasuredAt: String? = nil
    var customBMR: Double?
    var heightCM: Double
    var birthdate: String
    var activityLevel: ActivityLevel
    var goal: Goal
    var targetKcal: Int?
    var targetProteinG: Int?
    var targetFatG: Int?
    var targetCarbsG: Int?
    var trainingTime: String
    var baselineDate: String
    var profileNote: String
    var seedVersion: Int
    var calibrationK: Double
    var calibrationHistory: [CalibrationHistoryEntry]
    var updatedAt: String
    /* All optional, because a synthesised Decodable throws on a missing key
       even when the property has a default. An offline cache written by an
       earlier build has none of these, and losing the whole dashboard over an
       absent entitlement flag is far worse than not knowing the flag. */
    var foundingMember: Bool?
    var betaCodeRedeemed: Bool?
    var trialStartedAt: String?
    var subscriptionTier: String?
    var subscriptionExpiresAt: String?
    /// Storage path of a user-chosen picture. Nil keeps the built-in portrait.
    var avatarPath: String?
    var avatarStartingPoints: [String: Int]?
    var avatarStartingPointsRequired: Bool?

    var needsAvatarStartingPoints: Bool {
        avatarStartingPointsRequired == true && ProfileIntegrityPolicy.authorizedProtocol(for: self) == nil
            && AvatarStartingPoints.stats(avatarStartingPoints) == nil
    }

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case foundingMember = "founding_member"
        case betaCodeRedeemed = "beta_code_redeemed"
        case trialStartedAt = "trial_started_at"
        case subscriptionTier = "subscription_tier"
        case subscriptionExpiresAt = "subscription_expires_at"
        case avatarPath = "avatar_path"
        case avatarStartingPoints = "avatar_starting_points"
        case avatarStartingPointsRequired = "avatar_starting_points_required"
        case persona
        case profileKind = "profile_kind"
        case bespokeProtocolID = "bespoke_protocol_id"
        case displayName = "display_name"
        case sex
        case weightKG = "weight_kg"
        case bodyFatPercent = "body_fat_pct"
        case bodyFatSource = "body_fat_source"
        case bodyFatMeasuredAt = "body_fat_measured_at"
        case customBMR = "custom_bmr"
        case heightCM = "height_cm"
        case birthdate
        case activityLevel = "activity_level"
        case goal
        case targetKcal = "target_kcal"
        case targetProteinG = "target_protein_g"
        case targetFatG = "target_fat_g"
        case targetCarbsG = "target_carbs_g"
        case trainingTime = "training_time"
        case baselineDate = "baseline_date"
        case profileNote = "profile_note"
        case seedVersion = "seed_version"
        case calibrationK = "calibration_k"
        case calibrationHistory = "calibration_history"
        case updatedAt = "updated_at"
    }

    /* Local dashboard caches retain the legacy value until the account-owned
       settings migration has completed. Remote profile writes use
       RemoteProfilePayload below and deliberately omit it. */
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userID, forKey: .userID)
        try container.encodeIfPresent(foundingMember, forKey: .foundingMember)
        try container.encodeIfPresent(betaCodeRedeemed, forKey: .betaCodeRedeemed)
        try container.encodeIfPresent(trialStartedAt, forKey: .trialStartedAt)
        try container.encodeIfPresent(subscriptionTier, forKey: .subscriptionTier)
        try container.encodeIfPresent(subscriptionExpiresAt, forKey: .subscriptionExpiresAt)
        try container.encodeIfPresent(avatarPath, forKey: .avatarPath)
        try container.encodeIfPresent(avatarStartingPoints, forKey: .avatarStartingPoints)
        try container.encodeIfPresent(avatarStartingPointsRequired, forKey: .avatarStartingPointsRequired)
        try container.encode(persona, forKey: .persona)
        if let profileKind {
            try container.encode(profileKind, forKey: .profileKind)
            if profileKind == .standard {
                try container.encodeNil(forKey: .bespokeProtocolID)
            } else {
                try container.encodeIfPresent(bespokeProtocolID, forKey: .bespokeProtocolID)
            }
        }
        try container.encode(displayName, forKey: .displayName)
        try container.encode(sex, forKey: .sex)
        try container.encode(weightKG, forKey: .weightKG)
        try container.encode(bodyFatPercent, forKey: .bodyFatPercent)
        try container.encode(bodyFatSource, forKey: .bodyFatSource)
        try container.encode(bodyFatMeasuredAt, forKey: .bodyFatMeasuredAt)
        try container.encodeIfPresent(customBMR, forKey: .customBMR)
        try container.encode(heightCM, forKey: .heightCM)
        try container.encode(birthdate, forKey: .birthdate)
        try container.encode(activityLevel, forKey: .activityLevel)
        try container.encode(goal, forKey: .goal)
        try container.encodeIfPresent(targetKcal, forKey: .targetKcal)
        try container.encodeIfPresent(targetProteinG, forKey: .targetProteinG)
        try container.encodeIfPresent(targetFatG, forKey: .targetFatG)
        try container.encodeIfPresent(targetCarbsG, forKey: .targetCarbsG)
        try container.encode(trainingTime, forKey: .trainingTime)
        try container.encode(baselineDate, forKey: .baselineDate)
        try container.encode(profileNote, forKey: .profileNote)
        try container.encode(seedVersion, forKey: .seedVersion)
        try container.encode(calibrationK, forKey: .calibrationK)
        try container.encode(calibrationHistory, forKey: .calibrationHistory)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    var age: Int { FitnessBrainTargets.ageFrom(birthdate: birthdate, asOf: Date().apexDateKey) }

    var hasDefaultName: Bool { displayName == PersonName.stored }
    /// The name for a label, a picture or a report.
    @MainActor var shownName: String { PersonName.shown(displayName) }

    /// A typed name as it is stored, or nil when it has no letter or more than 40.
    static func acceptedName(_ typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...40).contains(name.count) ? name : nil
    }
}

/// What the app calls a person. src/components/PersonName.tsx is the twin.
enum PersonName {
    /// An account until its owner gives a name. The server and every installed build know this value.
    static let stored = "APEX Athlete"

    /// The name a person gave, or nil. The server sends a coach its own words for a person without one.
    static func given(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              ![stored, "APEX client", "APEX coach"].contains(name) else { return nil }
        return name
    }

    /// A shared workout carries only the first word of the stored name, so a person without one arrives as "APEX".
    static func given(inRoom firstName: String) -> String? {
        firstName == "APEX" ? nil : given(firstName)
    }

    @MainActor static func shown(_ name: String?) -> String {
        given(name) ?? LanguageState.shared.text("FITR MAX athlete")
    }
}

extension Double {
    /// A number as a person types it: with a comma or a point, in the digits of any keyboard.
    init?(typed text: String) {
        let plain = text.plainDigits.map { ",٫".contains($0) ? "." : String($0) }.joined()
        guard let value = Double(plain), value.isFinite else { return nil }
        self = value
    }
}

extension Int {
    /// A whole number as a person types it, in the digits of any keyboard.
    init?(typed text: String) { self.init(text.plainDigits) }
}

private extension String {
    /// The typed text with 0 to 9 for the digits of any keyboard.
    var plainDigits: String {
        trimmingCharacters(in: .whitespacesAndNewlines).map { character in
            character.wholeNumberValue.flatMap { (0...9).contains($0) ? String($0) : nil } ?? String(character)
        }.joined()
    }
}

/// For a number field. The system's own style drops the fraction when the decimal sign of the phone's keyboard is not
/// the one of the app's language: "4,5" was 4 in English, "4.5" was 4 in German. It groups nothing, so that what it
/// shows reads back as the same number.
struct TypedNumberStyle: ParseableFormatStyle {
    var fraction: ClosedRange<Int>
    var locale = Locale.autoupdatingCurrent

    func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(fraction)).grouping(.never).locale(locale))
    }

    func locale(_ locale: Locale) -> Self { Self(fraction: fraction, locale: locale) }

    var parseStrategy: Strategy { Strategy() }

    struct Strategy: ParseStrategy {
        func parse(_ text: String) throws -> Double {
            guard let number = Double(typed: text) else { throw CocoaError(.formatting) }
            return number
        }
    }
}

struct RemoteProfilePayload: Encodable, Sendable {
    private let value: JSONValue

    init<T: Encodable>(_ source: T) throws {
        let sourceEncoder = JSONEncoder()
        sourceEncoder.dateEncodingStrategy = .iso8601
        let data = try sourceEncoder.encode(source)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
        if var object = decoded.objectValue {
            object.removeValue(forKey: "custom_bmr")
            object.removeValue(forKey: "avatar_starting_points_required")
            value = .object(object)
        } else {
            value = decoded
        }
    }

    func encode(to encoder: Encoder) throws {
        try value.encode(to: encoder)
    }
}

struct UserSettings: Codable, Hashable, Sendable {
    var avatarCalibration: FBAvatarCalibration? = nil
    let userID: UUID
    var voiceOn: Bool
    var ticksOn: Bool
    var notificationsOn: Bool
    var guardianFactor: Double
    var addons: [String: JSONValue]

    var defaultRIRZeroEnabled: Bool {
        get { addons["default_rir_zero"]?.boolValue == true }
        set { addons["default_rir_zero"] = .bool(newValue) }
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case avatarCalibration = "avatar_health_calibration"
        case voiceOn = "voice_on"
        case ticksOn = "ticks_on"
        case notificationsOn = "notifications_on"
        case guardianFactor = "guardian_factor"
        case addons
    }

    /// Cached settings can outlive an authentication transition. Keep the
    /// preferences, but always bind the row back to the authenticated owner
    /// before a write reaches an RLS-protected table.
    func rebound(to userID: UUID) -> UserSettings {
        UserSettings(
            avatarCalibration: self.userID == userID ? avatarCalibration : nil,
            userID: userID,
            voiceOn: voiceOn,
            ticksOn: ticksOn,
            notificationsOn: notificationsOn,
            guardianFactor: guardianFactor,
            addons: addons
        )
    }
}

enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let object = try? value.decode([String: JSONValue].self) { self = .object(object) }
        else { self = .array(try value.decode([JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let string): try value.encode(string)
        case .number(let number): try value.encode(number)
        case .bool(let bool): try value.encode(bool)
        case .object(let object): try value.encode(object)
        case .array(let array): try value.encode(array)
        case .null: try value.encodeNil()
        }
    }
}

extension JSONValue {
    var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }
}

struct Meal: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var time: String
    var name: String
    var foods: String
    var kcal: Int
    var proteinG: Int
    var fatG: Int
    var carbsG: Int
    var fullDaysOnly: Bool
    var sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case time, name, foods, kcal
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsG = "carbs_g"
        case fullDaysOnly = "full_days_only"
        case sortOrder = "sort_order"
    }
}

struct MealLog: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let date: String
    let mealID: UUID
    let checkedAt: String

    enum CodingKeys: String, CodingKey {
        case id, date
        case userID = "user_id"
        case mealID = "meal_id"
        case checkedAt = "checked_at"
    }
}

struct Supplement: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var name: String
    var dose: String
    var timing: String
    var clockTime: String?
    var offsetMinutes: Int?
    var groupLabel: String
    var trainingDaysOnly: Bool
    var sortOrder: Int
    /* Retired from the plan without destroying the history of having taken it.
       supplement_logs cascades on delete, so an actual delete would erase
       months of check-offs the moment somebody tidied their stack. */
    var archived: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, name, dose, timing, archived
        case userID = "user_id"
        case clockTime = "clock_time"
        case offsetMinutes = "offset_min"
        case groupLabel = "group_label"
        case trainingDaysOnly = "training_days_only"
        case sortOrder = "sort_order"
    }
}

struct SupplementLog: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let date: String
    let supplementID: UUID
    let checkedAt: String

    enum CodingKeys: String, CodingKey {
        case id, date
        case userID = "user_id"
        case supplementID = "supplement_id"
        case checkedAt = "checked_at"
    }
}

struct Program: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var slug: String
    var name: String
    var description: String

    enum CodingKeys: String, CodingKey {
        case id, slug, name, description
        case userID = "user_id"
    }
}

enum WorkoutSessionMode: String, CaseIterable, Codable, Hashable, Sendable {
    case guided
    case tracked

    static func resolve(lastUsed: String?, dayDefault: String?) -> WorkoutSessionMode {
        if let lastUsed, let mode = WorkoutSessionMode(rawValue: lastUsed) {
            return mode
        }
        if let dayDefault, let mode = WorkoutSessionMode(rawValue: dayDefault) {
            return mode
        }
        return .guided
    }
}

struct ProgramDay: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let programID: UUID
    var weekday: Int
    var name: String
    var dayType: String
    var estimatedMinutes: Int
    var warmupNote: String
    var sortOrder: Int
    var sessionMode: String = WorkoutSessionMode.guided.rawValue
    var isActive: Bool = true
    var coachPlanVersionID: UUID?
    var scheduledDate: String?
    var recoveryPlanID: UUID?
    var recoveryTarget: String?
    var recoverySource: String?

    enum CodingKeys: String, CodingKey {
        case id, weekday, name
        case userID = "user_id"
        case programID = "program_id"
        case dayType = "day_type"
        case estimatedMinutes = "est_minutes"
        case warmupNote = "warmup_note"
        case sortOrder = "sort_order"
        case sessionMode = "session_mode"
        case isActive = "is_active"
        case coachPlanVersionID = "coach_plan_version_id"
        case scheduledDate = "scheduled_date"
        case recoveryPlanID = "recovery_plan_id"
        case recoveryTarget = "recovery_target"
        case recoverySource = "recovery_source"
    }

    init(
        id: UUID,
        userID: UUID,
        programID: UUID,
        weekday: Int,
        name: String,
        dayType: String,
        estimatedMinutes: Int,
        warmupNote: String,
        sortOrder: Int,
        sessionMode: String = WorkoutSessionMode.guided.rawValue,
        isActive: Bool = true,
        coachPlanVersionID: UUID? = nil,
        scheduledDate: String? = nil,
        recoveryPlanID: UUID? = nil,
        recoveryTarget: String? = nil,
        recoverySource: String? = nil
    ) {
        self.id = id
        self.userID = userID
        self.programID = programID
        self.weekday = weekday
        self.name = name
        self.dayType = dayType
        self.estimatedMinutes = estimatedMinutes
        self.warmupNote = warmupNote
        self.sortOrder = sortOrder
        self.sessionMode = sessionMode
        self.isActive = isActive
        self.coachPlanVersionID = coachPlanVersionID
        self.scheduledDate = scheduledDate
        self.recoveryPlanID = recoveryPlanID
        self.recoveryTarget = recoveryTarget
        self.recoverySource = recoverySource
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        userID = try values.decode(UUID.self, forKey: .userID)
        programID = try values.decode(UUID.self, forKey: .programID)
        weekday = try values.decode(Int.self, forKey: .weekday)
        name = try values.decode(String.self, forKey: .name)
        dayType = try values.decode(String.self, forKey: .dayType)
        estimatedMinutes = try values.decode(Int.self, forKey: .estimatedMinutes)
        warmupNote = try values.decode(String.self, forKey: .warmupNote)
        sortOrder = try values.decode(Int.self, forKey: .sortOrder)
        sessionMode = try values.decodeIfPresent(String.self, forKey: .sessionMode)
            ?? WorkoutSessionMode.guided.rawValue
        isActive = try values.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        coachPlanVersionID = try values.decodeIfPresent(UUID.self, forKey: .coachPlanVersionID)
        scheduledDate = try values.decodeIfPresent(String.self, forKey: .scheduledDate)
        recoveryPlanID = try values.decodeIfPresent(UUID.self, forKey: .recoveryPlanID)
        recoveryTarget = try values.decodeIfPresent(String.self, forKey: .recoveryTarget)
        recoverySource = try values.decodeIfPresent(String.self, forKey: .recoverySource)
    }
}

extension Exercise {
    /// "8" or "8–12". The word joiner keeps the range on one line.
    var repRange: String { repMin == repMax ? "\(repMax)" : "\(repMin)–\u{2060}\(repMax)" }
}

struct Exercise: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let programDayID: UUID
    var name: String
    var movementID: String? = nil
    /// Generic linked-work membership. Two members form a superset; more can
    /// reuse the same round model for a circuit. `set_no` remains the round in
    /// canonical workout history, so no second logging representation exists.
    var workGroupID: UUID? = nil
    var workGroupPosition: Int? = nil
    var sets: Int
    var repMin: Int
    var repMax: Int
    var repUnit: String
    var perSide: Bool
    var restSeconds: Int
    var tempoUp: Double
    var tempoDown: Double
    var tempoPause: Double
    var tempoNote: String
    var notes: String
    var incrementKG: Double
    var isLite: Bool
    var optional: Bool
    var sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id, name, sets, notes, optional
        case userID = "user_id"
        case programDayID = "program_day_id"
        case movementID = "movement_id"
        case workGroupID = "work_group_id"
        case workGroupPosition = "work_group_position"
        case repMin = "rep_min"
        case repMax = "rep_max"
        case repUnit = "rep_unit"
        case perSide = "per_side"
        case restSeconds = "rest_sec"
        case tempoUp = "tempo_up_s"
        case tempoDown = "tempo_down_s"
        case tempoPause = "tempo_pause_s"
        case tempoNote = "tempo_note"
        case incrementKG = "increment_kg"
        case isLite = "is_lite"
        case sortOrder = "sort_order"
    }
}

struct WorkoutSession: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let date: String
    let programDayID: UUID
    var isLite: Bool
    var isDeload: Bool
    var isEventRecovery: Bool
    var completed: Bool
    var qualityScore: Double
    var startedAt: String?
    var completedAt: String?
    var notes: String

    enum CodingKeys: String, CodingKey {
        case id, date, completed, notes
        case userID = "user_id"
        case programDayID = "program_day_id"
        case isLite = "is_lite"
        case isDeload = "is_deload"
        case isEventRecovery = "is_event_recovery"
        case qualityScore = "quality_score"
        case startedAt = "started_at"
        case completedAt = "completed_at"
    }
}

struct DeloadMark: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let date: String

    enum CodingKeys: String, CodingKey {
        case id, date
        case userID = "user_id"
    }
}

struct WorkoutLog: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let sessionID: UUID
    let exerciseID: UUID?
    var exerciseName: String
    var setNumber: Int
    var weightKG: Double?
    var reps: Int?
    var rir: Int?
    var rirDefaulted: Bool? = false
    var movementID: String? = nil
    var durationSeconds: Int? = nil
    var distanceMeters: Double? = nil
    var contacts: Int? = nil
    var rounds: Int? = nil
    var workSeconds: Int? = nil
    var recoverySeconds: Int? = nil
    var skipped: Bool
    var overrideFlag: Bool
    var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, reps, rir, skipped
        case userID = "user_id"
        case sessionID = "session_id"
        case exerciseID = "exercise_id"
        case exerciseName = "exercise_name"
        case setNumber = "set_no"
        case weightKG = "weight_kg"
        case rirDefaulted = "rir_defaulted"
        case movementID = "movement_id"
        case durationSeconds = "duration_seconds"
        case distanceMeters = "distance_meters"
        case contacts
        case rounds
        case workSeconds = "work_seconds"
        case recoverySeconds = "recovery_seconds"
        case overrideFlag = "override_flag"
        case createdAt = "created_at"
    }

    /// Every value is written, the empty ones as null: the server keeps a column a saved row leaves out,
    /// so a value cleared on the receipt would come back with the next refresh.
    func encode(to encoder: Encoder) throws {
        var row = encoder.container(keyedBy: CodingKeys.self)
        try row.encode(id, forKey: .id)
        try row.encode(userID, forKey: .userID)
        try row.encode(sessionID, forKey: .sessionID)
        try row.encode(exerciseID, forKey: .exerciseID)
        try row.encode(exerciseName, forKey: .exerciseName)
        try row.encode(setNumber, forKey: .setNumber)
        try row.encode(weightKG, forKey: .weightKG)
        try row.encode(reps, forKey: .reps)
        try row.encode(rir, forKey: .rir)
        try row.encode(rirDefaulted ?? false, forKey: .rirDefaulted)
        try row.encode(movementID, forKey: .movementID)
        try row.encode(durationSeconds, forKey: .durationSeconds)
        try row.encode(distanceMeters, forKey: .distanceMeters)
        try row.encode(contacts, forKey: .contacts)
        try row.encode(rounds, forKey: .rounds)
        try row.encode(workSeconds, forKey: .workSeconds)
        try row.encode(recoverySeconds, forKey: .recoverySeconds)
        try row.encode(skipped, forKey: .skipped)
        try row.encode(overrideFlag, forKey: .overrideFlag)
        try row.encode(createdAt, forKey: .createdAt)
    }
}

struct WorkoutSetInput: Codable, Hashable, Sendable {
    let exerciseID: UUID?
    var exerciseName: String
    var setNumber: Int
    var weightKG: Double?
    var reps: Int?
    var rir: Int?
    var rirDefaulted: Bool? = nil
    var movementID: String? = nil
    var repUnit: String? = nil
    var durationSeconds: Int? = nil
    var distanceMeters: Double? = nil
    var contacts: Int? = nil
    var rounds: Int? = nil
    var workSeconds: Int? = nil
    var recoverySeconds: Int? = nil
    var skipped: Bool

    /// A skipped set is an explicit absence of work, never a hidden completed
    /// set whose old measurements could influence history or progression.
    func normalizedForPersistence() -> WorkoutSetInput {
        ExerciseLogging.normalized(self)
    }
}

struct DailyLog: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let date: String
    var kcal: Int?
    var proteinG: Int?
    var fatG: Int?
    var carbsG: Int?
    var waterL: Double
    var estimatedTDEE: Int?
    var computedPAL: Double?
    var activityMode: String
    var weightKG: Double?
    var nutritionSource: String = "manual"
    var manualKcal: Int? = nil
    var manualProteinG: Int? = nil
    var manualFatG: Int? = nil
    var manualCarbsG: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, date, kcal
        case userID = "user_id"
        case proteinG = "protein_g"
        case fatG = "fat_g"
        case carbsG = "carbs_g"
        case waterL = "water_l"
        case estimatedTDEE = "estimated_tdee"
        case computedPAL = "computed_pal"
        case activityMode = "activity_mode"
        case weightKG = "weight_kg"
        case nutritionSource = "nutrition_source"
        case manualKcal = "manual_kcal"
        case manualProteinG = "manual_protein_g"
        case manualFatG = "manual_fat_g"
        case manualCarbsG = "manual_carbs_g"
    }
}

struct EventRecord: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var name: String
    var type: String
    var startDate: String
    var endDate: String
    var notes: String

    enum CodingKeys: String, CodingKey {
        case id, name, type, notes
        case userID = "user_id"
        case startDate = "start_date"
        case endDate = "end_date"
    }
}

enum NutrientObservationStatus: String, Codable, Hashable, Sendable {
    case measured
    case calculated
    case estimated
    case reported
    case trace
    case belowDetection = "below_detection"
    case notMeasured = "not_measured"
    case missing
}

struct NutrientEvidenceObservation: Codable, Hashable, Sendable {
    let nutrientCode: String
    let name: String
    let valuePer100: Double?
    let unit: String
    let observationStatus: NutrientObservationStatus
    let originalValueText: String
    let derivationMethod: String?
    let sourceKey: String?
    let sourceReference: String?

    enum CodingKeys: String, CodingKey {
        case name, unit
        case nutrientCode = "nutrient_code"
        case valuePer100 = "value_per_100"
        case observationStatus = "observation_status"
        case originalValueText = "original_value_text"
        case derivationMethod = "derivation_method"
        case sourceKey = "source_key"
        case sourceReference = "source_reference"
    }
}

struct Food: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let ownerUserID: UUID?
    var name: String
    var namesI18n: [String: String]
    var brand: String?
    var barcode: String?
    var source: String
    var providerProductID: String?
    var externalImageURL: String?
    var packageQuantity: String?
    var nutritionBasis: String
    var preparationState: String
    var kcal100: Double?
    var protein100: Double?
    var carbs100: Double?
    var fat100: Double?
    var fibre100: Double?
    var sugar100: Double?
    var saturatedFat100: Double?
    var salt100: Double?
    var waterML100: Double? = nil
    var waterBasis: String? = nil
    var waterSourceID: String? = nil
    var servingAmount: Double?
    var servingUnit: String?
    var servingGramsOrML: Double?
    var pieceGramsOrML: Double?
    var confidence: String
    var referenceNote: String? = nil
    var searchAliases: [String]? = nil
    var nutrientEvidence: [NutrientEvidenceObservation]? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, brand, barcode, source, confidence
        case referenceNote = "reference_note"
        case searchAliases = "search_aliases"
        case nutrientEvidence = "nutrient_evidence"
        case ownerUserID = "owner_user_id"
        case namesI18n = "names_i18n"
        case providerProductID = "provider_product_id"
        case externalImageURL = "external_image_url"
        case packageQuantity = "package_quantity"
        case nutritionBasis = "nutrition_basis"
        case preparationState = "preparation_state"
        case kcal100 = "kcal_100"
        case protein100 = "protein_100"
        case carbs100 = "carbs_100"
        case fat100 = "fat_100"
        case fibre100 = "fibre_100"
        case sugar100 = "sugar_100"
        case saturatedFat100 = "saturated_fat_100"
        case salt100 = "salt_100"
        case waterML100 = "water_ml_100"
        case waterBasis = "water_basis"
        case waterSourceID = "water_source_id"
        case servingAmount = "serving_amount"
        case servingUnit = "serving_unit"
        case servingGramsOrML = "serving_grams_or_ml"
        case pieceGramsOrML = "piece_grams_or_ml"
    }

    func localizedName(_ language: AppLanguage) -> String {
        if let exact = namesI18n[language.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !exact.isEmpty {
            return exact
        }
        if language == .swissGerman,
           let german = namesI18n[AppLanguage.german.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !german.isEmpty {
            return german
        }
        return name
    }

    func nutrients(forEquivalentAmount amount: Double) -> FoodNutrients {
        let scale = max(0, amount) / 100
        return FoodNutrients(
            kcal: (kcal100 ?? 0) * scale,
            proteinG: (protein100 ?? 0) * scale,
            carbsG: (carbs100 ?? 0) * scale,
            fatG: (fat100 ?? 0) * scale
        )
    }
}

enum FoodQuantity {
    // Daily totals are PostgreSQL integers; validate before any integer rendering or storage.
    static func isRepresentableTotal(_ value: Double) -> Bool {
        value.isFinite && value >= 0 && value <= Double(Int32.max)
    }

    static func isUsableAmount(_ value: Double) -> Bool { value > 0 && isRepresentableTotal(value) }

    static func formatAmount(_ value: Double) -> String {
        guard isRepresentableTotal(value) else { return "—" }
        return value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }

    /// An amount as it is logged. A quarter of a serving reads 0.25, never 0.2.
    static func formatQuantity(_ value: Double) -> String {
        guard isRepresentableTotal(value) else { return "—" }
        return value.formatted(
            .number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))
        )
    }
}

struct FoodNutrients: Codable, Hashable, Sendable {
    let kcal: Double
    let proteinG: Double
    let carbsG: Double
    let fatG: Double
}

struct FoodPreference: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let foodID: UUID
    var personalName: String?
    var aliases: [String]
    var favourite: Bool
    var usualAmount: Double?
    var usualUnit: String?
    var usageCount: Int
    var lastUsedAt: String?
    var hidden: Bool
    /// The dayline blocks (kinds) this favourite is saved to; none means every meal.
    var favouriteMealBlocks: [String]?

    enum CodingKeys: String, CodingKey {
        case id, aliases, favourite, hidden
        case userID = "user_id"
        case foodID = "food_id"
        case personalName = "personal_name"
        case usualAmount = "usual_amount"
        case usualUnit = "usual_unit"
        case usageCount = "usage_count"
        case lastUsedAt = "last_used_at"
        case favouriteMealBlocks = "favourite_meal_blocks"
    }

    /// A favourite saved to particular meals shows only in them; one starred outside a meal, or before
    /// favourites had meals, shows in every meal. A nil block asks about any meal.
    func isFavourite(in block: String?) -> Bool {
        guard favourite else { return false }
        guard let block, let blocks = favouriteMealBlocks, !blocks.isEmpty else { return true }
        return blocks.contains(block)
    }

    /// The star set or cleared for one meal, or for every meal when `block` is nil. Always writes a
    /// list (empty for "every meal" or "none"), because an upsert leaves a missing column untouched.
    func starred(_ on: Bool, in block: String?) -> FoodPreference {
        var next = self
        guard let block else {
            next.favourite = on
            next.favouriteMealBlocks = []
            return next
        }
        guard on != isFavourite(in: block) else { return self }
        let saved = favouriteMealBlocks ?? []
        let current = favourite ? (saved.isEmpty ? MealBlocks.defaults.map(\.kind) : saved) : []
        let blocks = current.filter { $0 != block } + (on ? [block] : [])
        next.favourite = !blocks.isEmpty
        next.favouriteMealBlocks = blocks
        return next
    }
}

struct MealPreset: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var name: String
    var mealSlot: String
    var sourcePlannedMealID: UUID?
    var archived: Bool
    var version: Int

    enum CodingKeys: String, CodingKey {
        case id, name, archived, version
        case userID = "user_id"
        case mealSlot = "meal_slot"
        case sourcePlannedMealID = "source_planned_meal_id"
    }
}

extension MealPreset {
    struct Refusal: Error, Equatable {
        /// The food's name, when it is known.
        var foodName: String?
        /// A key of the language tables.
        let reason: String
    }

    /// The preset's foods for a meal: all of them or, with the reason, none. A food left out, or counted as 0 kcal
    /// because its calories are unknown, would make the meal smaller than what was eaten.
    func mealItems(rows: [MealPresetItem], foods: [Food]) throws -> [MealComposerItem] {
        let rows = rows.filter { $0.presetID == id }.sorted { $0.sortOrder < $1.sortOrder }
        let wanted = Set(rows.map(\.foodID))
        let known = Dictionary(foods.compactMap { food in
            UUID(uuidString: food.id).flatMap { wanted.contains($0) ? ($0, food) : nil }
        }, uniquingKeysWith: { first, _ in first })
        guard !rows.isEmpty, known.count == wanted.count else {
            throw Refusal(reason: "A food in this preset did not load. Close this meal, pull down to refresh and try again.")
        }
        return try rows.compactMap { row in
            guard let food = known[row.foodID] else { return nil }
            let item = MealComposerItem(food: food, preset: row)
            guard FoodPortionMath.isComplete(food), item.equivalentAmount > 0 else {
                throw Refusal(foodName: food.name, reason: FoodPortionMath.problem(food))
            }
            return item
        }
    }
}

struct MealPresetItem: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let presetID: UUID
    let userID: UUID
    let foodID: UUID
    var sortOrder: Int
    var quantity: Double
    var unit: String
    var optional: Bool
    var locked: Bool
    var adjustable: Bool
    var minimumAmount: Double?
    var maximumAmount: Double?
    var stepAmount: Double?
    var adjustmentRole: String

    enum CodingKeys: String, CodingKey {
        case id, quantity, unit, optional, locked, adjustable
        case presetID = "preset_id"
        case userID = "user_id"
        case foodID = "food_id"
        case sortOrder = "sort_order"
        case minimumAmount = "minimum_amount"
        case maximumAmount = "maximum_amount"
        case stepAmount = "step_amount"
        case adjustmentRole = "adjustment_role"
    }
}

struct LoggedMeal: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let localDate: String
    let mealSlot: String
    let displayName: String
    let sourcePresetID: UUID?
    let sourcePlannedMealID: UUID?
    var loggedAt: String
    let clientIdempotencyKey: String
    let loggedAs: String
    let totalKcal: Double
    let totalProteinG: Double
    let totalCarbsG: Double
    let totalFatG: Double

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case localDate = "local_date"
        case mealSlot = "meal_slot"
        case displayName = "display_name"
        case sourcePresetID = "source_preset_id"
        case sourcePlannedMealID = "source_planned_meal_id"
        case loggedAt = "logged_at"
        case clientIdempotencyKey = "client_idempotency_key"
        case loggedAs = "logged_as"
        case totalKcal = "total_kcal"
        case totalProteinG = "total_protein_g"
        case totalCarbsG = "total_carbs_g"
        case totalFatG = "total_fat_g"
    }
}

struct LoggedFoodEntry: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let mealID: UUID
    let userID: UUID
    let foodID: UUID?
    let sortOrder: Int
    let snapshotName: String
    let snapshotBrand: String?
    let snapshotPreparationState: String
    let snapshotNutritionBasis: String
    let snapshotKcal100: Double
    let snapshotProtein100: Double
    let snapshotCarbs100: Double
    let snapshotFat100: Double
    let quantity: Double
    let unit: String
    let equivalentAmount: Double
    let kcal: Double
    let proteinG: Double
    let carbsG: Double
    let fatG: Double
    var snapshotFibre100: Double? = nil
    var snapshotSugar100: Double? = nil
    var snapshotSaturatedFat100: Double? = nil
    var snapshotSalt100: Double? = nil
    var fibreG: Double? = nil
    var sugarG: Double? = nil
    var saturatedFatG: Double? = nil
    var saltG: Double? = nil
    var snapshotWaterML100: Double? = nil
    var snapshotWaterBasis: String? = nil
    var snapshotWaterSourceID: String? = nil
    var waterML: Double? = nil
    var snapshotNutrientEvidence: [NutrientEvidenceObservation]? = nil

    enum CodingKeys: String, CodingKey {
        case id, quantity, unit, kcal
        case mealID = "meal_id"
        case userID = "user_id"
        case foodID = "food_id"
        case sortOrder = "sort_order"
        case snapshotName = "snapshot_name"
        case snapshotBrand = "snapshot_brand"
        case snapshotPreparationState = "snapshot_preparation_state"
        case snapshotNutritionBasis = "snapshot_nutrition_basis"
        case snapshotKcal100 = "snapshot_kcal_100"
        case snapshotProtein100 = "snapshot_protein_100"
        case snapshotCarbs100 = "snapshot_carbs_100"
        case snapshotFat100 = "snapshot_fat_100"
        case snapshotFibre100 = "snapshot_fibre_100"
        case snapshotSugar100 = "snapshot_sugar_100"
        case snapshotSaturatedFat100 = "snapshot_saturated_fat_100"
        case snapshotSalt100 = "snapshot_salt_100"
        case snapshotWaterML100 = "snapshot_water_ml_100"
        case snapshotWaterBasis = "snapshot_water_basis"
        case snapshotWaterSourceID = "snapshot_water_source_id"
        case equivalentAmount = "equivalent_amount"
        case proteinG = "protein_g"
        case carbsG = "carbs_g"
        case fatG = "fat_g"
        case fibreG = "fibre_g"
        case sugarG = "sugar_g"
        case saturatedFatG = "saturated_fat_g"
        case saltG = "salt_g"
        case waterML = "water_ml"
        case snapshotNutrientEvidence = "snapshot_nutrient_evidence"
    }
}

struct FoodLookupEnvelope: Codable, Sendable {
    let state: String
    let source: String?
    let food: Food?
    let results: [Food]?
    let message: String?
}

struct MealEditSnapshot: Decodable, Sendable {
    let version: String
    let entries: [LoggedFoodEntry]
}

struct StructuredMealRequest: Codable, Sendable {
    let id: UUID
    let localDate: String
    let mealSlot: String
    let displayName: String
    let sourcePresetID: UUID?
    let sourcePlannedMealID: UUID?
    let loggedAt: String
    let clientIdempotencyKey: String
    let loggedAs: String
    let replaceMealID: UUID?
    var expectedMealVersion: String? = nil
    var expectedEntryIDs: [UUID]? = nil

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(localDate, forKey: .localDate)
        try values.encode(MealBlocks.storageSlot(mealSlot), forKey: .mealSlot)
        try values.encode(displayName, forKey: .displayName)
        try values.encodeIfPresent(sourcePresetID, forKey: .sourcePresetID)
        try values.encodeIfPresent(sourcePlannedMealID, forKey: .sourcePlannedMealID)
        try values.encode(loggedAt, forKey: .loggedAt)
        try values.encode(MealBlocks.storageKey(clientIdempotencyKey, kind: mealSlot), forKey: .clientIdempotencyKey)
        try values.encode(loggedAs, forKey: .loggedAs)
        try values.encodeIfPresent(replaceMealID, forKey: .replaceMealID)
        try values.encodeIfPresent(expectedMealVersion, forKey: .expectedMealVersion)
        try values.encodeIfPresent(expectedEntryIDs, forKey: .expectedEntryIDs)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case localDate = "local_date"
        case mealSlot = "meal_slot"
        case displayName = "display_name"
        case sourcePresetID = "source_preset_id"
        case sourcePlannedMealID = "source_planned_meal_id"
        case loggedAt = "logged_at"
        case clientIdempotencyKey = "client_idempotency_key"
        case loggedAs = "logged_as"
        case replaceMealID = "replace_meal_id"
        case expectedMealVersion = "expected_meal_version"
        case expectedEntryIDs = "expected_entry_ids"
    }
}

struct StructuredFoodEntryRequest: Codable, Sendable {
    let id: UUID
    let foodID: UUID?
    let sortOrder: Int
    let snapshotName: String
    let snapshotBrand: String?
    let snapshotPreparationState: String
    let snapshotNutritionBasis: String
    let snapshotKcal100: Double
    let snapshotProtein100: Double
    let snapshotCarbs100: Double
    let snapshotFat100: Double
    let snapshotFibre100: Double?
    let snapshotSugar100: Double?
    let snapshotSaturatedFat100: Double?
    let snapshotSalt100: Double?
    let snapshotWaterML100: Double?
    var snapshotWaterBasis: String? = nil
    var snapshotWaterSourceID: String? = nil
    var snapshotNutrientEvidence: [NutrientEvidenceObservation]? = nil
    let quantity: Double
    let unit: String
    let equivalentAmount: Double

    enum CodingKeys: String, CodingKey {
        case id, quantity, unit
        case foodID = "food_id"
        case sortOrder = "sort_order"
        case snapshotName = "snapshot_name"
        case snapshotBrand = "snapshot_brand"
        case snapshotPreparationState = "snapshot_preparation_state"
        case snapshotNutritionBasis = "snapshot_nutrition_basis"
        case snapshotKcal100 = "snapshot_kcal_100"
        case snapshotProtein100 = "snapshot_protein_100"
        case snapshotCarbs100 = "snapshot_carbs_100"
        case snapshotFat100 = "snapshot_fat_100"
        case snapshotFibre100 = "snapshot_fibre_100"
        case snapshotSugar100 = "snapshot_sugar_100"
        case snapshotSaturatedFat100 = "snapshot_saturated_fat_100"
        case snapshotSalt100 = "snapshot_salt_100"
        case snapshotWaterML100 = "snapshot_water_ml_100"
        case snapshotWaterBasis = "snapshot_water_basis"
        case snapshotWaterSourceID = "snapshot_water_source_id"
        case snapshotNutrientEvidence = "snapshot_nutrient_evidence"
        case equivalentAmount = "equivalent_amount"
    }
}

struct StructuredMealRPCPayload: Codable, Sendable {
    let pMeal: StructuredMealRequest
    let pEntries: [StructuredFoodEntryRequest]

    enum CodingKeys: String, CodingKey {
        case pMeal = "p_meal"
        case pEntries = "p_entries"
    }
}

/// The native meal composer uses the same immutable food snapshots as the web
/// client. A draft is intentionally local-only; committing it always goes
/// through `log_structured_meal`, which atomically replaces the meal and
/// recalculates the shared daily nutrition row.
struct MealComposerItem: Identifiable, Hashable, Sendable {
    /// Keep the selected or saved record available when it is outside the
    /// bounded catalogue. This never changes the meal's nutrient snapshot.
    private var sourceFood: Food? = nil
    var recordedPortionMass: Double?
    var id: UUID
    var foodID: UUID?
    var name: String
    var brand: String?
    var preparationState: String
    var nutritionBasis: String
    var kcal100: Double
    var protein100: Double
    var carbs100: Double
    var fat100: Double
    var fibre100: Double?
    var sugar100: Double?
    var saturatedFat100: Double?
    var salt100: Double?
    var waterML100: Double?
    var waterBasis: String? = nil
    var waterSourceID: String? = nil
    var nutrientEvidence: [NutrientEvidenceObservation] = []
    var quantity: Double
    var unit: String
    var equivalentAmount: Double
    var optional: Bool = false
    var locked: Bool = false
    var adjustable: Bool = true
    var minimumAmount: Double?
    var maximumAmount: Double?
    var stepAmount: Double?
    var adjustmentRole: String = "none"
    var personalLabel: String = ""

    /// A preset stores foods by their saved id, so a food that only came from an online search cannot be in one.
    var fitsPreset: Bool { foodID != nil && equivalentAmount > 0 }

    var isLoggablePortion: Bool {
        let scale = equivalentAmount / 100
        return FoodQuantity.isUsableAmount(quantity) && FoodQuantity.isUsableAmount(equivalentAmount)
            && [kcal100, protein100, carbs100, fat100, waterML100 ?? 0].allSatisfy {
                $0.isFinite && $0 >= 0 && FoodQuantity.isRepresentableTotal($0 * scale)
            }
    }

    var nutrients: FoodNutrients {
        guard isLoggablePortion else { return FoodNutrients(kcal: 0, proteinG: 0, carbsG: 0, fatG: 0) }
        let scale = max(0, equivalentAmount) / 100
        return FoodNutrients(
            kcal: kcal100 * scale,
            proteinG: protein100 * scale,
            carbsG: carbs100 * scale,
            fatG: fat100 * scale
        )
    }

    var waterML: Double {
        isLoggablePortion ? max(0, waterML100 ?? 0) * (equivalentAmount / 100) : 0
    }

    func resolvedFood(in catalogue: [Food]) -> Food? {
        guard let foodID else { return sourceFood }
        return catalogue.first { UUID(uuidString: $0.id) == foodID } ?? sourceFood
    }

    mutating func setQuantity(_ value: Double, food: Food? = nil) {
        let recordedMass = equivalentAmountPerUnit
        quantity = max(0, value)
        switch unit {
        case "piece": equivalentAmount = quantity * (recordedPortionMass ?? food?.pieceGramsOrML ?? recordedMass)
        case "serving": equivalentAmount = quantity * (recordedPortionMass ?? food?.servingGramsOrML ?? recordedMass)
        default: equivalentAmount = quantity
        }
    }

    mutating func setUnit(_ value: String, food: Food? = nil) {
        if value != unit { recordedPortionMass = nil }
        unit = value
        setQuantity(quantity, food: food)
    }

    private var equivalentAmountPerUnit: Double {
        guard quantity > 0 else { return 0 }
        return equivalentAmount / quantity
    }

    init(food: Food, quantity: Double, unit: String) {
        sourceFood = food
        let equivalent: Double
        switch unit {
        case "piece": equivalent = quantity * (food.pieceGramsOrML ?? 0)
        case "serving": equivalent = quantity * (food.servingGramsOrML ?? 0)
        default: equivalent = quantity
        }
        id = UUID()
        foodID = UUID(uuidString: food.id)
        name = food.name
        brand = food.brand
        preparationState = food.preparationState
        nutritionBasis = food.nutritionBasis
        kcal100 = food.kcal100 ?? 0
        protein100 = food.protein100 ?? 0
        carbs100 = food.carbs100 ?? 0
        fat100 = food.fat100 ?? 0
        fibre100 = food.fibre100
        sugar100 = food.sugar100
        saturatedFat100 = food.saturatedFat100
        salt100 = food.salt100
        waterML100 = food.waterML100
        waterBasis = food.waterBasis
        waterSourceID = food.waterSourceID
        nutrientEvidence = FoodNutrientEvidence.observations(for: food)
        self.quantity = quantity
        self.unit = unit
        equivalentAmount = equivalent
    }

    init(entry: LoggedFoodEntry) {
        sourceFood = MealMemory.food(from: entry)
        id = entry.id
        foodID = entry.foodID
        name = entry.snapshotName
        brand = entry.snapshotBrand
        preparationState = entry.snapshotPreparationState
        nutritionBasis = entry.snapshotNutritionBasis
        kcal100 = entry.snapshotKcal100
        protein100 = entry.snapshotProtein100
        carbs100 = entry.snapshotCarbs100
        fat100 = entry.snapshotFat100
        fibre100 = entry.snapshotFibre100
        sugar100 = entry.snapshotSugar100
        saturatedFat100 = entry.snapshotSaturatedFat100
        salt100 = entry.snapshotSalt100
        waterML100 = entry.snapshotWaterML100
        waterBasis = entry.snapshotWaterBasis
        waterSourceID = entry.snapshotWaterSourceID
        nutrientEvidence = entry.snapshotNutrientEvidence ?? []
        quantity = entry.quantity
        unit = entry.unit
        equivalentAmount = entry.equivalentAmount
    }

    /// The foods of a logged meal once more. A label of the person's own that was corrected since counts as corrected.
    init(repeating entry: LoggedFoodEntry, foods: [String: Food]) {
        self.init(entry: entry)
        id = UUID()
        recordedPortionMass = entry.quantity > 0 ? entry.equivalentAmount / entry.quantity : nil
        if let food = entry.foodID.flatMap({ foods[$0.uuidString.lowercased()] }), food.isOwn(of: entry.userID) {
            self = relabelled(by: food)
        }
    }

    /// The same portion with the numbers of a corrected label.
    func relabelled(by food: Food) -> MealComposerItem {
        var item = MealComposerItem(food: food, quantity: quantity, unit: unit)
        if item.equivalentAmount <= 0 || food.nutritionBasis != nutritionBasis {
            // The new label no longer has this unit, so the weight counts.
            item = MealComposerItem(food: food, quantity: equivalentAmount, unit: food.nutritionBasis == "per_100ml" ? "ml" : "g")
        }
        item.id = id
        item.optional = optional
        item.locked = locked
        item.adjustable = adjustable
        item.minimumAmount = minimumAmount
        item.maximumAmount = maximumAmount
        item.stepAmount = stepAmount
        item.adjustmentRole = adjustmentRole
        item.personalLabel = personalLabel
        return item
    }

    init(food: Food, preset: MealPresetItem) {
        self.init(food: food, quantity: preset.quantity, unit: preset.unit)
        optional = preset.optional
        locked = preset.locked
        adjustable = preset.adjustable
        minimumAmount = preset.minimumAmount
        maximumAmount = preset.maximumAmount
        stepAmount = preset.stepAmount
        adjustmentRole = preset.adjustmentRole
    }
}

struct MealComposerDraft: Identifiable, Hashable, Sendable {
    var id: UUID
    var localDate: String
    var mealSlot: String
    var displayName: String
    var finishedAt: Date
    /// Only when the person typed it.
    var startedAt: Date?
    var sourcePresetID: UUID?
    var sourcePlannedMealID: UUID?
    var replaceMealID: UUID?
    var loggedAs: String
    var items: [MealComposerItem]
    var saveOperationID: UUID = UUID()
    var expectedMealVersion: String?
    var expectedEntryIDs: [UUID]?

    /// Stable for retries of one save attempt, but renewed whenever the meal
    /// composer is opened again so a later edit is not mistaken for a replay.
    var clientIdempotencyKey: String {
        MealBlocks.storageKey("ios-meal-op-\(saveOperationID.uuidString.lowercased())", kind: mealSlot)
    }

    var totals: FoodNutrients {
        items.reduce(FoodNutrients(kcal: 0, proteinG: 0, carbsG: 0, fatG: 0)) { partial, item in
            let value = item.nutrients
            return FoodNutrients(
                kcal: partial.kcal + value.kcal,
                proteinG: partial.proteinG + value.proteinG,
                carbsG: partial.carbsG + value.carbsG,
                fatG: partial.fatG + value.fatG
            )
        }
    }
}

/// Values accepted by `logged_meals_logged_as_check` in production.
/// Older clients used `actual` for a newly composed meal; treating any legacy
/// or unknown value as `custom` keeps fresh, no-plan accounts compatible with
/// the shared web/native schema.
enum MealLogKind {
    static let acceptedValues = SupabaseEnumContract.values["logged_as"] ?? []
    private static let accepted = Set(acceptedValues)

    static func normalized(_ rawValue: String?) -> String {
        guard let rawValue else { return "custom" }
        let value = rawValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return accepted.contains(value) ? value : "custom"
    }
}

struct MealPresetRequest: Codable, Sendable {
    let id: UUID
    let name: String
    let mealSlot: String
    let sourcePlannedMealID: UUID?
    let archived: Bool

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(MealBlocks.storageSlot(mealSlot), forKey: .mealSlot)
        try values.encodeIfPresent(sourcePlannedMealID, forKey: .sourcePlannedMealID)
        try values.encode(archived, forKey: .archived)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, archived
        case mealSlot = "meal_slot"
        case sourcePlannedMealID = "source_planned_meal_id"
    }
}

struct MealPresetItemRequest: Codable, Sendable {
    let id: UUID
    let foodID: UUID
    let sortOrder: Int
    let quantity: Double
    let unit: String
    let optional: Bool
    let locked: Bool
    let adjustable: Bool
    let minimumAmount: Double?
    let maximumAmount: Double?
    let stepAmount: Double?
    let adjustmentRole: String

    enum CodingKeys: String, CodingKey {
        case id, quantity, unit, optional, locked, adjustable
        case foodID = "food_id"
        case sortOrder = "sort_order"
        case minimumAmount = "minimum_amount"
        case maximumAmount = "maximum_amount"
        case stepAmount = "step_amount"
        case adjustmentRole = "adjustment_role"
    }
}

struct MealPresetRPCPayload: Codable, Sendable {
    let pPreset: MealPresetRequest
    let pItems: [MealPresetItemRequest]
    let pExpectedVersion: Int

    enum CodingKeys: String, CodingKey {
        case pPreset = "p_preset"
        case pItems = "p_items"
        case pExpectedVersion = "p_expected_version"
    }
}

enum ActivityInputStyle: String, Codable, CaseIterable, Sendable {
    case count
    case duration
    case distance
    case steps
    case watchKcal = "watch_kcal"
}

struct ActivityType: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var category: String
    var name: String
    var icon: String
    var met: Double
    var inputStyle: ActivityInputStyle
    var defaultDurationMinutes: Int?
    var isTrainingLinked: Bool
    var notes: String
    var distanceFactor: Double?
    var supportsWatch: Bool

    enum CodingKeys: String, CodingKey {
        case id, category, name, icon, met, notes
        case inputStyle = "input_style"
        case defaultDurationMinutes = "default_duration_min"
        case isTrainingLinked = "is_training_linked"
        case distanceFactor = "distance_factor"
        case supportsWatch = "supports_watch"
    }
}

struct ActivityLog: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var date: String
    var typeID: String
    var quantity: Double
    var durationMinutes: Int?
    var distanceKM: Double?
    var watchKcal: Double?
    var computedKcal: Double
    var source: String
    var reconciled: Bool
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, date, quantity, source, reconciled
        case userID = "user_id"
        case typeID = "type_id"
        case durationMinutes = "duration_min"
        case distanceKM = "distance_km"
        case watchKcal = "watch_kcal"
        case computedKcal = "computed_kcal"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct RPGSnapshot: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let date: String
    var overall: Double
    var health: Double
    var joint: Double
    var flexibility: Double
    var endurance: Double
    var strength: Double
    var strengthUpper: Double
    var strengthLower: Double
    /// Computed on the device from the replay; the stored row keeps nine values, so it is never sent or read.
    var strengthCore: Double? = nil
    /// Core as shown: a row without its own value is from before the rules day, when Core is the mean of Upper and Lower.
    var shownCore: Double { strengthCore ?? (strengthUpper + strengthLower) / 2 }

    enum CodingKeys: String, CodingKey {
        case id, date, overall, health, joint, flexibility, endurance, strength
        case userID = "user_id"
        case strengthUpper = "strength_upper"
        case strengthLower = "strength_lower"
    }
}

struct HealthMetric: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let date: String
    var weightKG: Double?
    var vo2Max: Double?
    var restingHeartRate: Double?

    enum CodingKeys: String, CodingKey {
        case id, date
        case userID = "user_id"
        case weightKG = "weight_kg"
        case vo2Max = "vo2max"
        case restingHeartRate = "resting_hr"
    }
}

struct FitnessEvidenceRecord: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let metric: FitnessEvidenceMetric
    let value: Double
    let unit: String
    let source: FitnessEvidenceSource
    let `protocol`: String?
    let device: String?
    let measuredAt: String
    let importedAt: String
    let confidence: FitnessEvidenceConfidence
    let metadata: [String: JSONValue]
    let supersedesID: UUID?
    let clientIdempotencyKey: String

    enum CodingKeys: String, CodingKey {
        case id, metric, value, unit, source, `protocol`, device, confidence, metadata
        case userID = "user_id"
        case measuredAt = "measured_at"
        case importedAt = "imported_at"
        case supersedesID = "supersedes_id"
        case clientIdempotencyKey = "client_idempotency_key"
    }
}

struct ImportedActivity: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let date: String
    let kind: String
    let activity: String
    let durationMinutes: Int
    let source: String
    let healthKitWorkoutID: UUID?
    let startedAt: String?
    let endedAt: String?
    let workoutNameKey: String?
    let distanceKM: Double?
    let activeEnergyKcal: Double?
    let sourceBundleIdentifier: String?
    let activityTypeRaw: Int?
    let apexWorkoutSessionID: UUID?
    let hiddenAt: String?

    init(
        id: UUID,
        userID: UUID,
        date: String,
        kind: String,
        activity: String,
        durationMinutes: Int,
        source: String,
        healthKitWorkoutID: UUID? = nil,
        startedAt: String? = nil,
        endedAt: String? = nil,
        workoutNameKey: String? = nil,
        distanceKM: Double? = nil,
        activeEnergyKcal: Double? = nil,
        sourceBundleIdentifier: String? = nil,
        activityTypeRaw: Int? = nil,
        apexWorkoutSessionID: UUID? = nil,
        hiddenAt: String? = nil
    ) {
        self.id = id
        self.userID = userID
        self.date = date
        self.kind = kind
        self.activity = activity
        self.durationMinutes = durationMinutes
        self.source = source
        self.healthKitWorkoutID = healthKitWorkoutID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.workoutNameKey = workoutNameKey
        self.distanceKM = distanceKM
        self.activeEnergyKcal = activeEnergyKcal
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.activityTypeRaw = activityTypeRaw
        self.apexWorkoutSessionID = apexWorkoutSessionID
        self.hiddenAt = hiddenAt
    }

    func hidingFromAPEX(at timestamp: String) -> ImportedActivity {
        ImportedActivity(
            id: id,
            userID: userID,
            date: date,
            kind: kind,
            activity: activity,
            durationMinutes: durationMinutes,
            source: source,
            healthKitWorkoutID: healthKitWorkoutID,
            startedAt: startedAt,
            endedAt: endedAt,
            workoutNameKey: workoutNameKey,
            distanceKM: distanceKM,
            activeEnergyKcal: activeEnergyKcal,
            sourceBundleIdentifier: sourceBundleIdentifier,
            activityTypeRaw: activityTypeRaw,
            apexWorkoutSessionID: apexWorkoutSessionID,
            hiddenAt: timestamp
        )
    }

    func linkingToAPEXSession(_ sessionID: UUID?) -> ImportedActivity {
        ImportedActivity(
            id: id,
            userID: userID,
            date: date,
            kind: kind,
            activity: activity,
            durationMinutes: durationMinutes,
            source: source,
            healthKitWorkoutID: healthKitWorkoutID,
            startedAt: startedAt,
            endedAt: endedAt,
            workoutNameKey: workoutNameKey,
            distanceKM: distanceKM,
            activeEnergyKcal: activeEnergyKcal,
            sourceBundleIdentifier: sourceBundleIdentifier,
            activityTypeRaw: activityTypeRaw,
            apexWorkoutSessionID: sessionID,
            hiddenAt: hiddenAt
        )
    }

    var isVisibleInAPEX: Bool {
        hiddenAt == nil
    }

    enum CodingKeys: String, CodingKey {
        case id, date, kind, activity, source
        case userID = "user_id"
        case durationMinutes = "duration_min"
        case healthKitWorkoutID = "healthkit_workout_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case workoutNameKey = "workout_name_key"
        case distanceKM = "distance_km"
        case activeEnergyKcal = "active_energy_kcal"
        case sourceBundleIdentifier = "source_bundle_id"
        case activityTypeRaw = "activity_type_raw"
        case apexWorkoutSessionID = "apex_workout_session_id"
        case hiddenAt = "hidden_at"
    }
}

/// A recording freed from a workout that was deleted. Its link is written out though it is empty: the
/// server keeps a column a saved row leaves out, and the recording would stay tied to a workout that is gone.
struct UnlinkedImportedActivity: Encodable, Sendable {
    let activity: ImportedActivity

    func encode(to encoder: Encoder) throws {
        try activity.encode(to: encoder)
        var row = encoder.container(keyedBy: ImportedActivity.CodingKeys.self)
        try row.encodeNil(forKey: .apexWorkoutSessionID)
    }
}

struct ProgressPhoto: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let localDate: String
    let capturedAt: String
    let pose: String
    let storagePath: String
    let thumbnailPath: String
    let width: Int
    let height: Int
    let aspectRatio: Double
    let cropX: Double
    let cropY: Double
    let cropScale: Double
    let referencePhotoID: UUID?
    let weightKG: Double?
    let note: String
    let clientIdempotencyKey: String

    enum CodingKeys: String, CodingKey {
        case id, pose, width, height, note
        case userID = "user_id"
        case localDate = "local_date"
        case capturedAt = "captured_at"
        case storagePath = "storage_path"
        case thumbnailPath = "thumbnail_path"
        case aspectRatio = "aspect_ratio"
        case cropX = "crop_x"
        case cropY = "crop_y"
        case cropScale = "crop_scale"
        case referencePhotoID = "reference_photo_id"
        case weightKG = "weight_kg"
        case clientIdempotencyKey = "client_idempotency_key"
    }
}

struct OrbitRouteRecord: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var clientIdempotencyKey: String
    var name: String
    var note: String
    var points: [JSONValue]
    var distanceM: Int
    var elevationGainM: Int?
    var surface: String
    var terrain: String
    var shape: String
    var navigationComplexity: String
    var familiarityPercent: Double?
    var favourite: Bool
    var rating: Int?
    var missionTags: [String]
    var preferredSections: [String]
    var avoidedSections: [String]
    var provider: String
    var attribution: String
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, note, points, surface, terrain, shape, favourite, rating
        case userID = "user_id"
        case clientIdempotencyKey = "client_idempotency_key"
        case distanceM = "distance_m"
        case elevationGainM = "elevation_gain_m"
        case navigationComplexity = "navigation_complexity"
        case familiarityPercent = "familiarity_pct"
        case missionTags = "mission_tags"
        case preferredSections = "preferred_sections"
        case avoidedSections = "avoided_sections"
        case provider, attribution
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct OrbitRunRecord: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let clientIdempotencyKey: String
    let localDate: String
    let startedAt: String
    let endedAt: String
    let mission: String
    let routeID: UUID?
    let campaignSessionID: UUID?
    let shoeID: UUID?
    let samples: [JSONValue]
    let pauses: [JSONValue]
    let manualLapsM: [JSONValue]
    let metrics: [String: JSONValue]
    let checkIn: [String: JSONValue]
    let nutritionAdjustmentAppliedAt: String?
    let status: String
    let createdAt: String
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, mission, samples, metrics, status
        case userID = "user_id"
        case clientIdempotencyKey = "client_idempotency_key"
        case localDate = "local_date"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case routeID = "route_id"
        case campaignSessionID = "campaign_session_id"
        case shoeID = "shoe_id"
        case pauses
        case manualLapsM = "manual_laps_m"
        case checkIn = "check_in"
        case nutritionAdjustmentAppliedAt = "nutrition_adjustment_applied_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct OrbitShoe: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var name: String
    var brand: String
    var firstUseDate: String
    var preferredSurfaces: [String]
    var notes: String
    var archived: Bool
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, brand, notes, archived
        case userID = "user_id"
        case firstUseDate = "first_use_date"
        case preferredSurfaces = "preferred_surfaces"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct OrbitSegment: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let routeID: UUID
    var name: String
    var startDistanceM: Int
    var endDistanceM: Int
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, name
        case userID = "user_id"
        case routeID = "route_id"
        case startDistanceM = "start_distance_m"
        case endDistanceM = "end_distance_m"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct OrbitPoster: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let runID: UUID
    var style: String
    var privacyTrimM: Int
    var includeHeartRate: Bool
    var note: String
    var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, style, note
        case userID = "user_id"
        case runID = "run_id"
        case privacyTrimM = "privacy_trim_m"
        case includeHeartRate = "include_heart_rate"
        case createdAt = "created_at"
    }
}

struct OrbitInduction: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    var answers: [String: JSONValue]
    var currentStep: Int
    var completed: Bool
    var outcome: String?
    var outcomeReason: String
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, answers, completed, outcome
        case userID = "user_id"
        case currentStep = "current_step"
        case outcomeReason = "outcome_reason"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct OrbitCampaign: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let clientIdempotencyKey: String
    let inductionID: UUID
    var family: String
    var phase: String
    var outcome: String
    var status: String
    var raceName: String
    var raceDate: String
    var raceGoal: String
    var startedAt: String
    var planVersion: String
    var assignmentReason: String
    var timelineWarning: String
    var readiness: [JSONValue]
    var adaptations: [JSONValue]
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, family, phase, outcome, status, readiness, adaptations
        case userID = "user_id"
        case clientIdempotencyKey = "client_idempotency_key"
        case inductionID = "induction_id"
        case raceName = "race_name"
        case raceDate = "race_date"
        case raceGoal = "race_goal"
        case startedAt = "started_at"
        case planVersion = "plan_version"
        case assignmentReason = "assignment_reason"
        case timelineWarning = "timeline_warning"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct OrbitCampaignSession: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userID: UUID
    let campaignID: UUID
    var date: String
    var prescribedDate: String
    var phase: String
    var original: [String: JSONValue]
    var adapted: [String: JSONValue]
    var status: String
    var completionRunID: UUID?
    var adaptationReason: String
    var userOverride: Bool
    var createdAt: String
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, date, phase, original, adapted, status
        case userID = "user_id"
        case campaignID = "campaign_id"
        case prescribedDate = "prescribed_date"
        case completionRunID = "completion_run_id"
        case adaptationReason = "adaptation_reason"
        case userOverride = "user_override"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct DashboardData: Codable, Sendable {
    /// Account days use the same midnight as the web. Stored date-only keys remain calendar labels.
    var accountTimeZone: TimeZone {
        guard let profile, let settings, settings.userID == profile.userID,
              let name = settings.addons["time_zone"]?.stringValue,
              let zone = TimeZone(identifier: name) else { return .current }
        return zone
    }

    var accountCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = accountTimeZone
        return calendar
    }

    func companionDayClock(supportsAccountDay: Bool) -> CompanionDayClock {
        let usesAccountZone = supportsAccountDay && settings?.addons["time_zone"]?.stringValue != nil
        return CompanionDayClock(zoneID: usesAccountZone ? accountTimeZone.identifier : nil)
    }

    func accountDay(at instant: Date = .now) -> String {
        instant.formatted(Date.ISO8601FormatStyle(timeZone: accountTimeZone).year().month().day())
    }

    /// A date for pickers and day-based views using the device calendar. Never persist it as an actual instant.
    func accountCalendarDate(at instant: Date = .now) -> Date {
        ISO8601DateFormatter.apexDateOnly.date(from: accountDay(at: instant)) ?? instant
    }

    struct AccountCreation: Codable, Sendable {
        let userID: UUID
        let date: Date
    }
    var accountCreation: AccountCreation?

    /// The local day this person's account was made, the app's one answer to when they joined.
    /// Nil when the account is someone else's or the data predates the field.
    func joinDay(of ownerID: UUID) -> String? {
        accountCreation.flatMap { $0.userID == ownerID ? $0.date.apexDateKey : nil }
    }
    var profile: Profile?
    var settings: UserSettings?
    var meals: [Meal] = []
    var mealLogs: [MealLog] = []
    var supplements: [Supplement] = []
    var supplementLogs: [SupplementLog] = []
    var programs: [Program] = []
    var programDays: [ProgramDay] = []
    var exercises: [Exercise] = []
    var workoutSessions: [WorkoutSession] = []
    var workoutLogs: [WorkoutLog] = []
    // Optional keeps dashboards cached by older native builds decodable.
    var deloadMarks: [DeloadMark]? = []
    var activityTypes: [ActivityType] = []
    var activityLogs: [ActivityLog] = []
    var dailyLogs: [DailyLog] = []
    // Optional fields keep pre-ledger offline snapshots decodable.
    var hydrationEvents: [HydrationEvent]? = []
    var hydrationPresets: [HydrationPreset]? = []
    var hydrationPreferences: HydrationAccountPreferences? = nil
    /// The plan as this load found it. What waits to be sent is in `PlanRecord`; screens read `AppSession.mealPlan`.
    var foundMealPlan: FoundMealPlan? = nil
    var events: [EventRecord] = []
    var foods: [Food] = []
    var foodPreferences: [FoodPreference] = []
    var mealPresets: [MealPreset] = []
    var mealPresetItems: [MealPresetItem] = []
    var loggedMeals: [LoggedMeal] = []
    var loggedFoodEntries: [LoggedFoodEntry] = []
    var hasCompleteMealHistory: Bool?
    var snapshots: [RPGSnapshot] = []
    var healthMetrics: [HealthMetric] = []
    // Optional keeps dashboards cached before the evidence ledger decodable.
    var fitnessEvidence: [FitnessEvidenceRecord]? = []
    var importedActivities: [ImportedActivity] = []
    var progressPhotos: [ProgressPhoto] = []
    var orbitRoutes: [OrbitRouteRecord] = []
    var orbitRuns: [OrbitRunRecord] = []
    var orbitShoes: [OrbitShoe] = []
    var orbitSegments: [OrbitSegment] = []
    var orbitPosters: [OrbitPoster] = []
    var orbitInductions: [OrbitInduction] = []
    var orbitCampaigns: [OrbitCampaign] = []
    var orbitCampaignSessions: [OrbitCampaignSession] = []

    static let empty = DashboardData()
}
