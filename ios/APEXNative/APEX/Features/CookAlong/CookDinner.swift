import Foundation

/// A dish the way someone cooks it: everything that goes into the pot, and what of it lands in the person's own day.
struct CookDinner: Codable, Equatable, Sendable {
    var meal: CookStove.Meal
    /// Empty when somebody else eats it.
    let mine: [MealPlan.Portion]
    /// How many plates and boxes the amounts are for.
    var plates = 1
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
        // Without the note the plan still knows the plate.
        let planned = mealPlan?.plan?.days[cooking.day]?[cooking.meal].flatMap { $0.dish == cooking.pot.dish ? $0.foods : nil }
        var dinner = kept.flatMap { $0.meal.isSame(cooking) ? $0 : nil } ?? CookDinner(meal: cooking, mine: planned ?? cooking.pot.foods)
        dinner.meal = cooking
        return dinner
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
