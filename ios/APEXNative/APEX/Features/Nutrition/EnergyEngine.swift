import Foundation

enum RestingEnergyProvenance: String, Equatable, Sendable {
    case indirectCalorimetry = "indirect_calorimetry"
    case legacyUserEntered = "legacy_user_entered"
    case bodyCompositionEstimate = "body_composition_estimate"
    case mifflinEstimate = "mifflin_estimate"
}

enum NutritionTargetProvenance: String, Equatable, Sendable {
    case calculatedEstimate = "calculated_estimate"
    case authoredProtocol = "authored_protocol"
}

enum NutritionReviewReason: String, Hashable, Sendable {
    case underNineteen = "under_nineteen"
    case invalidBirthdate = "invalid_birthdate"
    case implausibleDemographics = "implausible_demographics"
    case implausibleBMR = "implausible_bmr"
    case macroEnergyConflict = "macro_energy_conflict"
    case lowBodyWeight = "low_body_weight"
    case lowCalorieTarget = "low_calorie_target"
    case proteinLimit = "protein_limit"
    case dexaEstimatedBMRStored = "dexa_estimated_bmr_ignored"
    case legacyBMRNeedsReview = "legacy_bmr_needs_review"

    /// A limit that was used explains the number beside it. It is not a question about the person's details.
    static let explainedLimits: Set<Self> = [.lowCalorieTarget, .proteinLimit]

    var message: String {
        switch self {
        case .macroEnergyConflict: "The macro floors do not fit this calorie target."
        case .underNineteen: "This account is outside autonomous adult calorie guidance."
        case .invalidBirthdate: "The birthdate must be corrected before calorie guidance."
        case .implausibleDemographics: "Profile details are incomplete or outside the supported adult range."
        case .implausibleBMR: "The saved resting-energy value is outside the supported range."
        case .lowBodyWeight: "Your weight is low for your height. This target keeps your weight instead of lowering it."
        case .lowCalorieTarget: "This is the lowest we go for you, so your body still gets what it needs."
        case .proteinLimit: "Your protein stops at about a third of your calories, so there is room for vegetables, fruit and grains."
        case .dexaEstimatedBMRStored: "A DEXA-estimated BMR is saved as context; FITR MAX used the calculated resting-energy formula instead."
        case .legacyBMRNeedsReview: "Confirm that this earlier resting-energy value came from indirect calorimetry, or clear it to use the calculated formula."
        }
    }
}

struct NutritionTargets: Equatable, Sendable {
    let bmr: Int
    let tdee: Int
    let targetCalories: Int
    let proteinG: Int
    let fatG: Int
    let carbsG: Int
    let pal: Double
    /// The level that produced the target: the one the person chose.
    let level: ActivityLevel
    /// The level the day's estimate amounts to. Measured activity decides it when there is some.
    let estimatedLevel: ActivityLevel
    let restingEnergyProvenance: RestingEnergyProvenance
    let targetProvenance: NutritionTargetProvenance
    let reviewReasons: Set<NutritionReviewReason>

    var requiresReview: Bool { reviewReasons.isSubset(of: NutritionReviewReason.explainedLimits) == false }
    var isPublishable: Bool {
        let blockingReasons: Set<NutritionReviewReason> = targetProvenance == .authoredProtocol
            ? [.macroEnergyConflict]
            : [
            .underNineteen,
            .invalidBirthdate,
            .implausibleDemographics,
            .implausibleBMR,
            .macroEnergyConflict,
        ]
        return reviewReasons.isDisjoint(with: blockingReasons)
    }

    /// What belongs directly under the calorie number, on whichever card shows it.
    var calorieNotes: [NutritionReviewReason] {
        isPublishable ? [.lowBodyWeight, .lowCalorieTarget, .proteinLimit].filter(reviewReasons.contains) : []
    }

    init(
        bmr: Int,
        tdee: Int,
        targetCalories: Int,
        proteinG: Int,
        fatG: Int,
        carbsG: Int,
        pal: Double,
        level: ActivityLevel,
        estimatedLevel: ActivityLevel? = nil,
        restingEnergyProvenance: RestingEnergyProvenance = .mifflinEstimate,
        targetProvenance: NutritionTargetProvenance = .calculatedEstimate,
        reviewReasons: Set<NutritionReviewReason> = []
    ) {
        self.bmr = bmr
        self.tdee = tdee
        self.targetCalories = targetCalories
        self.proteinG = proteinG
        self.fatG = fatG
        self.carbsG = carbsG
        self.pal = pal
        self.level = level
        self.estimatedLevel = estimatedLevel ?? level
        self.restingEnergyProvenance = restingEnergyProvenance
        self.targetProvenance = targetProvenance
        self.reviewReasons = reviewReasons
    }
}

struct EnergyMacroTargets: Equatable, Sendable {
    let proteinG: Int
    let fatG: Int
    let carbsG: Int
    var requiresReview = false
    var proteinLimited = false
}

struct NutritionPlanContext: Equatable, Sendable {
    let trainingGoal: String
    let planWeeks: Int
}

struct NutritionGoalPreset: Equatable, Sendable {
    let goal: Goal
    let label: String
    let factor: Double
    let explanation: String
    let caution: String
    /// Why the factor is not the plan's own.
    var reasons: [NutritionReviewReason] = []

    /// What this preset does to energy, as the goal whose eating rules fit it.
    /// A fat-loss plan fills all three slots with deficits, so the slot a
    /// preset sits in says nothing about how it should be fed. Someone lifted to
    /// the lowest energy is not gaining on purpose, even when it is more than they burn.
    var energyGoal: Goal {
        factor < 1 ? .recomp : factor > 1 && reasons.contains(.lowCalorieTarget) == false ? .bulk : .maintain
    }

    /// The preset as someone who burns `burn` kcal a day may follow it. Nobody below a body mass index of 18.5 eats
    /// below what they burn: the preset then keeps their weight until it is back in range. Nobody is asked to eat less
    /// than 1,200 kcal (women) or 1,500, nor more than 20 % or 600 kcal below what they burn.
    /// Website twin: `allowedEnergy` in nutrition.ts.
    func applied(weightKG: Double, heightCM: Double, sex: String, burn: Double) -> NutritionGoalPreset {
        let metres = heightCM / 100
        var factor = self.factor
        var reasons: [NutritionReviewReason] = []
        if factor < 1, weightKG / (metres * metres) < 18.5 {
            factor = 1
            reasons.append(.lowBodyWeight)
        }
        let lowest = max(sex.lowercased() == "female" ? 1_200 : 1_500, burn * 0.8, burn - 600)
        if burn > 0, (burn * factor).rounded() < lowest.rounded() {
            factor = lowest / burn
            reasons.append(.lowCalorieTarget)
        }
        guard let first = reasons.first else { return self }
        return NutritionGoalPreset(
            goal: goal,
            label: label,
            factor: factor,
            explanation: first.message,
            caution: reasons.contains(.lowBodyWeight)
                ? "Wearable estimates are a starting point, not a metabolic measurement."
                : caution,
            reasons: reasons
        )
    }

    /// The preset as this account may follow it. An authored protocol keeps its own figures.
    func applied(to profile: Profile?, settings: UserSettings?) -> NutritionGoalPreset {
        guard let profile, EnergyEngine.usesPersonalProtocol(profile) == false else { return self }
        return applied(
            weightKG: profile.weightKG, heightCM: profile.heightCM, sex: profile.sex,
            burn: EnergyEngine.usualBurn(profile: profile, settings: settings)
        )
    }
}

enum NutritionGoalPolicy {
    static let allowedPlanWeeks: Set<Int> = [4, 8, 12, 26]

    static func normalizedTrainingGoal(_ rawValue: String?) -> String {
        let normalized = rawValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "muscle", "fat_loss", "strength", "endurance", "rebuild":
            return normalized ?? "rebuild"
        case "hypertrophy":
            return "muscle"
        case "general":
            return "rebuild"
        default:
            return "rebuild"
        }
    }

    static func normalizedPlanWeeks(_ value: Int?) -> Int {
        guard let value, allowedPlanWeeks.contains(value) else { return 12 }
        return value
    }

    static func normalizedContext(_ context: NutritionPlanContext?) -> NutritionPlanContext? {
        guard let context else { return nil }
        return NutritionPlanContext(
            trainingGoal: normalizedTrainingGoal(context.trainingGoal),
            planWeeks: normalizedPlanWeeks(context.planWeeks)
        )
    }

    static func context(from settings: UserSettings?) -> NutritionPlanContext? {
        guard let addons = settings?.addons,
              let induction = addons["training_induction"]?.objectValue
                ?? addons[TrainingInduction.baselineMarkerKey]?.objectValue,
              let trainingGoal = induction["goal"]?.stringValue else { return nil }
        return NutritionPlanContext(
            trainingGoal: normalizedTrainingGoal(trainingGoal),
            planWeeks: normalizedPlanWeeks(Int(induction["plan_weeks"]?.numberValue ?? 12))
        )
    }

    static func presets(context: NutritionPlanContext?) -> [NutritionGoalPreset] {
        guard let context = normalizedContext(context) else {
            return [
                preset(.recomp, "Lean recomp", 0.90, "A moderate deficit with extra protein support.", "Review recovery, hunger, and weight trend after two weeks."),
                preset(.maintain, "Maintain", 1, "Match estimated daily expenditure without targeting weight change.", "Wearable estimates are a starting point, not a metabolic measurement."),
                preset(.bulk, "Lean bulk", 1.05, "A controlled surplus to support training progression.", "Reduce the surplus if weight rises faster than intended."),
            ]
        }

        switch context.trainingGoal {
        case "muscle":
            return [
                preset(.recomp, "Lean recomp", 0.95, "Build skill and preserve muscle while trimming slowly.", "Choose Maintain if training performance or recovery declines."),
                preset(.maintain, "Maintain", 1, "Hold body weight while progressive training drives recomposition.", "Progress is slower, so judge the trend over several weeks."),
                preset(.bulk, "Lean bulk", 1.07, "Use a small surplus to support muscle gain and harder sessions.", "Review the two-week weight trend and reduce if gain is too fast."),
            ]
        case "fat_loss":
            let accelerated: Double = switch context.planWeeks {
            case 4: 0.80
            case 8: 0.82
            case 26: 0.86
            default: 0.84
            }
            let steady: Double = switch context.planWeeks {
            case 4: 0.86
            case 8: 0.87
            case 26: 0.89
            default: 0.88
            }
            return [
                preset(.recomp, "Accelerated cut", accelerated, "The largest bounded deficit for this plan horizon.", "Not the default. Stop and reassess if recovery, sleep, or performance falls."),
                preset(.maintain, "Steady cut", steady, "A repeatable deficit balanced against training and lean-mass retention.", "Best default; use measured trends instead of cutting harder too soon."),
                preset(.bulk, "Gentle cut", 0.93, "A smaller deficit with more room for training and appetite control.", "Loss is intentionally slower and depends on consistent weeks."),
            ]
        case "strength":
            return [
                preset(.recomp, "Strength recomp", 0.95, "A small deficit while strength skill remains the priority.", "Move to Strength base if load or recovery trends down."),
                preset(.maintain, "Strength base", 1, "Maintenance energy for repeatable heavy practice and recovery.", "The recommended starting point for most strength plans."),
                preset(.bulk, "Power surplus", 1.05, "A small surplus for higher volume and progressive loading.", "Review body-weight trend after two weeks; more is not automatically better."),
            ]
        case "endurance":
            return [
                preset(.recomp, "Light fuel", 0.96, "A slight deficit while protecting useful training fuel.", "Avoid on high-volume weeks if pace, mood, or recovery deteriorates."),
                preset(.maintain, "Balanced fuel", 1, "Match daily expenditure for consistent endurance work.", "The recommended base before adding fuel for longer sessions."),
                preset(.bulk, "High-volume fuel", 1.06, "Extra energy for long or dense training weeks.", "Use for real workload, then return to Balanced fuel as volume falls."),
            ]
        default:
            return [
                preset(.recomp, "Light balance", 0.95, "A small deficit while rebuilding a consistent routine.", "Choose Balanced fitness if hunger or recovery disrupts consistency."),
                preset(.maintain, "Balanced fitness", 1, "Maintenance fuel for broad fitness and repeatable sessions.", "The recommended start when body-weight change is not the main goal."),
                preset(.bulk, "Fuel progress", 1.04, "A small surplus for higher volume and easier recovery.", "Review body-weight trend after two weeks and adjust deliberately."),
            ]
        }
    }

    static func preset(for goal: Goal, context: NutritionPlanContext?) -> NutritionGoalPreset {
        presets(context: context).first { $0.goal == goal }
            ?? presets(context: nil).first { $0.goal == goal }
            ?? preset(.maintain, "Maintain", 1, "Match estimated daily expenditure without targeting weight change.", "Review the estimate against your weight trend.")
    }

    /// The eating rules the account's chosen preset really follows.
    static func energyGoal(for profile: Profile, settings: UserSettings?) -> Goal {
        preset(for: profile.goal, context: context(from: settings)).applied(to: profile, settings: settings).energyGoal
    }

    static func recommendedGoal(for trainingGoal: String) -> Goal {
        normalizedTrainingGoal(trainingGoal) == "muscle" ? .bulk : .maintain
    }

    private static func preset(
        _ goal: Goal,
        _ label: String,
        _ factor: Double,
        _ explanation: String,
        _ caution: String
    ) -> NutritionGoalPreset {
        NutritionGoalPreset(
            goal: goal,
            label: label,
            factor: factor,
            explanation: explanation,
            caution: caution
        )
    }
}

enum RestingEnergyPolicy {
    static let validRange = 800.0...4_000.0
    static let dexaReportEstimateSource = "dexa_report_estimate"

    static func validated(_ value: Double?) -> Double? {
        guard let value, value.isFinite, validRange.contains(value) else { return nil }
        return value.rounded()
    }

    /* The settings JSON is the compatible persistence boundary for this
       field. An explicit null means the user cleared it; only a missing key
       falls back to an older profile/cache value. */
    static func resolved(profile: Profile, settings: UserSettings?) -> Double? {
        if let settings,
           settings.userID == profile.userID,
           settings.addons.keys.contains("custom_bmr") {
            if settings.addons["custom_bmr_source"]?.stringValue == dexaReportEstimateSource {
                return nil
            }
            return validated(settings.addons["custom_bmr"]?.numberValue)
        }
        return validated(profile.customBMR)
    }

    static func provenance(profile: Profile, settings: UserSettings?) -> RestingEnergyProvenance? {
        if let settings,
           settings.userID == profile.userID,
           settings.addons.keys.contains("custom_bmr") {
            guard validated(settings.addons["custom_bmr"]?.numberValue) != nil else {
                return nil
            }
            switch settings.addons["custom_bmr_source"]?.stringValue {
            case RestingEnergyProvenance.indirectCalorimetry.rawValue:
                return .indirectCalorimetry
            case dexaReportEstimateSource:
                return nil
            default:
                return .legacyUserEntered
            }
        }
        return validated(profile.customBMR) == nil ? nil : .legacyUserEntered
    }

    static func reviewReasons(profile: Profile, settings: UserSettings?) -> Set<NutritionReviewReason> {
        if let settings,
           settings.userID == profile.userID,
           settings.addons.keys.contains("custom_bmr") {
            guard validated(settings.addons["custom_bmr"]?.numberValue) != nil else {
                return []
            }
            switch settings.addons["custom_bmr_source"]?.stringValue {
            case RestingEnergyProvenance.indirectCalorimetry.rawValue:
                return []
            case dexaReportEstimateSource:
                return [.dexaEstimatedBMRStored]
            default:
                return [.legacyBMRNeedsReview]
            }
        }
        return validated(profile.customBMR) == nil ? [] : [.legacyBMRNeedsReview]
    }

    static func storeDEXAReportEstimate(
        _ value: Double?,
        in addons: inout [String: JSONValue]
    ) {
        guard let value = validated(value) else { return }
        let existingIsIndirectMeasurement =
            addons["custom_bmr_source"]?.stringValue
                == RestingEnergyProvenance.indirectCalorimetry.rawValue
            && validated(addons["custom_bmr"]?.numberValue) != nil
        guard existingIsIndirectMeasurement == false else { return }
        addons["custom_bmr"] = .number(value)
        addons["custom_bmr_source"] = .string(dexaReportEstimateSource)
    }

    static func applied(to profile: Profile, settings: UserSettings?) -> Profile {
        var resolvedProfile = profile
        resolvedProfile.customBMR = resolved(profile: profile, settings: settings)
        return resolvedProfile
    }

    @discardableResult
    static func migrateLegacyProfileValue(
        in dashboard: inout DashboardData,
        ownerID: UUID,
        fallbackProfile: Profile? = nil
    ) -> UserSettings? {
        guard let profile = dashboard.profile,
              profile.userID == ownerID,
              var settings = dashboard.settings,
              settings.userID == ownerID,
              settings.addons.keys.contains("custom_bmr") == false
        else { return nil }
        let fallbackValue = fallbackProfile?.userID == ownerID
            ? fallbackProfile?.customBMR
            : nil
        guard let measured = validated(profile.customBMR) ?? validated(fallbackValue)
        else { return nil }
        settings.addons["custom_bmr"] = .number(measured)
        settings.addons["custom_bmr_source"] = .string(RestingEnergyProvenance.legacyUserEntered.rawValue)
        dashboard.settings = settings
        return settings
    }
}

enum EnergyEngine {
    static let calibrationLowerBound = 0.85
    static let calibrationUpperBound = 1.15
    static let calibrationLearningRate = 0.2

    static func bmr(for profile: Profile) -> Double {
        if let measured = profile.customBMR,
           measured.isFinite,
           (800...4_000).contains(measured) {
            return measured.rounded()
        }
        if ProfileIntegrityPolicy.isBodyFatEnergyEligible(profile),
           let bodyFatPercent = profile.bodyFatPercent {
            let leanMass = profile.weightKG * (1 - bodyFatPercent / 100)
            let estimate = 370 + 21.6 * leanMass
            return estimate.isFinite ? estimate : 0
        }

        let sexConstant = profile.sex.lowercased() == "female" ? -161.0 : 5.0
        let estimate = 10 * profile.weightKG
            + 6.25 * profile.heightCM
            - 5 * Double(profile.age)
            + sexConstant
        return estimate.isFinite ? estimate : 0
    }

    /// What this person burns on a usual day; 0 while the profile cannot say.
    static func usualBurn(profile: Profile, settings: UserSettings?) -> Double {
        let bmr = bmr(for: RestingEnergyPolicy.applied(to: profile, settings: settings))
        return RestingEnergyPolicy.validRange.contains(bmr) ? bmr * profile.activityLevel.multiplier : 0
    }

    static func restingEnergyProvenance(
        for profile: Profile,
        settings: UserSettings?
    ) -> RestingEnergyProvenance {
        if let provenance = RestingEnergyPolicy.provenance(profile: profile, settings: settings) {
            return provenance
        }
        return ProfileIntegrityPolicy.isBodyFatEnergyEligible(profile)
            ? .bodyCompositionEstimate
            : .mifflinEstimate
    }

    static func blockCalories(
        type: ActivityType,
        quantity: Double,
        durationMinutes: Int?,
        distanceKM: Double?,
        watchKcal: Double?,
        weightKG: Double
    ) -> Double {
        let discountedWatch = max(0, watchKcal ?? 0) * 0.8
        let primary: Double

        switch type.inputStyle {
        case .distance:
            primary = max(0, distanceKM ?? 0) * weightKG * (type.distanceFactor ?? 1)
        case .steps:
            primary = max(0, quantity) * 0.00055 * weightKG
        case .watchKcal:
            primary = discountedWatch
        case .count, .duration:
            let minutes = Double(durationMinutes ?? type.defaultDurationMinutes ?? 0)
            let totalMinutes = type.inputStyle == .count ? minutes * max(quantity, 0) : minutes
            primary = max(0, type.met - 1.2) * weightKG * totalMinutes / 60
        }

        if type.supportsWatch, discountedWatch > 0 {
            return max(primary, discountedWatch)
        }
        return primary
    }

    /* Whole-day wearable energy and the APEX activity blocks describe the same
       effort, so they are never added. The larger one is the day's figure: a
       Watch that was off for part of the day must not shrink what was logged. */
    static func activityEnergy(
        wearableActiveCalories: Int?,
        logs: [ActivityLog]
    ) -> Double {
        let logged = logs.reduce(0.0) { total, log in
            total + (log.computedKcal.isFinite ? max(0, log.computedKcal) : 0)
        }
        return max(Double(max(0, wearableActiveCalories ?? 0)), logged)
    }

    static func resolvedActiveCalories(
        wearableActiveCalories: Int?,
        logs: [ActivityLog]
    ) -> Int {
        let estimate = activityEnergy(wearableActiveCalories: wearableActiveCalories, logs: logs)
        guard estimate < Double(Int.max) else { return Int.max }
        return Int(estimate.rounded())
    }

    static func hasMeaningfulActivity(
        wearableActiveCalories: Int?,
        logs: [ActivityLog]
    ) -> Bool {
        if let wearableActiveCalories, wearableActiveCalories > 0 { return true }
        return logs.contains { $0.computedKcal.isFinite && $0.computedKcal > 0 }
    }

    static func targets(
        profile: Profile,
        logs: [ActivityLog],
        catalog: [ActivityType],
        planContext: NutritionPlanContext? = nil,
        settings: UserSettings? = nil,
        wearableActiveCalories: Int? = nil
    ) -> NutritionTargets {
        let resolvedProfile = RestingEnergyPolicy.applied(to: profile, settings: settings)
        let bmr = bmr(for: resolvedProfile)
        let restingEnergyProvenance = restingEnergyProvenance(for: profile, settings: settings)
        let restingEnergyReviewReasons = RestingEnergyPolicy.reviewReasons(
            profile: profile,
            settings: settings
        )
        var reviewReasons = profileAgeReviewReasons(resolvedProfile)
        reviewReasons.formUnion(restingEnergyReviewReasons)
        reviewReasons.formUnion(standardInputReviewReasons(resolvedProfile))
        if restingEnergyInputIsInvalid(profile: profile, settings: settings) {
            reviewReasons.insert(.implausibleBMR)
        }
        if RestingEnergyPolicy.validRange.contains(bmr) == false {
            reviewReasons.insert(.implausibleBMR)
        }
        if let personal = personalTargets(
            profile: resolvedProfile,
            bmr: bmr,
            restingEnergyProvenance: restingEnergyProvenance,
            reviewReasons: reviewReasons
        ) {
            return personal
        }
        if reviewReasons.isDisjoint(with: [
            .underNineteen,
            .invalidBirthdate,
            .implausibleDemographics,
            .implausibleBMR,
        ]) == false {
            return blockedTargets(
                bmr: bmr,
                restingEnergyProvenance: restingEnergyProvenance,
                reviewReasons: reviewReasons
            )
        }

        let precise = hasMeaningfulActivity(
            wearableActiveCalories: wearableActiveCalories,
            logs: logs
        )
        let tdee: Double
        if precise {
            let activityEnergy = activityEnergy(
                wearableActiveCalories: wearableActiveCalories,
                logs: logs
            )
            tdee = dayEstimate(
                bmr: bmr,
                calibrationK: resolvedProfile.calibrationK,
                activityEnergy: activityEnergy
            )
        } else {
            tdee = bmr * resolvedProfile.activityLevel.multiplier
        }

        let baselineTDEE = bmr * resolvedProfile.activityLevel.multiplier
        guard bmr.isFinite,
              tdee.isFinite,
              RestingEnergyPolicy.validRange.contains(bmr) else {
            reviewReasons.insert(.implausibleBMR)
            return blockedTargets(
                bmr: bmr,
                restingEnergyProvenance: restingEnergyProvenance,
                reviewReasons: reviewReasons
            )
        }
        let pal = tdee / bmr
        /* The target is the chosen level times the goal, so that level labels it. What was
           measured only describes the day's estimate, which carries its own level. */
        let estimatedLevel = precise ? Self.level(forPAL: pal) : resolvedProfile.activityLevel
        let level = resolvedProfile.activityLevel
        let preset = NutritionGoalPolicy.preset(
            for: resolvedProfile.goal,
            context: planContext
        ).applied(
            weightKG: resolvedProfile.weightKG, heightCM: resolvedProfile.heightCM,
            sex: resolvedProfile.sex, burn: baselineTDEE
        )
        if preset.reasons.contains(.lowBodyWeight) { reviewReasons.insert(.lowBodyWeight) }
        let rawTarget = baselineTDEE * preset.factor
        guard rawTarget.isFinite,
              rawTarget > 0,
              rawTarget <= Double(Int.max) else {
            reviewReasons.insert(.implausibleDemographics)
            return blockedTargets(
                bmr: bmr,
                restingEnergyProvenance: restingEnergyProvenance,
                reviewReasons: reviewReasons
            )
        }
        let roundedTarget = Int(rawTarget.rounded())
        let macros = macroTargets(
            weightKG: resolvedProfile.weightKG,
            level: resolvedProfile.activityLevel,
            goal: preset.energyGoal,
            targetCalories: roundedTarget
        )
        if macros.requiresReview {
            reviewReasons.insert(.macroEnergyConflict)
            return blockedTargets(
                bmr: bmr,
                tdee: tdee,
                targetCalories: roundedTarget,
                pal: pal,
                level: level,
                restingEnergyProvenance: restingEnergyProvenance,
                reviewReasons: reviewReasons
            )
        }
        if preset.reasons.contains(.lowCalorieTarget) { reviewReasons.insert(.lowCalorieTarget) }
        if macros.proteinLimited { reviewReasons.insert(.proteinLimit) }

        return NutritionTargets(
            bmr: Int(bmr.rounded()),
            tdee: Int(tdee.rounded()),
            targetCalories: roundedTarget,
            proteinG: macros.proteinG,
            fatG: macros.fatG,
            carbsG: macros.carbsG,
            pal: (pal * 100).rounded() / 100,
            level: level,
            estimatedLevel: estimatedLevel,
            restingEnergyProvenance: restingEnergyProvenance,
            targetProvenance: .calculatedEstimate,
            reviewReasons: reviewReasons
        )
    }

    /// A measured day's estimated expenditure: resting energy plus the calibrated activity energy.
    static func dayEstimate(bmr: Double, calibrationK: Double, activityEnergy: Double) -> Double {
        bmr * 1.2 + min(max(calibrationK, calibrationLowerBound), calibrationUpperBound) * activityEnergy
    }

    /// The level a day's measured activity amounts to for this person: the level of the estimate
    /// `targets` reports for that day. Nil without activity energy or a usable resting figure, and
    /// on an authored protocol, whose modes are chosen and not measured.
    static func estimatedLevel(
        profile: Profile,
        settings: UserSettings?,
        activityEnergy: Double
    ) -> ActivityLevel? {
        guard activityEnergy > 0, usesPersonalProtocol(profile) == false else { return nil }
        let bmr = bmr(for: RestingEnergyPolicy.applied(to: profile, settings: settings))
        guard bmr.isFinite, RestingEnergyPolicy.validRange.contains(bmr) else { return nil }
        return level(forPAL: dayEstimate(
            bmr: bmr, calibrationK: profile.calibrationK, activityEnergy: activityEnergy
        ) / bmr)
    }

    static func targetCalories(
        bmr: Double,
        tdee: Double,
        goal: Goal,
        planContext: NutritionPlanContext? = nil
    ) -> Int {
        let factor = NutritionGoalPolicy.preset(for: goal, context: planContext).factor
        let target = tdee * factor
        guard bmr.isFinite,
              tdee.isFinite,
              target.isFinite,
              RestingEnergyPolicy.validRange.contains(bmr),
              tdee > 0,
              target > 0,
              target <= Double(Int.max) else { return 0 }
        return Int(target.rounded())
    }

    static func usesPersonalProtocol(_ profile: Profile) -> Bool {
        guard let protocolID = ProfileIntegrityPolicy.authorizedProtocol(for: profile),
              let persona = personalPersona(for: protocolID)
        else { return false }
        return FitnessBrainTargets.personalProtocols[persona] != nil
    }

    private static func personalTargets(
        profile: Profile,
        bmr: Double,
        restingEnergyProvenance: RestingEnergyProvenance,
        reviewReasons: Set<NutritionReviewReason>
    ) -> NutritionTargets? {
        guard let protocolID = ProfileIntegrityPolicy.authorizedProtocol(for: profile),
              let persona = personalPersona(for: protocolID),
              let level = FBActivityLevel(rawValue: profile.activityLevel.rawValue),
              let goal = FBGoal(rawValue: profile.goal.rawValue),
              let personal = FitnessBrainTargets.personalProtocols[persona],
              let target = personal.calories[goal]?[level],
              let tdee = personal.calories[.maintain]?[level],
              let protein = personal.protein[goal],
              let fat = personal.fat[goal],
              [target, tdee, protein, fat].allSatisfy(\.isFinite),
              target > 0,
              tdee > 0,
              protein > 0,
              fat > 0
        else { return nil }
        let carbs = FitnessBrainTargets.carbohydrateGrams(
            kcal: target,
            proteinG: protein,
            fatG: fat
        )
        let targetSafeBMR = RestingEnergyPolicy.validated(bmr) ?? 0
        guard carbs.isFinite,
              carbs >= 0,
              protein * 4 + fat * 9 + carbs * 4 <= target else { return nil }
        return NutritionTargets(
            bmr: Int(targetSafeBMR),
            tdee: Int(tdee.rounded()),
            targetCalories: Int(target.rounded()),
            proteinG: Int(protein.rounded()),
            fatG: Int(fat.rounded()),
            carbsG: Int(carbs.rounded()),
            pal: targetSafeBMR > 0
                ? ((tdee / targetSafeBMR) * 100).rounded() / 100
                : 0,
            /* Bespoke tables are explicit whole-day modes. Their selected
               mode remains the label even when its quotient crosses a
               generic PAL threshold. */
            level: profile.activityLevel,
            restingEnergyProvenance: restingEnergyProvenance,
            targetProvenance: .authoredProtocol,
            reviewReasons: reviewReasons
        )
    }

    private static func personalPersona(
        for protocolID: ProfileIntegrityPolicy.ProtocolID
    ) -> FBPersona? {
        switch protocolID {
        case .constantineV85: .constantine
        case .juneV84: .june
        case .matthewV1, .iulianV2: nil
        }
    }

    /// Protein stops at 35 % of the energy. What it gives up goes to carbohydrate.
    static func macroTargets(
        weightKG: Double,
        level: ActivityLevel,
        goal: Goal,
        targetCalories: Int
    ) -> EnergyMacroTargets {
        guard weightKG.isFinite,
              (30...300).contains(weightKG),
              targetCalories > 0 else {
            return EnergyMacroTargets(
                proteinG: 0,
                fatG: 0,
                carbsG: 0,
                requiresReview: true
            )
        }
        let baseProtein: Double = switch level {
        case .sedentary: 1.6
        case .light: 1.75
        case .moderate: 1.9
        case .very: 2.0
        case .extra: 2.1
        }
        let goalProteinAdjustment: Double = switch goal {
        case .recomp: 0.2
        case .maintain: 0
        case .bulk: -0.1
        }
        let proteinPerKG = min(2.4, max(1.6, baseProtein + goalProteinAdjustment))
        let wantedProtein = Int((weightKG * proteinPerKG).rounded())
        let protein = max(1, min(wantedProtein, Int((Double(targetCalories) * 0.35 / 4).rounded())))

        let fatEnergyShare: Double = switch goal {
        case .recomp: 0.25
        case .maintain: 0.275
        case .bulk: 0.28
        }
        let fatFloorPerKG: Double = switch goal {
        case .recomp: 0.7
        case .maintain, .bulk: 0.8
        }
        let fatFromEnergy = Double(targetCalories) * fatEnergyShare / 9
        let fatFloor = weightKG * fatFloorPerKG
        let fat = max(1, Int(max(fatFloor, fatFromEnergy).rounded()))
        let requestedEnergy = protein * 4 + fat * 9
        if requestedEnergy > targetCalories {
            return EnergyMacroTargets(
                proteinG: 0,
                fatG: 0,
                carbsG: 0,
                requiresReview: true
            )
        }
        let carbohydrateEnergy = max(0, targetCalories - protein * 4 - fat * 9)
        let carbs = Int((Double(carbohydrateEnergy) / 4).rounded(.down))
        return EnergyMacroTargets(
            proteinG: protein,
            fatG: fat,
            carbsG: carbs,
            proteinLimited: protein < wantedProtein
        )
    }

    private static func profileAgeReviewReasons(_ profile: Profile) -> Set<NutritionReviewReason> {
        guard let age = FitnessBrainTargets.validAgeFrom(
            birthdate: profile.birthdate,
            asOf: Date().apexDateKey
        ) else {
            return [.invalidBirthdate]
        }
        if age < 19 { return [.underNineteen] }
        if age > 100 { return [.implausibleDemographics] }
        return []
    }

    private static func standardInputReviewReasons(
        _ profile: Profile
    ) -> Set<NutritionReviewReason> {
        guard profile.weightKG.isFinite,
              (30...300).contains(profile.weightKG),
              profile.heightCM.isFinite,
              (120...230).contains(profile.heightCM),
              ["male", "female"].contains(profile.sex.lowercased()) else {
            return [.implausibleDemographics]
        }
        return []
    }

    private static func restingEnergyInputIsInvalid(
        profile: Profile,
        settings: UserSettings?
    ) -> Bool {
        if let settings,
           settings.userID == profile.userID,
           let stored = settings.addons["custom_bmr"] {
            switch stored {
            case .null:
                return false
            case .number(let value):
                return RestingEnergyPolicy.validated(value) == nil
            default:
                return true
            }
        }
        guard let value = profile.customBMR else { return false }
        return RestingEnergyPolicy.validated(value) == nil
    }

    private static func blockedTargets(
        bmr: Double,
        tdee: Double = 0,
        targetCalories: Int = 0,
        pal: Double = 0,
        level: ActivityLevel = .sedentary,
        restingEnergyProvenance: RestingEnergyProvenance,
        reviewReasons: Set<NutritionReviewReason>
    ) -> NutritionTargets {
        func safeInt(_ value: Double) -> Int {
            guard value.isFinite,
                  value >= 0,
                  value <= Double(Int.max) else { return 0 }
            return Int(value.rounded())
        }
        return NutritionTargets(
            bmr: safeInt(bmr),
            tdee: safeInt(tdee),
            targetCalories: max(0, targetCalories),
            proteinG: 0,
            fatG: 0,
            carbsG: 0,
            pal: pal.isFinite ? max(0, pal) : 0,
            level: level,
            restingEnergyProvenance: restingEnergyProvenance,
            targetProvenance: .calculatedEstimate,
            reviewReasons: reviewReasons
        )
    }

    static func level(forPAL pal: Double) -> ActivityLevel {
        if pal < 1.40 { return .sedentary }
        if pal < 1.55 { return .light }
        if pal < 1.75 { return .moderate }
        if pal < 2.00 { return .very }
        return .extra
    }

    /// Returns a seven-sample exponential moving average. Missing days should
    /// be removed before calling this function rather than represented as zero.
    static func weightEMA(_ weights: [Double], period: Int = 7) -> [Double] {
        guard let first = weights.first else { return [] }
        let alpha = 2 / (Double(max(period, 1)) + 1)
        return weights.dropFirst().reduce(into: [first]) { values, weight in
            let previous = values.last ?? weight
            values.append(alpha * weight + (1 - alpha) * previous)
        }
    }

    /// Learns only a conservative correction to activity-block expenditure.
    /// Weight change is converted to a daily energy balance after smoothing.
    static func isWeeklyCalibrationDue(lastAppliedAt: String?, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return false }
        guard let lastAppliedAt else { return true }
        let formatter = ISO8601DateFormatter()
        let standard = formatter.date(from: lastAppliedAt)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let last = standard ?? formatter.date(from: lastAppliedAt),
              let elapsed = calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)
              ).day else { return false }
        return elapsed >= 7
    }

    struct WeeklyCalibration: Equatable, Sendable {
        let nextK: Double
        let observedTDEE: Double
        let predictedTDEE: Double
        let sampleDays: Int
    }

    /// The correction the last fortnight supports, or nil when it is not due or there is too
    /// little to learn from.
    static func weeklyCalibration(
        profile: Profile,
        data: DashboardData,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WeeklyCalibration? {
        /* Constantine and June use explicit, confirmation-only whole-day
           protocols. The generic activity coefficient must never drift their
           authored calorie tables in the background. */
        guard usesPersonalProtocol(profile) == false,
              isWeeklyCalibrationDue(lastAppliedAt: profile.calibrationHistory.last?.appliedAt, now: now, calendar: calendar)
        else { return nil }
        /* A day teaches something only when its diary is complete and a scale was read. A partly
           logged day reads as under-eating, and a profile weight copied onto the day reads as a
           weight that never moved. Today is still open, so the fortnight ends yesterday. */
        let today = now.apexDateKey
        let cutoff = calendar.date(byAdding: .day, value: -14, to: now)?.apexDateKey ?? today
        let weighed = Dictionary(
            Bodyweight.weighIns(ownerID: profile.userID, data: data).map { ($0.date, $0) },
            uniquingKeysWith: { _, later in later }
        )
        let samples = data.dailyLogs
            .filter { $0.userID == profile.userID && $0.date >= cutoff && $0.date < today }
            .sorted { $0.date < $1.date }
            .compactMap { log -> (date: String, kcal: Double, predicted: Double, kg: Double)? in
                guard let kcal = log.kcal, let predicted = log.estimatedTDEE, let weighIn = weighed[log.date],
                      !(weighIn.typed && Bodyweight.isProfileCopy(log, of: profile)),
                      NutritionReport.summarize(ownerID: profile.userID, data: data, dates: log.date...log.date)?.loggedDays == 1
                else { return nil }
                return (log.date, Double(kcal), Double(predicted), weighIn.kg)
            }
        guard samples.count >= 12,
              let firstDate = ISO8601DateFormatter.apexDateOnly.date(from: samples.first?.date ?? ""),
              let lastDate = ISO8601DateFormatter.apexDateOnly.date(from: samples.last?.date ?? "")
        else { return nil }

        let ema = weightEMA(samples.map(\.kg))
        guard let startWeight = ema.first, let endWeight = ema.last else { return nil }
        let elapsedDays = max(1, calendar.dateComponents([.day], from: firstDate, to: lastDate).day ?? 1)
        let meanIntake = samples.reduce(0) { $0 + $1.kcal } / Double(samples.count)
        let predicted = samples.reduce(0) { $0 + $1.predicted } / Double(samples.count)
        let next = calibratedK(
            currentK: profile.calibrationK,
            meanDailyIntake: meanIntake,
            predictedDailyTDEE: predicted,
            startingEMAWeight: startWeight,
            endingEMAWeight: endWeight,
            elapsedDays: elapsedDays
        )
        guard abs(next - profile.calibrationK) >= 0.001 else { return nil }
        let storedPerDay = (endWeight - startWeight) * 7_700 / Double(elapsedDays)
        return WeeklyCalibration(
            nextK: next,
            observedTDEE: meanIntake - storedPerDay,
            predictedTDEE: predicted,
            sampleDays: samples.count
        )
    }

    static func calibratedK(
        currentK: Double,
        meanDailyIntake: Double,
        predictedDailyTDEE: Double,
        startingEMAWeight: Double,
        endingEMAWeight: Double,
        elapsedDays: Int
    ) -> Double {
        guard predictedDailyTDEE > 0, elapsedDays > 0 else {
            return min(max(currentK, calibrationLowerBound), calibrationUpperBound)
        }
        let dailyStoredEnergy = (endingEMAWeight - startingEMAWeight) * 7_700 / Double(elapsedDays)
        let observedDailyTDEE = meanDailyIntake - dailyStoredEnergy
        let correction = calibrationLearningRate * (observedDailyTDEE - predictedDailyTDEE) / predictedDailyTDEE
        return min(max(currentK + correction, calibrationLowerBound), calibrationUpperBound)
    }
}

/// The account's weigh-ins and the one bodyweight they give. Every target reads it from here.
enum Bodyweight {
    struct WeighIn: Equatable, Sendable {
        let date: String
        let kg: Double
        /// The person's own entry, which outranks an Apple Health reading of the same day.
        let typed: Bool
    }

    /// Older builds copied the profile's weight onto a day when it was finalised or a run was
    /// saved. Such a row repeats the profile; no scale said it.
    static func isProfileCopy(_ log: DailyLog, of profile: Profile?) -> Bool {
        log.estimatedTDEE != nil && log.weightKG != nil && log.weightKG == profile?.weightKG
    }

    /// What a scale said, oldest first. Stored rows are reconciled here and never rewritten.
    static func weighIns(ownerID: UUID, data: DashboardData) -> [WeighIn] {
        func valid(_ date: String, _ kg: Double?) -> Double? {
            guard let kg, kg.isFinite, (10...500).contains(kg), FBDate.validDate(date) != nil else { return nil }
            return kg
        }
        var rows: [(weighIn: WeighIn, copy: Bool)] = []
        // Older builds saved the newest Health reading again on every later day. A repeated value is that one reading.
        var lastReading: Double?
        for row in data.healthMetrics.filter({ $0.userID == ownerID }).sorted(by: { $0.date < $1.date }) {
            guard let kg = valid(row.date, row.weightKG) else { continue }
            if kg != lastReading { rows.append((WeighIn(date: row.date, kg: kg, typed: false), false)) }
            lastReading = kg
        }
        let profile = data.profile?.userID == ownerID ? data.profile : nil
        for row in data.dailyLogs where row.userID == ownerID {
            guard let kg = valid(row.date, row.weightKG) else { continue }
            rows.append((WeighIn(date: row.date, kg: kg, typed: true), isProfileCopy(row, of: profile)))
        }
        rows.sort { ($0.weighIn.date, $0.weighIn.typed ? 1 : 0) < ($1.weighIn.date, $1.weighIn.typed ? 1 : 0) }
        /* A copy is dropped once anything newer is on record. The newest row stays: it may be the
           person confirming their weight in Settings, which writes the profile and the day together. */
        return rows.enumerated().compactMap { index, row in
            row.copy && index < rows.count - 1 ? nil : row.weighIn
        }
    }

    /// Rows before this day cannot be ordered against a weight typed in Settings, which older builds never dated.
    static let firstDatedDay = "2026-11-10"

    /// The newest usable weigh-in since `firstDatedDay` and on or before a day, else the profile's weight.
    static func current(profile: Profile, data: DashboardData, on day: String) -> Double {
        // The targets accept 30 to 300 kg, so a mistyped weigh-in outside that would block every one of them.
        weighIns(ownerID: profile.userID, data: data)
            .last { $0.date >= firstDatedDay && $0.date <= day && (30...300).contains($0.kg) }?.kg ?? profile.weightKG
    }
}

extension DashboardData {
    /// The profile carrying the account's one bodyweight in place of the weight it was set up with.
    func weighedProfile(on day: String? = nil) -> Profile? {
        guard var profile else { return nil }
        profile.weightKG = Bodyweight.current(profile: profile, data: self, on: day ?? accountDay())
        return profile
    }

    /// The goals the profile's owner had on earlier days, kept with their settings.
    var scoreGoalHistory: ScoreGoalHistory {
        ScoreGoalHistory(settings: settings?.userID == profile?.userID ? settings : nil)
    }

    /// The calories and macros a past day had when they have changed since. Today reads today's, whatever a clock
    /// set ahead once noted, as its water goal does.
    func pastTargets(on day: String, now: Date = .now) -> FBTargets? {
        day < now.apexDateKey ? scoreGoalHistory.earlierTargets(on: day) : nil
    }

    /// The targets a day is shown and judged against on the Nutrition and Simple screens and in its meal guides:
    /// today's, with the calories and macros the day had in their place when they have changed since, as in the report.
    /// What today's calorie number says about itself is then left out: it does not describe the number that day had.
    func nutritionTargets(on day: String) -> NutritionTargets? {
        guard let profile = weighedProfile() else { return nil }
        let today = EnergyEngine.targets(
            profile: profile,
            logs: activityLogs.filter { $0.userID == profile.userID && $0.date == day },
            catalog: activityTypes,
            planContext: NutritionGoalPolicy.context(from: settings),
            settings: settings,
            wearableActiveCalories: WearableActivityRecord.activeCalories(on: day, settings: settings, ownerID: profile.userID)
        )
        guard let had = pastTargets(on: day) else { return today }
        return NutritionTargets(
            bmr: today.bmr, tdee: today.tdee, targetCalories: Int(had.kcal.rounded()), proteinG: Int(had.proteinG.rounded()),
            fatG: Int(had.fatG.rounded()), carbsG: Int(had.carbsG.rounded()), pal: today.pal, level: today.level,
            estimatedLevel: today.estimatedLevel, restingEnergyProvenance: today.restingEnergyProvenance,
            targetProvenance: today.targetProvenance,
            reviewReasons: today.reviewReasons.subtracting(NutritionReviewReason.explainedLimits.union([.lowBodyWeight]))
        )
    }
}
