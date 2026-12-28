import XCTest
@testable import APEX

/// When a hint helps, on each edge: a day short, a time that proves nothing, a button that was switched off.
final class TipConditionTests: XCTestCase {
    private let owner = UUID(), food = UUID()
    private let today = "2026-12-28"

    private func account() -> DashboardData {
        var data = DashboardData.empty
        let fixture = APEXDebugFixture.dashboard(userID: owner)
        data.profile = fixture.profile
        data.settings = fixture.settings
        data.settings?.addons = ["time_zone": .string("Europe/Zurich")]
        return data
    }

    private func block(_ kind: String, _ data: DashboardData) -> MealBlocks.Block {
        MealBlocks.normalized(data.settings?.addons["meal_blocks"]).first { $0.kind == kind }!
    }

    // MARK: - Water

    private func drink(_ amount: Int, daysAgo: Int, source: HydrationSource = .iPhone, kind: HydrationKind = .water,
                       by person: UUID? = nil, in data: inout DashboardData) {
        let id = UUID(), day = APEXDateMath.adding(days: -daysAgo, to: today)
        data.hydrationEvents = (data.hydrationEvents ?? []) + [HydrationEvent(
            id: id, userID: person ?? owner, clientIdempotencyKey: "\(id)", localDate: day, occurredAt: "\(day)T11:00:00Z", amountML: amount,
            kind: kind, paletteToken: "aqua", iconToken: "drop.fill", source: source, createdAt: day, updatedAt: day
        )]
    }

    private func button(_ amount: Int, enabled: Bool = true) -> HydrationPreset {
        HydrationPreset(id: UUID(), userID: owner, name: "Glass", amountML: amount, kind: .water, paletteToken: "aqua",
                        iconToken: "drop.fill", sortOrder: 0, enabled: enabled, createdAt: today, updatedAt: today)
    }

    private func water(_ data: DashboardData) -> Int? { Tip.waterButtonML(on: today, ownerID: owner, data: data) }

    func testAnAmountOnThreeDaysOfTwoWeeksAsksForAButton() {
        var data = account()
        drink(330, daysAgo: 0, in: &data)
        drink(330, daysAgo: 0, in: &data)
        drink(330, daysAgo: 4, in: &data)
        XCTAssertNil(water(data), "Three drinks on two days")
        var late = data
        drink(330, daysAgo: 14, in: &late)
        XCTAssertNil(water(late), "The third day is longer ago than two weeks")
        drink(330, daysAgo: 13, in: &data)
        XCTAssertEqual(water(data), 330)
    }

    func testAButtonTheServerRefusesIsNotOffered() {
        var data = account()
        for day in 0...3 { drink(9, daysAgo: day, in: &data) }
        XCTAssertNil(water(data))
        for day in 0...2 { drink(10, daysAgo: day, in: &data) }
        XCTAssertEqual(water(data), 10)
    }

    func testOnlyWaterTypedOnThisPersonsPhoneCounts() {
        var data = account()
        for day in 0...2 {
            drink(330, daysAgo: day, source: .watch, in: &data)
            drink(340, daysAgo: day, kind: .tea, in: &data)
            drink(350, daysAgo: day, by: UUID(), in: &data)
        }
        XCTAssertNil(water(data))
    }

    func testAnAmountWithAButtonIsNotOfferedEvenIfItIsSwitchedOff() {
        var data = account()
        for day in 0...2 { drink(330, daysAgo: day, in: &data) }
        data.hydrationPresets = [button(250), button(330)]
        XCTAssertNil(water(data))
        data.hydrationPresets = [button(250), button(330, enabled: false)]
        XCTAssertNil(water(data), "The person decided against it")
        data.hydrationPresets = nil
        XCTAssertNil(water(data), "The buttons of this account are not known")
        data.hydrationPresets = [button(250)]
        for day in 0...3 { drink(700, daysAgo: day, in: &data) }
        XCTAssertEqual(water(data), 700, "The one on more days")
    }

    // MARK: - Meals

    /// `times` are Zurich's winter clock, the first one is yesterday's.
    private func eat(_ times: [String], slot: String = "breakfast", in data: inout DashboardData) {
        for (index, time) in times.enumerated() where !time.isEmpty {
            let id = UUID(), day = APEXDateMath.adding(days: -index - 1, to: today)
            data.loggedMeals.append(LoggedMeal(
                id: id, userID: owner, localDate: day, mealSlot: slot, displayName: slot.capitalized, sourcePresetID: nil,
                sourcePlannedMealID: nil, loggedAt: "\(day)T\(time)+01:00", clientIdempotencyKey: "ios-\(id)", loggedAs: "custom",
                totalKcal: 200, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
            ))
            data.loggedFoodEntries.append(LoggedFoodEntry(
                id: UUID(), mealID: id, userID: owner, foodID: food, sortOrder: 0, snapshotName: "Food",
                snapshotBrand: nil, snapshotPreparationState: "as_sold", snapshotNutritionBasis: "per_100g",
                snapshotKcal100: 100, snapshotProtein100: 10, snapshotCarbs100: 10, snapshotFat100: 2,
                quantity: 200, unit: "g", equivalentAmount: 200, kcal: 200, proteinG: 20, carbsG: 20, fatG: 4
            ))
        }
    }

    private func time(_ times: [String], planned: String = "07:00") -> String? {
        var data = account()
        eat(times, in: &data)
        var breakfast = block("breakfast", data)
        breakfast.time = planned
        return Tip.mealTime(of: breakfast, on: today, ownerID: owner, data: data)
    }

    func testABreakfastThatIsAlwaysLateAsksToBeMoved() {
        let late = ["08:24:10", "08:31:20", "08:36:05", "08:28:40", "08:33:15"]
        XCTAssertEqual(time(late), "08:30")
        XCTAssertNil(time(Array(late.dropLast())), "A day short")
        XCTAssertEqual(time(["", ""] + late), "08:30", "Five of seven days")
        XCTAssertNil(time(["", "", ""] + late), "The fifth is eight days ago")
        XCTAssertEqual(time(late, planned: "09:20"), "08:30", "Always early counts as well")
    }

    func testATimeThatProvesNothingIsLeftOut() {
        let late = ["08:24:10", "08:31:20", "08:36:05", "08:28:40"]
        XCTAssertNil(time(late + ["07:00:00"]), "Saved long after breakfast, the meal carries the planned time")
        XCTAssertEqual(time(late + ["08:33:15", "07:00:00"]), "08:30")
        XCTAssertNil(time(Array(repeating: "08:30:00", count: 5)), "Breakfast was planned for 08:30 until yesterday")
    }

    func testAnUnsteadyOrNearlyRightTimeStays() {
        XCTAssertNil(time(["08:00:10", "08:31:20", "08:36:05", "08:28:40", "09:10:15"]), "One lies more than half an hour from the middle")
        XCTAssertEqual(time(["08:00:10", "08:01:20", "08:30:05", "08:59:40", "09:00:15"]), "08:30")
        XCTAssertNil(time(["07:40:10", "07:41:20", "07:44:05", "07:46:40", "07:47:15"]), "44 minutes")
        XCTAssertEqual(time(["07:40:10", "07:41:20", "07:45:05", "07:46:40", "07:47:15"]), "07:45")
    }

    func testAnotherMealAndAnotherDaySayNothingAboutBreakfast() {
        var data = account()
        eat(["08:24:10", "08:31:20", "08:36:05", "08:28:40", "08:33:15"], slot: "lunch", in: &data)
        XCTAssertNil(Tip.mealTime(of: block("breakfast", data), on: today, ownerID: owner, data: data))
        XCTAssertEqual(Tip.mealTime(of: block("lunch", data), on: today, ownerID: owner, data: data), "08:30")
        XCTAssertNil(Tip.mealTime(of: block("lunch", data), on: today, ownerID: UUID(), data: data))
    }

    private func reminds(_ times: [String], change: (inout DashboardData) -> Void = { _ in }) -> Bool {
        var data = account()
        eat(times, in: &data)
        change(&data)
        return Tip.mealReminder(of: block("breakfast", data), on: today, ownerID: owner, data: data)
    }

    func testABreakfastAtItsTimeCanBeLoggedFromTheLockScreen() {
        let steady = ["07:04:10", "06:51:20", "07:16:05", "07:08:40", "06:57:15"]
        XCTAssertTrue(reminds(steady))
        XCTAssertTrue(reminds(steady + ["11:00:00"]), "One late day changes nothing")
        XCTAssertFalse(reminds(Array(steady.dropLast())), "A day short")
        XCTAssertFalse(reminds(steady.dropLast() + ["07:00:00"]), "Exactly the planned time proves nothing")
        XCTAssertFalse(reminds(steady.dropLast() + ["07:46:10"]), "46 minutes")
        XCTAssertFalse(reminds(steady) { $0.loggedFoodEntries = [] }, "The lock screen has no meal it could log")
    }

    func testTheTwoMealHintsNeverHoldAtOnce() {
        var data = account()
        eat(["07:44:10", "07:44:20", "07:45:05", "07:45:40", "07:45:50"], in: &data)
        let breakfast = block("breakfast", data)
        XCTAssertEqual(Tip.mealTime(of: breakfast, on: today, ownerID: owner, data: data), "07:45")
        XCTAssertFalse(Tip.mealReminder(of: breakfast, on: today, ownerID: owner, data: data), "It would ring at the wrong time")
    }
}
