import XCTest
@testable import APEX

final class PlanFactsTests: XCTestCase {
    private let owner = UUID(), now = Date()
    private var today: String { APEXDebugFixture.dashboard(userID: owner).accountDay(at: now) }

    private func facts(_ data: DashboardData, now other: Date? = nil) throws -> PlanFacts? {
        PlanFacts(data, try XCTUnwrap(Cookbook.shared), now: other ?? now) { day in
            SimpleHomeLogic.trainingSchedule(in: data, on: day, coachManaged: false, followsCoach: false, includeCustom: true)
        }
    }

    private func meal(_ id: UUID = UUID(), on day: String, key: String = "", owner other: UUID? = nil) -> LoggedMeal {
        LoggedMeal(id: id, userID: other ?? owner, localDate: day, mealSlot: "lunch", displayName: "Lunch", sourcePresetID: nil,
                   sourcePlannedMealID: nil, loggedAt: "\(day)T12:00:00Z", clientIdempotencyKey: key, loggedAs: "custom",
                   totalKcal: 500, totalProteinG: 30, totalCarbsG: 50, totalFatG: 15)
    }

    private func entry(_ meal: UUID, _ food: UUID?, _ grams: Double, order: Int) -> LoggedFoodEntry {
        LoggedFoodEntry(id: UUID(), mealID: meal, userID: owner, foodID: food, sortOrder: order, snapshotName: "Something", snapshotBrand: nil,
                        snapshotPreparationState: "as_sold", snapshotNutritionBasis: "per_100g", snapshotKcal100: 100, snapshotProtein100: 10,
                        snapshotCarbs100: 10, snapshotFat100: 2, quantity: grams, unit: "g", equivalentAmount: grams, kcal: grams, proteinG: 0,
                        carbsG: 0, fatG: 0)
    }

    func testThePlateIsFittedToTheNumberOfTheNutritionPage() throws {
        let data = APEXDebugFixture.dashboard(userID: owner), shown = try XCTUnwrap(data.nutritionTargets(on: today))
        XCTAssertEqual(try facts(data)?.goal, .init(
            kcal: Double(shown.targetCalories), protein: Double(shown.proteinG), carbs: Double(shown.carbsG), fat: Double(shown.fatG)
        ))
    }

    func testTheLowestEnergyAndNoTarget() throws {
        var data = APEXDebugFixture.dashboard(userID: owner)
        XCTAssertEqual(try facts(data)?.lowest, 1500)
        data.profile?.sex = "female"
        XCTAssertEqual(try facts(data)?.lowest, 1200)
        data.profile?.birthdate = PlanNumbers.addDays(today, -17 * 365)
        XCTAssertNil(try facts(data), "The app shows no number to someone under nineteen, so there is no plan either")
        data.profile = nil
        XCTAssertNil(try facts(data))
    }

    func testMealsAndTrainingComeWithTheirTimes() throws {
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array([
            .object(["id": .string("breakfast"), "enabled": .bool(false)]), .object(["id": .string("dinner"), "enabled": .bool(true), "time": .string("20:15")]),
        ])])
        // The fixture trains on the weekday of this phone. In Samoa that is the day before the one of the account.
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = data.accountTimeZone
        for index in data.programDays.indices { data.programDays[index].weekday = (clock.component(.weekday, from: now) + 5) % 7 + 1 }
        let known = try XCTUnwrap(facts(data))
        XCTAssertEqual(known.meals.map(\.meal), ["lunch", "dinner", "snack", "post_workout"], "In the order of the website, or the shares would add up differently")
        XCTAssertEqual(known.meals.first { $0.meal == "dinner" }?.time, "20:15")
        XCTAssertEqual(known.training, [today: "19:00", PlanNumbers.addDays(today, 7): "19:00"])
        data.exercises = []
        XCTAssertEqual(try facts(data)?.training, [:], "Without a plan no day is a training day")
    }

    func testTheClockIsTheOneOfTheAccount() throws {
        let data = APEXDebugFixture.dashboard(userID: owner), evening = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-04T22:05:00Z"))
        let known = try XCTUnwrap(facts(data, now: evening))
        XCTAssertEqual(known.now, "23:05")
    }

    func testWhatWasEatenIsToldInTheFoodsOfTheCookbook() throws {
        var data = APEXDebugFixture.dashboard(userID: owner)
        let book = try XCTUnwrap(Cookbook.shared), key = try XCTUnwrap(book.dishes.first?.foods.first?.food), food = try XCTUnwrap(book.foods[key]), other = UUID(), lunch = UUID(), old = PlanNumbers.addDays(today, -57)
        data.loggedMeals = [
            meal(lunch, on: today), meal(on: today, key: "a|apex-meal-block=dinner"), meal(on: today, key: "b|apex-meal-block=custom:night-shift"),
            meal(on: today, owner: UUID()), meal(on: old), meal(on: PlanNumbers.addDays(today, 1)),
        ]
        data.loggedFoodEntries = [entry(lunch, nil, 20, order: 2), entry(lunch, food.id, 60, order: 0), entry(lunch, other, 5, order: 1)]
        data.foodPreferences = [(owner, true), (owner, false), (UUID(), true)].map { user, hidden in
            FoodPreference(id: UUID(), userID: user, foodID: hidden ? food.id : other, aliases: [], favourite: false, usageCount: 0, hidden: hidden)
        }
        let known = try XCTUnwrap(facts(data))
        XCTAssertEqual(known.eaten.map(\.meal), ["lunch", "dinner", nil])
        XCTAssertEqual(known.eaten.first?.sum, .init(kcal: 500, protein: 30, carbs: 50, fat: 15))
        XCTAssertEqual(known.eaten.first?.foods, [.init(key, 60), .init(other.uuidString.lowercased(), 5), .init("Something", 20)])
        XCTAssertEqual(known.hidden, [food.id.uuidString.lowercased()])
        let dish = try XCTUnwrap(book.dishes.first { $0.foods.contains { $0.food == key } })
        XCTAssertTrue(PlanEater.mayEat(dish, .init(), hidden: [], book))
        XCTAssertFalse(PlanEater.mayEat(dish, .init(), hidden: Set(known.hidden), book), "A hidden food is never offered")
    }

    func testOnlyAShortNightIsAReasonForTheSimplestDinner() throws {
        var data = APEXDebugFixture.dashboard(userID: owner)
        func slept(_ hours: Double, on day: String) -> MealPlan.Reason? {
            data.settings?.addons["apple_sleep_history"] = .array([.object(["date": .string(day), "hours": .number(hours)])])
            return PlanFacts.shortNight(data, now: now)
        }
        XCTAssertNil(PlanFacts.shortNight(data, now: now))
        XCTAssertEqual(slept(5.5, on: today), .init(kind: .shortNight, minutes: 330))
        XCTAssertNil(slept(6, on: today))
        XCTAssertNil(slept(0, on: today), "The watch was not worn")
        XCTAssertNil(slept(4, on: PlanNumbers.addDays(today, -1)))
    }

    func testAFirstPlanStartsInAKitchenOfThePersonsLanguage() throws {
        let kitchens = Set(try XCTUnwrap(Cookbook.shared).kitchens.map(\.id))
        for language in AppLanguage.allCases {
            let plan = MealPlan.draft(for: .init(kcal: 2000, protein: 120, carbs: 200, fat: 60), in: language, seed: 1)
            XCTAssertTrue(kitchens.isSuperset(of: plan.answers.kitchens), language.rawValue)
        }
    }
}
