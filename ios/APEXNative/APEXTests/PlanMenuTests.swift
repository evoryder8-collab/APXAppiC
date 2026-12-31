import XCTest
@testable import APEX

/// The dish of the meal plan where the app offers a meal with one tap.
final class PlanMenuTests: XCTestCase {
    private let owner = UUID(), today = "2026-12-30"
    private let book = Cookbook.shared!, words = Cookbook.words(.english)!

    private func dish(_ meal: String, _ index: Int = 0) -> MealPlan.Dish {
        let dish = book.dishes.filter { $0.meal == meal }[index]
        return .init(dish: dish.id, foods: dish.foods, way: .original)
    }

    private func menu(_ days: [String: [String: MealPlan.Dish]], recipes: [MealPlan.Recipe] = [], others: [Food] = []) -> PlanMenu {
        var plan = MealPlan.draft(for: .init(kcal: 2_200, protein: 150, carbs: 230, fat: 70), in: .english, seed: 1)
        (plan.days, plan.recipes) = (days, recipes)
        return PlanMenu(plan: plan, book: book, words: words, others: others, nameless: "Your recipe")
    }

    private func suggestions(_ data: DashboardData, _ menu: PlanMenu?) -> [UsualMeal.Suggestion] {
        UsualMeal.suggestions(block: "dinner", on: today, ownerID: owner, data: data, plan: menu)
    }

    private func eat(_ foods: [(UUID?, Double)], daysAgo: Int, slot: String = "dinner", in data: inout DashboardData) {
        let id = UUID(), day = APEXDateMath.adding(days: -daysAgo, to: today)
        data.loggedMeals.append(LoggedMeal(
            id: id, userID: owner, localDate: day, mealSlot: slot, displayName: slot.capitalized, sourcePresetID: nil,
            sourcePlannedMealID: nil, loggedAt: "\(day)T19:00:00Z", clientIdempotencyKey: "ios-\(id)", loggedAs: "custom",
            totalKcal: 0, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
        ))
        for (order, food) in foods.enumerated() {
            data.loggedFoodEntries.append(LoggedFoodEntry(
                id: UUID(), mealID: id, userID: owner, foodID: food.0, sortOrder: order, snapshotName: "Food", snapshotBrand: nil,
                snapshotPreparationState: "as_sold", snapshotNutritionBasis: "per_100g", snapshotKcal100: 100, snapshotProtein100: 10,
                snapshotCarbs100: 10, snapshotFat100: 2, quantity: food.1, unit: "g", equivalentAmount: food.1,
                kcal: food.1, proteinG: 0, carbsG: 0, fatG: 0
            ))
        }
    }

    private func scanned(_ id: UUID) -> Food {
        Food(
            id: id.uuidString.lowercased(), ownerUserID: owner, name: "Scanned sauce", namesI18n: [:], brand: nil, barcode: nil,
            source: "private", providerProductID: nil, externalImageURL: nil, packageQuantity: nil, nutritionBasis: "per_100g",
            preparationState: "as_sold", kcal100: 120, protein100: 3, carbs100: 10, fat100: 7, fibre100: nil, sugar100: nil,
            saturatedFat100: nil, salt100: nil, servingAmount: nil, servingUnit: nil, servingGramsOrML: nil, pieceGramsOrML: nil,
            confidence: "complete"
        )
    }

    func testThePlannedDinnerNeedsNoHistoryAndHasEveryFoodWithItsGrams() throws {
        let planned = dish("dinner"), menu = menu([today: ["dinner": planned]])
        let offered = suggestions(.empty, menu)
        XCTAssertEqual(offered.count, 1)
        let meal = try XCTUnwrap(offered.first)
        XCTAssertEqual(meal.planned, planned)
        XCTAssertEqual(meal.name, words.dishes[planned.dish])
        XCTAssertEqual(meal.items.map(\.foodID), planned.foods.map { book.foods[$0.food]?.id })
        for (item, portion) in zip(meal.items, planned.foods) { XCTAssertEqual(item.equivalentAmount, portion.grams, accuracy: 0.01) }
        XCTAssertTrue(UsualMeal.suggestions(block: "lunch", on: today, ownerID: owner, data: .empty, plan: menu).isEmpty)
        XCTAssertTrue(suggestions(.empty, nil).isEmpty)
    }

    func testEveryDishOfTheCookbookCanBeLogged() {
        for each in book.dishes {
            let menu = menu([today: ["dinner": .init(dish: each.id, foods: each.foods, way: .original)]])
            XCTAssertEqual(suggestions(.empty, menu).first?.items.count, each.foods.count, each.id)
        }
    }

    func testAHabitThatIsNewerThanThePlanGoesFirstAndAnOlderOneLast() {
        let new = UUID(), old = UUID(), planned = dish("dinner")
        let days = Dictionary(uniqueKeysWithValues: (0...5).map { (APEXDateMath.adding(days: -$0, to: today), ["dinner": planned]) })
        func order(newOn new: (UUID, [Int])) -> [String] {
            var data = DashboardData.empty
            for day in 7...12 { eat([(old, 300)], daysAgo: day, in: &data) }
            for day in new.1 { eat([(new.0, 250)], daysAgo: day, in: &data) }
            return suggestions(data, menu(days)).map { $0.planned != nil ? "plan" : $0.items.first?.foodID == old ? "old" : "new" }
        }
        XCTAssertEqual(order(newOn: (new, [1, 3, 5])), ["new", "plan", "old"])
        XCTAssertEqual(order(newOn: (new, [1, 3])).first, "plan", "Two days are no habit yet")
        XCTAssertEqual(order(newOn: (new, [5, 6, 13])).first, "plan", "Days before the plan do not count")
    }

    func testEatingWhatWasPlannedIsNoHabitAgainstThePlan() {
        let first = dish("dinner"), second = dish("dinner", 1)
        var days = Dictionary(uniqueKeysWithValues: (1...4).map { (APEXDateMath.adding(days: -$0, to: today), ["dinner": first]) })
        days[today] = ["dinner": second]
        var data = DashboardData.empty
        for day in 1...4 { eat(first.foods.map { (book.foods[$0.food]?.id, $0.grams) }, daysAgo: day, in: &data) }
        let offered = suggestions(data, menu(days))
        XCTAssertEqual(offered.map(\.planned?.dish), [second.dish, nil])
        days[today] = ["dinner": first]
        XCTAssertEqual(suggestions(data, menu(days)).map(\.planned?.dish), [first.dish], "The same foods stand there once")
    }

    func testWhatIsEatenDuringABreakIsNoHabitAgainstThePlan() {
        let holiday = UUID(), planned = dish("dinner")
        var data = DashboardData.empty
        for day in 1...3 { eat([(holiday, 500)], daysAgo: day, in: &data) }
        func first(_ daysAgo: [Int]) -> MealPlan.Dish? {
            let days = Dictionary(uniqueKeysWithValues: daysAgo.map { (APEXDateMath.adding(days: -$0, to: today), ["dinner": planned]) })
            return suggestions(data, menu(days)).first?.planned
        }
        XCTAssertEqual(first([0, 4, 5]), planned, "The three days have no meals of the plan")
        XCTAssertNil(first([0, 1, 2, 3, 4, 5]), "Eaten in place of the planned dinner it is one")
    }

    func testAnOldReminderOpensTheDinnerThatThePlanHasNow() throws {
        let read = dish("dinner"), now = dish("dinner", 1)
        let offer = try XCTUnwrap(suggestions(.empty, menu([today: ["dinner": read]])).first).offer
        let topic = ReminderTopic(ownerID: owner, subject: .meal(day: today, kind: "dinner", usual: offer))
        func opens(_ menu: PlanMenu) -> MealPlan.Dish? {
            guard case .meal(today, "dinner", let usual) = topic.place(in: .empty, plan: menu) else { return nil }
            return usual?.planned
        }
        XCTAssertEqual(opens(menu([today: ["dinner": now]])), now)
        XCTAssertNil(opens(menu([today: ["lunch": dish("lunch")]])), "Left out since, so the page opens without it")
    }

    @MainActor
    func testNoFoodOfADishStandsInTheListWithNothing() throws {
        let language = LanguageState(.english), say = PlateSay(words: words, language: language)
        for each in book.dishes {
            for item in book.items(each.foods, words) {
                XCTAssertNil(say.amount(item).wholeMatch(of: #/0\D*/#), "\(each.id) \(item.name) \(item.equivalentAmount)")
            }
        }
        XCTAssertEqual([0.1, 0.25, 0.4, 0.5, 2.5, 9.6, 12.4].map(say.grams), ["0.1", "0.3", "0.4", "0.5", "2.5", "9.5", "12"].map { "\($0)\u{A0}g" })
        var drink = scanned(UUID())
        drink.nutritionBasis = "per_100ml"
        let items = book.items([.init(drink.id, 250)], words, others: [drink])
        XCTAssertEqual(items.map(say.amount), ["250\u{A0}ml"])
    }

    func testALoggedDinnerClosesThePlannedOneWhateverWasEaten() {
        var data = DashboardData.empty
        let menu = menu([today: ["dinner": dish("dinner"), "snack": dish("snack")]])
        XCTAssertEqual(MealBlocks.asked(on: today, ownerID: owner, data: data, plan: menu).map(\.kind), ["breakfast", "lunch", "snack", "dinner"])
        XCTAssertFalse(MealBlocks.asked(on: today, ownerID: owner, data: data).map(\.kind).contains("snack"))
        eat([(UUID(), 400)], daysAgo: 0, in: &data)
        XCTAssertTrue(suggestions(data, menu).isEmpty)
        XCTAssertNotNil(menu.meal("dinner", on: today, ownerID: owner, data: data), "The Predefined List still shows it")
    }

    func testWhatThisPhoneCannotLogWholeIsNotOffered() {
        var unknownDish = dish("dinner"), unknownFood = dish("dinner")
        unknownDish.dish = "a-dish-from-next-year"
        unknownFood.foods.append(.init(UUID().uuidString.lowercased(), 100))
        XCTAssertTrue(suggestions(.empty, menu([today: ["dinner": unknownDish]])).isEmpty)
        XCTAssertTrue(suggestions(.empty, menu([today: ["dinner": unknownFood]])).isEmpty)
        var data = DashboardData.empty
        let planned = dish("dinner"), food = book.foods[planned.foods[0].food]!.id
        data.foodPreferences = [FoodPreference(id: UUID(), userID: owner, foodID: food, aliases: [], favourite: false, usageCount: 0, hidden: true)]
        XCTAssertTrue(suggestions(data, menu([today: ["dinner": planned]])).isEmpty, "The person deleted one of its foods")
    }

    func testAnOwnRecipeHasItsNameAndItsScannedFood() throws {
        let sauce = UUID(), foods: [MealPlan.Portion] = [.init(sauce.uuidString.lowercased(), 80)] + dish("dinner").foods.prefix(1)
        let recipe = MealPlan.Recipe(id: UUID().uuidString.lowercased(), name: "Sunday pasta", serves: 2, meal: "dinner", foods: foods)
        let day = [today: ["dinner": MealPlan.Dish(dish: "own:\(recipe.id)", foods: foods, way: .original)]]
        let meal = try XCTUnwrap(suggestions(.empty, menu(day, recipes: [recipe], others: [scanned(sauce)])).first)
        XCTAssertEqual(meal.name, "Sunday pasta")
        XCTAssertEqual(meal.items.first?.foodID, sauce)
        XCTAssertEqual(suggestions(.empty, menu(day, others: [scanned(sauce)])).first?.name, "Your recipe")
        XCTAssertTrue(suggestions(.empty, menu(day, recipes: [recipe])).isEmpty, "A meal without one of its foods would be too small")
        XCTAssertEqual(menu([:], recipes: [recipe]).plan.foreignFoods, [sauce], "A recipe nobody planned yet needs its foods too")
    }

    func testAYesGivenLaterLogsWhatWasRead() throws {
        let read = dish("dinner"), day = [today: ["dinner": read]]
        let offer = try XCTUnwrap(suggestions(.empty, menu(day)).first).offer
        let sent = try JSONDecoder().decode(ReminderTopic.Offer.self, from: JSONEncoder().encode(offer))
        XCTAssertEqual(sent, offer)
        var bent = read
        bent.foods[0].grams += 25
        let later = UsualMeal.offered(sent, block: "dinner", on: today, ownerID: owner, data: .empty, plan: menu([today: ["dinner": bent]]))
        XCTAssertEqual(later?.offer, offer)
        let old = try JSONDecoder().decode(ReminderTopic.Offer.self, from: Data(#"{"foods":["a"],"kcal":300}"#.utf8))
        XCTAssertNil(old.planned, "A note from before the plan stays readable")
    }

    func testTheReminderNamesTheDishAndAlsoASnackThatIsPlanned() async throws {
        let planned = dish("dinner"), menu = menu([today: ["dinner": planned, "snack": dish("snack")]])
        let slots = ["dinner", "snack"].map { MealReminders.Slot(day: today, minute: 1_140, subject: .meal(kind: $0)) }
        let usual = await MealReminders.usualMeals(for: slots, ownerID: owner, data: .empty, plan: menu, language: .english)
        XCTAssertEqual(usual.count, 2)
        let dinner = try XCTUnwrap(usual[slots[0].key])
        XCTAssertEqual(dinner.dish, words.dishes[planned.dish])
        XCTAssertEqual(dinner.offer.planned, planned)
    }

    func testTheWrittenPlanOfAProgrammeKeepsItsPlace() {
        var data = DashboardData.empty
        data.meals = [Meal(id: UUID(), userID: owner, time: "19:00", name: "Dinner", foods: "Eggs and oats", kcal: 610,
                           proteinG: 42, fatG: 28, carbsG: 50, fullDaysOnly: false, sortOrder: 1)]
        XCTAssertNil(MealReminders.usualMeal(kind: "dinner", on: today, ownerID: owner, data: data, plan: menu([today: ["dinner": dish("dinner")]])))
    }
}

/// The same with a signed-in account around it.
@MainActor
final class PlanDoorTests: XCTestCase {
    private let owner = UUID()

    override func setUp() async throws {
        let language = LanguageState.shared.language
        addTeardownBlock { @MainActor in
            LanguageState.shared.language = language
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
        }
        LanguageState.shared.language = .english
        EntitlementStore.shared.resetAccount()
    }

    /// Never logged a meal, and has a week from the engine with a dinner for today.
    private func planner() async throws -> (AppSession, AccountOperationLease) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var data = APEXDebugFixture.dashboard(userID: owner)
        APEXDebugFixture.nextCard("plan", in: &data)
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        session.data = data
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in }
        session.route = .portal
        await APEXDebugFixture.planMeals(in: session)
        await session.readPlanMenu()
        return (session, try XCTUnwrap(session.accountOperationLease()))
    }

    private func step(_ session: AppSession) throws -> NextStep.Step {
        guard case .step(let step) = NextStep.current(try XCTUnwrap(session.nextStepInput())) else { throw CancellationError() }
        return step
    }

    private func dinners(_ session: AppSession) -> [LoggedMeal] {
        session.data.loggedMeals.filter { $0.localDate == session.data.accountDay() && MealBlocks.kind(for: $0) == "dinner" }
    }

    func testOneTapLogsThePlannedDinnerOnceAndUndoTakesItOut() async throws {
        let (session, operation) = try await planner(), day = session.data.accountDay()
        let planned = try XCTUnwrap(session.mealPlan?.plan?.days[day]?["dinner"]), step = try step(session)
        let words = session.words(for: step, on: day, workout: nil), name = try XCTUnwrap(session.planBook?.words.dishes[planned.dish])
        XCTAssertEqual([words.eyebrow, words.title, words.primary], ["Dinner · From your plan", name, "Yes, log it"])
        XCTAssertTrue(words.isDish, "The card shows the whole name")

        let topic = ReminderTopic(ownerID: owner, subject: try XCTUnwrap(session.offer(of: step, on: day)))
        let saved = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        let meal = try XCTUnwrap(dinners(session).first)
        XCTAssertEqual(meal.displayName, name)
        let grams = session.data.loggedFoodEntries.filter { $0.mealID == meal.id }.sorted { $0.sortOrder < $1.sortOrder }.map(\.equivalentAmount)
        XCTAssertEqual(grams, planned.foods.map(\.grams))
        XCTAssertNotEqual(try? self.step(session).id, "meal:dinner")

        let second = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        XCTAssertEqual(second?.body, "Already logged. Nothing was added.")
        XCTAssertEqual(dinners(session).count, 1)

        let receipt = ReminderTopic(ownerID: owner, subject: try XCTUnwrap(saved?.subject))
        _ = try await session.saveReminderAnswer(receipt, with: .undo, body: "", operation: operation)
        XCTAssertTrue(dinners(session).isEmpty)
        XCTAssertEqual(try self.step(session).id, "meal:dinner")
    }

    func testSiriSaysThatItCameFromThePlan() async throws {
        let (session, _) = try await planner()
        let centre = NudgeCenter(notificationScheduler: RecordingNudgeNotificationScheduler(), defaults: UserDefaults(suiteName: UUID().uuidString)!)
        let title = session.words(for: try step(session), on: session.data.accountDay(), workout: nil).title
        let answer = await session.answerLoaded(.meal("dinner"), centre: centre, language: LanguageState(.english))
        XCTAssertTrue(answer.words.hasPrefix("Logged from your plan: Dinner, \(title), "), answer.words)
        XCTAssertEqual(dinners(session).count, 1)
    }

    func testADishSwappedAMomentAgoIsTheOneThatShows() async throws {
        let (session, _) = try await planner(), day = session.data.accountDay(), revision = session.planRevision
        let now = try XCTUnwrap(session.mealPlan?.plan?.days[day]?["dinner"]?.dish)
        let other = try XCTUnwrap(session.planBook?.book.dishes.first { $0.meal == "dinner" && $0.id != now })
        try await session.changeMealPlan { plan in
            plan.map { MealPlanFlow.swapped($0, .init(day: day, meal: "dinner"), to: .init(dish: other.id, foods: other.foods, way: .original)) }
        }
        XCTAssertEqual(session.planMenu?.meal("dinner", on: day, ownerID: owner, data: session.data)?.planned?.dish, other.id)
        XCTAssertGreaterThan(session.planRevision, revision, "The card on the page looks again")
    }

    func testThePlanStandsNowhereElseThanItsCard() async throws {
        let (session, _) = try await planner(), day = session.data.accountDay(), memory = try XCTUnwrap(session.mealPlanMemory)
        let days = { session.planMenu?.plan.days.keys.sorted() ?? [] }
        XCTAssertGreaterThan(days().count, 1)
        // The paid plan is closed: today can be read, as on the page of the week.
        var closed = try XCTUnwrap(memory.record)
        closed.allowed = false
        let revision = session.planRevision
        session.mealPlanMemory = MealPlanMemory(owner: owner, record: closed)
        XCTAssertNotEqual(session.planRevision, revision, "Widgets and reminders hear of it")
        XCTAssertEqual(days(), [day])
        XCTAssertNotNil(session.planMenu?.meal("dinner", on: day, ownerID: owner, data: session.data))
        session.mealPlanMemory = memory

        let birthdate = try XCTUnwrap(session.data.profile?.birthdate)
        session.data.profile?.birthdate = PlanNumbers.addDays(day, -17 * 365)
        XCTAssertNil(session.planMenu, "No daily target")
        session.data.profile?.birthdate = birthdate
        XCTAssertNotNil(session.planMenu)

        EntitlementStore.shared.resetAccount()
        session.coachContext = CoachAccountContext(
            coach: nil, sponsorship: .init(relationshipID: UUID(), coachDisplayName: "Coach", relationshipStatus: .grace, seatState: .grace,
                                           offeredScopes: [], consentedScopes: [], graceEndsAt: nil), currentPlan: nil, capabilities: .none)
        XCTAssertNil(session.planMenu, "Nutrition is closed after the coaching has ended")
    }

    func testALunchLoggedAnywhereBendsTheRestOfTheDay() async throws {
        let (session, _) = try await planner(), day = session.data.accountDay()
        // As after a load from the server.
        session.debugConfigureSignedInOwner(owner, enableHealthImport: true)
        session.data.settings?.addons["meal_blocks"] = .object(["blocks": .array([
            .object(["id": .string("lunch"), "time": .string("00:00")]), .object(["id": .string("dinner"), "time": .string("23:59")]),
        ])])
        await session.planTending?.value
        let before = try XCTUnwrap(session.mealPlan?.plan?.days[day]?["dinner"])
        session.data.loggedMeals.append(LoggedMeal(
            id: UUID(), userID: owner, localDate: day, mealSlot: "lunch", displayName: "Wedding", sourcePresetID: nil, sourcePlannedMealID: nil,
            loggedAt: Date.now.ISO8601Format(), clientIdempotencyKey: "web-wedding", loggedAs: "custom",
            totalKcal: 1_600, totalProteinG: 40, totalCarbsG: 180, totalFatG: 80
        ))
        session.onAppEnteredBackground()
        await session.planTending?.value
        XCTAssertEqual(session.mealPlan?.plan?.days[day]?["dinner"], before, "Off the screen the phone may fall behind")

        session.debugConfigureSignedInOwner(owner, enableHealthImport: true)
        session.data.settings?.ticksOn.toggle()
        await session.planTending?.value
        XCTAssertNotEqual(session.mealPlan?.plan?.days[day]?["dinner"], before)
    }

    func testAnOldCopyOfThePlanWaitsForTheServerBeforeItGoesOn() async throws {
        let phone = try await StubPhone(signInAge: 600), id = UUID(), day = Date().apexDateKey, tomorrow = PlanNumbers.addDays(day, 1)
        let dinners = try XCTUnwrap(Cookbook.shared).dishes.filter { $0.meal == "dinner" }.prefix(2)
            .map { MealPlan.Dish(dish: $0.id, foods: $0.foods, way: .original) }
        var plan = MealPlan.draft(for: .init(kcal: 2_200, protein: 150, carbs: 230, fat: 70), in: .english, seed: 1)
        plan.days = [day: ["dinner": dinners[0]]]
        try await phone.store.saveMealPlan(PlanRecord(row: PlanRow(id: id, revision: 1, plan: try XCTUnwrap(PlanRecord.json(plan)))), for: phone.owner)
        let app = phone.app()
        await app.bootstrap()
        await app.readPlanMenu()
        await app.planTending?.value
        XCTAssertEqual(app.mealPlan?.plan, plan)

        var chosen = dinners[1]
        chosen.mine = true
        plan.days[tomorrow] = ["dinner": chosen]
        let row = PlanRow(id: id, revision: 2, plan: try XCTUnwrap(PlanRecord.json(plan)))
        let rows = StubServer.Reply.json(200, String(decoding: try JSONEncoder().encode([row]), as: UTF8.self))
        try phone.serverAnswers(APEXDebugFixture.dashboard(userID: phone.owner)) { path, _ in path.hasSuffix("/meal_plans") ? rows : nil }
        await app.refresh()
        await app.planTending?.value
        let days = try XCTUnwrap(app.mealPlan?.plan?.days)
        XCTAssertEqual(days[tomorrow]?["dinner"]?.dish, chosen.dish, "The dinner chosen on the website stays")
        XCTAssertGreaterThan(days.count, 2, "With the server's copy the plan goes on")
        await app.signOut()
    }

    /// The Watch is what starts the app, and the plan is read from its file before the yes is.
    func testAYesThatStartsTheClosedAppFindsThePlanOnThePhone() async throws {
        let phone = try await StubPhone(signInAge: 60)
        var data = APEXDebugFixture.dashboard(userID: phone.owner)
        APEXDebugFixture.nextCard("plan", in: &data)
        try await phone.store.saveDashboard(data, for: phone.owner)
        let day = data.accountDay(), book = try XCTUnwrap(Cookbook.shared)
        let dish = try XCTUnwrap(book.dishes.first { $0.meal == "dinner" })
        var plan = MealPlan.draft(for: .init(kcal: 2_200, protein: 150, carbs: 230, fat: 70), in: .english, seed: 1)
        plan.days = [day: ["dinner": .init(dish: dish.id, foods: dish.foods, way: .original)]]
        try await phone.store.saveMealPlan(PlanRecord().changed(today: day) { _ in plan }, for: phone.owner)
        try phone.serverAnswers(data) { _, _ in .noNetwork }

        let menu = PlanMenu(plan: plan, book: book, words: try XCTUnwrap(Cookbook.words(.english)), others: [], nameless: "")
        let offer = try XCTUnwrap(menu.meal("dinner", on: day, ownerID: phone.owner, data: data)).offer
        let topic = ReminderTopic(ownerID: phone.owner, subject: .meal(day: day, kind: "dinner", usual: offer))
        let yes = WatchMealMutation(ownerID: phone.owner, day: day, block: "dinner", addedAt: .now, items: [],
                                    answer: WatchMealAnswer(offer: try JSONEncoder().encode(topic), title: "", detail: nil))
        let app = phone.app()
        await app.handleWatchMealMutation(yes)
        XCTAssertEqual(dinners(app).map(\.displayName), [Cookbook.words(.english)?.dishes[dish.id]])
        await app.signOut()
    }

    func testASecondPhoneAsksForTheFoodsOfAPlannedRecipe() async throws {
        let phone = try await StubPhone(signInAge: 60), planned = UUID(), inARecipe = UUID()
        var plan = MealPlan.draft(for: .init(kcal: 2_200, protein: 150, carbs: 230, fat: 70), in: .english, seed: 1)
        plan.days = ["2026-12-30": ["dinner": .init(dish: "own:a", foods: [.init(planned.uuidString.lowercased(), 100)], way: .original)]]
        plan.recipes = [.init(id: "b", name: "Soup", serves: 1, meal: "dinner", foods: [.init(inARecipe.uuidString.lowercased(), 100)])]
        let row = PlanRow(id: UUID(), revision: 1, plan: try XCTUnwrap(PlanRecord.json(plan)))
        let rows = StubServer.Reply.json(200, String(decoding: try JSONEncoder().encode([row]), as: UTF8.self))
        try phone.serverAnswers(APEXDebugFixture.dashboard(userID: phone.owner)) { path, _ in path.hasSuffix("/meal_plans") ? rows : nil }
        let app = phone.app()
        await app.bootstrap()
        let asked = phone.server.seen.filter { $0.contains("/foods?") }.joined()
        for food in [planned, inARecipe] { XCTAssertTrue(asked.localizedCaseInsensitiveContains(food.uuidString)) }
        await app.signOut()
    }

    func testThePageOfSourcesHasEveryCredit() throws {
        let file = try XCTUnwrap(Bundle.main.url(forResource: "sources", withExtension: "json", subdirectory: "cookbook"))
        let sources = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        XCTAssertEqual(MealPlanSourcesView.credits.map { String($0.characters) }, sources.compactMap { $0["credit"] as? String })
        XCTAssertGreaterThan(sources.count, 10)
    }
}
