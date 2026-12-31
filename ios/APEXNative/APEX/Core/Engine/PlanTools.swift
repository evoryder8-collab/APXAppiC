import Foundation

/// What the tools of a kitchen can do. Another tool may do the work of one that is missing: `instead` in actions.json says which,
/// and a mark on the dish says what no rule can know. The same as src/lib/cookbook/tools.ts.
enum PlanTools {
    private static let cuts: Set = ["cut", "halve", "slice", "hollow", "shred", "chop", "grate", "mash", "crush", "blend"]

    /// The steps on the stove that do what one step in the microwave does. Peas get a pot of their own next to the potatoes.
    private static func onStove(_ ways: [Cookbook.StoveWay], _ foods: [String], cut: Set<String>) -> [Cookbook.Step] {
        func takes(_ food: String) -> Int {
            guard let minutes = ways.first(where: { $0.minutes[food] != nil })?.minutes[food], let whole = minutes.first else { return 0 }
            return cut.contains(food) && minutes.count > 1 ? minutes[1] : whole
        }
        guard let way = ways.first(where: { way in foods.contains { way.minutes[$0] != nil } }) else {
            guard let usual = ways.first(where: { $0.minutes[""] != nil }) else { return [] }
            return [.init(action: usual.action, foods: foods, minutes: usual.minutes[""]?.first)]
        }
        let rest = way.apart ? foods.filter { way.minutes[$0] == nil } : []
        guard rest.contains(where: { takes($0) > 0 }) else { return [.init(action: way.action, foods: foods, minutes: foods.map(takes).max())] }
        let mine = foods.filter { way.minutes[$0] != nil }
        return [.init(action: way.action, foods: mine, minutes: mine.map(takes).max())] + onStove(ways, rest, cut: cut)
    }

    /// The dish the way this kitchen cooks it: `missing` holds the tools nothing here stands in for, `madeWith` who stands in for
    /// whom, and the steps and minutes are those of the tools at home. With every tool at home it is the dish itself.
    static func inKitchen(_ dish: Cookbook.Dish, _ appliances: [String], _ book: Cookbook) -> Cookbook.Dish {
        let gone = (dish.needs ?? []).filter { !appliances.contains($0) }
        if gone.isEmpty { return dish }
        var lost: [String: [Cookbook.StandIn]] = [:], madeWith: [String: String] = [:]
        var soFar: [String] = [], cut: Set<String> = [], boiled: Set<String> = []
        var work = 0, wait = 0
        var steps = (book.steps[dish.id] ?? []).flatMap { step -> [Cookbook.Step] in
            for food in step.foods where !soFar.contains(food) { soFar.append(food) }
            if cuts.contains(step.action) { cut.formUnion(step.foods) }
            guard let action = book.actions[step.action], let needs = action.needs, !appliances.contains(needs) else { return [step] }
            guard let other = action.instead?.first(where: {
                appliances.contains($0.tool) && ($0.tool != "air_fryer" || dish.airFryer == true)
            }) else {
                lost[needs] = action.instead ?? []
                return [step]
            }
            madeWith[needs] = other.tool
            work += other.work ?? 0
            if let ways = other.ways {
                let pots = onStove((dish.stove ?? []) + ways, step.foods.isEmpty ? soFar : step.foods, cut: cut)
                for pot in pots where pot.action == "boil" { boiled.formUnion(pot.foods) }
                wait += (pots.compactMap(\.minutes).max() ?? 0) - (step.minutes ?? 0)
                return pots.count > 1 ? pots : pots.map { .init(action: $0.action, foods: step.foods, minutes: $0.minutes) }
            }
            let takes = step.minutes.map { Int(PlanNumbers.round(Double($0) * (other.times ?? 1) + Double(other.more ?? 0))) }
            wait += (takes ?? 0) - (step.minutes ?? 0) + (other.wait ?? 0)
            return [.init(action: other.action ?? step.action, foods: step.foods, minutes: takes,
                          degrees: other.degrees ?? step.degrees.map { $0 + (other.warmer ?? 0) })]
        }
        steps.removeAll { $0.action == "prick" && $0.foods.allSatisfy(boiled.contains) } // only the microwave needs the holes
        for tool in gone where madeWith[tool] == nil && lost[tool] == nil { lost[tool] = [] }
        // Whoever gets the stove this dish needs has no use for a kettle any more.
        let missing = gone.filter { tool in lost[tool].map { others in !others.contains { lost[$0.tool] != nil } } ?? false }
        var made = dish
        made.missing = missing.isEmpty ? nil : missing
        made.madeWith = madeWith.isEmpty ? nil : madeWith
        made.steps = steps
        made.work += work
        made.wait = max(dish.wait + wait, made.work, steps.map { $0.action == "add_water" ? 0 : $0.minutes ?? 0 }.max() ?? 0)
        return made
    }

    private static let boils = ["boil", "simmer", "add_simmer", "cook_rice"]

    /// The steps of this plate: what is on it now, and the water for its grams. `dish` is the recipe, `planned` a dish of the plan
    /// or an open plate. A step whose foods are all gone goes with them.
    static func stepsFor(_ dish: Cookbook.Dish, _ planned: MealPlan.Dish, _ book: Cookbook) -> [Cookbook.Step] {
        func isDry(_ key: String) -> Bool { book.foods[key]?.state == "dry" }
        let own = planned.foods.filter { planned.sides?.contains($0.food) != true }, on = Set(planned.foods.map(\.food))
        let size = own.reduce(0) { $0 + $1.grams } / max(1, dish.foods.reduce(0) { $0 + $1.grams })
        return (dish.steps ?? book.steps[dish.id] ?? []).compactMap { step in
            var foods: [String] = []
            for key in step.foods {
                let now = planned.instead?[key] ?? key
                // Beans from a tin in the place of dry ones need no water. Bread in the place of bread does.
                let isSoaked = now == key || isDry(now) || (step.action != "soak_overnight" && (step.action != "soak" || !isDry(key)))
                if on.contains(now), isSoaked, !foods.contains(now) { foods.append(now) }
            }
            if foods.isEmpty, !step.foods.isEmpty { return nil }
            var amount = step.minutes
            // What comes out of a tin is cooked, so it only gets warm.
            if let minutes = amount, minutes > 0, !step.foods.isEmpty, boils.contains(step.action),
               step.foods.allSatisfy({ isDry($0) && ["drained", "cooked"].contains(planned.instead?[$0].flatMap { book.foods[$0] }?.state) }) {
                amount = min(minutes, 5)
            }
            if step.action == "add_water", let water = amount, water > 0 { // millilitres, not minutes
                amount = max(10, Int(PlanNumbers.round(Double(water) * size / 10)) * 10)
            }
            return .init(action: step.action, foods: foods, minutes: amount, degrees: step.degrees)
        }
    }

    /// How long these steps cook a food through, and whether it lies in water overnight before. "Bake 40 min" without a food means all of it.
    static func heat(of key: String, _ steps: [Cookbook.Step], _ book: Cookbook) -> (minutes: Int, isSoaked: Bool) {
        let from = steps.firstIndex { $0.foods.contains(key) }
        let cooked = steps.enumerated().filter { at, step in
            book.actions[step.action]?.cooks == true && (step.foods.contains(key) || (step.foods.isEmpty && from.map { at > $0 } == true))
        }
        return (cooked.reduce(0) { $0 + ($1.element.minutes ?? 0) }, steps.contains { $0.action == "soak_overnight" && $0.foods.contains(key) })
    }

    /// Whether one of these steps takes the night: something soaks, rests or cooks for five hours or more.
    static func isOvernight(_ steps: [Cookbook.Step]) -> Bool {
        steps.contains { $0.action.hasSuffix("_overnight") || ($0.action != "add_water" && ($0.minutes ?? 0) >= 300) }
    }

    /// Whether every dish of the week stays with these answers: a tool more, someone else at dinner and the other way to weigh take
    /// none away. The same as `keepsDishes` in src/lib/cookbook/tools.ts.
    static func keepsDishes(_ old: MealPlan.Answers, _ new: MealPlan.Answers) -> Bool {
        var same = new
        (same.appliances, same.guests, same.way) = (old.appliances, old.guests, old.way)
        return same == old && Set(old.appliances).isSubset(of: new.appliances)
    }

    /// A dish of the plan the way this kitchen cooks it. Nil for a recipe of the person.
    static func cooked(_ id: String, _ plan: MealPlan, _ book: Cookbook) -> Cookbook.Dish? {
        book.dishes.first { $0.id == id }.map { inKitchen($0, plan.answers.appliances, book) }
    }
}

extension Cookbook.Dish {
    /// Dishes that lack fewer tools come first.
    var lacks: Int { missing?.count ?? 0 }
}
