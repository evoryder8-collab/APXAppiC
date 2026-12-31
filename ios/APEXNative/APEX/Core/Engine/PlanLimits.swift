import Foundation

/// The health limits of a plan, see "Engine" in docs/MEAL-PLAN.md. The same as src/lib/cookbook/limits.ts.
enum PlanLimits {
    static let kcalOff = 0.05, fibre = 25.0, greens = 400.0, saltDay = 6.0, saltWeek = 5.0, freeSugar = 0.1, mealProtein = 20.0
    static let saturated = 0.1, redMeat = 350.0, processedMeat = 100.0, sameDish = 3.0, sameBreakfast = 4.0

    /// What one plate adds to the limits. `greens` are vegetables and fruit, `red` is the cooked weight.
    struct Count: Equatable, Sendable {
        var kcal = 0.0, protein = 0.0, fibre = 0.0, salt = 0.0, saturated = 0.0, freeSugar = 0.0, greens = 0.0
        var red = 0.0, processed = 0.0, whole = 0.0, refined = 0.0, oily = 0.0, ultra = 0.0

        static func += (sum: inout Count, each: Count) {
            sum.kcal += each.kcal
            sum.protein += each.protein
            sum.fibre += each.fibre
            sum.salt += each.salt
            sum.saturated += each.saturated
            sum.freeSugar += each.freeSugar
            sum.greens += each.greens
            sum.red += each.red
            sum.processed += each.processed
            sum.whole += each.whole
            sum.refined += each.refined
            sum.oily += each.oily
            sum.ultra += each.ultra
        }
    }

    static func countPlate(_ foods: [MealPlan.Portion], _ book: Cookbook) -> Count {
        var sum = Count()
        for each in foods {
            guard let food = book.foods[each.food] else { continue }
            let grams = each.grams, kcal = food.kcal * grams / 100
            func has(_ tag: String) -> Bool { food.tags.contains(tag) }
            sum.kcal += kcal
            sum.protein += food.protein * grams / 100
            sum.fibre += food.fibre * grams / 100
            sum.salt += food.salt * grams / 100
            sum.saturated += (food.saturated ?? food.fat / 2) * grams / 100
            if has("sweet") { sum.freeSugar += (food.sugar ?? food.carbs) * grams / 100 }
            if has("veg") || has("fruit") { sum.greens += grams }
            if has("red") { sum.red += food.state == "raw" ? grams * (food.cooked ?? 0.7) : grams }
            if has("processed") { sum.processed += grams }
            if has("whole") {
                sum.whole += kcal
            } else if food.kind == .starch, has("gluten") || food.family == "rice" || food.family == "bread" {
                sum.refined += kcal
            }
            if has("oily") { sum.oily += grams }
            if has("ultra") { sum.ultra += kcal }
        }
        return sum
    }

    enum Limit: String, Sendable {
        case kcal, lowest, protein, fibre, greens, saltDay = "salt_day", freeSugar = "free_sugar", mealProtein = "meal_protein"
        case saltWeek = "salt_week", saturated, redMeat = "red_meat", processedMeat = "processed_meat", sameDish = "same_dish"
        case noDish = "no_dish"
        /// Not a health limit: the kitchen has too few dishes, so one comes back.
        case variety
    }

    /// What would make it work again, the most likely thing first. Leaving out less is never one of them.
    enum Help: String, Sendable {
        case goalTailored = "goal_tailored", anotherMeal = "another_meal", proteinPowder = "protein_powder"
        case anotherKitchen = "another_kitchen", cookMore = "cook_more", moreAppliances = "more_appliances", unhide
    }

    /// A limit the plan could not keep.
    struct GaveWay: Equatable, Sendable {
        let limit: Limit
        var day: String?
        var meal: String?
        let amount: Double
        let aim: Double
        var helps: [Help] = []
    }

    /// Main meals carry at least 20 g protein. Without a dinner the evening block is one.
    static func isMain(_ meal: String, _ enabled: [String]) -> Bool {
        meal != "snack" && (meal != "post_workout" || !enabled.contains("dinner"))
    }

    struct DayCount: Equatable, Sendable {
        struct Meal: Equatable, Sendable { let meal: String; let protein: Double }

        let day: String
        /// The part of the day the plan covers.
        var share = 0.0
        let goal: MealPlan.DayGoal
        var sum = Count()
        var meals: [Meal] = []
    }

    static func countDay(_ plan: MealPlan, _ day: String, _ facts: PlanFacts, _ book: Cookbook) -> DayCount {
        var all = DayCount(day: day, goal: PlanGoal.dayGoal(day, facts))
        for meal in PlanShopping.meals {
            guard let planned = plan.days[day]?[meal], facts.enabled.contains(meal) else { continue }
            let count = countPlate(planned.foods, book)
            all.sum += count
            all.share += PlanGoal.mealShare(meal, facts.enabled)
            all.meals.append(.init(meal: meal, protein: count.protein))
        }
        return all
    }

    /// The limits of one day, in proportion when the plan only covers a part of it.
    static func brokenDay(_ count: DayCount, _ facts: PlanFacts) -> [GaveWay] {
        let sum = count.sum, share = count.share, goal = count.goal
        guard !count.meals.isEmpty else { return [] }
        var broken: [GaveWay] = []
        func add(_ limit: Limit, _ amount: Double, _ aim: Double, _ meal: String? = nil) {
            broken.append(GaveWay(limit: limit, day: count.day, meal: meal, amount: amount, aim: aim))
        }
        let kcal = goal.kcal * share, lowest = min(facts.lowest, goal.kcal) * share
        if sum.kcal < lowest - 1e-6 { add(.lowest, sum.kcal, lowest) }
        else if abs(sum.kcal - kcal) > kcal * kcalOff + 1e-6 { add(.kcal, sum.kcal, kcal) }
        if sum.protein < goal.protein * share - 1e-6 { add(.protein, sum.protein, goal.protein * share) }
        for each in count.meals where isMain(each.meal, facts.enabled) && each.protein < mealProtein - 1e-6 {
            add(.mealProtein, each.protein, mealProtein, each.meal)
        }
        if sum.freeSugar * 4 > sum.kcal * freeSugar + 1e-6 { add(.freeSugar, sum.freeSugar, sum.kcal * freeSugar / 4) }
        if share < 0.5 { return broken } // one meal of a day says nothing about its fibre or salt
        if sum.fibre < fibre * share - 1e-6 { add(.fibre, sum.fibre, fibre * share) }
        if sum.greens < greens * share - 1e-6 { add(.greens, sum.greens, greens * share) }
        if sum.salt > saltDay * share + 1e-6 { add(.saltDay, sum.salt, saltDay * share) }
        return broken
    }

    /// What the person could change so that a limit holds again.
    static func helpsFor(_ limit: Limit, _ plan: MealPlan, _ facts: PlanFacts) -> [Help] {
        let answers = plan.answers, energy = limit == .kcal || limit == .lowest, protein = limit == .protein || limit == .mealProtein
        var helps: [Help] = []
        if answers.way == .original, energy || protein || limit == .fibre { helps.append(.goalTailored) }
        if energy, facts.meals.count < 4 { helps.append(.anotherMeal) }
        if protein { helps.append(.proteinPowder) }
        if answers.kitchens.count < 3 || answers.kitchens.first == "pure" { helps.append(.anotherKitchen) }
        if answers.stop < 3 { helps.append(.cookMore) }
        if answers.appliances.count < 4 { helps.append(.moreAppliances) }
        if !facts.hidden.isEmpty { helps.append(.unhide) }
        return helps
    }

    /// Every limit that does not hold in the seven days up to and including the last one.
    static func brokenWeek(_ plan: MealPlan, _ last: String, _ facts: PlanFacts, _ book: Cookbook) -> [GaveWay] {
        var days: [DayCount] = [], uses: [(dish: String, times: Double, light: Bool)] = []
        for ago in (0...6).reversed() {
            let day = PlanNumbers.addDays(last, -ago), count = countDay(plan, day, facts, book)
            guard !count.meals.isEmpty else { continue }
            days.append(count)
            for each in count.meals {
                // Five days from one pot are what the person wanted.
                guard let planned = plan.days[day]?[each.meal], planned.box == nil, case let dish = planned.dish else { continue }
                let light = each.meal == "breakfast" || !isMain(each.meal, facts.enabled)
                if let seen = uses.firstIndex(where: { $0.dish == dish }) {
                    uses[seen].times += 1
                    uses[seen].light = uses[seen].light && light
                } else {
                    uses.append((dish, 1, light))
                }
            }
        }
        var broken = days.flatMap { brokenDay($0, facts) }
        func total(_ part: KeyPath<Count, Double>) -> Double { days.reduce(0) { $0 + $1.sum[keyPath: part] } }
        func over(_ limit: Limit, _ amount: Double, _ aim: Double) {
            if amount > aim + 1e-6 { broken.append(GaveWay(limit: limit, amount: amount, aim: aim)) }
        }
        let share = days.reduce(0) { $0 + $1.share }
        if share >= 2 {
            over(.saltWeek, total(\.salt) / share, saltWeek)
            over(.saturated, total(\.saturated) * 9 / total(\.kcal), saturated)
        }
        over(.redMeat, total(\.red), redMeat)
        over(.processedMeat, total(\.processed), processedMeat)
        for use in uses { over(.sameDish, use.times, use.light ? sameBreakfast : sameDish) }
        return broken.map { each in
            var each = each
            each.helps = helpsFor(each.limit, plan, facts)
            return each
        }
    }
}
