import Foundation

/// What the plan notices without asking. The same as src/lib/cookbook/learn.ts.
enum PlanLearn {
    private static let hand = 4, swaps = 2, habitDays = 5

    private static func inTime(_ history: [PlanFacts.Eaten]) -> [PlanFacts.Eaten] {
        history.sorted { $0.day == $1.day ? PlanNumbers.inOrder($0.meal ?? "", $1.meal ?? "") : PlanNumbers.inOrder($0.day, $1.day) }
    }

    /// The same food four times below or above the plan becomes the new amount. Food to how much of the plan the person takes.
    static func learnHand(_ history: [PlanFacts.Eaten], _ plan: MealPlan) -> [String: Double] {
        var takes: [String: Double] = [:], runs: [String: [Double]] = [:]
        for eaten in inTime(history) {
            guard let meal = eaten.meal, let planned = plan.days[eaten.day]?[meal] else { continue }
            for each in planned.foods {
                let food = each.food
                guard let grams = eaten.foods.first(where: { $0.food == food })?.grams, grams != 0, each.grams != 0,
                      planned.hand?.contains(food) != true else { continue }
                let ratio = grams / each.grams, run = runs[food] ?? [], less = ratio <= 0.9, more = ratio >= 1.1
                let same = less ? run.allSatisfy { $0 < 1 } : more && run.allSatisfy { $0 > 1 }
                let next = same ? run + [ratio] : less || more ? [ratio] : []
                if next.count == hand {
                    // The plan may already weigh with the hand it learned before.
                    let known = planned.why?.contains { $0.kind == .yourHand && $0.food == food } == true
                    let learned = known ? takes[food] ?? 1 : 1
                    takes[food] = PlanNumbers.clamp(learned * next.reduce(0, +) / Double(next.count), 0.5, 1.6)
                }
                runs[food] = next.count == hand ? [] : next
            }
        }
        return takes
    }

    private static func twice(_ names: [String?]) -> [String] {
        Dictionary(grouping: names.compactMap(\.self), by: \.self).filter { $0.value.count >= swaps && !$0.key.isEmpty }.keys
            .sorted(by: PlanNumbers.inOrder)
    }

    /// Foods that were swapped away twice, and dishes that were. They stop coming.
    static func learnSwaps(_ plan: MealPlan) -> (foods: [String], dishes: [String]) {
        (twice(plan.swaps.map(\.food)), twice(plan.swaps.map { ($0.food ?? "").isEmpty ? $0.dish : nil }))
    }

    /// The same foods in this meal five days running: the foods as they were eaten last. The plan leaves that meal alone.
    static func habit(_ history: [PlanFacts.Eaten], _ meal: String) -> [MealPlan.Portion]? {
        let meals = inTime(history.filter { $0.meal == meal && !$0.foods.isEmpty })
        guard let last = meals.last else { return nil }
        let next = PlanNumbers.addDays(last.day, 1), foods = Set(last.foods.map(\.food))
        guard !history.contains(where: { $0.day > next }) else { return nil }
        for ago in 1..<habitDays {
            let day = PlanNumbers.addDays(last.day, -ago)
            guard meals.contains(where: { $0.day == day && Set($0.foods.map(\.food)) == foods }) else { return nil }
        }
        return last.foods
    }
}
