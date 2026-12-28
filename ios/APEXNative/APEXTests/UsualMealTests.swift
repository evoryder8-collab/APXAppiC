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
        var items = try XCTUnwrap(suggestions(data).first).items
        XCTAssertEqual(items.foodNames(in: [known], language: .german), ["Haferflocken", "Food"], "An unknown food keeps the name it was saved with")
        items[0].personalLabel = "Mine"
        XCTAssertEqual(items.foodNames(in: [known], language: .german), ["Mine", "Food"])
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

    // MARK: - The two hints of the meal page

    func testOnlyAMealThatRepeatsCountsAsReady() throws {
        var data = DashboardData.empty
        add([(skyr, 200), (oats, 50)], daysAgo: 2, to: &data)
        let built = try XCTUnwrap(suggestions(data).first).items
        XCTAssertFalse(UsualMeal.offers(built, in: suggestions(data)), "Eaten on one day before this one")
        add([(oats, 60), (skyr, 180)], daysAgo: 4, to: &data)
        XCTAssertTrue(UsualMeal.offers(built, in: suggestions(data)))
        XCTAssertTrue(UsualMeal.offers(built.reversed(), in: suggestions(data)), "In any order, with any amounts")
        XCTAssertFalse(UsualMeal.offers(Array(built.prefix(1)), in: suggestions(data)))
        XCTAssertFalse(UsualMeal.offers([], in: suggestions(data)))
    }

    func testTheMealBuiltByHandIsKeptPerAccountAndFoundAgainOnItsRow() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function)), other = UUID()
        defaults.removePersistentDomain(forName: #function)
        var data = DashboardData.empty
        func byHand(_ block: String = "breakfast", of person: UUID? = nil) -> UUID? {
            UsualMeal.builtByHand(block: block, ownerID: person ?? owner, data: data, defaults: defaults)
        }
        for day in 1...3 { add([(skyr, 200)], daysAgo: day, to: &data) }
        XCTAssertNil(byHand())
        let yesterday = try XCTUnwrap(data.loggedMeals.first).id
        UsualMeal.rememberBuiltByHand(yesterday, ownerID: owner, defaults: defaults)
        XCTAssertEqual(byHand(), suggestions(data).first?.id)
        XCTAssertNil(byHand("lunch"), "Another meal has its own row.")
        XCTAssertNil(byHand(of: other))
        add([(skyr, 200)], daysAgo: 0, slot: "dinner", to: &data)
        XCTAssertNotNil(byHand())
        add([(skyr, 200)], daysAgo: 0, to: &data)
        XCTAssertNil(byHand(), "This morning it took one tap, so last time is another meal.")
    }

    func testADailyFoodWasEatenInThisMealOnEachOfTheLastThreeDays() {
        var data = DashboardData.empty
        func daily(_ block: String = "breakfast") -> Set<String> {
            UsualMeal.dailyFoods(block: block, before: today, ownerID: owner, data: data)
        }
        for day in 1...2 { add([(skyr, 200), (oats, 50)], daysAgo: day, to: &data) }
        add([(skyr, 200)], daysAgo: 3, slot: "dinner", to: &data)
        add([(skyr, 200)], daysAgo: 3, owner: UUID(), to: &data)
        add([(skyr, 200)], daysAgo: 0, to: &data)
        add([(skyr, 200)], daysAgo: 4, to: &data)
        XCTAssertEqual(daily(), [], "Two days in this meal, another meal, another person, today and a gap")
        add([(skyr, 150)], daysAgo: 3, to: &data)
        XCTAssertEqual(daily(), [skyr.uuidString.lowercased()])
        XCTAssertEqual(daily("dinner"), [])
    }

    func testThePickerStartsWithTheFavouritesOfTheMealThenItsHistory() {
        let foods = ["Apple", "Bread", "Curd", "Dates", "Egg"].map { name -> Food in
            var food = APEXDebugFixture.dashboard().foods[0]
            food.name = name
            return food
        }
        func preference(_ index: Int, used: Int, favourite: Bool = false) -> (String, FoodPreference) {
            (foods[index].id.lowercased(), FoodPreference(
                id: UUID(), userID: owner, foodID: UUID(uuidString: foods[index].id)!, personalName: nil, aliases: [],
                favourite: favourite, usualAmount: nil, usualUnit: nil, usageCount: used, lastUsedAt: nil, hidden: false
            ))
        }
        // Dates and Curd are stars of this meal, Egg only of another one. Apple was never used.
        let preferences = Dictionary(uniqueKeysWithValues: [
            preference(1, used: 9), preference(2, used: 1), preference(3, used: 4, favourite: true), preference(4, used: 0, favourite: true),
        ])
        func names(_ favourites: [Int], ranked: [Int], mode: MealMemory.Mode = .daily) -> [String] {
            MealMemory.startingFoods(
                ranked: ranked.map { foods[$0] }, foods: foods, preferences: preferences,
                favourites: Set(favourites.map { foods[$0].id.lowercased() }), mode: mode
            ).map(\.name)
        }
        XCTAssertEqual(names([], ranked: [4, 1, 2]), ["Egg", "Bread", "Curd", "Dates"], "No star: the history as it was")
        XCTAssertEqual(names([3, 2], ranked: [4, 1, 2]), ["Curd", "Dates", "Egg", "Bread"])
        XCTAssertEqual(names([3], ranked: [4, 1], mode: .weekly), ["Dates", "Egg", "Bread"], "A weekday's list holds its history and the stars")
        XCTAssertEqual(names([], ranked: []), ["Bread", "Dates", "Curd", "Egg"])
    }

    // MARK: - When a meal was finished

    /// A person whose day runs in this zone, wherever the phone is.
    private func data(in zone: String, blocks: [String: String] = [:]) -> DashboardData {
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.settings?.addons["time_zone"] = .string(zone)
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array(blocks.sorted { $0.key < $1.key }.map {
            .object(["id": .string($0.key), "kind": .string($0.key), "time": .string($0.value), "enabled": .bool(true)])
        })])
        return data
    }

    private func moment(_ text: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: text)) }

    func testAMealIsFinishedNowNearItsOwnTimeAndAtItsOwnTimeOtherwise() throws {
        let tokyo = data(in: "Asia/Tokyo", blocks: ["breakfast": "09:30"])
        func finished(_ kind: String, _ now: String, on day: String = "2026-12-28") throws -> Date {
            MealBlocks.finishTime(of: kind, on: day, now: try moment(now), data: tokyo)
        }
        // 09:30 in Tokyo is 00:30 in Greenwich.
        XCTAssertEqual(try finished("breakfast", "2026-12-28T03:20:00Z"), try moment("2026-12-28T03:20:00Z"))
        XCTAssertEqual(try finished("breakfast", "2026-12-28T04:00:00Z"), try moment("2026-12-28T00:30:00Z"))
        XCTAssertEqual(try finished("breakfast", "2026-12-28T00:30:00Z", on: "2026-12-26"), try moment("2026-12-26T00:30:00Z"))
        // Lunch was never moved, so it keeps the app's own 13:00.
        XCTAssertEqual(try finished("lunch", "2026-12-28T12:00:00Z"), try moment("2026-12-28T04:00:00Z"))
        // A meal without a block is eaten now, or at noon of a day that is over.
        XCTAssertEqual(try finished("brunch", "2026-12-28T12:00:00Z"), try moment("2026-12-28T12:00:00Z"))
        XCTAssertEqual(try finished("brunch", "2026-12-28T12:00:00Z", on: "2026-12-20"), try moment("2026-12-20T03:00:00Z"))
    }

    func testAfterMidnightALateDinnerStaysOnItsDayAndAClockTimeMeansTheRightNight() throws {
        let zurich = data(in: "Europe/Zurich", blocks: ["dinner": "22:00"])
        let now = try moment("2026-12-28T23:40:00Z") // 00:40 on the 29th
        XCTAssertEqual(MealBlocks.finishTime(of: "dinner", on: "2026-12-28", now: now, data: zurich), now)
        func picked(_ kind: String, _ clock: String, now: Date = now) throws -> Date {
            MealBlocks.finishTime(of: kind, on: "2026-12-28", picked: try moment(clock), now: now, data: zurich)
        }
        XCTAssertEqual(try picked("dinner", "2026-12-29T22:50:00Z"), try moment("2026-12-28T22:50:00Z"), "Never tomorrow evening")
        XCTAssertEqual(try picked("dinner", "2026-12-28T23:10:00Z"), try moment("2026-12-28T23:10:00Z"), "00:10 is this night")
        XCTAssertEqual(try picked("breakfast", "2026-12-28T23:10:00Z"), try moment("2026-12-27T23:10:00Z"), "00:10 is before breakfast")
        XCTAssertEqual(try picked("dinner", "2026-12-28T23:10:00Z", now: try moment("2026-12-28T20:00:00Z")),
                       try moment("2026-12-27T23:10:00Z"), "A night still to come was not eaten in")
    }

    func testTheClockChangeDoesNotMoveAMeal() throws {
        // On 28 March 2027 Zurich has no 02:30. 07:00 is five hours after midnight in Greenwich, not six.
        let zurich = data(in: "Europe/Zurich")
        XCTAssertEqual(MealBlocks.finishTime(of: "breakfast", on: "2027-03-28", now: try moment("2027-03-28T18:00:00Z"), data: zurich),
                       try moment("2027-03-28T05:00:00Z"))
    }
}
