import Foundation

/// What a person may be offered. An unknown food counts as "contains it" and is never offered. The same as
/// src/lib/cookbook/eater.ts.
enum PlanEater {
    private static let boughtChicken = ["rot_breast", "rot_thigh", "rotisserie_all", "chicken_shop"]
    private static let inTheMarinade = ["gluten", "milk", "soy", "mustard", "celery"]
    /// Cooked breast without a marinade, the first one the cookbook has.
    private static let plainBreast = ["chicken_breast_cooked", "turkey_roast"]
    /// Here the usual recipe holds these itself, so they stay when the bought chicken goes. By dish id in small letters.
    private static let stays = ["peruvian-0": ["gluten", "soy", "celery", "mustard"], "wa132": ["celery"]]
    /// On a Pure plate olive oil takes the place of the refined seed oils.
    private static let refinedOils = ["oil", "sunflower_oil"]
    private static let savourySides = ["edamame", "tofu_smoked"]

    static func isPure(_ dish: Cookbook.Dish, _ book: Cookbook) -> Bool {
        dish.raw != true && dish.foods.allSatisfy { book.foods[$0.food]?.pure == true }
    }

    /// `other` stands wherever one of these foods stood, with the same grams, and the dish remembers it for its steps.
    private static func swapping(_ dish: Cookbook.Dish, _ gone: [String], for other: String) -> Cookbook.Dish {
        var next = dish
        for each in dish.foods where gone.contains(each.food) { next.instead = (next.instead ?? [:]).merging([each.food: other]) { $1 } }
        next.foods = PlanPlate.joined(dish.foods.map { gone.contains($0.food) ? MealPlan.Portion(other, $0.grams) : $0 })
        return next
    }

    /// The dish as this person gets it: without the marinade of bought chicken, and with olive oil when Pure is one of the kitchens.
    static func dishFor(_ dish: Cookbook.Dish, _ answers: MealPlan.Answers, _ book: Cookbook) -> Cookbook.Dish {
        var mine = dish
        if answers.leaveOut.contains(where: inTheMarinade.contains), dish.foods.contains(where: { boughtChicken.contains($0.food) }),
           let breast = plainBreast.first(where: { book.foods[$0] != nil }) {
            mine = swapping(dish, boughtChicken, for: breast)
            let still = Set(mine.foods.flatMap { book.foods[$0.food]?.tags ?? [] } + (stays[dish.id.lowercased()] ?? []))
            mine.contains = dish.contains.filter { still.contains($0) || !inTheMarinade.contains($0) }
        }
        if answers.kitchens.contains("pure") {
            let pure = swapping(mine, refinedOils, for: "olive_oil")
            if isPure(pure, book) { mine = pure }
        }
        return mine
    }

    /// The plain food `dishFor` put in the place of bought chicken.
    static func plainChicken(_ dish: Cookbook.Dish?) -> String? { boughtChicken.lazy.compactMap { dish?.instead?[$0] }.first }

    /// Whether something with these allergens is left out. Many people who react to peanut react to lupin too.
    static func isLeftOut(_ leaveOut: [String], _ holds: [String]) -> Bool {
        leaveOut.contains(where: holds.contains) || (leaveOut.contains("peanut") && holds.contains("lupin"))
    }

    private static func eats(_ food: Cookbook.Ingredient, _ answers: MealPlan.Answers) -> Bool {
        func has(_ tags: String...) -> Bool { food.tags.contains(where: tags.contains) }
        if isLeftOut(answers.leaveOut, food.tags) { return false }
        switch answers.diet {
        case .everything: return true
        case .noPork: return !has("pork")
        case .pescatarian: return !has("meat", "beef", "pork")
        case .vegetarian: return !has("meat", "beef", "pork", "fish", "crustacean", "mollusc")
        case .vegan: return food.animal != true && !has("meat", "beef", "pork", "fish", "crustacean", "mollusc", "milk", "egg", "honey")
        }
    }

    /// `hidden` names foods by their key or by their row on the server, in small letters.
    private static func isHidden(_ key: String, _ food: Cookbook.Ingredient, _ hidden: Set<String>) -> Bool {
        !hidden.isEmpty && (hidden.contains(key) || hidden.contains(food.id.uuidString.lowercased()))
    }

    /// Diet, allergens and the foods the person hid, for a dish that went through `dishFor`.
    static func mayEat(_ dish: Cookbook.Dish, _ answers: MealPlan.Answers, hidden: Set<String>, _ book: Cookbook) -> Bool {
        if isLeftOut(answers.leaveOut, dish.contains) { return false }
        // The label also covers what the usual recipe or the shop version holds. A person's own recipe has none.
        if !dish.id.hasPrefix("own:") {
            if answers.diet == .vegan, dish.diet != "vegan" { return false }
            if answers.diet == .vegetarian, dish.diet == nil { return false }
        }
        return dish.foods.allSatisfy { each in
            guard let food = book.foods[each.food] else { return false }
            return eats(food, answers) && !isHidden(each.food, food, hidden)
        }
    }

    /// A hot pan or the oven does what a grill does.
    static func canCook(_ dish: Cookbook.Dish, _ answers: MealPlan.Answers) -> Bool {
        let has = answers.appliances
        return (dish.needs ?? []).allSatisfy { has.contains($0) || ($0 == "grill" && (has.contains("hob") || has.contains("oven"))) }
    }

    /// What may lie next to a dish: things of its kitchen that need no cooking, only pure ones next to a Pure dish, no rice next
    /// to a breakfast or a snack, and only fruit, nuts and yoghurt next to a sweet one.
    static func sidesFor(_ dish: Cookbook.Dish, _ answers: MealPlan.Answers, hidden: Set<String>, _ book: Cookbook) -> [String] {
        let pure = answers.kitchens.contains("pure") && isPure(dish, book), light = dish.meal == "breakfast" || dish.meal == "snack"
        // A person's own recipe has no kitchen: it takes what the first one they chose puts next to a dish.
        let kitchen = pure ? "pure" : dish.kitchen == "own" ? answers.kitchens.first : dish.kitchen
        return (book.kitchens.first { $0.id == kitchen }?.sides ?? []).filter { key in
            guard let food = book.foods[key], eats(food, answers), !isHidden(key, food, hidden), !pure || food.pure == true,
                  dish.instead?[key] == nil, dish.off?.contains(key) != true else { return false }
            if light, food.family == "rice" { return false }
            return dish.mood != "sweet" || (food.kind != .starch && !savourySides.contains(key))
        }
    }

    /// A dish keeps two days, one with rice, and nothing that is eaten raw keeps at all.
    static func keeps(_ dish: Cookbook.Dish, _ book: Cookbook) -> Int {
        if dish.raw == true || dish.serves < 2 || dish.stop == 0 { return 0 }
        return dish.foods.contains { book.foods[$0.food]?.family == "rice" } ? 1 : 2
    }
}
