import XCTest
@testable import APEX

final class NextStepTests: XCTestCase {
    private let owner = UUID()
    private let today = "2026-12-28"
    private let skyr = UUID(), eggs = UUID()

    override func invokeTest() {
        continueAfterFailure = false
        super.invokeTest()
    }

    // MARK: - What a person has

    private func account(addons: [String: JSONValue] = [:]) -> DashboardData {
        var data = DashboardData.empty
        let fixture = APEXDebugFixture.dashboard(userID: owner)
        data.profile = fixture.profile
        data.profile?.baselineDate = "2026-10-01"
        data.settings = fixture.settings
        data.settings?.addons = ["time_zone": .string("Europe/Zurich")].merging(addons) { $1 }
        return data
    }

    private func eat(_ food: UUID, slot: String, daysAgo: Int, in data: inout DashboardData) {
        let id = UUID(), day = APEXDateMath.adding(days: -daysAgo, to: today)
        data.loggedMeals.append(LoggedMeal(
            id: id, userID: owner, localDate: day, mealSlot: slot, displayName: slot.capitalized,
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: "\(day)T07:10:00Z",
            clientIdempotencyKey: "ios-meal-op-\(id)", loggedAs: "custom",
            totalKcal: 200, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
        ))
        data.loggedFoodEntries.append(LoggedFoodEntry(
            id: UUID(), mealID: id, userID: owner, foodID: food, sortOrder: 0, snapshotName: "Food",
            snapshotBrand: nil, snapshotPreparationState: "as_sold", snapshotNutritionBasis: "per_100g",
            snapshotKcal100: 100, snapshotProtein100: 10, snapshotCarbs100: 10, snapshotFat100: 2,
            quantity: 200, unit: "g", equivalentAmount: 200, kcal: 200, proteinG: 20, carbsG: 20, fatG: 4
        ))
    }

    private func habits(_ slots: [String]) -> DashboardData {
        var data = account()
        for slot in slots { for day in 1...4 { eat(skyr, slot: slot, daysAgo: day, in: &data) } }
        return data
    }

    private func supplement(_ name: String, group: String, clock: String? = nil, offset: Int? = nil) -> Supplement {
        Supplement(id: UUID(), userID: owner, name: name, dose: "1 g", timing: clock == nil ? "training" : "clock",
                   clockTime: clock, offsetMinutes: offset, groupLabel: group, trainingDaysOnly: false, sortOrder: 1)
    }

    private func take(_ supplements: [Supplement], in data: inout DashboardData) {
        data.supplementLogs += supplements.map {
            SupplementLog(id: UUID(), userID: owner, date: today, supplementID: $0.id, checkedAt: "\(today)T07:00:00Z")
        }
    }

    private func outcome(
        _ data: DashboardData, at clock: String, planned: [AdaptiveMeal] = [], workouts: [UUID] = [],
        trains: Bool = true, water: NextStep.Water? = nil, skipped: Set<String> = []
    ) -> NextStep.Outcome? {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        return NextStep.current(.init(
            data: data, ownerID: owner, day: today, minute: parts[0] * 60 + parts[1],
            planned: planned, workouts: workouts, trains: trains, water: water, skipped: skipped
        ))
    }

    /// The Watch shows the rest of the day without asking again, so each minute must say what the card would.
    func testTheRestOfTheDaySaysWhatTheCardWouldSayAtEveryMinute() {
        var data = habits(["breakfast", "lunch", "dinner"])
        data.supplements = [supplement("Creatine", group: "Morning", clock: "08:30"), supplement("Magnesium", group: "Evening")]
        // In the third the person falls behind on water in the middle of the afternoon, when nothing else is due.
        for (minute, intake, skipped) in [
            (0, 0, []), (430, 500, []), (700, 1_200, ["meal:lunch"]), (1_100, 500, ["water"]),
        ] as [(Int, Int, Set<String>)] {
            let water = NextStep.Water(intakeML: intake, targetML: 2_500, glassML: 250)
            var input = NextStep.Input(data: data, ownerID: owner, day: today, minute: minute, workouts: [UUID()], water: water, skipped: skipped)
            let rest = NextStep.restOfDay(input)
            XCTAssertGreaterThan(rest.count, 1)
            XCTAssertLessThan(rest.count, 20)
            func name(_ outcome: NextStep.Outcome?) -> String {
                if case .step(let step) = outcome { "\(step.id) \(step.isDue)" } else { "\(String(describing: outcome))" }
            }
            for later in minute..<1_440 {
                input.minute = later
                XCTAssertEqual(name(rest.last { $0.minute <= later }?.outcome), name(NextStep.current(input)), "minute \(later) from \(minute)")
            }
            if minute == 700 { XCTAssertTrue(rest.contains { name($0.outcome) == "water true" && $0.minute > 780 }) }
        }
    }

    private struct NoStep: Error {}

    private func step(_ outcome: NextStep.Outcome?) throws -> NextStep.Step {
        guard case .step(let step) = outcome else { throw NoStep() }
        return step
    }

    private func id(_ outcome: NextStep.Outcome?) -> String? {
        switch outcome {
        case .step(let step): step.id
        case .allDone: "all done"
        case nil: nil
        }
    }

    // MARK: - Meals

    func testAMorningWithAHabitOffersTheUsualBreakfast() throws {
        let step = try step(outcome(habits(["breakfast", "lunch"]), at: "07:20"))
        XCTAssertEqual(step.id, "meal:breakfast")
        XCTAssertEqual(step.minute, 420)
        XCTAssertTrue(step.isDue)
        guard case .meal(let block, .usual(let suggestion)) = step.kind else { return XCTFail("\(step.kind)") }
        XCTAssertEqual(block.kind, "breakfast")
        XCTAssertEqual(suggestion.basis, .usual(days: 4))
        XCTAssertEqual(suggestion.kcal, 200)
    }

    func testAMorningWithoutHistoryOpensTheMealPageAndMakesNothingUp() throws {
        let step = try step(outcome(account(), at: "07:20"))
        guard case .meal(let block, .unknown) = step.kind else { return XCTFail("\(step.kind)") }
        XCTAssertEqual(block.kind, "breakfast")
    }

    func testAMissedMealIsNoLongerAskedForOnceTheNextOneBegins() {
        let data = habits(["breakfast", "lunch", "dinner"])
        XCTAssertEqual(id(outcome(data, at: "12:59")), "meal:breakfast")
        XCTAssertEqual(id(outcome(data, at: "13:00")), "meal:lunch")
        XCTAssertEqual(id(outcome(data, at: "20:00")), "meal:dinner")
        var eaten = data
        eat(skyr, slot: "dinner", daysAgo: 0, in: &eaten)
        XCTAssertNil(outcome(eaten, at: "20:00"), "Breakfast and lunch were missed, so the day is not complete either")
    }

    func testALoggedMealIsDoneAndTheNextOneIsShownWithItsTime() throws {
        var data = habits(["breakfast", "lunch"])
        eat(eggs, slot: "breakfast", daysAgo: 0, in: &data)
        let step = try step(outcome(data, at: "08:00"))
        XCTAssertEqual(step.id, "meal:lunch")
        XCTAssertEqual(step.minute, 780)
        XCTAssertFalse(step.isDue)
    }

    func testSnacksAreOfferedOnlyToThoseWhoEatThemAndDoNotEndLunchForAnyoneElse() {
        XCTAssertEqual(id(outcome(habits(["lunch"]), at: "16:30")), "meal:lunch")
        XCTAssertEqual(id(outcome(habits(["lunch", "snack"]), at: "16:30")), "meal:snack")
    }

    func testAPersonsOwnMealTimesAndSwitchedOffMealsAreRespected() {
        var data = habits(["breakfast", "lunch"])
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array([
            .object(["id": .string("breakfast"), "time": .string("10:00"), "enabled": .bool(true)]),
            .object(["id": .string("lunch"), "time": .string("13:00"), "enabled": .bool(false)]),
        ])])
        XCTAssertEqual(try step(outcome(data, at: "09:00")).minute, 600)
        XCTAssertEqual(id(outcome(data, at: "14:00")), "meal:breakfast")
    }

    func testThePlannedMealIsOfferedWhereAPlanExists() throws {
        var data = habits(["breakfast"])
        let source = Meal(id: UUID(), userID: owner, time: "07:00", name: "Breakfast", foods: "Eggs and oats", kcal: 610,
                          proteinG: 42, fatG: 28, carbsG: 50, fullDaysOnly: false, sortOrder: 1)
        let plan = AdaptiveMeal(source: source, kcal: 580, proteinG: 40, fatG: 26, carbsG: 48, portionNote: "")
        guard case .meal(_, .planned(let offered)) = try step(outcome(data, at: "07:20", planned: [plan])).kind
        else { return XCTFail("the plan was not offered") }
        XCTAssertEqual(offered.kcal, 580)
        data.meals = [source]
        data.mealLogs = [MealLog(id: UUID(), userID: owner, date: today, mealID: source.id, checkedAt: "\(today)T07:00:00Z")]
        XCTAssertEqual(id(outcome(data, at: "07:20", planned: [plan])), "meal:lunch")
    }

    // MARK: - People who do not log food

    /// Has trained for weeks and never logged a meal.
    private func trainingOnly(since daysAgo: Int = 20, lastTime: Int = 3) -> DashboardData {
        var data = account()
        for day in [daysAgo, lastTime] {
            data.workoutSessions.append(WorkoutSession(
                id: UUID(), userID: owner, date: APEXDateMath.adding(days: -day, to: today), programDayID: UUID(),
                isLite: false, isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
                startedAt: nil, completedAt: nil, notes: ""
            ))
        }
        data.profile?.trainingTime = "18:00"
        return data
    }

    func testSomeoneWhoOnlyTrainsSeesTheWorkoutAndNoMeals() throws {
        let data = trainingOnly(), workout = UUID()
        XCTAssertEqual(id(outcome(data, at: "18:30", workouts: [workout])), "workout:\(workout)")
        XCTAssertEqual(id(outcome(data, at: "19:30", workouts: [workout])), "workout:\(workout)", "Dinner has begun and stays out")
        let coming = try step(outcome(data, at: "13:30", workouts: [workout]))
        XCTAssertEqual(coming.id, "workout:\(workout)", "Lunch is not asked for")
        XCTAssertFalse(coming.isDue)
        XCTAssertNil(outcome(data, at: "13:30"), "A rest day that asks for nothing is not praised for it")
        XCTAssertEqual(outcome(trainingOnly(lastTime: 0), at: "19:30"), .allDone)
        let behind = NextStep.Water(intakeML: 0, targetML: 2_700, glassML: 250)
        XCTAssertEqual(id(outcome(data, at: "13:30", water: behind)), "water")
    }

    func testANewAccountIsAskedForBreakfastUntilItIsClearThatFoodIsLeftOut() {
        XCTAssertEqual(id(outcome(account(), at: "07:20")), "meal:breakfast")
        XCTAssertEqual(id(outcome(trainingOnly(since: 14), at: "07:20")), "meal:breakfast", "Not yet older than two weeks")
        XCTAssertNil(outcome(trainingOnly(since: 15), at: "07:20"))

        var data = trainingOnly()
        eat(skyr, slot: "lunch", daysAgo: 14, in: &data)
        XCTAssertEqual(id(outcome(data, at: "07:20")), "meal:breakfast", "One meal in two weeks is enough to be asked")
        data = trainingOnly()
        data.supplementLogs = [SupplementLog(id: UUID(), userID: UUID(), date: "2026-01-01", supplementID: UUID(), checkedAt: "")]
        data.workoutSessions = []
        XCTAssertEqual(id(outcome(data, at: "07:20")), "meal:breakfast", "Another account's past says nothing about this one")
    }

    func testAnUnknownMealWaitsForTheWorkoutAndAKnownOneGoesFirst() {
        let workout = UUID()
        var data = habits(["breakfast"])
        data.supplements = [supplement("Creatine", group: "Lunch", clock: "13:00")]
        XCTAssertEqual(id(outcome(data, at: "13:10")), "supplements:780:Lunch")
        take(data.supplements, in: &data)
        XCTAssertEqual(id(outcome(data, at: "13:10")), "meal:lunch", "It is still asked for when nothing else is due")
        XCTAssertEqual(id(outcome(data, at: "19:10", workouts: [workout])), "workout:\(workout)")
        XCTAssertEqual(id(outcome(habits(["dinner"]), at: "19:10", workouts: [workout])), "meal:dinner")
    }

    // MARK: - Supplements, training and water

    func testADueMealComesBeforeAnUntickedSupplementAndTheSupplementComesNext() throws {
        var data = habits(["breakfast"])
        let wake = [supplement("Creatine", group: "Wake", clock: "06:30"), supplement("Zinc", group: "Wake", clock: "06:30")]
        data.supplements = wake
        XCTAssertEqual(id(outcome(data, at: "06:45")), "supplements:390:Wake")
        XCTAssertEqual(id(outcome(data, at: "07:20")), "meal:breakfast")
        eat(skyr, slot: "breakfast", daysAgo: 0, in: &data)
        take([wake[0]], in: &data)
        guard case .supplements("Wake", let open) = try step(outcome(data, at: "07:20")).kind else { return XCTFail("no group") }
        XCTAssertEqual(open.map(\.name), ["Zinc"], "Only what is still open is marked as taken")
        take([wake[1]], in: &data)
        XCTAssertEqual(id(outcome(data, at: "07:20")), "meal:lunch")
    }

    func testAnEarlySupplementIsNotAskedForInTheEvening() {
        var data = habits([])
        for slot in ["breakfast", "lunch", "dinner"] { eat(skyr, slot: slot, daysAgo: 0, in: &data) }
        data.supplements = [supplement("Caffeine", group: "Wake", clock: "06:30"), supplement("Magnesium", group: "Before sleep", clock: "22:30")]
        XCTAssertEqual(id(outcome(data, at: "10:00")), "supplements:390:Wake")
        XCTAssertEqual(try step(outcome(data, at: "20:00")).isDue, false, "The next one to come is shown instead")
        XCTAssertEqual(id(outcome(data, at: "22:40")), "supplements:1350:Before sleep")
    }

    func testASupplementWithoutAClockFollowsThePartOfTheDayItIsFor() {
        var data = account()
        data.supplements = [supplement("Vitamin D", group: "Morning", offset: 0), supplement("Glycine", group: "Before bed", offset: 0)]
        for slot in ["breakfast", "lunch", "dinner"] { eat(skyr, slot: slot, daysAgo: 0, in: &data) }
        XCTAssertEqual(try step(outcome(data, at: "07:00")).minute, 480, "A morning supplement does not wait for the training time")
        XCTAssertEqual(id(outcome(data, at: "14:00")), "supplements:480:Morning")
        take([data.supplements[0]], in: &data)
        XCTAssertEqual(try step(outcome(data, at: "14:00")).minute, 1_230)
    }

    func testAMorningAndAnEveningDoseUnderOneLabelAreAskedForOnTheirOwn() throws {
        var data = account()
        for slot in ["breakfast", "lunch", "dinner"] { eat(skyr, slot: slot, daysAgo: 0, in: &data) }
        let creatine = supplement("Creatine", group: "Daily core", clock: "07:00"), zinc = supplement("Zinc", group: "Daily core", clock: "07:30")
        let salt = supplement("Salt", group: "Daily core", clock: "13:00")
        data.supplements = [salt, zinc, creatine]
        guard case .supplements("Daily core", let morning) = try step(outcome(data, at: "07:10")).kind else { return XCTFail("no group") }
        XCTAssertEqual(Set(morning.map(\.name)), ["Creatine", "Zinc"], "what lies within the hour is taken together")
        XCTAssertEqual(id(outcome(data, at: "13:10")), "supplements:780:Daily core", "the one of 13:00 waits for its own time")
        XCTAssertEqual(id(outcome(data, at: "07:10", skipped: ["supplements:420:Daily core"])), "supplements:780:Daily core")
    }

    func testASupplementForTrainingDaysIsLeftOutOnARestDay() {
        var data = account()
        for slot in ["breakfast", "lunch", "dinner"] { eat(skyr, slot: slot, daysAgo: 0, in: &data) }
        data.supplements = [supplement("Citrulline", group: "Pre-workout", offset: -30)]
        data.supplements[0].trainingDaysOnly = true
        XCTAssertEqual(id(outcome(data, at: "18:40")), "supplements:1110:Pre-workout")
        XCTAssertEqual(outcome(data, at: "18:40", trains: false), .allDone)
    }

    func testOnADayWithTwoSessionsTheSecondFollowsTheFirst() {
        let morning = UUID(), evening = UUID()
        var data = account()
        for slot in ["breakfast", "lunch", "dinner"] { eat(skyr, slot: slot, daysAgo: 0, in: &data) }
        XCTAssertEqual(id(outcome(data, at: "19:10", workouts: [morning, evening])), "workout:\(morning)")
        XCTAssertEqual(id(outcome(data, at: "19:10", workouts: [evening])), "workout:\(evening)")
        XCTAssertEqual(id(outcome(data, at: "19:10", workouts: [morning, evening], skipped: ["workout:\(morning)"])), "workout:\(evening)")
    }

    func testWaterIsOfferedOnlyWhenBehindAndNeverHidesADueMeal() throws {
        var data = habits(["breakfast", "lunch"])
        let behind = NextStep.Water(intakeML: 0, targetML: 2_700, glassML: 250)
        XCTAssertEqual(id(outcome(data, at: "11:00", water: behind)), "meal:breakfast")
        eat(skyr, slot: "breakfast", daysAgo: 0, in: &data)
        // 08:00 to 21:30 is 810 minutes, so 11:00 is 180/810 of the goal.
        XCTAssertEqual(try step(outcome(data, at: "11:00", water: behind)).kind, .water(evenML: 600))
        XCTAssertEqual(id(outcome(data, at: "11:00", water: .init(intakeML: 351, targetML: 2_700, glassML: 250))), "meal:lunch")
        XCTAssertEqual(id(outcome(data, at: "07:30", water: behind)), "meal:lunch", "Nobody is behind before the day starts")
        XCTAssertEqual(id(outcome(data, at: "11:00", water: nil)), "meal:lunch")
    }

    // MARK: - The first day

    func testOnTheFirstDayWaterGoesFirstUntilSomethingIsLogged() throws {
        let water = NextStep.Water(intakeML: 0, targetML: 2_700, glassML: 250), workout = UUID()
        var data = habits([])
        data.supplements = [supplement("Creatine", group: "Wake", clock: "06:30")]
        XCTAssertEqual(id(outcome(data, at: "07:20", workouts: [workout], water: water)), "supplements:390:Wake", "Not on a later day")
        data.profile?.baselineDate = today
        for clock in ["00:05", "07:20", "19:10", "23:50"] {
            let first = try step(outcome(data, at: clock, workouts: [workout], water: water))
            XCTAssertEqual(first.kind, .water(evenML: nil), "One tap, and nobody is behind on the day they arrive")
            XCTAssertTrue(first.isDue)
        }
        XCTAssertEqual(id(outcome(data, at: "07:20", water: nil)), "supplements:390:Wake", "Water switched off is not offered")
        XCTAssertEqual(id(outcome(data, at: "07:20", water: water, skipped: ["water"])), "supplements:390:Wake")
        let glass = NextStep.Water(intakeML: 250, targetML: 2_700, glassML: 250)
        XCTAssertEqual(id(outcome(data, at: "07:20", water: glass)), "supplements:390:Wake")
        take(data.supplements, in: &data)
        XCTAssertEqual(id(outcome(data, at: "07:20", water: water)), "meal:breakfast")
    }

    // MARK: - The end of the day, other places and "Not now"

    func testTheStepsOfADoneDayAreTheOnesTheCardAskedFor() {
        var data = habits(["breakfast", "lunch", "dinner"])
        data.supplements = [supplement("Creatine", group: "Wake", clock: "06:30"), supplement("Zinc", group: "Wake", clock: "06:40"),
                            supplement("Magnesium", group: "Before sleep", clock: "22:30")]
        take(data.supplements, in: &data)
        for slot in ["breakfast", "lunch", "dinner"] { eat(skyr, slot: slot, daysAgo: 0, in: &data) }
        func steps(_ data: DashboardData, workouts: Int = 0, water: NextStep.Water? = nil) -> Int {
            NextStep.steps(.init(data: data, ownerID: owner, day: today, minute: 1_380, finishedWorkouts: workouts, water: water))
        }
        XCTAssertEqual(steps(data), 5, "Three meals and the supplements of two times")
        XCTAssertEqual(steps(data, workouts: 1, water: .init(intakeML: 2_700, targetML: 2_700, glassML: 250)), 7)
        eat(skyr, slot: "breakfast", daysAgo: 0, in: &data)
        eat(skyr, slot: "snack", daysAgo: 0, in: &data)
        XCTAssertEqual(steps(data), 5, "Neither a second breakfast nor a first snack was asked for")
        eat(skyr, slot: "snack", daysAgo: 3, in: &data)
        XCTAssertEqual(steps(data), 6, "A snack of the last weeks is asked for")
    }

    func testWhenEverythingIsLoggedTheDayIsDone() {
        var data = habits(["breakfast", "lunch", "dinner"])
        for slot in ["breakfast", "lunch", "dinner"] { eat(skyr, slot: slot, daysAgo: 0, in: &data) }
        data.supplements = [supplement("Creatine", group: "Wake", clock: "06:30")]
        take(data.supplements, in: &data)
        XCTAssertEqual(outcome(data, at: "20:00", water: .init(intakeML: 2_700, targetML: 2_700, glassML: 250)), .allDone)
        let last = NextStep.Water(intakeML: 2_600, targetML: 2_700, glassML: 250)
        XCTAssertEqual(id(outcome(data, at: "20:00", water: last)), "water", "The last glass is still open")
    }

    func testNotNowMovesOnAndNeverCallsTheDayDone() {
        let data = habits(["breakfast", "lunch", "dinner"])
        XCTAssertEqual(id(outcome(data, at: "07:20", skipped: ["meal:breakfast"])), "meal:lunch")
        XCTAssertNil(outcome(data, at: "19:20", skipped: ["meal:dinner"]))
        var eaten = data
        for slot in ["breakfast", "lunch", "dinner"] { eat(skyr, slot: slot, daysAgo: 0, in: &eaten) }
        XCTAssertNil(outcome(eaten, at: "19:20", water: .init(intakeML: 0, targetML: 2_000, glassML: 250), skipped: ["water"]))
    }

    func testNotNowIsRememberedForOneDayOfOneAccount() throws {
        let suite = "NextStepTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        NextStep.skip("meal:breakfast", on: today, ownerID: owner, defaults: defaults)
        NextStep.skip("water", on: today, ownerID: owner, defaults: defaults)
        XCTAssertEqual(NextStep.skipped(on: today, ownerID: owner, defaults: defaults), ["meal:breakfast", "water"])
        XCTAssertTrue(NextStep.skipped(on: today, ownerID: UUID(), defaults: defaults).isEmpty)
        XCTAssertTrue(NextStep.skipped(on: "2026-12-29", ownerID: owner, defaults: defaults).isEmpty)
    }

    func testTheMinuteFollowsTheAccountsTimeZoneWhereverThePhoneIs() throws {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-28T22:20:00Z"))
        XCTAssertEqual(NextStep.minute(at: instant, in: account()), 23 * 60 + 20)
        let tokyo = account(addons: ["time_zone": .string("Asia/Tokyo")])
        XCTAssertEqual(NextStep.minute(at: instant, in: tokyo), 7 * 60 + 20)
        XCTAssertEqual(tokyo.accountDay(at: instant), "2026-12-29", "It is already breakfast time of the next day there")
    }
}
