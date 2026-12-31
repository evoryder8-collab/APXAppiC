import Foundation

/// What a plan does on the day itself. The same as src/lib/cookbook/day.ts.
enum PlanDay {
    private typealias Goal = MealPlan.DayGoal

    /// After a bigger or smaller meal the meals still to come share what is left. Protein stays and starch gives way first. No
    /// meal goes under 60 % of its goal and the day never under the lowest energy. The same meals always give the same plates.
    static func bend(_ plan: MealPlan, _ day: String, eaten: [PlanFacts.Eaten], _ facts: PlanFacts, _ book: Cookbook) -> MealPlan {
        let today = eaten.filter { $0.day == day }, before = plan.days[day] ?? [:]
        var now = facts
        now.eaten = facts.eaten.filter { $0.day != day } + today
        let left = PlanShopping.meals.compactMap { meal -> (meal: String, planned: MealPlan.Dish, goal: MealPlan.DayGoal)? in
            guard facts.enabled.contains(meal), let planned = before[meal], PlanGoal.stillToCome(day, meal, now) else { return nil }
            return (meal, planned, PlanGoal.goalOf(day, meal, facts))
        }
        if left.isEmpty { return plan }
        var overKcal = 0.0, overProtein = 0.0 // more than those meals should have been
        for each in today {
            overKcal += each.sum.kcal
            overProtein += each.sum.protein
        }
        for meal in facts.enabled where today.contains(where: { $0.meal == meal }) {
            let goal = PlanGoal.goalOf(day, meal, facts)
            overKcal -= goal.kcal
            overProtein -= goal.protein
        }
        let whole = PlanGoal.dayGoal(day, facts).kcal, bends = abs(overKcal) > whole * 0.05
        let sum = left.reduce(0) { $0 + $1.goal.kcal }, table = PlanTable(plan, now, book)
        func kcal(_ planned: MealPlan.Dish?) -> Double { planned.map { PlanPlate.totals($0.foods, book).kcal } ?? 0 }
        var next = before
        // A plate can land a little under what it aims at, so it aims higher until no meal is under 60 % and the day not under the floor.
        for by in [1, 1.05, 1.1, 1.15, 1.2, 1.3] {
            next = before
            for (meal, planned, goal) in left {
                let bent = planned.why?.contains { $0.kind == .biggerEarlier || $0.kind == .smallerEarlier } == true
                if bends {
                    let aim = max(goal.kcal * 0.6, goal.kcal - overKcal * goal.kcal / sum), more = max(0, -overProtein) * goal.kcal / sum
                    next[meal] = table.weighAgain(planned, lighterOnStarch(goal, aim * by, protein: goal.protein + more),
                                                  .init(kind: overKcal > 0 ? .biggerEarlier : .smallerEarlier))
                } else if bent {
                    next[meal] = table.weighAgain(planned, goal, nil)
                }
            }
            let rest = left.reduce(0) { $0 + kcal(next[$1.meal]) }
            if !bends || (left.allSatisfy { kcal(next[$0.meal]) >= $0.goal.kcal * 0.6 } && whole + overKcal - sum + rest >= min(facts.lowest, whole)) { break }
        }
        var bent = plan
        bent.days[day] = next
        return bent
    }

    private static func lighterOnStarch(_ goal: Goal, _ kcal: Double, protein wanted: Double) -> Goal {
        let protein = min(wanted, kcal * 0.45 / 4), size = kcal / goal.kcal
        if size >= 1 {
            let fat = goal.fat * size
            return Goal(kcal: kcal, protein: protein, carbs: max(0, (kcal - 4 * protein - 9 * fat) / 4), fat: fat)
        }
        let carbs = max(goal.carbs * 0.35, (kcal - 4 * protein - 9 * goal.fat) / 4)
        let fat = max(goal.fat * 0.4, min(goal.fat, (kcal - 4 * protein - 4 * carbs) / 9))
        return Goal(kcal: kcal, protein: protein, carbs: carbs, fat: fat)
    }

    /// A dish that could be served instead, weighed and ready for the plan.
    struct Offer: Equatable, Sendable {
        var planned: MealPlan.Dish
        let stop: Int
        let totals: PlanPlate.Totals
        let hit: PlanPlate.Hit
        /// Tools this kitchen lacks for it.
        var missing: [String]?
    }

    private static func offer(_ dish: Cookbook.Dish, _ goal: Goal, _ why: [MealPlan.Reason], _ table: PlanTable) -> Offer {
        let plate = table.serve(dish, goal), all = why + plate.learned.map { .init(kind: .yourHand, food: $0) }
        var planned = table.intoPlan(dish, plate, table.plan.answers.way, all)
        planned.mine = true
        return Offer(planned: planned, stop: dish.stop, totals: plate.totals, hit: plate.hit, missing: dish.missing)
    }

    /// Dishes to swap to, the best fit first: the person's own recipes and kitchens at this stop, and more kitchens when they are few.
    /// Those that lack a tool follow, the fewest missing first.
    static func alternatives(_ plan: MealPlan, _ day: String, _ meal: String, _ facts: PlanFacts, _ book: Cookbook, at: Int? = nil) -> [Offer] {
        let table = PlanTable(plan, facts, book), goal = PlanGoal.goalOf(day, meal, facts), kind = table.kind(of: meal)
        let now = plan.days[day]?[meal]?.dish, stop = at ?? now.flatMap(table.dish)?.stop ?? (kind == .main ? plan.answers.stop : 0)
        let fitting = table.listed.filter { PlanTable.suits($0, kind) && $0.id != now }
        var found = fitting.filter { $0.kitchen == "own" }
        let around = PlanTable.kitchensAround(plan.answers, book)
        for kitchens in [around.chosen, around.region, around.others] where found.count(where: { $0.lacks == 0 }) < 5 {
            let known = Set(found.map(\.id))
            found += fitting.filter { dish in dish.stop == stop && !known.contains(dish.id) && kitchens.contains { table.isOf(dish, $0) } }
        }
        return found.map { dish -> (offer: Offer, miss: Double) in
            let each = offer(dish, goal, [], table)
            return (each, PlanPlate.miss(each.totals, goal))
        }.sorted { a, b in
            let lacks = (a.offer.missing?.count ?? 0, b.offer.missing?.count ?? 0)
            if lacks.0 != lacks.1 { return lacks.0 < lacks.1 }
            if a.offer.hit != b.offer.hit { return a.offer.hit.rawValue < b.offer.hit.rawValue }
            return a.miss == b.miss ? PlanNumbers.inOrder(a.offer.planned.dish, b.offer.planned.dish) : a.miss < b.miss
        }.map(\.offer)
    }

    /// What the plate is built around, so that chicken stays chicken when the evening gets simpler.
    private static func hero(of foods: [MealPlan.Portion], _ book: Cookbook) -> (key: String, sort: String) {
        var hero = "", most = 0.0
        for each in foods {
            let protein = (book.foods[each.food]?.protein ?? 0) * each.grams
            if protein > most { (hero, most) = (each.food, protein) }
        }
        let food = book.foods[hero], sorts = ["beef", "pork", "red", "meat", "fish", "crustacean", "mollusc", "egg", "soy", "milk"]
        return (hero, sorts.first { food?.tags.contains($0) == true } ?? food?.kind.rawValue ?? "")
    }

    /// The nearest dish at another stop: the same kitchen and the same main protein if possible. Only this one meal changes.
    static func tonight(
        _ plan: MealPlan, _ day: String, _ meal: String, stop: Int, _ facts: PlanFacts, _ book: Cookbook,
        because: MealPlan.Reason = .init(kind: .tonightOnly)
    ) -> Offer? {
        let table = PlanTable(plan, facts, book), goal = PlanGoal.goalOf(day, meal, facts), kind = table.kind(of: meal)
        let now = plan.days[day]?[meal], hero = hero(of: now?.foods ?? [], book)
        let around = PlanTable.kitchensAround(plan.answers, book)
        let own = now.flatMap { table.dish($0.dish)?.kitchen }.flatMap { $0 == "own" ? nil : $0 }
        let home = around.chosen.first == "pure" ? "pure" : own ?? around.chosen.first ?? ""
        func away(_ each: Cookbook.Dish) -> Double {
            let (key, sort) = self.hero(of: each.foods, book)
            let kitchen: Double = table.isOf(each, home) ? 0 : around.chosen.contains { table.isOf(each, $0) } ? 1
                : around.region.contains(each.kitchen) ? 2 : around.others.contains(each.kitchen) ? 3 : 9
            let other: Double = key == hero.key ? 0 : sort == hero.sort ? 0.2 : 0.8
            return kitchen + other - (each.photo == nil ? 0 : 0.1)
        }
        let near = table.offered.compactMap { each -> (dish: Cookbook.Dish, far: Double)? in
            guard PlanTable.suits(each, kind), each.stop == stop, each.id != now?.dish else { return nil }
            let far = away(each)
            return far < 9 ? (each, far) : nil
        }.sorted { $0.far == $1.far ? PlanNumbers.inOrder($0.dish.id, $1.dish.id) : $0.far < $1.far }
        var best: Offer?, bestFar = Double.infinity
        for (dish, far) in near.prefix(16) {
            let next = offer(dish, goal, [because], table)
            let total = far + Double(next.hit.rawValue) * 0.5 + 0.2 * min(1, PlanPlate.miss(next.totals, goal))
            if total < bestFar { (best, bestFar) = (next, total) }
        }
        return best
    }

    /// A recommendation comes from the app, so it must not be what breaks one of these.
    private static let keep: Set<PlanLimits.Limit> = [.saltDay, .saltWeek, .freeSugar, .redMeat, .processedMeat, .sameDish]

    struct Recommended: Equatable, Sendable {
        /// The answers to "What do you feel like?" that have a dish for this person and this meal.
        let moods: [String]
        /// Its `stop` is another one when nothing is left at the stop of the plan, and the app says so.
        var pick: Offer?
    }

    /// "Recommend me": one dish at this stop from these kitchens. Open packs first, then what was not eaten for the longest time,
    /// then the best fit. `seen` are the dishes "Another one" already went past.
    static func recommend(
        _ plan: MealPlan, _ day: String, _ meal: String, mood: String?, seen: [String], _ facts: PlanFacts, _ book: Cookbook, boxes: Int = 0
    ) -> Recommended {
        let table = PlanTable(plan, facts, book), goal = PlanGoal.goalOf(day, meal, facts), kind = table.kind(of: meal)
        let chosen = PlanTable.kitchensAround(plan.answers, book).chosen, stop = kind == .main ? plan.answers.stop : 0
        let all = table.offered.filter { dish in PlanTable.suits(dish, kind) && chosen.contains { table.isOf(dish, $0) } }
            .map { (dish: $0, away: PlanPlate.miss(PlanPlate.servePlate($0, goal, way: .original, sides: [], book: book).totals, goal)) }
            .sorted { $0.away == $1.away ? PlanNumbers.inOrder($0.dish.id, $1.dish.id) : $0.away < $1.away }.map(\.dish)
        var plates: [String: Offer] = [:]
        func weigh(_ dish: Cookbook.Dish) -> Offer {
            if let known = plates[dish.id] { return known }
            let made = offer(dish, goal, [], table)
            plates[dish.id] = made
            return made
        }
        let moods = (kind == .main ? Cookbook.moods.main : Cookbook.moods.light).filter { mood in
            all.contains { $0.mood == mood && weigh($0).hit != .cannot }
        }

        let open = PlanShopping.openPacks(plan, day, book)
        func leftover(_ planned: MealPlan.Dish) -> PlanShopping.OpenPack? {
            for each in planned.foods where planned.sides?.contains(each.food) != true {
                guard var pack = open.first(where: { $0.food == each.food }), let whole = book.foods[each.food]?.pack?.grams else { continue }
                pack.grams = min(pack.grams, each.grams)
                if pack.grams >= whole * 0.2 { return pack }
            }
            return nil
        }
        var last: [String: Int] = [:] // days to the nearest time a dish is on the table
        for (other, meals) in plan.days {
            let away = abs(PlanNumbers.daysBetween(other, day))
            for each in PlanShopping.meals where !(other == day && each == meal) {
                if let dish = meals[each]?.dish { last[dish] = min(last[dish] ?? .max, away) }
            }
        }
        /// How many of those limits do not hold in the seven days around this one, or after the pot.
        func breaks(_ planned: MealPlan.Dish?) -> Int {
            var with = plan, planned = planned
            if boxes > 0 { planned?.box = .init(batch: "", id: "") }
            for i in 0..<max(1, boxes) { with.days[PlanNumbers.addDays(day, i), default: [:]][meal] = planned }
            return PlanLimits.brokenWeek(with, PlanNumbers.addDays(day, boxes > 0 ? 6 : 3), facts, book).filter { keep.contains($0.limit) }.count
        }
        struct Fitting { let id: String; let isForFew: Bool; let hasPhoto: Bool; let offer: Offer; let left: PlanShopping.OpenPack?; let last: Int; let miss: Double }
        let now = plan.days[day]?[meal]?.dish
        for at in (0...3).sorted(by: { (abs($0 - stop), $0) < (abs($1 - stop), $1) }) {
            let fitting = all.filter {
                $0.stop == at && $0.id != now && !seen.contains($0.id) && (mood == nil || $0.mood == mood) && weigh($0).hit != .cannot
            }.map { dish in
                let offer = weigh(dish)
                return Fitting(id: dish.id, isForFew: PlanEater.isForFew(dish, book), hasPhoto: dish.photo != nil, offer: offer, left: leftover(offer.planned),
                               last: last[dish.id] ?? .max, miss: PlanPlate.miss(offer.totals, goal))
            }.sorted { a, b in
                if a.isForFew != b.isForFew { return b.isForFew }
                if (a.left == nil) != (b.left == nil) { return a.left != nil }
                if a.last != b.last { return a.last > b.last }
                if a.hasPhoto != b.hasPhoto { return a.hasPhoto }
                if a.offer.hit != b.offer.hit { return a.offer.hit.rawValue < b.offer.hit.rawValue }
                return a.miss == b.miss ? PlanNumbers.inOrder(a.id, b.id) : a.miss < b.miss
            }
            guard let first = fitting.first else { continue }
            let before = breaks(nil), best = fitting.first { breaks($0.offer.planned) <= before } ?? first
            var pick = best.offer
            if let left = best.left {
                pick.planned.why = [.init(kind: .leftover, food: left.food, grams: left.grams, day: left.day)] + (pick.planned.why ?? [])
            }
            return Recommended(moods: moods, pick: pick)
        }
        return Recommended(moods: moods, pick: nil)
    }
}
