import Foundation

/// Everything about one person's table that the functions of a plan share. Made anew for every call and never kept. The same as
/// src/lib/cookbook/table.ts.
struct PlanTable {
    typealias Goal = MealPlan.DayGoal

    /// Lunch and dinner share their dishes, and so do a snack and the evening block.
    enum Kind { case breakfast, main, snack }

    let plan: MealPlan
    let facts: PlanFacts
    let book: Cookbook
    /// Foods that stopped coming because they were swapped away.
    let away: [String]
    /// Those and the foods the person hid.
    let hidden: Set<String>
    /// The dishes this person may eat and can cook with the tools at home, as they get them. The app chooses from these.
    let offered: [Cookbook.Dish]
    /// Those and the dishes that lack a tool, for a list the person looks through.
    let listed: [Cookbook.Dish]
    private let mine: [Cookbook.Dish]
    private let place: [String: Int]
    private let pure: Set<String>
    private let hands: [String: Double]

    init(_ plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook) {
        let answers = plan.answers, swaps = PlanLearn.learnSwaps(plan), hidden = Set(facts.hidden + swaps.foods)
        var mine = book.dishes.map { Self.madeHere($0, answers, book) }
        var place = Dictionary(mine.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for dish in plan.recipes.map(Self.ownDish) {
            if let known = place[dish.id] { mine[known] = dish } else {
                place[dish.id] = mine.count
                mine.append(dish)
            }
        }
        (self.plan, self.facts, self.book, away) = (plan, facts, book, swaps.foods)
        (self.mine, self.place, self.hidden) = (mine, place, hidden)
        hands = PlanLearn.learnHand(facts.eaten, plan)
        pure = answers.kitchens.contains("pure") ? Set(mine.filter { PlanEater.isPure($0, book) }.map(\.id)) : []
        listed = mine.filter { !swaps.dishes.contains($0.id) && PlanEater.mayEat($0, answers, hidden: hidden, book) }
        offered = listed.filter { $0.lacks == 0 }
    }

    static func ownDish(_ recipe: MealPlan.Recipe) -> Cookbook.Dish {
        Cookbook.Dish(
            id: recipe.id.hasPrefix("own:") ? recipe.id : "own:" + recipe.id, kitchen: "own", stop: 0, score: 0, work: 0, wait: 0,
            serves: Int(exactly: recipe.serves.rounded()) ?? 1, meal: recipe.meal,
            foods: recipe.foods.map { MealPlan.Portion($0.food, $0.grams / max(1, recipe.serves)) }, contains: [], unknown: recipe.unknown?.isEmpty == false
        )
    }

    private static func madeHere(_ dish: Cookbook.Dish, _ answers: MealPlan.Answers, _ book: Cookbook) -> Cookbook.Dish {
        PlanTools.inKitchen(PlanEater.dishFor(dish, answers, book), answers.appliances, book)
    }

    func dish(_ id: String) -> Cookbook.Dish? {
        SimplePlate.simpleDish(id, book).map { Self.madeHere($0, plan.answers, book) } ?? place[id].map { mine[$0] }
    }

    /// Pure offers its own dishes and every pure one of the others.
    func isOf(_ dish: Cookbook.Dish, _ kitchen: String) -> Bool {
        dish.kitchen == kitchen || (kitchen == "pure" && pure.contains(dish.id))
    }

    /// Weighs a dish with the hand the plan has learned, and with everything the person changed on it (`own`).
    func serve(_ dish: Cookbook.Dish, _ goal: Goal, own: MealPlan.Dish? = nil) -> PlanPlate.Plate {
        let mine = own.map { PlanPlate.changedDish(dish, $0, book) } ?? dish, way = own?.way ?? plan.answers.way
        let sides = PlanEater.sidesFor(mine, plan.answers, hidden: hidden, book)
        let beside = (own?.instead ?? [:]).filter { old, now in
            own?.sides?.contains(now) == true && !dish.foods.contains { $0.food == old }
        }.map(\.value)
        var fixed = own.map(PlanPlate.byHand) ?? [:]
        let plate = PlanPlate.servePlate(mine, goal, way: way, sides: sides, fixed: fixed, beside: beside, book: book)
        if way == .original || hands.isEmpty { return plate }
        var learned: [String] = []
        for each in plate.foods where fixed[each.food] == nil {
            guard let takes = hands[each.food], let food = book.foods[each.food], food.kind != .taste else { continue }
            let step = (food.whole == true ? food.unitGrams : nil) ?? food.step
            let grams = max(step, PlanNumbers.round(each.grams * takes / step) * step)
            fixed[each.food] = grams
            if grams != each.grams { learned.append(each.food) }
        }
        if learned.isEmpty { return plate }
        var next = PlanPlate.servePlate(mine, goal, way: way, sides: sides, fixed: fixed, beside: beside, book: book)
        next.learned = learned
        return next
    }

    /// The kitchens to look in: the ones the person chose, their regions, then all others. Pure never leaves Pure.
    static func kitchensAround(_ answers: MealPlan.Answers, _ book: Cookbook) -> (chosen: [String], region: [String], others: [String]) {
        if answers.kitchens.first == "pure" { return (["pure"], [], []) }
        let chosen = answers.kitchens, regions = Set(book.kitchens.filter { chosen.contains($0.id) }.map(\.region))
        let rest = book.kitchens.filter { $0.id != "pure" && !chosen.contains($0.id) }
        return (chosen, rest.filter { regions.contains($0.region) }.map(\.id), rest.filter { !regions.contains($0.region) }.map(\.id))
    }

    func kind(of meal: String) -> Kind {
        meal == "breakfast" ? .breakfast : PlanLimits.isMain(meal, facts.enabled) ? .main : .snack
    }

    static func suits(_ dish: Cookbook.Dish, _ kind: Kind) -> Bool {
        switch kind {
        case .breakfast: dish.meal == "breakfast"
        case .main: dish.meal == "lunch" || dish.meal == "dinner"
        case .snack: dish.meal == "snack"
        }
    }

    /// The recipe of a planned dish. Nil when this version does not know the dish or a food on its plate: then it stays as it is.
    private func known(_ planned: MealPlan.Dish) -> Cookbook.Dish? {
        planned.foods.allSatisfy { book.foods[$0.food] != nil } ? dish(planned.dish) : nil
    }

    /// The same dish for another goal, with the reason why, or without one for "Fit the rest". What the person set by hand stays,
    /// and so does half the salty sauce.
    func weighAgain(_ planned: MealPlan.Dish, _ goal: Goal, _ reason: MealPlan.Reason?) -> MealPlan.Dish {
        guard let dish = known(planned) else { return planned }
        let plate = serve(dish, goal, own: planned), before = planned.why ?? [], isOn = Set(plate.foods.map(\.food))
        let lighter = before.contains { $0.kind == .lessSalt } ? PlanPlate.lessSalt(plate, goal, book, hand: planned.hand ?? []) : nil
        // These say how a plate was weighed, so they go when it is weighed again.
        let ofTheScale: [MealPlan.Reason.Kind] = [.goalMoved, .yourHand, .lessSalt, .biggerEarlier, .smallerEarlier]
        var why = before.filter { why in
            !ofTheScale.contains(why.kind) && ((why.kind != .leftover && why.kind != .plainChicken) || isOn.contains(why.food ?? ""))
        }
        if let reason { why.append(reason) }
        why += plate.learned.map { .init(kind: .yourHand, food: $0) }
        if lighter != nil { why.append(.init(kind: .lessSalt)) }
        var next = planned
        next.foods = (lighter ?? plate).foods
        next.sides = plate.sides.isEmpty ? nil : plate.sides
        // Olive oil the app put there since, for Pure, belongs to the steps as well.
        let instead = (dish.instead ?? [:]).filter { isOn.contains($0.value) }.merging(planned.instead ?? [:]) { $1 }
        next.instead = instead.isEmpty ? nil : instead
        next.why = why.isEmpty ? nil : why
        return next
    }

    /// Why there is plain chicken on this plate and not the one from the shop.
    func chickenWhy(_ id: String, _ foods: [MealPlan.Portion]) -> [MealPlan.Reason] {
        guard let food = PlanEater.plainChicken(dish(id)), foods.contains(where: { $0.food == food }) else { return [] }
        return [.init(kind: .plainChicken, food: food)]
    }

    /// A weighed dish the way it goes into a plan.
    func intoPlan(_ dish: Cookbook.Dish, _ plate: PlanPlate.Plate, _ way: MealPlan.Way, _ reasons: [MealPlan.Reason]) -> MealPlan.Dish {
        let why = chickenWhy(dish.id, plate.foods) + reasons
        return MealPlan.Dish(dish: dish.id, foods: plate.foods, sides: plate.sides.isEmpty ? nil : plate.sides, way: way, hand: dish.off,
                             instead: dish.instead, why: why.isEmpty ? nil : why)
    }

    /// "I don't have sardines." From now on the other food is part of this planned dish, and the dish is weighed again.
    func putInstead(_ planned: MealPlan.Dish, _ food: String, _ other: String, _ goal: Goal) -> MealPlan.Dish {
        guard food != other, book.foods[other] != nil, let dish = known(planned) else { return planned }
        let before = planned.instead ?? [:]
        var instead = before.mapValues { $0 == food ? other : $0 }.filter { $0.key != $0.value }
        let inRecipe = dish.foods.contains { $0.food == food }
        if before[food] == nil, inRecipe || !before.values.contains(food) { instead[food] = other }
        let hand = (planned.hand ?? []).filter { key in key != food && (key != other || planned.foods.contains { $0.food == other }) }
        var next = planned
        next.foods.removeAll { $0.food == food }
        next.sides = planned.sides?.map { $0 == food ? other : $0 }
        next.hand = hand.isEmpty ? nil : hand
        next.instead = instead.isEmpty ? nil : instead
        next.mine = true
        return weighAgain(next, goal, nil)
    }

    /// "I don't have this", and nothing takes its place.
    func takeOff(_ planned: MealPlan.Dish, _ food: String, _ goal: Goal) -> MealPlan.Dish {
        guard known(planned) != nil else { return planned }
        var next = planned
        next.foods.removeAll { $0.food == food }
        next.sides?.removeAll { $0 == food }
        next.hand = (planned.hand ?? []).filter { $0 != food } + [food]
        next.mine = true
        return weighAgain(next, goal, nil)
    }

    /// What belongs into `plan.swaps` when the person changed this meal to `now`: the foods they replaced or took off, once a meal.
    /// What "Fit the rest" lets go does not, and neither does what the app itself replaced.
    func swappedAway(_ day: String, _ meal: String, _ now: MealPlan.Dish) -> [MealPlan.Swap] {
        func given(_ planned: MealPlan.Dish) -> Set<String> { Set((planned.instead ?? [:]).keys).union(PlanPlate.takenOff(planned)) }
        let before = plan.days[day]?[meal].flatMap { $0.dish == now.dish ? given($0) : nil } ?? []
        let told = plan.swaps.filter { $0.day == day && $0.meal == meal }.compactMap(\.food)
        return given(now).subtracting(before).subtracting((dish(now.dish)?.instead ?? [:]).keys).subtracting(told)
            .sorted(by: PlanNumbers.inOrder).map { .init(day: day, meal: meal, dish: now.dish, food: $0) }
    }
}

extension Cookbook {
    /// Every place that knows a dish only by its id asks here. The recipes of the person answer to `own:`, the simple plate to
    /// `simple:`. The same as `findDish` in src/lib/cookbook/dish.ts.
    func findDish(_ id: String, _ recipes: [MealPlan.Recipe] = []) -> Dish? {
        id.hasPrefix("own:") ? recipes.map(PlanTable.ownDish).first { $0.id == id } : SimplePlate.simpleDish(id, self) ?? dishes.first { $0.id == id }
    }
}
