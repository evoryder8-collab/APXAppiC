import Foundation

/// What the app knows and the plan must not ask. `PlanFacts.swift` reads it from the account.
struct PlanFacts: Equatable, Sendable {
    struct MealTime: Equatable, Sendable {
        let meal: String
        /// HH:MM
        let time: String
    }

    /// Something the person logged. Foods of the cookbook carry its keys, others any key of their own.
    struct Eaten: Equatable, Sendable {
        let day: String
        let meal: String?
        let sum: MealPlan.DayGoal
        let foods: [MealPlan.Portion]
    }

    var goal: MealPlan.DayGoal
    /// Days with a target of their own.
    var goals: [String: MealPlan.DayGoal] = [:]
    /// No day is planned under it: 1,200 kcal for women, 1,500 for everyone else.
    var lowest: Double
    /// The meals that are switched on.
    var meals: [MealTime]
    /// Day to the time a workout starts.
    var training: [String: String] = [:]
    /// The time now, when the first planned day is today.
    var now: String?
    /// Foods the person hid, by key or by their row on the server.
    var hidden: [String] = []
    /// What was logged, in any order.
    var eaten: [Eaten] = []

    var enabled: [String] { meals.map(\.meal) }
    var withoutTime: PlanFacts { var facts = self; facts.now = nil; return facts }

    /// Whether this meal is in the day already, with all of these foods.
    func hasEaten(_ foods: [MealPlan.Portion], _ day: String, _ meal: String) -> Bool {
        let keys = Set(foods.map(\.food))
        return !keys.isEmpty && eaten.contains { $0.day == day && $0.meal == meal && keys.isSubset(of: $0.foods.map(\.food)) }
    }
}

/// What one meal should bring. The same as src/lib/cookbook/goal.ts.
enum PlanGoal {
    typealias Goal = MealPlan.DayGoal

    /// One meal's part of the day. No plate carries more than half a day: someone who only plans dinner gets half, and the
    /// screen says that the rest of the day is theirs.
    static func mealShare(_ meal: String, _ enabled: [String]) -> Double {
        min(0.5, MealBlocks.guideShare(for: meal, among: enabled))
    }

    static func mealGoal(_ day: Goal, _ meal: String, _ enabled: [String]) -> Goal {
        let by = mealShare(meal, enabled)
        return Goal(kcal: day.kcal * by, protein: day.protein * by, carbs: day.carbs * by, fat: day.fat * by)
    }

    static func inTime(_ facts: PlanFacts) -> [PlanFacts.MealTime] {
        facts.meals.sorted {
            let (a, b) = (PlanNumbers.minuteOfDay($0.time), PlanNumbers.minuteOfDay($1.time))
            return a == b ? PlanNumbers.inOrder($0.meal, $1.meal) : a < b
        }
    }

    /// The last meal in the four hours before a workout and the first one in the four hours after it.
    static func aroundTraining(_ day: String, _ facts: PlanFacts) -> (before: String, after: String)? {
        guard let start = facts.training[day].map(PlanNumbers.minuteOfDay) else { return nil }
        let meals = inTime(facts).map { ($0.meal, at: PlanNumbers.minuteOfDay($0.time)) }
        guard let before = meals.last(where: { (start - 240...start).contains($0.at) }),
              let after = meals.first(where: { $0.at > start && $0.at <= start + 240 }) else { return nil }
        return (before.0, after.0)
    }

    static func dayGoal(_ day: String, _ facts: PlanFacts) -> Goal { facts.goals[day] ?? facts.goal }

    /// The goal of one meal on one day. Around a workout the carbs move to the meal before and the protein to the meal after,
    /// and fat, which sits heavy, leaves the meal before. The day stays the same.
    static func goalOf(_ day: String, _ meal: String, _ facts: PlanFacts) -> Goal {
        let goal = mealGoal(dayGoal(day, facts), meal, facts.enabled)
        guard let (before, after) = aroundTraining(day, facts), meal == before || meal == after else { return goal }
        let first = mealGoal(dayGoal(day, facts), before, facts.enabled), sign: Double = meal == before ? 1 : -1
        let carbs = goal.carbs + sign * first.carbs * 0.25
        let protein = goal.protein - sign * first.protein * 0.2
        let fat = goal.fat - sign * first.fat * 0.3
        let kcal = goal.kcal + 4 * (carbs - goal.carbs) + 4 * (protein - goal.protein) + 9 * (fat - goal.fat)
        return Goal(kcal: kcal, protein: protein, carbs: carbs, fat: fat)
    }

    /// On the first day a meal is over when it was logged or when its time passed more than two hours ago.
    static func stillToCome(_ day: String, _ meal: String, _ facts: PlanFacts) -> Bool {
        if facts.eaten.contains(where: { $0.day == day && $0.meal == meal }) { return false }
        guard let now = facts.now, let time = facts.meals.first(where: { $0.meal == meal })?.time else { return true }
        return PlanNumbers.minuteOfDay(time) >= PlanNumbers.minuteOfDay(now) - 120
    }
}
