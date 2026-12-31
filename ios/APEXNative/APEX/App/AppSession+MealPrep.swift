import Foundation

/// What `shownPlan` worked out last.
struct BoxMemory {
    let plan: MealPlan
    let facts: PlanFacts
    let today: String
    let foods: Int
    let shown: MealPlan
}

/// The boxes of a big pot (docs/MEAL-PREP.md), for every screen and for every answer from outside.
extension AppSession {
    /// The plan with the boxes in their meals. Whoever shows, counts or logs a planned meal asks here, and nobody saves it.
    func shownPlan(_ book: Cookbook) -> MealPlan? {
        guard let plan = mealPlan?.plan, plan.batches?.isEmpty == false, let facts = PlanFacts(boxesOf: data) else { return mealPlan?.plan }
        let today = data.accountDay()
        if let boxMemory, boxMemory.today == today, boxMemory.foods == book.foods.count, boxMemory.facts == facts, boxMemory.plan == plan { return boxMemory.shown }
        let shown = MealPrep.withBoxes(plan, from: today, facts, book)
        boxMemory = BoxMemory(plan: plan, facts: facts, today: today, foods: book.foods.count, shown: shown)
        return shown
    }

    /// Changes the boxes, and lets the days around them fall into place.
    func changeBoxes(_ edit: @escaping @MainActor @Sendable (MealPlan) -> MealPlan) async throws {
        try await changeMealPlan { $0.map(edit) }
        tendMealPlanSoon()
    }

    /// The pots the person does not want to cook again, by their batch.
    var potsNotAgain: [String] { planMark(.notAgain)?.split(separator: " ").map(String.init) ?? [] }

    func neverAgain(_ batch: String) {
        // Only the pots that are still there, so the mark never grows.
        let known = potsNotAgain.filter { id in mealPlan?.plan?.batches?.contains { $0.id == id } == true }
        setPlanMark(.notAgain, (known + [batch]).joined(separator: " "))
        refreshNudges()
    }

    /// "It's cooked": every box gets its place, and the clock until they have to be in the cold runs.
    func cookedPot(_ id: String, _ book: Cookbook) async throws {
        let today = data.accountDay()
        guard let facts = PlanFacts(boxesOf: data), let pot = mealPlan?.plan?.batches?.first(where: { $0.id == id }),
              pot.isWaiting else { return }
        try await changeBoxes { MealPrep.cooked($0, id, today: today, facts, book) }
        guard let batch = mealPlan?.plan?.batches?.first(where: { $0.id == id }) else { return }
        let now = CookClock.now
        CookStove.shared.cool(.init(
            batch: id, dish: batch.dish, day: pot.day, fridge: batch.boxes.count { $0.place == "fridge" }, freezer: batch.boxes.count { $0.place == "freezer" },
            from: now, at: now.addingTimeInterval(Double(MealPrep.cooling(batch, book) * 60))
        ))
    }

    /// "I ate one": logs the box as the meal it is eaten as and takes it off the count. Answers with the logged meal, for undo.
    func eatBox(_ at: MealPrep.BoxAt, _ book: Cookbook, _ words: Cookbook.Words) async throws -> UUID {
        guard let plan = mealPlan?.plan, let facts = PlanFacts(boxesOf: data) else { throw CancellationError() }
        let today = data.accountDay(), meal = MealPrep.eatenAs(at, plan, today: today, facts, book)
        let logged = try await logPlate(at.batch.portions["me"] ?? [], named: MealPlanNames(plan, words).dish(at.batch.dish), as: meal, on: today, book, words)
        await takeBox(at.ref, on: today, as: meal)
        return logged
    }

    /// The meal was logged, so its box is gone. Whoever logs a meal of a pot nobody called cooked has cooked it.
    func takeBox(_ ref: MealPlan.BoxRef?, on day: String, as meal: String) async {
        guard let ref, let planBook, let facts = PlanFacts(boxesOf: data) else { return }
        let today = data.accountDay()
        // The log has it already. When this phone cannot keep the change, a tap on the mark still can.
        try? await changeBoxes { plan in
            guard let at = MealPrep.find(ref, in: plan) else { return plan }
            let cooked = at.box.place == "pot" ? MealPrep.cooked(plan, ref.batch, today: today, facts, planBook.book) : plan
            return MealPrep.ate(cooked, ref, on: day, as: meal)
        }
    }

    /// The meal is out of the log again, and with it goes back the box it came from.
    func putBoxBack(after meal: LoggedMeal) async {
        guard let batches = mealPlan?.plan?.batches, let kind = PlanFacts.meal(of: meal), let planBook else { return }
        let eaten = batches.flatMap { batch in
            batch.boxes.filter { $0.of == "me" && $0.gone?.how == "eaten" && $0.gone?.day == meal.localDate && ($0.gone?.meal ?? batch.meal) == kind }
                .map { MealPrep.BoxAt(batch: batch, box: $0) }
        }
        let left = data.loggedMeals.count { $0.id != meal.id && $0.userID == meal.userID && $0.localDate == meal.localDate && PlanFacts.meal(of: $0) == kind }
        // A snack next to the box is no box. It is told by its calories.
        guard let at = eaten.first(where: { abs(PlanPlate.totals($0.batch.portions["me"] ?? [], planBook.book).kcal - meal.totalKcal) < 2 })
            ?? (left < eaten.count ? eaten.first : nil) else { return }
        try? await changeBoxes { MealPrep.putBack($0, at.ref) }
    }
}

extension UserSettings {
    /// The switch "Show my boxes", on until the person says otherwise. The same key as on the website.
    var showsBoxes: Bool { addons["simple_show_boxes"]?.boolValue != false }
}
