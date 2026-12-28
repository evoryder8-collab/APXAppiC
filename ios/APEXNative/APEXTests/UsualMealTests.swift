import XCTest
@testable import APEX

final class UsualMealTests: XCTestCase {
    private let owner = UUID()
    private let today = "2026-12-28" // a Monday
    private let skyr = UUID(), oats = UUID(), eggs = UUID(), toast = UUID()

    private func add(
        _ foods: [(UUID, Double)], daysAgo: Int, slot: String = "breakfast", at time: String = "07:10",
        kcal100: Double = 100, owner other: UUID? = nil, brand: String? = nil, to data: inout DashboardData
    ) {
        let id = UUID(), day = APEXDateMath.adding(days: -daysAgo, to: today)
        data.loggedMeals.append(LoggedMeal(
            id: id, userID: other ?? owner, localDate: day, mealSlot: slot, displayName: slot.capitalized,
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: "\(day)T\(time):00Z",
            clientIdempotencyKey: "ios-meal-op-\(id)", loggedAs: "custom",
            totalKcal: 0, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
        ))
        for (order, food) in foods.enumerated() {
            data.loggedFoodEntries.append(LoggedFoodEntry(
                id: UUID(), mealID: id, userID: other ?? owner, foodID: food.0, sortOrder: order,
                snapshotName: "Food", snapshotBrand: brand, snapshotPreparationState: "as_sold",
                snapshotNutritionBasis: "per_100g", snapshotKcal100: kcal100, snapshotProtein100: 10,
                snapshotCarbs100: 10, snapshotFat100: 2, quantity: food.1, unit: "g", equivalentAmount: food.1,
                kcal: kcal100 * food.1 / 100, proteinG: 0, carbsG: 0, fatG: 0
            ))
        }
    }

    private func suggestions(_ data: DashboardData, block: String = "breakfast") -> [UsualMeal.Suggestion] {
        UsualMeal.suggestions(block: block, on: today, ownerID: owner, data: data)
    }

    func testTheMealThatRepeatsIsOfferedWithTheAmountsOfTheLastTime() throws {
        var data = DashboardData.empty
        for day in 2...6 { add([(skyr, 200), (oats, 50)], daysAgo: day, to: &data) }
        add([(oats, 60), (skyr, 250)], daysAgo: 1, to: &data) // the same foods in another order
        add([(eggs, 120)], daysAgo: 1, slot: "lunch", to: &data)
        let first = try XCTUnwrap(suggestions(data).first)
        XCTAssertEqual(first.basis, .usual(days: 6))
        XCTAssertEqual(first.items.map(\.foodID), [oats, skyr])
        XCTAssertEqual(first.items.map(\.quantity), [60, 250])
        XCTAssertEqual(first.kcal, 310, accuracy: 0.01)
        XCTAssertEqual(suggestions(data, block: "lunch").first?.basis, .last(day: "2026-12-27"))
        XCTAssertTrue(suggestions(data, block: "dinner").isEmpty)
    }

    func testAMealIsNamedInThePersonsLanguage() throws {
        var data = DashboardData.empty
        for day in 1...2 { add([(oats, 60), (skyr, 200)], daysAgo: day, to: &data) }
        let known = Food(
            id: oats.uuidString.lowercased(), ownerUserID: nil, name: "Rolled oats", namesI18n: ["de": "Haferflocken"], brand: nil,
            barcode: nil, source: "apex_cache", providerProductID: nil, externalImageURL: nil, packageQuantity: nil,
            nutritionBasis: "per_100g", preparationState: "dry", kcal100: 370, protein100: 13, carbs100: 59, fat100: 7,
            fibre100: nil, sugar100: nil, saturatedFat100: nil, salt100: nil, servingAmount: nil, servingUnit: nil,
            servingGramsOrML: nil, pieceGramsOrML: nil, confidence: "verified"
        )
        var meal = try XCTUnwrap(suggestions(data).first)
        XCTAssertEqual(meal.foodNames(in: [known], language: .german), ["Haferflocken", "Food"], "An unknown food keeps the name it was saved with")
        meal = UsualMeal.Suggestion(
            id: meal.id, blockKind: meal.blockKind, name: meal.name,
            items: meal.items.map { var item = $0; item.personalLabel = "Mine"; return item },
            basis: meal.basis
        )
        XCTAssertEqual(meal.foodNames(in: [known], language: .german), ["Mine", "Mine"])
    }

    func testANewHabitReplacesAnOldOneWithinAWeek() {
        var data = DashboardData.empty
        for day in 1...28 { add(day <= 5 ? [(eggs, 120)] : [(skyr, 200)], daysAgo: day, to: &data) }
        XCTAssertEqual(suggestions(data).map { $0.items.first?.foodID }, [eggs, skyr])
        var earlier = DashboardData.empty
        for day in 1...28 { add(day <= 2 ? [(eggs, 120)] : [(skyr, 200)], daysAgo: day, to: &earlier) }
        XCTAssertEqual(suggestions(earlier).first?.items.first?.foodID, skyr, "Two days are not a new habit yet")
    }

    func testWhatRepeatsComesBeforeWhatWasEatenOnceAndOldSingleMealsAreForgotten() {
        var data = DashboardData.empty
        add([(toast, 80)], daysAgo: 1, to: &data)
        add([(skyr, 200)], daysAgo: 12, to: &data)
        add([(skyr, 200)], daysAgo: 14, to: &data)
        add([(eggs, 120)], daysAgo: 8, to: &data)
        XCTAssertEqual(suggestions(data).map(\.basis), [.usual(days: 2), .last(day: "2026-12-27")])
    }

    func testOnlyThePersonsOwnRealMealsWithCaloriesAreOffered() {
        var data = DashboardData.empty
        for day in 1...3 {
            add([(skyr, 200)], daysAgo: day, owner: UUID(), to: &data)
            add([(oats, 50)], daysAgo: day, brand: "APEX plan", to: &data)
            add([(eggs, 120)], daysAgo: day, kcal100: 0, to: &data)
        }
        add([(toast, 80)], daysAgo: 0, to: &data) // today's own meal is not a habit
        XCTAssertTrue(suggestions(data).isEmpty)
    }

    func testSnackAndEveningRecoveryStayApart() {
        var data = DashboardData.empty
        add([(skyr, 200)], daysAgo: 1, slot: "post_workout", to: &data)
        XCTAssertTrue(suggestions(data, block: "snack").isEmpty)
        XCTAssertEqual(suggestions(data, block: "post_workout").count, 1)
    }

    func testWeeklyMemoryOffersWhatThisWeekdayUsuallyHolds() throws {
        var data = DashboardData.empty
        for day in 1...6 { add([(skyr, 200)], daysAgo: day, to: &data) }
        for day in [7, 14] { add([(eggs, 120)], daysAgo: day, to: &data) }
        XCTAssertEqual(suggestions(data).first?.items.first?.foodID, skyr)
        data.settings = APEXDebugFixture.dashboard().settings
        data.settings?.addons["meal_memory_mode"] = .string("weekly")
        XCTAssertEqual(suggestions(data).map { $0.items.first?.foodID }, [eggs])
    }

    func testAOneTapMealIsANewMealFinishedNowOrAtItsOwnTime() throws {
        var data = DashboardData.empty
        for day in 1...2 { add([(skyr, 200)], daysAgo: day, to: &data) }
        let suggestion = try XCTUnwrap(suggestions(data).first)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = data.accountTimeZone
        func clock(_ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: hour, minute: minute)))
        }
        let near = UsualMeal.draft(suggestion, on: today, now: try clock(8, 20), data: data)
        XCTAssertEqual(near.finishedAt, try clock(8, 20))
        let late = UsualMeal.draft(suggestion, on: today, now: try clock(15, 0), data: data)
        XCTAssertEqual(late.finishedAt, try clock(7, 0), "Breakfast logged in the afternoon was eaten in the morning")
        XCTAssertNotEqual(near.id, suggestion.id)
        XCTAssertNil(near.replaceMealID)
        XCTAssertEqual(near.localDate, today)
        XCTAssertEqual(near.mealSlot, "breakfast")
        XCTAssertNotEqual(near.clientIdempotencyKey, late.clientIdempotencyKey)
    }
}
