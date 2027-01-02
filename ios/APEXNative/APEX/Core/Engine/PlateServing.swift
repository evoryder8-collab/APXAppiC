import Foundation

/// A dish as it stands on the plate: weighed, and with what a hand changed on it. The same as src/lib/cookbook/serving.ts.
struct PlateServing: Sendable {
    /// One pot for two, in the shares they take from it.
    struct Pot: Equatable, Sendable {
        let mine: [MealPlan.Portion]
        let theirs: [MealPlan.Portion]
    }

    let dish: Cookbook.Dish
    /// The cookbook, and the foods a search or a scan added to it.
    let book: Cookbook
    let goal: MealPlan.DayGoal
    /// The way it goes into a plan, with everything a hand and the app changed on it. The whole pot when it is for two: `goal` and
    /// `totals` then belong to the person themselves.
    let planned: MealPlan.Dish
    let totals: PlanPlate.Totals
    let hit: PlanPlate.Hit
    var pot: Pot?
}

extension PlateServing {
    init(_ dish: Cookbook.Dish, _ planned: MealPlan.Dish, _ goal: MealPlan.DayGoal, _ book: Cookbook) {
        let sum = PlanPlate.totals(planned.foods, book)
        self.init(dish: dish, book: book, goal: goal, planned: planned, totals: sum, hit: PlanPlate.verdict(sum, goal))
    }

    var way: MealPlan.Way { planned.way }
    var foods: [MealPlan.Portion] { planned.foods }
    var sides: [String] { planned.sides ?? [] }
    /// Foods whose grams the person set. One that is missing from `foods` was taken off.
    var hand: [String] { planned.hand ?? [] }
    /// What the person themselves eats and logs.
    var mine: [MealPlan.Portion] { pot?.mine ?? foods }

    func grams(_ key: String) -> Double? { foods.first { $0.food == key }?.grams }

    /// Why this food is here, or why it has these grams.
    func why(_ key: String) -> MealPlan.Reason? {
        planned.why?.first { [.plainChicken, .yourHand].contains($0.kind) && $0.food == key }
    }

    /// Whether the note of the recipe still speaks of what is here. Many a note is about the bought chicken, and that may have been replaced.
    /// Or about the oven, and another tool stands in for it.
    func isAsWritten(_ book: Cookbook) -> Bool {
        if let note = dish.note?.lowercased(), dish.madeWith?.keys.contains(where: note.contains) == true { return false }
        let recipe = book.findDish(dish.id)?.foods ?? []
        return recipe.allSatisfy { book.foods[$0.food]?.kind != .protein || grams($0.food) != nil }
    }

    /// The way it goes into the plan when the person takes it for one meal. "Only for tonight" would be wrong under Thursday's lunch.
    func chosen(isTonight: Bool = true) -> MealPlan.Dish {
        var next = planned
        (next.from, next.box, next.mine) = (nil, nil, true)
        let why = (isTonight ? [.init(kind: .tonightOnly)] : []) + (planned.why ?? []).filter { [.plainChicken, .yourHand, .lessSalt].contains($0.kind) }
        next.why = why.isEmpty ? nil : why
        return next
    }

    /// Whether the plan can hold it. It keeps to the foods of `book`, so that another device can weigh every meal.
    func isPlannable(_ book: Cookbook) -> Bool {
        (foods.map(\.food) + hand + (planned.instead ?? [:]).values).allSatisfy { book.foods[$0] != nil }
    }

    // MARK: - Changing it

    /// One step more or less of one food. Nothing else moves until "Fit the rest". Nil when there is no step left.
    func setByHand(_ key: String, by direction: Double) -> PlateServing? {
        guard let food = book.foods[key], let was = grams(key) else { return nil }
        let step = food.whole == true && was >= (food.unitGrams ?? .infinity) * 0.7 ? food.unitGrams ?? food.step : food.step
        let grams = min(food.max, max(step, PlanNumbers.round(was / step + direction) * step))
        if grams == was { return nil }
        var next = planned
        next.foods = foods.map { $0.food == key ? .init(key, grams) : $0 }
        if !hand.contains(key) { next.hand = hand + [key] }
        next.why?.removeAll { $0.kind == .yourHand && $0.food == key }
        if next.why?.isEmpty == true { next.why = nil }
        return PlateServing(dish, next, goal, book)
    }

    /// "Fit the rest", and the same dish worked out the other way. What the person set stays.
    func fitAgain(_ table: PlanTable, way: MealPlan.Way = .tailored) -> PlateServing {
        var next = planned
        next.way = way
        return PlateServing(dish, table.knowing(book).weighAgain(next, goal, nil), goal, book)
    }

    /// "I don't have this", and nothing takes its place.
    func leaveOut(_ key: String, _ table: PlanTable) -> PlateServing {
        PlateServing(dish, table.knowing(book).takeOff(planned, key, goal), goal, book)
    }

    /// `label` is for a food from the search or a scan, which the cookbook does not have.
    func takeInstead(_ other: String, label: PlanPlate.OtherFood? = nil, for key: String, _ table: PlanTable) -> PlateServing {
        let book = PlanPlate.replaceFood(dish, key, with: other, label: label, book: book).book
        return PlateServing(dish, table.knowing(book).putInstead(planned, key, other, goal), goal, book)
    }
}

extension PlanTable {
    struct Shown: Sendable {
        let dish: Cookbook.Dish
        /// Not from the first kitchen, because that one has nothing here.
        var from: String?
    }

    /// What keeps someone from cooking it now: a missing tool, or else hours of waiting. Only a breakfast may stand overnight.
    private static func hurdle(_ dish: Cookbook.Dish) -> Double { Double(dish.lacks) + (dish.wait >= 300 && dish.meal != "breakfast" ? 0.5 : 0) }

    /// The dish of this stop, and a kitchen keeps to its own: what the tools at home can cook, then what lacks one, then the nearest
    /// stop with a dish for this person. Only when the chosen kitchens have nothing at all for them does another one stand in. The main
    /// dinner of a stop comes first, then its second one for those who cannot eat that, then any other dish with a photo, then the rest.
    func dishAt(_ stop: Int, _ day: String, _ meal: String) -> Shown? {
        let goal = PlanGoal.goalOf(day, meal, facts), kind = kind(of: meal), around = Self.kitchensAround(plan.answers, book)
        let all = listed.filter { Self.suits($0, kind) }, stops = (0...3).sorted { (abs($0 - stop), $0) < (abs($1 - stop), $1) }
        for near in [around.chosen.map { [$0] }, [around.region], [around.others]] {
            for at in stops {
                for kitchens in near {
                    let here = all.filter { dish in dish.stop == at && kitchens.contains { isOf(dish, $0) } }, fewest = here.map(Self.hurdle).min()
                    let ranks = Dictionary(grouping: here.filter { Self.hurdle($0) == fewest }) { dish in
                        // Pure takes dishes from every kitchen, but only its own dinners stand for it.
                        let main = kitchens.contains(dish.kitchen) ? "\(dish.kitchen)-\(at)" : ""
                        return dish.photo.map { $0 == main ? 0 : $0 == main + "v" ? 1 : 2 } ?? 3
                    }
                    guard let first = ranks.min(by: { $0.key < $1.key })?.value, let dish = first.count == 1 ? first[0] : best(of: first, goal) else { continue }
                    return Shown(dish: dish, from: kitchens.first == around.chosen.first ? nil : dish.kitchen)
                }
            }
        }
        return nil
    }

    /// The library: every dish of the chosen kitchens for this meal, the simplest stop first. Inside a stop what the tools at home can
    /// cook comes first, then what is made for this very meal, because lunch and dinner share their dishes.
    func allFor(_ meal: String) -> [Cookbook.Dish] {
        let chosen = Self.kitchensAround(plan.answers, book).chosen, kind = kind(of: meal)
        return listed.filter { dish in dish.kitchen != "own" && Self.suits(dish, kind) && chosen.contains { isOf(dish, $0) } }.sorted { a, b in
            a.stop != b.stop ? a.stop < b.stop : Self.hurdle(a) != Self.hurdle(b) ? Self.hurdle(a) < Self.hurdle(b) : (a.meal == meal) != (b.meal == meal) ? a.meal == meal
                : a.score != b.score ? a.score > b.score : PlanNumbers.inOrder(a.id, b.id)
        }
    }

    /// The best fit of a few likely ones. Weighing takes some milliseconds a dish, so the plain recipe sorts them first.
    private func best(of dishes: [Cookbook.Dish], _ goal: MealPlan.DayGoal) -> Cookbook.Dish? {
        let near = dishes.map { dish in
            (dish: dish, away: PlanPlate.miss(PlanPlate.servePlate(dish, goal, way: .original, sides: [], book: book).totals, goal))
        }.sorted { $0.away == $1.away ? PlanNumbers.inOrder($0.dish.id, $1.dish.id) : $0.away < $1.away }.prefix(6)
        var best: Cookbook.Dish?, hit = Int.max
        for (dish, _) in near {
            let now = serve(dish, goal).hit.rawValue
            if now < hit { (best, hit) = (dish, now) }
            if hit == 0 { break }
        }
        return best
    }

    /// The same table with the amounts worked out the other way.
    func with(_ way: MealPlan.Way) -> PlanTable {
        var next = plan
        next.answers.way = way
        return PlanTable(next, facts, book)
    }

    /// The same table for a cookbook with one more food in it, from a scan.
    fileprivate func knowing(_ book: Cookbook) -> PlanTable { book.foods.count == self.book.foods.count ? self : PlanTable(plan, facts, book) }

    /// Weighs a dish for whoever this table is set for, or for that person and `guest` from one pot.
    func serve(_ dish: Cookbook.Dish, _ day: String, _ meal: String, with guest: PlanFacts? = nil) -> PlateServing {
        let goal = PlanGoal.goalOf(day, meal, facts), way = plan.answers.way
        guard let guest else {
            let plate = serve(dish, goal)
            return PlateServing(dish, intoPlan(dish, plate, way, plate.learned.map { .init(kind: .yourHand, food: $0) }), goal, book)
        }
        let sides = PlanEater.sidesFor(dish, plan.answers, hidden: hidden, book)
        let (pot, shares) = PlanPlate.sharePlate(dish, [goal, PlanGoal.goalOf(day, meal, guest)], way: way, sides: sides, book: book)
        return PlateServing(dish: dish, book: book, goal: goal, planned: intoPlan(dish, pot, way, []), totals: shares[0].totals,
                            hit: shares.map(\.hit).max { $0.rawValue < $1.rawValue } ?? pot.hit, pot: .init(mine: shares[0].foods, theirs: shares[1].foods))
    }

    /// A dish of the plan with the grams it has there.
    func servePlanned(_ planned: MealPlan.Dish, _ day: String, _ meal: String) -> PlateServing? {
        dish(planned.dish).map { PlateServing($0, planned, PlanGoal.goalOf(day, meal, facts), book) }
    }

    /// Whether this person eats a food. A meal with another one in it is taken out of the plan again.
    func mayHold(_ key: String, hidden: Set<String> = []) -> Bool {
        let alone = Cookbook.Dish(id: "own:", kitchen: "own", stop: 0, score: 0, work: 0, wait: 0, serves: 1, meal: "dinner", foods: [.init(key, 1)], contains: [])
        return PlanEater.mayEat(alone, plan.answers, hidden: hidden, book)
    }

    /// Foods that do the same work, the ones most dishes use first: fish for fish, rice for rice, and a ready one where nothing is cooked.
    /// Never one the dish would leave raw: rice needs more than the hot water of couscous, and dry beans a night in water.
    func standIns(for key: String, in serving: PlateServing) -> [String] {
        guard let old = serving.book.foods[key] else { return [] }
        func isLight(_ dish: Cookbook.Dish) -> Bool { dish.meal == "breakfast" || dish.meal == "snack" }
        var used: [String: (often: Double, grams: Double, dishes: Double)] = [:]
        for dish in book.dishes where isLight(dish) == isLight(serving.dish) {
            for each in dish.foods {
                let seen = used[each.food] ?? (0, 0, 0)
                used[each.food] = (seen.often + (dish.kitchen == serving.dish.kitchen ? 6 : 1), seen.grams + each.grams, seen.dishes + 1)
            }
        }
        func isCold(_ food: Cookbook.Ingredient) -> Bool { food.state != "raw" && food.state != "dry" }
        func worth(_ food: Cookbook.Ingredient) -> Double { old.kind == .protein ? food.protein : food.kcal }
        func portion(_ key: String) -> Double { used[key].map { $0.grams / $0.dishes } ?? old.max / 2 }
        func apart(_ a: Double, _ b: Double) -> Double { abs(log((a + 1) / (b + 1))) }
        let named = serving.planned.instead?.first { $0.value == key }?.key ?? key
        let on = Set(serving.foods.map(\.food))
        let nearest = book.foods.compactMap { each, food -> (key: String, away: Double)? in
            guard each != key, !on.contains(each), food.kind == old.kind, let often = used[each]?.often, mayHold(each, hidden: hidden) else { return nil }
            var away = food.family != nil && food.family == old.family ? 0.0 : Self.sort(food) == Self.sort(old) ? 1 : 3
            away += food.state == old.state ? 0 : isCold(old) && !isCold(food) ? 4 : 1
            away += apart(worth(food), worth(old))
            away += 1.5 * apart(portion(each), portion(key))
            away -= min(1.5, often / 40)
            return (each, away)
        }.sorted { $0.away == $1.away ? PlanNumbers.inOrder($0.key, $1.key) : $0.away < $1.away }
        var offers: [String] = []
        for each in nearest where offers.count < 5 && isDone(each.key, for: named, serving.dish, serving.book) { offers.append(each.key) }
        return offers
    }

    private static let sorts = ["fish", "crustacean", "mollusc", "beef", "pork", "meat", "egg", "milk", "soy", "nuts", "fruit", "flour"]
    private static func sort(_ food: Cookbook.Ingredient) -> String? { sorts.first(where: food.tags.contains) }

    /// Whether the dish cooks a food in the place of `named` as long as most dishes that use it. One that no dish uses needs as long as
    /// half of its sort. Raw fish that is eaten raw elsewhere still needs heat in a dish that is not.
    private func isDone(_ food: String, for named: String, _ dish: Cookbook.Dish, _ book: Cookbook) -> Bool {
        guard let steps = dish.steps ?? book.steps[dish.id], let new = book.foods[food], ["raw", "dry"].contains(new.state) else { return true }
        func heats(_ isLike: (String) -> Bool) -> [(minutes: Int, isSoaked: Bool)] {
            book.dishes.flatMap { each in
                each.foods.filter { isLike($0.food) }.map { PlanTools.heat(of: $0.food, book.steps[each.id] ?? [], book) }
            }
        }
        var all = heats { $0 == food }, part = 4
        if all.isEmpty {
            let sort = Self.sort(new)
            all = heats { key in book.foods[key].map { $0.state == new.state && $0.kind == new.kind && Self.sort($0) == sort } ?? false }
            part = 2
        }
        let usual = all.isEmpty ? 1 : all.map(\.minutes).sorted()[all.count / part]
        let least = new.state == "raw" && new.kind == .protein && dish.raw != true ? max(1, usual) : usual
        let gets = PlanTools.heat(of: named, steps, book)
        return gets.minutes >= least && (gets.isSoaked || all.filter(\.isSoaked).count * 2 <= all.count)
    }

    /// What a person put into the dish by hand although its steps would leave it raw. Vegetables may stay raw. A food nobody knows
    /// counts where meat, fish or something like it is only warmed.
    func leftRaw(in serving: PlateServing) -> [String] {
        let dish = serving.dish, book = serving.book, on = Set(serving.foods.map(\.food))
        guard let instead = serving.planned.instead, let steps = dish.steps ?? book.steps[dish.id] else { return [] }
        let left = instead.filter { named, food in
            guard on.contains(food), let new = book.foods[food], new.kind != .veg, new.kind != .taste else { return false }
            if Cookbook.anything.allSatisfy(new.tags.contains) {
                return book.foods[named]?.kind == .protein && PlanTools.heat(of: named, steps, book).minutes == 0
            }
            return !isDone(food, for: named, dish, book)
        }
        return Set(left.values).sorted(by: PlanNumbers.inOrder)
    }
}

extension PlanPlate.OtherFood {
    /// A food from the search or a scan, as something a dish can be weighed with. Nil when its label is not complete.
    init?(_ row: Food) {
        guard row.nutritionBasis == "per_100g", let id = UUID(uuidString: row.id), let kcal = row.kcal100, let protein = row.protein100,
              let carbs = row.carbs100, let fat = row.fat100 else { return nil }
        self.init(id: id, kcal: kcal, protein: protein, carbs: carbs, fat: fat, salt: row.salt100 ?? 0, fibre: row.fibre100 ?? 0,
                  sugar: row.sugar100, saturated: row.saturatedFat100, source: row.source)
    }
}
