import UserNotifications
import XCTest
@testable import APEX

/// Cook once, eat for days: what the card counts, what a tap changes, and what the evening says. Whether the days and limits are right
/// is asked in MealPrepTests, together with the website.
@MainActor
final class PrepScreenTests: XCTestCase {
    private let owner = UUID()
    /// Quick turkey and bean chili. It freezes well, and milk is in it.
    private let chili = "TX136"

    override func setUp() async throws {
        let language = LanguageState.shared.language
        CookStove.shared.open(nil)
        CookStove.shared.cooled()
        addTeardownBlock { @MainActor in
            CookStove.shared.cooled()
            LanguageState.shared.language = language
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
        }
        LanguageState.shared.language = .english
        EntitlementStore.shared.resetAccount()
    }

    /// Whoever only plans dinner, at the last minute of the day, so that it is still to come whenever this test runs.
    private var zone = "Europe/Zurich"
    private func account(dinner: String = "23:59", supplements: [Supplement] = []) -> DashboardData {
        var data = APEXDebugFixture.dashboard(userID: owner)
        APEXDebugFixture.nextCard("plan", in: &data)
        data.settings?.addons["time_zone"] = .string(zone)
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array(["breakfast", "lunch", "snack", "post_workout", "dinner"].map {
            .object(["id": .string($0), "time": .string(dinner), "enabled": .bool($0 == "dinner")])
        })])
        (data.loggedMeals, data.loggedFoodEntries, data.supplements, data.supplementLogs, data.meals) = ([], [], supplements, [], [])
        return data
    }

    /// A plan with so many dinners from one pot, cooked on `day` or still waiting for it.
    private func pot(_ count: Int, of dish: String? = nil, on day: String, waits: Bool = false, in plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook) throws -> MealPlan {
        let cooking = try XCTUnwrap(Cooking.shared), dish = try XCTUnwrap(book.findDish(dish ?? chili))
        let batch = MealPrep.batch("pot", MealPrep.pot(dish, "dinner", count, plan, facts, book, cooking), "dinner", on: day, count: count)
        let next = MealPlanFlow.withPot(plan, batch, today: day, facts, book)
        return waits ? next : MealPrep.cooked(next, "pot", today: day, facts, book)
    }

    /// Where the phone of `cooked` keeps its files.
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    /// Six dinners, cooked today or in a pot that waits since `day`.
    private func cooked(waitsSince day: String? = nil) async throws -> (AppSession, AccountOperationLease) {
        addTeardownBlock { [root] in try? FileManager.default.removeItem(at: root) }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        session.data = account()
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in }
        session.route = .portal
        await APEXDebugFixture.planMeals(in: session)
        let book = try XCTUnwrap(Cookbook.shared), known = await session.planFacts(book), facts = try XCTUnwrap(known), today = session.data.accountDay()
        let plan = try pot(6, on: day ?? today, waits: day != nil, in: XCTUnwrap(session.mealPlan?.plan), facts, book)
        try await session.changeMealPlan { _ in plan }
        await session.readPlanMenu()
        return (session, try XCTUnwrap(session.accountOperationLease()))
    }

    private func count(_ session: AppSession) throws -> BoxCount? {
        let book = try XCTUnwrap(session.planBook?.book), facts = try XCTUnwrap(PlanFacts(boxesOf: session.data))
        return BoxCount.all(try XCTUnwrap(session.mealPlan?.plan), today: session.data.accountDay(), facts, book).first
    }

    private func dinners(_ session: AppSession) -> [LoggedMeal] {
        session.data.loggedMeals.filter { $0.localDate == session.data.accountDay() && MealBlocks.kind(for: $0) == "dinner" }
    }

    private var today: String { account().accountDay() }

    /// Noon of a day, far from every midnight.
    private func noon(_ day: String) throws -> Date { try XCTUnwrap(APEXDateMath.date(from: day)).addingTimeInterval(43_200) }

    private func batch(_ session: AppSession) throws -> MealPlan.Batch { try XCTUnwrap(session.mealPlan?.plan?.batches?.first) }

    /// The fridge and the freezer in the call of the clock.
    private var called: [Int]? { CookStove.shared.cooling.map { [$0.fridge, $0.freezer] } }

    // MARK: - From the pot into the boxes

    func testADinnerLoggedFromThePotPutsItsBoxesIntoTheColdLikeItsCooked() async throws {
        let day = today, (session, operation) = try await cooked(waitsSince: day), book = try XCTUnwrap(session.planBook?.book)
        let dinner = try XCTUnwrap(session.planMenu?.meal("dinner", on: day, ownerID: owner, data: session.data))
        XCTAssertEqual(dinner.planned?.box, .init(batch: "pot", id: "me-1"))
        _ = try await session.logUsualMeal(dinner, on: day, operation: operation)
        let batch = try batch(session), cooling = try XCTUnwrap(CookStove.shared.cooling)
        XCTAssertEqual(batch.day, day)
        XCTAssertEqual(batch.boxes.map(\.place), ["fridge", "fridge", "fridge", "freezer", "freezer", "freezer"], "the same places as before the first bite")
        XCTAssertEqual([cooling.fridge, cooling.freezer], [2, 3], "the one that is eaten goes nowhere")
        XCTAssertEqual(cooling.at.timeIntervalSince(cooling.from), Double(MealPrep.cooling(batch, book) * 60), accuracy: 0.01)
    }

    func testADinnerLoggedADayLateDatesThePotOnItsOwnDayAndCallsNobody() async throws {
        let day = today, yesterday = PlanNumbers.addDays(day, -1), (session, _) = try await cooked(waitsSince: yesterday)
        await session.takeBox(.init(batch: "pot", id: "me-1"), on: yesterday, as: "dinner")
        let batch = try batch(session), book = try XCTUnwrap(session.planBook?.book)
        XCTAssertEqual(batch.day, yesterday)
        XCTAssertEqual(batch.boxes.first?.gone?.day, yesterday)
        XCTAssertEqual(MealPrep.goodUntil(batch.boxes[1], batch, book), PlanNumbers.addDays(day, 1), "not one day more because the tap came late")
        XCTAssertNil(CookStove.shared.cooling)
    }

    func testBoxesFilledAfterMidnightCountFromTheEveningAtTheStove() async throws {
        // Somewhere it is between one and two at night. A dinner of twelve hours ago is forgotten, so it has to be the evening before.
        let utc = Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: .now).hour ?? 0, east = utc > 13 ? 25 - utc : 1 - utc
        zone = "Etc/GMT\(east > 0 ? "-" : "+")\(abs(east))"
        let day = today, yesterday = PlanNumbers.addDays(day, -1), (session, _) = try await cooked(waitsSince: yesterday)
        let book = try XCTUnwrap(session.planBook?.book), waiting = try batch(session)
        let meal = CookStove.Meal(day: yesterday, meal: "dinner", pot: .init(dish: chili, foods: try XCTUnwrap(waiting.portions["me"]), way: .original), appliances: [],
                                  learned: [:], touched: .now)
        CookStove.shared.start(0, of: meal, now: .now - 3 * 3_600)
        try await session.fillBoxes(of: .init(meal: meal, mine: [], plates: 6, batch: "pot"), book)
        let batch = try batch(session)
        XCTAssertEqual(batch.day, yesterday)
        XCTAssertEqual(batch.boxes.map(\.place), ["fridge", "fridge", "freezer", "freezer", "freezer", "freezer"], "for today and tomorrow, because nobody eats yesterday")
        XCTAssertEqual(called, [2, 4])
        XCTAssertNil(CookStove.shared.cooking)
    }

    func testTheClockCountsTheBoxesThatAreLeft() async throws {
        let day = today, (session, _) = try await cooked(waitsSince: day), book = try XCTUnwrap(session.planBook?.book)
        try await session.cookedPot("pot", book)
        XCTAssertEqual(called, [3, 3])
        try await session.changeBoxes { MealPrep.ate($0, .init(batch: "pot", id: "me-1"), on: day, as: "dinner") }
        XCTAssertEqual(called, [2, 3])
        try await session.changeBoxes { MealPrep.putBack($0, .init(batch: "pot", id: "me-1")) }
        XCTAssertEqual(called, [3, 3])
        let pot = try batch(session), all = pot.boxes.map { MealPrep.BoxAt(batch: pot, box: $0) }
        try await session.changeBoxes { MealPrep.putAway($0, all, today: day) }
        XCTAssertNil(called, "nothing is left to put away")
    }

    func testNotCookedYetKeepsTheClockUntilItIsSaved() async throws {
        let (session, _) = try await cooked(waitsSince: today), book = try XCTUnwrap(session.planBook?.book)
        try await session.cookedPot("pot", book)
        let clock = try XCTUnwrap(CookStove.shared.cooling)
        // A file where the folder of the plan was: nothing can be kept.
        try FileManager.default.removeItem(at: root)
        try Data().write(to: root)
        do {
            try await session.uncookPot(clock)
            XCTFail("it was not saved")
        } catch {}
        XCTAssertEqual(CookStove.shared.cooling, clock)
        XCTAssertFalse(try batch(session).isWaiting)
        try FileManager.default.removeItem(at: root)
        try await session.uncookPot(clock)
        XCTAssertNil(CookStove.shared.cooling)
        XCTAssertTrue(try batch(session).isWaiting)
    }

    func testOnlyAPotNobodyCookedHasNothingToHeat() async throws {
        let (session, _) = try await cooked(waitsSince: today), book = try XCTUnwrap(session.planBook?.book)
        func heat() throws -> String? { PrepSay.heat(.init(batch: try batch(session), box: try XCTUnwrap(batch(session).boxes.first))) }
        XCTAssertNil(try heat())
        try await session.cookedPot("pot", book)
        XCTAssertNotNil(try heat())
    }

    func testABoxThatCannotBeFrozenAndHasNoMealLeftIsGivenAwayInTime() throws {
        let book = try XCTUnwrap(Cookbook.shared), goal = MealPlan.DayGoal(kcal: 2_134, protein: 156, carbs: 245, fat: 59), monday = "2026-12-28"
        let dish = try XCTUnwrap(book.dishes.first { dish in
            let keeps = MealPrep.keeps(dish.id, dish.foods, book)
            return dish.meal == "dinner" && MealPrep.suitsBoxes(dish, book) && !keeps.freezes && keeps.days == 2
        })
        func over(_ count: Int, of dish: String, at now: String) throws -> String? {
            let facts = PlanFacts(goal: goal, lowest: 1_500, meals: [.init(meal: "dinner", time: "19:00")], now: now)
            let plan = try pot(count, of: dish, on: monday, in: .draft(for: goal, in: .english, seed: 1), facts, book), batch = try XCTUnwrap(plan.batches?.first)
            let days = Dictionary(uniqueKeysWithValues: MealPrep.prepDays(plan, from: monday, facts, book).map { ($0.at.box.id, $0.day) })
            return PrepSay.over(batch, days, monday, plan, book)
        }
        XCTAssertNil(try over(3, of: dish.id, at: "18:00"), "one for tonight and two more")
        XCTAssertEqual(try over(3, of: dish.id, at: "23:30"), "One box is left over. Eat it by Wednesday or give it away.")
        XCTAssertEqual(try over(4, of: dish.id, at: "23:30"), "2 boxes are left over. Eat them by Wednesday or give them away.")
        XCTAssertNil(try over(6, of: chili, at: "23:30"), "the freezer keeps them")
    }

    func testAPotThatNewAnswersTookOutIsNamedWithWhatItHolds() throws {
        let book = try XCTUnwrap(Cookbook.shared), words = try XCTUnwrap(Cookbook.words(.english)), goal = MealPlan.DayGoal(kcal: 2_134, protein: 156, carbs: 245, fat: 59)
        let facts = PlanFacts(goal: goal, lowest: 1_500, meals: [.init(meal: "dinner", time: "19:00")])
        let before = try pot(6, on: "2027-01-03", waits: true, in: .draft(for: goal, in: .english, seed: 1), facts, book)
        var now = before
        now.answers.leaveOut = ["milk"]
        XCTAssertTrue(PrepSay.gone(before, now, book, words).isEmpty, "it is still there")
        now.batches = []
        XCTAssertEqual(PrepSay.gone(before, now, book, words), ["The pot for Sunday is gone. It holds milk and lactose."])
        (now.answers.leaveOut, now.answers.diet) = ([], .vegetarian)
        XCTAssertEqual(PrepSay.gone(before, now, book, words), ["The pot for Sunday is gone. It holds turkey mince."])
        var twice = before
        twice.batches?[0].portions["me"] = [.init("gizzard_raw", 80), .init("gizzard", 40)]
        XCTAssertEqual(PrepSay.gone(twice, now, book, words), ["The pot for Sunday is gone. It holds chicken gizzards."])
        now.answers.diet = .everything
        XCTAssertTrue(PrepSay.gone(before, now, book, words).isEmpty, "somebody took it out")
        LanguageState.shared.language = .german
        now.answers.leaveOut = ["milk"]
        XCTAssertEqual(PrepSay.gone(before, now, book, words), ["Der Topf für Sonntag ist weg. Er enthält Milch und Laktose."])
    }

    // MARK: - The card

    func testTheCardCountsWhereTheBoxesAreAndUntilWhen() async throws {
        let (session, _) = try await cooked(), today = session.data.accountDay(), count = try XCTUnwrap(count(session))
        XCTAssertEqual([count.left, count.fridge, count.freezer], [6, 3, 3])
        XCTAssertEqual(count.until, PlanNumbers.addDays(today, 5))
        XCTAssertEqual(count.marks.map(\.day), (0..<6).map { PlanNumbers.addDays(today, $0) })
        XCTAssertEqual(count.marks.map(\.look), [.fridge, .fridge, .fridge, .freezer, .freezer, .freezer])
        XCTAssertEqual(PrepSay.left(fridge: count.fridge, freezer: count.freezer), "left, 3 in the fridge and 3 in the freezer")
    }

    /// A widget and the card do not wait for four weeks of meals, and must not show other days for it.
    func testTheQuickFactsGiveTheSameDaysAsTheWholeOnes() async throws {
        let (session, _) = try await cooked(), book = try XCTUnwrap(session.planBook?.book), plan = try XCTUnwrap(session.mealPlan?.plan), today = session.data.accountDay()
        let known = await session.planFacts(book), whole = try XCTUnwrap(known), quick = try XCTUnwrap(PlanFacts(boxesOf: session.data))
        XCTAssertEqual(MealPrep.withBoxes(plan, from: today, quick, book), MealPrep.withBoxes(plan, from: today, whole, book))
        XCTAssertEqual(session.shownPlan(book)?.days[today]?["dinner"]?.box, .init(batch: "pot", id: "me-1"))
        XCTAssertNil(session.mealPlan?.plan?.days[today]?["dinner"], "what is shown is never saved")
    }

    func testIAteOneLogsItsGramsTakesOneOffAndUndoPutsBothBack() async throws {
        let (session, operation) = try await cooked(), book = try XCTUnwrap(session.planBook)
        let next = try XCTUnwrap(count(session)?.next), portions = try XCTUnwrap(next.batch.portions["me"])
        let id = try await session.eatBox(next, book.book, book.words)
        let meal = try XCTUnwrap(dinners(session).first)
        XCTAssertEqual([meal.id], [id])
        XCTAssertEqual(meal.displayName, book.words.dishes[chili])
        XCTAssertEqual(session.data.loggedFoodEntries.filter { $0.mealID == id }.sorted { $0.sortOrder < $1.sortOrder }.map(\.equivalentAmount), portions.map(\.grams))
        let after = try XCTUnwrap(count(session))
        XCTAssertEqual([after.left, after.marks.count], [5, 6])
        XCTAssertEqual(after.marks.first?.look, .eaten)
        XCTAssertEqual(session.shownPlan(book.book)?.days[session.data.accountDay()]?["dinner"]?.box, .init(batch: "pot", id: "me-1"), "the eaten one, and no second dinner")

        try await session.deleteLoggedMeal(meal, operation: operation)
        XCTAssertTrue(dinners(session).isEmpty)
        XCTAssertEqual(try count(session)?.left, 6)
    }

    func testOnlyAMealWithTheCaloriesOfTheBoxPutsItBack() async throws {
        let (session, operation) = try await cooked(), day = session.data.accountDay(), book = try XCTUnwrap(session.planBook)
        let portions = try XCTUnwrap(count(session)?.next?.batch.portions["me"])
        try await session.changeBoxes { MealPrep.ate($0, .init(batch: "pot", id: "me-1"), on: day, as: "dinner") }
        func deleteAfterLogging(_ portions: [MealPlan.Portion]) async throws {
            try await session.logPlannedMeal(portions, named: "Something", as: "dinner", on: day, book.book, book.words)
            try await session.deleteLoggedMeal(XCTUnwrap(dinners(session).first), operation: operation)
        }
        try await deleteAfterLogging([.init("banana", 120)])
        XCTAssertEqual(try count(session)?.left, 5, "a banana is no box")
        try await deleteAfterLogging(portions.map { .init($0.food, $0.grams * 0.8) })
        XCTAssertEqual(try count(session)?.left, 6, "a little less of the same is still the box")
    }

    func testTheNextCardSaysWhereItIsAndItsTapTakesTheBox() async throws {
        let (session, operation) = try await cooked(), day = session.data.accountDay()
        guard case .step(let step) = NextStep.current(try XCTUnwrap(session.nextStepInput())) else { return XCTFail("no step") }
        XCTAssertEqual(session.words(for: step, on: day, workout: nil).eyebrow, "Next at 23:59 · Dinner · From the fridge")
        let topic = ReminderTopic(ownerID: owner, subject: try XCTUnwrap(session.offer(of: step, on: day)))
        let saved = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        XCTAssertEqual(try count(session)?.left, 5)
        _ = try await session.saveReminderAnswer(ReminderTopic(ownerID: owner, subject: try XCTUnwrap(saved?.subject)), with: .undo, body: "", operation: operation)
        XCTAssertEqual(try count(session)?.left, 6)
    }

    func testTheMealPageKnowsItsBoxAndSomethingElseLeavesItWhereItIs() async throws {
        let (session, _) = try await cooked(), day = session.data.accountDay(), book = try XCTUnwrap(session.planBook)
        let meal = try XCTUnwrap(session.planMenu?.meal("dinner", on: day, ownerID: owner, data: session.data))
        XCTAssertEqual(MealComposerRequest.usual(meal, date: .now).box, .init(batch: "pot", id: "me-1"))
        try await session.logPlannedMeal([.init("banana", 120)], named: "Pizza", as: "dinner", on: day, book.book, book.words)
        XCTAssertEqual(dinners(session).count, 1)
        XCTAssertEqual(try count(session)?.left, 6)
    }

    func testABoxWithANewAllergyOrAnOldOneIsNeverOffered() async throws {
        let (session, _) = try await cooked(), book = try XCTUnwrap(session.planBook?.book), today = session.data.accountDay()
        var plan = try XCTUnwrap(session.mealPlan?.plan)
        let facts = try XCTUnwrap(PlanFacts(boxesOf: session.data))
        let late = try XCTUnwrap(BoxCount.all(plan, today: PlanNumbers.addDays(today, 10), facts, book).first)
        XCTAssertEqual(late.old.map(\.box.id), ["me-1", "me-2", "me-3"])
        XCTAssertEqual([late.left, late.freezer], [3, 3])
        XCTAssertEqual(late.next?.box.id, "me-4")

        plan.answers.leaveOut = ["milk"]
        let none = try XCTUnwrap(BoxCount.all(plan, today: today, facts, book).first)
        XCTAssertEqual(none.left, 0)
        XCTAssertNil(none.next)
        XCTAssertEqual(none.notFor, ["milk"])
    }

    func testSameAgainIsTheSameDishForAsManyMealsUnlessItNoLongerFits() async throws {
        let (session, _) = try await cooked(), book = try XCTUnwrap(session.planBook?.book), known = await session.planFacts(book), facts = try XCTUnwrap(known)
        var plan = try XCTUnwrap(session.mealPlan?.plan)
        let last = try XCTUnwrap(plan.batches?.first), cooking = try XCTUnwrap(Cooking.shared), today = session.data.accountDay()
        let next = await PrepModel(plan, facts, book, cooking, today: today, meal: "dinner").again(last)
        XCTAssertEqual(next?.dish, chili)
        XCTAssertEqual(next?.mine.count, 6)
        XCTAssertEqual(next?.isWaiting, true)
        XCTAssertNotEqual(next?.id, last.id)
        plan.answers.kitchens = ["thai"]
        let elsewhere = await PrepModel(plan, facts, book, cooking, today: today, meal: "dinner").again(last)
        XCTAssertEqual(elsewhere?.dish, chili, "a dish somebody asks for may come from any kitchen")
        plan.answers.leaveOut = ["milk"]
        let not = await PrepModel(plan, facts, book, cooking, today: today, meal: "dinner").again(last)
        XCTAssertNil(not, "nobody gets the milk they left out since")
    }

    // MARK: - The evening

    /// Six in the morning in Zurich on Wednesday 30 December. The pot was cooked on Monday: the box for tomorrow is the first frozen one.
    private let early = Date(timeIntervalSince1970: 1_798_606_800)

    private func evening(_ data: DashboardData, cookedOn day: String = "2026-12-28", _ edit: (inout MealPlan) -> Void = { _ in }) throws -> PlanMenu {
        let book = try XCTUnwrap(Cookbook.shared), words = try XCTUnwrap(Cookbook.words(.english)), goal = MealPlan.DayGoal(kcal: 2_134, protein: 156, carbs: 245, fat: 59)
        let facts = PlanFacts(goal: goal, lowest: 1_500, meals: [.init(meal: "dinner", time: "19:00")])
        var plan = try pot(6, on: day, in: .draft(for: goal, in: .english, seed: 1), facts, book)
        for (index, day) in ["2026-12-28", "2026-12-29"].enumerated() { plan = MealPrep.ate(plan, .init(batch: "pot", id: "me-\(index + 1)"), on: day, as: "dinner") }
        edit(&plan)
        return PlanMenu(plan: MealPrep.withBoxes(plan, from: data.accountDay(at: early), try XCTUnwrap(PlanFacts(boxesOf: data, now: early)), book),
                        book: book, words: words, others: [], nameless: "Your recipe")
    }

    private func slots(_ data: DashboardData, _ menu: PlanMenu) -> [MealReminders.Slot] {
        MealReminders.open(ownerID: owner, data: data, plan: menu, now: early).filter(\.isAboutBoxes)
    }

    func testTheEveningSaysOneThingAtTheTimeOfTheLastReminder() throws {
        var data = account(dinner: "19:00")
        data.settings?.notificationsOn = false
        let menu = try evening(data), slots = slots(data, menu)
        XCTAssertEqual(slots.map(\.day), ["2026-12-30", "2026-12-31"], "tomorrow counts on today's box being eaten")
        XCTAssertEqual(slots.map(\.minute), [19 * 60 + 30, 19 * 60 + 30], "also when the reminders for meals are off")
        XCTAssertEqual(slots.first?.subject, .boxes(thaw: [.init(batch: "pot", id: "me-4")], freeze: [], again: nil))
        let first = try XCTUnwrap(slots.first)
        XCTAssertEqual(MealReminderCopy.title(first, plan: menu, .shared), "Take tomorrow's box out: \(try XCTUnwrap(menu.words.dishes[chili]))")
        XCTAssertEqual(MealReminderCopy.body(first, usual: nil, supplements: [], plan: menu, .shared),
                       "Freezer to fridge now, then you only warm it up tomorrow. 3 dinners left, enough until Saturday.")

        data.settings?.notificationsOn = true
        data.supplements = [Supplement(id: UUID(), userID: owner, name: "Magnesium", dose: "", timing: "clock", clockTime: "21:30", offsetMinutes: nil,
                                       groupLabel: "Before bed", trainingDaysOnly: false, sortOrder: 0)]
        XCTAssertEqual(self.slots(data, menu).map(\.minute), [21 * 60 + 30, 21 * 60 + 30])
        data.settings?.addons["simple_show_boxes"] = .bool(false)
        XCTAssertTrue(self.slots(data, menu).isEmpty, "whoever switched the boxes off hears nothing of them")
    }

    func testCookingAgainIsAskedOnTheSameEveningAndNeverForAPotTheyPutAway() throws {
        let data = account(dinner: "19:00")
        var menu = try evening(data) { plan in
            for id in ["me-3", "me-4"] { plan = MealPrep.ate(plan, .init(batch: "pot", id: id), on: "2026-12-29", as: "dinner") }
            plan = MealPrep.ate(plan, .init(batch: "pot", id: "me-5"), on: "2026-12-29", as: "dinner")
        }
        let slot = try XCTUnwrap(slots(data, menu).first)
        guard case .boxes(let thaw, let freeze, "dinner") = slot.subject else { return XCTFail("\(slot.subject)") }
        XCTAssertTrue(thaw.isEmpty && freeze.isEmpty)
        XCTAssertEqual(MealReminderCopy.title(slot, plan: menu, .shared), "Cook again tomorrow?")
        menu.notAgain = ["pot"]
        XCTAssertTrue(slots(data, menu).filter { $0.day == slot.day }.isEmpty)
        (menu.notAgain, menu.mayCook) = ([], false)
        XCTAssertTrue(slots(data, menu).filter { $0.day == slot.day }.isEmpty)
    }

    func testNothingIsSaidAboutTheLastBoxOfAPotTheyLeaveOutNow() throws {
        let data = account(dinner: "19:00")
        func said(_ edit: (inout MealPlan) -> Void) throws -> [String] {
            let said = PrepSay.tonight([], [], again: "dinner", on: "2026-12-30", try evening(data, edit))
            return [said.title, said.body]
        }
        XCTAssertEqual(try said { _ in }, ["Cook again tomorrow?", "You run out on Saturday. One tap, and the shopping list is ready."])
        XCTAssertEqual(try said { $0.answers.leaveOut = ["milk"] }, ["Cook again tomorrow?", ""])
    }

    func testTheReminderHasAPhotoAndTwoButtonsAndWaitsAnHourOnce() async throws {
        let data = account(dinner: "19:00"), menu = try evening(data), scheduler = RecordingNudgeNotificationScheduler(), suite = "PrepScreenTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let centre = NudgeCenter(notificationScheduler: scheduler, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        centre.activate(ownerID: owner)
        // The reminders for meals were never allowed on this phone. This one belongs to the pot.
        let all = MealReminders.open(ownerID: owner, data: data, plan: menu, now: early)
        await centre.refresh([], slots: all, data: data, plan: menu, now: early, timeZone: data.accountTimeZone)?.value
        func buttons(_ request: UNNotificationRequest) -> [String]? { scheduler.categories.first { $0.identifier == request.content.categoryIdentifier }?.actions.map(\.title) }
        let name = { NudgeCenter.notificationIdentifier(ownerID: self.owner, name: $0) }
        let request = try XCTUnwrap(scheduler.addedRequests.first { $0.identifier == name("boxes.2026-12-30.evening") })
        XCTAssertFalse(scheduler.addedRequests.contains { $0.identifier.contains("meal.") })
        XCTAssertEqual((request.trigger as? UNCalendarNotificationTrigger)?.dateComponents.hour, 19)
        XCTAssertEqual(buttons(request), ["Done", "In an hour"])
        XCTAssertEqual(request.content.attachments.count, 1)
        let topic = try XCTUnwrap(ReminderTopic(userInfo: request.content.userInfo))
        XCTAssertEqual(topic.subject, .boxes(day: "2026-12-30", thaw: [.init(batch: "pot", id: "me-4")], freeze: []))

        let night = early.addingTimeInterval(13.6 * 3_600)
        scheduler.pendingIdentifiers.removeAll { $0 == request.identifier }
        await centre.remindAgain(title: request.content.title, body: request.content.body, topic: topic, now: night)
        let again = try XCTUnwrap(scheduler.addedRequests.last { $0.identifier == name("boxes.2026-12-30.evening.later") })
        XCTAssertEqual(try XCTUnwrap(again.trigger as? UNTimeIntervalNotificationTrigger).timeInterval, 3_600, accuracy: 1)
        XCTAssertEqual(buttons(again), ["Done"])
    }

    func testDoneOnTheLockScreenMovesTheBoxOnceAndLeavesAnEatenOneAlone() async throws {
        let (session, operation) = try await cooked(), today = session.data.accountDay()
        func box(_ id: String) -> MealPlan.Batch.Box? { session.mealPlan?.plan?.batches?.first?.boxes.first { $0.id == id } }
        try await session.changeMealPlan { $0.map { MealPrep.ate($0, .init(batch: "pot", id: "me-5"), on: today, as: "dinner") } }
        let topic = ReminderTopic(ownerID: owner, subject: .boxes(day: today, thaw: ["me-4", "me-5"].map { .init(batch: "pot", id: $0) }, freeze: [.init(batch: "pot", id: "gone")]))
        for _ in 0..<2 {
            let note = try await session.saveReminderAnswer(topic, with: .done, body: "", operation: operation)
            XCTAssertNil(note, "done is done, nothing more to read")
            XCTAssertEqual(box("me-4")?.place, "fridge")
            XCTAssertEqual(box("me-4")?.thawed, today)
            XCTAssertEqual(box("me-5")?.place, "freezer")
            XCTAssertEqual(box("me-6")?.place, "freezer")
        }
    }

    /// The reminder lay on the lock screen all night, and the box has been thawing since the evening.
    func testDoneOnTheNextDayCountsFromTheEveningOfTheReminder() async throws {
        let (session, operation) = try await cooked(), today = session.data.accountDay()
        let topic = ReminderTopic(ownerID: owner, subject: .boxes(day: today, thaw: [.init(batch: "pot", id: "me-4")], freeze: []))
        _ = try await session.saveReminderAnswer(topic, with: .done, body: "", at: noon(PlanNumbers.addDays(today, 1)), operation: operation)
        let box = try XCTUnwrap(batch(session).boxes.first { $0.id == "me-4" })
        XCTAssertEqual([box.place, box.thawed], ["fridge", today])
    }
}
