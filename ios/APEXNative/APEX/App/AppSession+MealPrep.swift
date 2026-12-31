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

    /// "It's cooked": every box gets its place, and the clock until they have to be in the cold runs. `day` is the one it left the
    /// stove on, when that was before midnight.
    func cookedPot(_ id: String, _ book: Cookbook, on day: String? = nil) async throws {
        let today = data.accountDay(), day = min(day ?? today, today)
        guard var facts = PlanFacts(boxesOf: data), let pot = mealPlan?.plan?.batches?.first(where: { $0.id == id }),
              pot.isWaiting else { return }
        // Nobody eats on a day that is over.
        if day < today { facts.eaten = facts.meals.map { .init(day: day, meal: $0.meal, sum: facts.goal, foods: []) } }
        try await changeBoxes { [facts] in MealPrep.cooked($0, id, today: day, facts, book) }
        coolBoxes(of: pot, book)
    }

    /// The clock for the boxes of a pot that was cooked just now, wherever somebody said so. `pot` is how it stood in the plan before.
    private func coolBoxes(of pot: MealPlan.Batch, _ book: Cookbook) {
        guard let batch = mealPlan?.plan?.batches?.first(where: { $0.id == pot.id }), !batch.isWaiting, batch.boxes.contains(where: { $0.gone == nil }) else { return }
        let now = CookClock.now
        CookStove.shared.cool(.init(
            batch: batch.id, dish: batch.dish, day: pot.day, fridge: batch.left(in: "fridge"), freezer: batch.left(in: "freezer"),
            from: now, at: now.addingTimeInterval(Double(MealPrep.cooling(batch, book) * 60))
        ))
    }

    /// "Not cooked yet": the boxes are a pot again, and only then nothing has to go into the cold.
    func uncookPot(_ cooling: CookStove.Cooling) async throws {
        try await changeBoxes { MealPrep.uncooked($0, cooling.batch, on: cooling.day) }
        CookStove.shared.cooled()
    }

    /// "I ate one": logs the box as the meal it is eaten as and takes it off the count. Answers with the logged meal, for undo.
    func eatBox(_ at: MealPrep.BoxAt, _ book: Cookbook, _ words: Cookbook.Words) async throws -> UUID {
        guard let plan = mealPlan?.plan, let facts = PlanFacts(boxesOf: data) else { throw CancellationError() }
        let today = data.accountDay(), meal = MealPrep.eatenAs(at, plan, today: today, facts, book)
        let logged = try await logPlate(at.batch.portions["me"] ?? [], named: MealPlanNames(plan, words).dish(at.batch.dish), as: meal, on: today, book, words)
        await takeBox(at.ref, on: today, as: meal)
        return logged
    }

    /// The meal was logged, so its box is gone. Whoever logs a meal of a pot nobody called cooked has cooked it, on the day of the meal.
    func takeBox(_ ref: MealPlan.BoxRef?, on day: String, as meal: String) async {
        guard let ref, let planBook, var facts = PlanFacts(boxesOf: data) else { return }
        // The log has this meal already. Without it the boxes go where "It's cooked" would have put them before the first bite.
        (facts.now, facts.eaten) = (nil, [])
        let today = data.accountDay(), cookedOn = min(day, today), before = mealPlan?.plan.flatMap { MealPrep.find(ref, in: $0) }
        do {
            try await changeBoxes { [facts] plan in
                guard let at = MealPrep.find(ref, in: plan) else { return plan }
                let cooked = at.box.place == "pot" ? MealPrep.cooked(plan, ref.batch, today: cookedOn, facts, planBook.book) : plan
                return MealPrep.ate(cooked, ref, on: day, as: meal)
            }
        } catch { return } // The log has it. A tap on the mark can still change the count.
        // For a pot of an earlier day a call would come too late.
        if let before, before.box.place == "pot", cookedOn == today { coolBoxes(of: before.batch, planBook.book) }
    }

    /// The meal is out of the log again, and with it goes back the box it came from.
    func putBoxBack(after meal: LoggedMeal) async {
        guard let batches = mealPlan?.plan?.batches, let kind = PlanFacts.meal(of: meal), let planBook else { return }
        let eaten = batches.flatMap { batch in
            batch.boxes.filter { $0.of == "me" && $0.gone?.how == "eaten" && $0.gone?.day == meal.localDate && ($0.gone?.meal ?? batch.meal) == kind }
                .map { MealPrep.BoxAt(batch: batch, box: $0) }
        }
        let left = data.loggedMeals.count { $0.id != meal.id && $0.userID == meal.userID && $0.localDate == meal.localDate && PlanFacts.meal(of: $0) == kind }
        func kcal(_ at: MealPrep.BoxAt) -> Double { PlanPlate.totals(at.batch.portions["me"] ?? [], planBook.book).kcal }
        func off(_ at: MealPrep.BoxAt) -> Double { abs(kcal(at) - meal.totalKcal) }
        // A snack next to the box is no box. It is told by its calories, a third more or less when an amount was changed before logging.
        guard let at = eaten.min(by: { off($0) < off($1) }), off(at) < 2 || (left < eaten.count && off(at) <= kcal(at) / 3) else { return }
        try? await changeBoxes { MealPrep.putBack($0, at.ref) }
    }
}

extension MealPlan.Batch {
    /// How many boxes are still in the fridge or in the freezer.
    func left(in place: String) -> Int { boxes.count { $0.place == place && $0.gone == nil } }
}

extension UserSettings {
    /// The switch "Show my boxes", on until the person says otherwise. The same key as on the website.
    var showsBoxes: Bool { addons["simple_show_boxes"]?.boolValue != false }
}
