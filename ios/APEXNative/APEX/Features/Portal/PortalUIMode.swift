import Foundation
import SwiftUI
import UIKit

enum PortalUIMode: String, CaseIterable, Identifiable, Sendable {
    case simple
    case advanced

    var id: String { rawValue }

    static func current(from settings: UserSettings?) -> PortalUIMode {
        settings?.addons["uiMode"]?.stringValue == PortalUIMode.simple.rawValue ? .simple : .advanced
    }
}

enum FitnessPlanPhase: String, CaseIterable, Equatable, Sendable {
    case transition
    case main
}

struct FitnessPlanDisclosureState: Equatable, Sendable {
    var expanded = false
    var showsIntroduction = false
    var presentedIntroductionPhases: [FitnessPlanPhase] = []
    var activeInfo: FitnessPlanPhase?

    mutating func toggle(introductionSeen: Bool) {
        guard !expanded else {
            self = FitnessPlanDisclosureState()
            return
        }

        expanded = true
        showsIntroduction = !introductionSeen
        presentedIntroductionPhases = []
        activeInfo = nil
    }

    mutating func recordIntroductionPresented(for phase: FitnessPlanPhase) -> Bool {
        guard expanded, showsIntroduction,
              !presentedIntroductionPhases.contains(phase) else { return false }

        let wasComplete = FitnessPlanPhase.allCases.allSatisfy(
            presentedIntroductionPhases.contains
        )
        presentedIntroductionPhases.append(phase)
        let isComplete = FitnessPlanPhase.allCases.allSatisfy(
            presentedIntroductionPhases.contains
        )
        return !wasComplete && isComplete
    }

    mutating func selectInfo(_ phase: FitnessPlanPhase?) {
        guard expanded, !showsIntroduction else {
            activeInfo = nil
            return
        }
        activeInfo = activeInfo == phase ? nil : phase
    }
}

enum SimpleHomeLogic {
    /// Minutes a set of exercises takes when followed without pauses: warm-up, work, rests and logging.
    static func estimatedMinutes(_ rows: [Exercise]) -> Int {
        var seconds = 60.0 // warm-up block
        for exercise in rows {
            let sets = Double(max(1, exercise.sets))
            let perRep = max(1.6, exercise.tempoUp + exercise.tempoDown + exercise.tempoPause + 0.4)
            let work: Double
            switch exercise.repUnit {
            case "seconds": work = Double((exercise.repMin + exercise.repMax) / 2)
            case "minutes": work = Double((exercise.repMin + exercise.repMax) / 2) * 60
            case "check": work = 30
            case "max": work = 12 * perRep
            default: work = Double(max(1, (exercise.repMin + exercise.repMax) / 2)) * perRep
            }
            seconds += sets * work
            seconds += Double(max(0, sets - 1)) * Double(exercise.restSeconds)
            seconds += 20 // logging
        }
        return max(1, Int((seconds / 60).rounded()))
    }

    /// Preview and player share the resolved prescription, including taper,
    /// induction and deload set changes. Never fall through to another day.
    static func sessionExercises(plan: PlannedDay, ownerID: UUID, programDayID: UUID) -> [Exercise] {
        guard plan.programDay?.id == programDayID, plan.programDay?.userID == ownerID else { return [] }
        return plan.exercises.compactMap { row in
            guard row.exercise.userID == ownerID, row.exercise.programDayID == programDayID else { return nil }
            var exercise = row.exercise
            exercise.sets = row.plannedSets
            return exercise
        }
    }

    struct DailyGuidedSession: Identifiable {
        let day: ProgramDay
        let completedSessionID: UUID?
        let resumeLite: Bool?
        var id: UUID { day.id }
        var statusLabel: String {
            completedSessionID != nil ? "Completed" : resumeLite != nil ? "Continue" : "Start"
        }
    }

    struct TrainingSchedule {
        let primary: String
        let hasPrimary: Bool
        let includeCustom: Bool
        let hasCustom: Bool
        var hasPrescription: Bool { hasPrimary || hasCustom }

        func plans(in data: DashboardData, on date: String, lite: Bool) -> [PlannedDay] {
            SimpleHomeLogic.workoutPlans(in: data, primarySlug: hasPrimary ? primary : nil, includeCustom: includeCustom,
                                         date: date, lite: lite)
        }
    }

    static func trainingSchedule(in data: DashboardData, on date: String, coachManaged: Bool,
                                 followsCoach: Bool, includeCustom: Bool) -> TrainingSchedule {
        let main = TrainingInduction.hasUsablePrescription(in: data, slug: "main")
        let transition = TrainingInduction.hasUsablePrescription(in: data, slug: "transition")
        let coach = followsCoach && TrainingInduction.hasUsablePrescription(in: data, slug: "coach")
        let induction = data.settings?.addons["training_induction"]?.objectValue != nil
        let currentMain = main && TrainingPlanEngine.isInsideInductionWindow(data, slug: "main", date: date)
        let currentTransition = transition && TrainingPlanEngine.isInsideInductionWindow(data, slug: "transition", date: date)
        let primary = guidedProgramSlug(persona: data.profile?.persona, mainIsUsable: main, transitionIsUsable: transition,
                                        coachManaged: coachManaged, coachIsUsable: coach,
                                        transitionInductionIsUsable: induction && currentTransition,
                                        mainInductionIsUsable: induction && currentMain)
        let hasPrimary = primary == "coach" ? coach : primary == "main" ? currentMain : currentTransition
        return TrainingSchedule(primary: primary, hasPrimary: hasPrimary, includeCustom: includeCustom,
                                hasCustom: includeCustom && TrainingInduction.hasUsablePrescription(in: data, slug: "custom"))
    }

    static func workoutPlans(in data: DashboardData, primarySlug: String?, includeCustom: Bool, date: String, lite: Bool) -> [PlannedDay] {
        let slugs = [primarySlug, includeCustom ? "custom" : nil].compactMap { $0 }
        let plans = slugs.flatMap { TrainingPlanEngine.programDays(data, slug: $0, date: date, lite: lite) }
        let trainable = plans.filter { !$0.exercises.isEmpty }
        return trainable.isEmpty ? plans : trainable
    }

    /// Plans must already be resolved through the active programme and calendar.
    static func dailyGuidedSessions(
        plans: [PlannedDay], sessions: [WorkoutSession], ownerID: UUID?, date: String,
        resumableModes: [UUID: Bool] = [:]
    ) -> [DailyGuidedSession] {
        guard let ownerID else { return [] }
        var seen = Set<UUID>()
        return plans.compactMap { plan in
            guard let day = plan.programDay, day.userID == ownerID, day.isActive,
                  !seen.contains(day.id),
                  plan.exercises.contains(where: { $0.exercise.userID == ownerID && $0.exercise.programDayID == day.id }) else { return nil }
            seen.insert(day.id)
            let completedID = completedSessionID(sessions: sessions, ownerID: ownerID, date: date, programDayID: day.id)
            return DailyGuidedSession(day: day, completedSessionID: completedID,
                                      resumeLite: completedID == nil ? resumableModes[day.id] : nil)
        }
    }

    static func guidedProgramSlug(
        persona: Persona?,
        mainIsUsable: Bool,
        transitionIsUsable: Bool,
        coachManaged: Bool = false,
        coachIsUsable: Bool = false,
        transitionInductionIsUsable: Bool = false,
        mainInductionIsUsable: Bool = false
    ) -> String {
        if coachManaged || coachIsUsable { return "coach" }
        let bespokeMain = persona == .constantine || persona == .june
        let fallback: String
        if bespokeMain && mainIsUsable { fallback = "main" }
        else if transitionIsUsable { fallback = "transition" }
        else if mainIsUsable { fallback = "main" }
        else { fallback = bespokeMain ? "main" : "transition" }
        if transitionInductionIsUsable { return "transition" }
        if mainInductionIsUsable { return "main" }
        return fallback
    }

    static func canPresentGuidedWorkout(
        slug: String,
        policy: CoachClientPolicy,
        capabilities: CoachAccountCapabilities
    ) -> Bool {
        let destination: PortalDestination
        switch slug {
        case "coach": destination = .coachWorkouts
        case "main": destination = .mainPhase
        case "transition": destination = .transition
        case "custom": destination = .customWorkouts
        default: return false
        }
        return policy.allows(destination, accountCapabilities: capabilities)
    }

    static func completion(completed: Int, total: Int) -> Int {
        guard total > 0 else { return 100 }
        return min(100, max(0, Int((Double(completed) / Double(total) * 100).rounded())))
    }

    static func isPrimaryDailySupplement(_ name: String) -> Bool {
        let normalized = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        return [
            "creatin", "kreatin", "protein", "whey", "casein", "cazein", "eiweiss",
            "โปรตีน", "ครีเอทีน", "プロテイン", "クレアチン",
        ].contains { normalized.contains($0) }
    }

    static func activityProgress(
        persona: Persona?,
        goal: Goal,
        steps: Int,
        activeCalories: Int,
        exerciseMinutes: Int
    ) -> Double {
        let june = persona == .june
        let moderateTarget = goal == .recomp
        let stepTarget = moderateTarget ? (june ? 7_000 : 7_500) : 4_000
        let calorieTarget = moderateTarget ? (june ? 350 : 500) : (june ? 180 : 250)
        let exerciseTarget = moderateTarget ? 25 : 10
        return max(
            boundedRatio(Double(steps), Double(stepTarget)) ?? 0,
            max(
                boundedRatio(Double(activeCalories), Double(calorieTarget)) ?? 0,
                boundedRatio(Double(exerciseMinutes), Double(exerciseTarget)) ?? 0
            )
        )
    }

    static func dailyProgress(
        completedMeals: Int,
        totalMeals: Int,
        consumedKcal: Double,
        targetKcal: Double,
        consumedProteinG: Double,
        targetProteinG: Double,
        consumedCarbsG: Double,
        targetCarbsG: Double,
        consumedFatG: Double,
        targetFatG: Double,
        waterL: Double,
        waterTargetL: Double,
        workoutScheduled: Bool,
        workoutCompleted: Bool,
        activityProgress: Double,
        supplements: [(name: String, taken: Bool)],
        goal: Goal
    ) -> Int {
        var pillars: [(progress: Double, weight: Double)] = []
        if let meals = boundedRatio(Double(completedMeals), Double(totalMeals)) {
            pillars.append((meals, 1))
        }

        let nutrition = [
            boundedRatio(consumedKcal, targetKcal),
            boundedRatio(consumedProteinG, targetProteinG),
            boundedRatio(consumedCarbsG, targetCarbsG),
            boundedRatio(consumedFatG, targetFatG),
        ].compactMap { $0 }
        if !nutrition.isEmpty {
            pillars.append((nutrition.reduce(0, +) / Double(nutrition.count), 1))
        }

        if let water = boundedRatio(waterL, waterTargetL * 0.9) {
            pillars.append((water, 1))
        }
        if workoutScheduled {
            pillars.append((workoutCompleted ? 1 : 0, 1))
        }
        pillars.append((min(max(activityProgress, 0), 1), goal == .recomp ? 2 : 1))

        let primarySupplements = supplements.filter { isPrimaryDailySupplement($0.name) }
        if !primarySupplements.isEmpty {
            let taken = primarySupplements.reduce(0) { $0 + ($1.taken ? 1 : 0) }
            pillars.append((Double(taken) / Double(primarySupplements.count), 1))
        }

        let totalWeight = pillars.reduce(0) { $0 + $1.weight }
        guard totalWeight > 0 else { return 0 }
        let progress = pillars.reduce(0) { $0 + $1.progress * $1.weight } / totalWeight
        return min(100, max(0, Int((progress * 100).rounded())))
    }

    private static func boundedRatio(_ value: Double, _ target: Double) -> Double? {
        guard target.isFinite, target > 0 else { return nil }
        return min(max(value.isFinite ? value / target : 0, 0), 1)
    }

    static func completedSessionID(
        sessions: [WorkoutSession],
        ownerID: UUID,
        date: String,
        programDayID: UUID
    ) -> UUID? {
        StrengthProgress.withoutReplays(sessions)
            .filter {
                $0.completed
                    && $0.userID == ownerID
                    && $0.date == date
                    && $0.programDayID == programDayID
                    && ManualWorkout.title(fromNotes: $0.notes) == nil
            }
            .max { left, right in
                let leftTime = left.completedAt ?? left.startedAt ?? ""
                let rightTime = right.completedAt ?? right.startedAt ?? ""
                if leftTime == rightTime {
                    return left.id.uuidString.lowercased() < right.id.uuidString.lowercased()
                }
                return leftTime < rightTime
            }?
            .id
    }
}

enum MorningCheckLogic {
    /// The weights every target accepts, so no weight field takes one that would later stop the calculation.
    static let weightLimitsKG = 30.0...300.0

    static func weightRefusal(_ unit: WeightUnit) -> String {
        unit == .pounds ? "Enter a weight between 67 and 661 lb." : "Enter a weight between 30 and 300 kg."
    }

    enum Field: Hashable { case sleep, recovery, weight }

    struct Entry: Equatable {
        var sleepScore: Double?
        var recoveryScore: Double?
        var weightKG: Double?
        /// The fields that still need an answer. What is valid beside them is saved.
        var refused: Set<Field> = []
    }

    static func entry(
        sleep: String,
        recovery: String,
        weight: String,
        source: String,
        weightUnit: WeightUnit,
        weightIsMeasured: Bool = false
    ) -> Entry {
        let needsRecovery = source == "other"
        let sleepText = trimmed(sleep)
        let recoveryText = needsRecovery ? trimmed(recovery) : ""
        let weightText = trimmed(weight)
        // With a weight from Apple Health the morning is complete, and an empty card may simply be closed.
        let nothingTyped = sleepText.isEmpty && recoveryText.isEmpty && weightText.isEmpty && !weightIsMeasured
        var entry = Entry()

        // A watch or app that gives a recovery score is only read with it, so the two scores are saved together.
        if nothingTyped || !sleepText.isEmpty || !recoveryText.isEmpty {
            entry.sleepScore = score(sleepText)
            if entry.sleepScore == nil { entry.refused.insert(.sleep) }
            if needsRecovery {
                entry.recoveryScore = score(recoveryText)
                if entry.recoveryScore == nil { entry.refused.insert(.recovery) }
            }
            if !entry.refused.isEmpty { (entry.sleepScore, entry.recoveryScore) = (nil, nil) }
        }

        if nothingTyped || !weightText.isEmpty {
            entry.weightKG = Double(typed: weightText)
                .map(weightUnit.kilograms(fromValue:))
                .flatMap { weightLimitsKG.contains($0) ? $0 : nil }
            if entry.weightKG == nil { entry.refused.insert(.weight) }
        }
        return entry
    }

    /// A stored weight as the weight fields show it, in the account's unit.
    static func weightText(kilograms: Double, unit: WeightUnit, locale: Locale) -> String {
        unit.value(fromKilograms: kilograms).formatted(.number.precision(.fractionLength(1)).locale(locale))
    }

    /// The weight a day has before the person types one.
    enum DayWeight: Equatable, Sendable {
        case typed(Double)
        /// Apple Health measured it on this day. It is shown and never stored as typed.
        case measured(Double)
        /// Nothing for this day yet. The last weight known is where typing can start.
        case last(Double)
    }

    static func weight(on day: String, data: DashboardData) -> DayWeight? {
        guard let ownerID = data.profile?.userID ?? data.settings?.userID else { return nil }
        if let typed = data.dailyLogs.last(where: { $0.userID == ownerID && $0.date == day })?.weightKG { return .typed(typed) }
        // Not from `Bodyweight.weighIns`, which reads the same weight on two mornings as one reading.
        if day >= Bodyweight.firstDatedDay,
           let measured = data.healthMetrics.last(where: { $0.userID == ownerID && $0.date == day })?.weightKG,
           weightLimitsKG.contains(measured) { return .measured(measured) }
        return data.profile.map { .last(Bodyweight.current(profile: $0, data: data, on: day)) }
    }

    /// One tap on minus or plus: from what stands in the field, or else from the last weight known.
    static func steppedWeight(_ typed: String, up: Bool, from kilograms: Double?, unit: WeightUnit, locale: Locale) -> String? {
        guard let current = Double(typed: trimmed(typed)) ?? kilograms.map(unit.value(fromKilograms:)) else { return nil }
        // Counted in tenths, or adding 0.1 again and again drifts.
        let tenths = (current * 10).rounded() + (up ? 1 : -1) * (unit == .pounds ? 2 : 1)
        let lowest = (unit.value(fromKilograms: weightLimitsKG.lowerBound) * 10).rounded(.up)
        let highest = (unit.value(fromKilograms: weightLimitsKG.upperBound) * 10).rounded(.down)
        return (min(max(tenths, lowest), highest) / 10).formatted(.number.precision(.fractionLength(1)).locale(locale))
    }

    struct WeightWrite: Codable, Sendable {
        let id: UUID
        let userID: UUID
        let date: String
        let weightKG: Double

        enum CodingKeys: String, CodingKey {
            case id, date
            case userID = "user_id"
            case weightKG = "weight_kg"
        }
    }

    static func applyingWeight(
        _ weightKG: Double,
        to existing: DailyLog?,
        userID: UUID,
        date: String,
        activityMode: String
    ) -> DailyLog {
        if var existing {
            existing.weightKG = weightKG
            return existing
        }
        return DailyLog(
            id: APEXStableID.scopedUUID(namespace: "daily-log", date: date, userID: userID),
            userID: userID,
            date: date,
            waterL: 0,
            activityMode: activityMode,
            weightKG: weightKG
        )
    }

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func score(_ value: String) -> Double? {
        Double(typed: value).flatMap { (0...100).contains($0) ? $0 : nil }
    }
}

struct PortalModeSwitcher: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared

    var body: some View {
        HStack(spacing: 3) {
            ForEach(PortalUIMode.allCases) { mode in
                Button {
                    guard session.interfaceMode != mode else { return }
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    session.setInterfaceMode(mode)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode == .simple ? "sparkle" : "slider.horizontal.3")
                            .font(.system(size: 9, weight: .bold))
                        Text(language.shortText(mode == .simple ? "Simple" : "Advanced").uppercased(with: language.language.locale))
                            .font(APEXFont.mono(9))
                            .tracking(0.7)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(session.interfaceMode == mode ? .white : APEXColor.secondaryInk)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .frame(minHeight: 38)
                    .background(
                        session.interfaceMode == mode ? APEXColor.ink : Color.clear,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(session.interfaceMode == mode ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.white.opacity(0.58), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.9)))
        .shadow(color: .black.opacity(0.05), radius: 9, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(language.text("Interface mode"))
    }
}


extension AppSession {
    func trainingSchedule(on date: String) -> SimpleHomeLogic.TrainingSchedule {
        let policy = coachClientPolicy
        return SimpleHomeLogic.trainingSchedule(in: data, on: date,
            coachManaged: coachContext.activelyCoached && !policy.canCreateCustomWorkouts,
            followsCoach: policy.canFollowCoachPlan, includeCustom: policy.canCreateCustomWorkouts)
    }

    /// Without a plan nobody can say which days are for training, so every day counts as one.
    func trains(on date: String) -> Bool {
        let schedule = trainingSchedule(on: date)
        return !schedule.hasPrescription || schedule.plans(in: data, on: date, lite: false).contains { !$0.exercises.isEmpty }
    }

    /// The day's meals as the plan divides its targets.
    func plannedMeals(on date: String) -> [AdaptiveMeal] {
        guard let targets = data.nutritionTargets(on: date) else { return [] }
        return AdaptiveMealPlanEngine.build(meals: data.meals.sorted { $0.sortOrder < $1.sortOrder }, targets: targets,
                                            dayLabel: targets.level.title)
    }

    func dailyTrainingSessions(on date: String) -> [SimpleHomeLogic.DailyGuidedSession] {
        let schedule = trainingSchedule(on: date)
        guard schedule.hasPrescription, let ownerID = data.profile?.userID else { return [] }
        let plans = schedule.plans(in: data, on: date, lite: false)
        var resumableModes: [UUID: Bool] = [:]
        for plan in plans {
            guard let day = plan.programDay else { continue }
            for lite in [false, true] {
                let exercises = workoutExercises(for: day.id, lite: lite, on: date)
                if let draft = PlayerTimeline.DraftStore.load(userID: ownerID, dayID: day.id, date: performedDay(for: date),
                                                             lite: lite, exerciseIDs: exercises.map(\.id)),
                   ["warmup", "active", "sideSwitch", "rest", "review", "complete"].contains(draft.phase),
                   exercises.indices.contains(draft.currentIndex), draft.currentSet >= 1,
                   draft.currentSet <= max(1, exercises[draft.currentIndex].sets) {
                    resumableModes[day.id] = lite
                    break
                }
            }
        }
        return SimpleHomeLogic.dailyGuidedSessions(plans: plans, sessions: data.workoutSessions,
                                                  ownerID: ownerID, date: date, resumableModes: resumableModes)
    }

    /// The day a workout started from the page of `date` is saved under: today, even from tomorrow's page.
    func performedDay(for date: String) -> String { min(date, data.accountDay()) }

    func workoutExercises(for dayID: UUID, lite: Bool, on date: String) -> [Exercise] {
        guard let ownerID = data.profile?.userID,
              let day = data.programDays.first(where: { $0.id == dayID && $0.userID == ownerID }),
              let slug = data.programs.first(where: { $0.id == day.programID && $0.userID == ownerID })?.slug else { return [] }
        let plan = TrainingPlanEngine.plan(data, slug: slug, date: date, lite: lite, programDayID: dayID)
        return SimpleHomeLogic.sessionExercises(plan: plan, ownerID: ownerID, programDayID: dayID)
    }
}
