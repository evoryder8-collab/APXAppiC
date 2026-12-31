import Foundation

/// A dish the way someone cooks it: everything that goes into the pot, and what of it lands in the person's own day.
struct CookDinner: Codable, Equatable, Sendable {
    var meal: CookStove.Meal
    /// Empty when somebody else eats it.
    let mine: [MealPlan.Portion]
    /// How many plates and boxes the amounts are for.
    var plates = 1
    /// The pot of the plan that goes into boxes. Nobody eats it from the stove.
    var batch: String?
}

extension CookDinner: Identifiable {
    var id: String { [meal.day, meal.meal, meal.pot.dish].joined(separator: " ") }
}

/// The time at the stove. A screen test moves it on, the way an evening goes on while the app is closed.
enum CookClock {
    static var now: Date {
        #if DEBUG
        .now + 60 * UserDefaults.standard.double(forKey: "fitr-ui-test-cook-minutes")
        #else
        .now
        #endif
    }

    /// In milliseconds, as `CookRun` counts.
    static var moment: Int { Int(now.timeIntervalSince1970 * 1000) }
}

@MainActor
extension AppSession {
    /// The dish on the stove, with the share of the person who cooks it. `CookStove` only knows the pot.
    var cookDinner: CookDinner? {
        guard let cooking = CookStove.shared.cooking else { return nil }
        let kept = planMark(.cooking).flatMap { try? JSONDecoder().decode(CookDinner.self, from: Data($0.utf8)) }
        // Without the note the plan still knows the pot or the plate.
        let batch = mealPlan?.plan?.batches?.first { $0.dish == cooking.pot.dish && $0.meal == cooking.meal && $0.day == cooking.day }
        let planned = mealPlan?.plan?.days[cooking.day]?[cooking.meal].flatMap { $0.dish == cooking.pot.dish ? $0.foods : nil }
        var dinner = kept.flatMap { $0.meal.isSame(cooking) ? $0 : nil } 
            ?? CookDinner(meal: cooking, mine: batch == nil ? planned ?? cooking.pot.foods : [], plates: batch?.boxes.count ?? 1, batch: batch?.id)
        dinner.meal = cooking
        return dinner
    }

    /// A big pot of the plan the way it goes on the stove. Nil when nobody wrote down its steps.
    func cookDinner(of batch: MealPlan.Batch, _ book: Cookbook, _ words: Cookbook.Words) -> CookDinner? {
        guard let plan = mealPlan?.plan, let cooking = Cooking.shared, let pot = MealPrep.onStove(batch, plan, book, cooking) else { return nil }
        let dinner = CookDinner(meal: .init(
            day: batch.day, meal: batch.meal, pot: .init(dish: batch.dish, foods: pot.foods, way: plan.answers.way, instead: batch.instead),
            appliances: plan.answers.appliances, learned: CookStove.shared.learned, touched: .now
        ), mine: [], plates: batch.boxes.count, batch: batch.id)
        return CookTable(dinner, book, words, self) == nil ? nil : dinner
    }

    /// The pot is off the stove and goes into its boxes.
    func fillBoxes(of dinner: CookDinner, _ book: Cookbook) async throws {
        guard let batch = dinner.batch else { return }
        let cooking = CookStove.shared.cooking.flatMap { $0.isSame(dinner.meal) ? $0 : nil }
        // The last tap at the stove may have been before midnight.
        try await cookedPot(batch, book, on: cooking.map { data.accountDay(at: $0.touched) })
        if CookStove.shared.cooking?.isSame(dinner.meal) == true {
            CookStove.shared.finish()
            setPlanMark(.cooking, nil)
        }
    }

    /// While the profile still loads nothing is known, and an account that is missing would empty the stove.
    func openStove() {
        if let owner = data.profile?.userID { CookStove.shared.open(owner) }
    }

    /// Something goes on the heat. The first tap of a dish takes the stove, so whoever calls this has asked about the one before.
    func startCooking(_ card: Int, of dinner: CookDinner) {
        if CookStove.shared.cooking?.isSame(dinner.meal) != true {
            setPlanMark(.cooking, (try? JSONEncoder().encode(dinner)).map { String(decoding: $0, as: UTF8.self) })
        }
        CookStove.shared.start(card, of: dinner.meal, now: CookClock.now)
    }

    /// Puts the own share into the day, once. False when it was there already, or when somebody else eats it.
    func eat(_ dinner: CookDinner, named name: String, _ book: Cookbook, _ words: Cookbook.Words) async throws -> Bool {
        let (day, meal) = (dinner.meal.day, dinner.meal.meal), date = min(day, data.accountDay()), foods = Set(dinner.mine.map(\.food))
        // By its name, or by its foods when it was logged in another language.
        let isThere = data.loggedMeals.contains { $0.localDate == date && MealBlocks.kind(for: $0) == meal && $0.displayName == name }
        let hasFoods = await planFacts(book)?.eaten.contains { $0.day == date && $0.meal == meal && foods.isSubset(of: $0.foods.map(\.food)) } == true
        let isNew = !foods.isEmpty && !isThere && !hasFoods
        if isNew { try await logPlannedMeal(dinner.mine, named: name, as: meal, on: day, book, words) }
        // Another dish may be on the stove while this one, a salad perhaps, never needed it.
        if CookStove.shared.cooking?.isSame(dinner.meal) == true {
            CookStove.shared.finish()
            setPlanMark(.cooking, nil)
        }
        return isNew
    }
}
