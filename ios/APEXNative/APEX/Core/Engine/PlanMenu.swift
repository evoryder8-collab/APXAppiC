import Foundation

extension MealPlan {
    /// The foods that came from a search or a scan, also those inside the person's own recipes and boxes. The cookbook has words for its own.
    var foreignFoods: Set<UUID> {
        let boxed = (batches ?? []).flatMap { $0.portions.values.joined() }
        return Set((recipes.flatMap(\.foods) + boxed + days.values.flatMap { $0.values.flatMap(\.foods) }).compactMap { UUID(uuidString: $0.food) })
    }
}

/// The meals of a plan as meals that are logged with one tap. The cookbook that ships with the app knows their foods, so none
/// of this needs a connection.
struct PlanMenu: Sendable {
    let plan: MealPlan
    let book: Cookbook
    let words: Cookbook.Words
    /// The foods of the app and of the plan, for one that came from a search or a scan.
    let others: [Food]
    /// What a planned recipe is called after the person deleted it.
    let nameless: String
    /// While the plan is closed for this account, nobody is asked to cook another pot.
    var mayCook = true
    /// The pots the person does not want to cook again.
    var notAgain: [String] = []

    /// The first day of the plan. It keeps the days that are over.
    var began: String? { plan.days.filter { !$0.value.isEmpty }.keys.min() }

    func has(_ kind: String, on day: String) -> Bool { plan.days[day]?[kind] != nil }

    /// What was planned, under the ids a logged meal has.
    func foods(_ kind: String, on day: String) -> Set<String> {
        Set((plan.days[day]?[kind]?.foods ?? []).map { (book.foods[$0.food]?.id.uuidString ?? $0.food).lowercased() })
    }

    func meal(_ kind: String, on day: String, ownerID: UUID, data: DashboardData) -> UsualMeal.Suggestion? {
        plan.days[day]?[kind].flatMap { meal($0, as: kind, on: day, ownerID: ownerID, data: data) }
    }

    /// Nil for a dish or a food this version does not know, and for a food the person deleted.
    func meal(_ dish: MealPlan.Dish, as kind: String, on day: String, ownerID: UUID, data: DashboardData) -> UsualMeal.Suggestion? {
        guard let name = name(of: dish.dish) else { return nil }
        let items = book.items(dish.foods, words, others: others)
        let deleted = Set(data.foodPreferences.lazy.filter { $0.userID == ownerID && $0.hidden }.map(\.foodID))
        guard items.count == dish.foods.count, items.contains(where: { $0.nutrients.kcal > 0 }),
              items.allSatisfy({ $0.isLoggablePortion && $0.foodID.map(deleted.contains) != true }) else { return nil }
        return UsualMeal.Suggestion(
            id: APEXStableID.scopedUUID(namespace: ["planned", kind, dish.dish].joined(separator: "-"), date: day, userID: ownerID),
            blockKind: kind, name: name, items: items, basis: .plan(.init(dish: dish.dish, foods: dish.foods, way: dish.way, box: dish.box)),
            place: dish.box.flatMap { MealPrep.find($0, in: plan)?.box.place }
        )
    }

    private func name(of dish: String) -> String? {
        guard dish.hasPrefix("own:") else { return words.dish(dish) }
        return plan.recipes.first { "own:\($0.id)".lowercased() == dish.lowercased() }?.name ?? nameless
    }
}
