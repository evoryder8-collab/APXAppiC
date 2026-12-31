import Foundation

/// The planned meal of a block, as a name and foods. Whatever shows or logs one asks here.
struct PlannedMeal: Equatable, Sendable {
    let day: String
    let meal: String
    let dish: String
    let name: String
    let portions: [MealPlan.Portion]
    let kcal: Int
    let protein: Int
    /// Hands-on minutes. Nil for a recipe of the person, and for what only comes out of a box.
    let minutes: Int?
    /// The box it comes out of. While it is still in the pot, nobody has cooked it.
    var box: MealPrep.BoxAt?

    /// "From the freezer", in the place of the minutes.
    @MainActor var from: String? { box.flatMap(PrepSay.from) }
}

extension AppSession {
    /// Nil when the plan has nothing for this meal, or a dish this version does not know.
    func plannedMeal(_ meal: String, on day: String, _ book: Cookbook, _ words: Cookbook.Words) -> PlannedMeal? {
        guard let plan = shownPlan(book), let planned = plan.days[day]?[meal], !MealPlanFlow.isUnknown(planned, plan, book) else { return nil }
        let sum = PlanPlate.totals(planned.foods, book), box = planned.box.flatMap { MealPrep.find($0, in: plan) }
        let minutes = box.map { at in
            // On its day the whole pot is cooked, not one plate.
            at.box.place == "pot" && at.batch.day == day ? Cooking.shared.flatMap { MealPrep.onStove(at.batch, plan, book, $0)?.dish.work } : nil
        } ?? MealPlanFlow.minutes(planned, plan, book)
        return PlannedMeal(
            day: day, meal: meal, dish: planned.dish, name: MealPlanNames(plan, words).dish(planned.dish), portions: planned.foods,
            kcal: Int(sum.kcal.rounded()), protein: Int(sum.protein.rounded()), minutes: minutes, box: box
        )
    }

    /// Logs a plate as this meal, under `name` or that of the dish the plan has there. A meal of a later day that is eaten now
    /// counts for today.
    func logPlannedMeal(_ portions: [MealPlan.Portion], named name: String? = nil, as meal: String, on day: String, _ book: Cookbook, _ words: Cookbook.Words) async throws {
        let date = min(day, data.accountDay()), planned = plannedMeal(meal, on: day, book, words)
        _ = try await logPlate(portions, named: name ?? planned?.name ?? LanguageState.shared.text(MealBlocks.label(for: meal)), as: meal, on: date, book, words)
        // Something else on the plate leaves the box where it is.
        if name == nil || name == planned?.name { await takeBox(planned?.box?.ref, on: date, as: meal) }
    }

    func logPlate(_ portions: [MealPlan.Portion], named name: String, as meal: String, on date: String, _ book: Cookbook, _ words: Cookbook.Words) async throws -> UUID {
        guard let operation = accountOperationLease() else { throw CancellationError() }
        let id = UUID()
        try await saveStructuredMeal(MealComposerDraft(
            id: id, localDate: date, mealSlot: meal, displayName: name,
            finishedAt: MealBlocks.finishTime(of: meal, on: date, now: .now, data: data), sourcePresetID: nil, sourcePlannedMealID: nil,
            replaceMealID: nil, loggedAs: "custom", items: book.items(portions, words, others: planFoods)
        ), operation: operation)
        return id
    }

    /// Brings the plan up to today and keeps it that way. Nil when there is none, when another device's plan stays as it is, or
    /// when it changed while this was thinking: whoever changed it calls this again.
    @discardableResult
    func tendMealPlan(_ facts: PlanFacts, _ book: Cookbook) async throws -> MealPlanFlow.Tended? {
        guard let plan = mealPlan?.plan else { return nil }
        let today = data.accountDay()
        let tended = await Task.detached(priority: .userInitiated) { MealPlanFlow.tended(plan, today: today, facts, book) }.value
        guard mealPlan?.plan == plan else { return nil }
        // Another device has done this. Two devices that know different meals would correct each other for ever. What this phone
        // learned since is a reason to look again, and so are ten minutes, because a meal can have passed.
        if isPlanHeard, let last = planTendedWith, last.at.timeIntervalSinceNow > -600, last.facts.withoutTime == facts.withoutTime {
            return tended.plan == plan ? tended : nil
        }
        planTendedWith = (.now, facts)
        if tended.plan != plan { try await changeMealPlan { $0 == plan ? tended.plan : nil } }
        if let until = tended.goesOnUntil { setPlanMark(.goesOn, until) }
        return tended
    }

    /// Small things the plan's screens keep for this account on this phone.
    enum PlanMark: String {
        /// The day the plan now reaches, because it went on by itself and the person has not read that yet.
        case goesOn = "goes-on"
        /// The card on the Simple page was put away.
        case cardAway = "card-away"
        /// The day on which the app asked about a simpler dinner.
        case shortNight = "short-night"
        /// The person's own share of the dish on the stove, for "Let's eat" after the app was closed.
        case cooking
        /// What the person picked for their simple plate, for every kitchen.
        case simplePlate = "simple-plate"
        /// The pots nobody wants to cook again.
        case notAgain = "not-again"
    }

    func planMark(_ mark: PlanMark) -> String? { planKey(mark.rawValue).flatMap(defaults.string) }

    func setPlanMark(_ mark: PlanMark, _ value: String?) {
        if let key = planKey(mark.rawValue) { defaults.set(value, forKey: key) }
    }

    private func planKey(_ name: String) -> String? {
        (data.profile?.userID).map { "apex.meal-plan.\(name).v1.\($0.uuidString.lowercased())" }
    }

    // MARK: - Foods the cookbook does not have

    /// The app's foods, and those a search or a scan brought into the plan.
    var planFoods: [Food] { data.foods + keptPlanFoods }

    /// shortcut: kept on this phone only. A server load brings the foods of logged meals back, but not yet those of a plan.
    func keepPlanFood(_ food: Food) {
        guard let key = planKey("foods") else { return }
        let kept = keptPlanFoods.filter { $0.id.lowercased() != food.id.lowercased() } + [food]
        defaults.set(try? JSONEncoder().encode(kept), forKey: key)
    }

    private var keptPlanFoods: [Food] {
        planKey("foods").flatMap(defaults.data).flatMap { try? JSONDecoder().decode([Food].self, from: $0) } ?? []
    }
}

extension Cookbook {
    /// With the foods this plan has from a search or a scan, so its dishes and recipes can be weighed. Nobody knows what is in
    /// them, so each one counts as every allergen and as meat.
    func knowing(_ foods: [Food], in plan: MealPlan?) -> Cookbook {
        guard let plan else { return self }
        let boxed = (plan.batches ?? []).flatMap { $0.portions.values.joined() }
        let used = plan.recipes.flatMap(\.foods) + boxed + plan.days.values.flatMap { $0.values.flatMap(\.foods) }
        let missing = Set(used.map(\.food).filter { self.foods[$0] == nil })
        return missing.isEmpty ? self : foods.filter { missing.contains($0.id.lowercased()) }.reduce(self) { $0.adding($1) }
    }

    func adding(_ food: Food) -> Cookbook {
        guard let label = PlanPlate.OtherFood(food) else { return self }
        var next = self
        next.foods[food.id.lowercased()] = Ingredient(
            id: label.id, state: "ready", kind: .other, kcal: label.kcal, protein: label.protein, carbs: label.carbs, fat: label.fat,
            salt: label.salt, fibre: label.fibre, sugar: label.sugar, saturated: label.saturated, step: 5, max: 600,
            tags: Cookbook.anything, source: label.source
        )
        return next
    }
}
