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
    /// The dishes this person may be offered, as they get them.
    let offered: [Cookbook.Dish]
    private let mine: [Cookbook.Dish]
    private let place: [String: Int]
    private let pure: Set<String>
    private let hands: [String: Double]

    init(_ plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook) {
        let answers = plan.answers, swaps = PlanLearn.learnSwaps(plan), hidden = Set(facts.hidden + swaps.foods)
        var mine = book.dishes.map { PlanEater.dishFor($0, answers, book) }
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
        offered = mine.filter {
            !swaps.dishes.contains($0.id) && PlanEater.canCook($0, answers) && PlanEater.mayEat($0, answers, hidden: hidden, book)
        }
    }

    static func ownDish(_ recipe: MealPlan.Recipe) -> Cookbook.Dish {
        Cookbook.Dish(
            id: recipe.id.hasPrefix("own:") ? recipe.id : "own:" + recipe.id, kitchen: "own", stop: 0, score: 0, work: 0, wait: 0,
            serves: Int(exactly: recipe.serves.rounded()) ?? 1, meal: recipe.meal,
            foods: recipe.foods.map { MealPlan.Portion($0.food, $0.grams / max(1, recipe.serves)) }, contains: []
        )
    }

    func dish(_ id: String) -> Cookbook.Dish? { place[id].map { mine[$0] } }

    /// Pure offers its own dishes and every pure one of the others.
    func isOf(_ dish: Cookbook.Dish, _ kitchen: String) -> Bool {
        dish.kitchen == kitchen || (kitchen == "pure" && pure.contains(dish.id))
    }

    /// Weighs a dish with the hand the plan has learned.
    func serve(_ dish: Cookbook.Dish, _ goal: Goal, own: MealPlan.Dish? = nil) -> PlanPlate.Plate {
        let way = own?.way ?? plan.answers.way, sides = PlanEater.sidesFor(dish, plan.answers, hidden: hidden, book)
        var fixed = own.map(PlanPlate.byHand) ?? [:]
        let plate = PlanPlate.servePlate(dish, goal, way: way, sides: sides, fixed: fixed, book: book)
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
        var next = PlanPlate.servePlate(dish, goal, way: way, sides: sides, fixed: fixed, book: book)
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

    /// The same dish for another goal, with the reason why. What the person set by hand stays, and so does half the salty sauce.
    /// A plate with a food nobody knows stays as it is.
    func weighAgain(_ planned: MealPlan.Dish, _ goal: Goal, _ reason: MealPlan.Reason?) -> MealPlan.Dish {
        guard let dish = dish(planned.dish), planned.foods.allSatisfy({ book.foods[$0.food] != nil }) else { return planned }
        let plate = serve(dish, goal, own: planned), before = planned.why ?? []
        let lighter = before.contains { $0.kind == .lessSalt } ? PlanPlate.lessSalt(plate, goal, book) : nil
        // These say how a plate was weighed, so they go when it is weighed again.
        let ofTheScale: [MealPlan.Reason.Kind] = [.goalMoved, .yourHand, .lessSalt, .biggerEarlier, .smallerEarlier]
        var why = before.filter { !ofTheScale.contains($0.kind) }
        if let reason { why.append(reason) }
        why += plate.learned.map { .init(kind: .yourHand, food: $0) }
        if lighter != nil { why.append(.init(kind: .lessSalt)) }
        var next = planned
        next.foods = (lighter ?? plate).foods
        next.sides = plate.sides.isEmpty ? nil : plate.sides
        next.why = why.isEmpty ? nil : why
        return next
    }
}
