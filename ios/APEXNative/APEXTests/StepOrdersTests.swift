import UserNotifications
import XCTest
@testable import APEX

/// What is saved and what is said when a person speaks to Siri or presses the Action button.
@MainActor
final class StepOrdersTests: XCTestCase {
    private let owner = UUID()
    private let skyr = UUID(), oats = UUID()
    private let zone = TimeZone(identifier: "Europe/Zurich")!
    private let scheduler = RecordingNudgeNotificationScheduler()
    private lazy var today = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day())
    private lazy var creatine = supplement("Creatine", at: "07:00", group: "Breakfast")
    private lazy var zinc = supplement("Zinc", at: "07:30", group: "Minerals")
    private lazy var magnesium = supplement("Magnesium", at: "21:30", group: "Before bed")

    override func setUp() async throws {
        continueAfterFailure = false
        LanguageState.shared.language = .english
    }

    // MARK: A person

    private func supplement(_ name: String, at clock: String, group: String) -> Supplement {
        Supplement(id: UUID(), userID: owner, name: name, dose: "", timing: "clock", clockTime: clock, offsetMinutes: nil,
                   groupLabel: group, trainingDaysOnly: false, sortOrder: 0)
    }

    /// Skyr and oats on the last three mornings. Nothing else is known, and a workout is planned only when they train.
    private func person(_ supplements: [Supplement] = [], habit: Bool = true, trains: Bool = false) -> DashboardData {
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.settings?.addons["time_zone"] = .string(zone.identifier)
        data.settings?.addons["simple_next_card_water"] = .bool(false)
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array([
            ("breakfast", "07:00", true), ("lunch", "12:30", true), ("dinner", "19:00", true),
            ("snack", "16:00", false), ("post_workout", "21:00", false),
        ].map { .object(["id": .string($0.0), "kind": .string($0.0), "time": .string($0.1), "enabled": .bool($0.2)]) })])
        data.supplements = supplements
        (data.loggedMeals, data.loggedFoodEntries, data.mealLogs, data.supplementLogs, data.meals) = ([], [], [], [], [])
        (data.workoutSessions, data.workoutLogs, data.hydrationEvents) = ([], [], [])
        // The example plan trains on the phone's day, which can be another one than the account's.
        data.programDays = !trains ? [] : data.programDays.map { var day = $0; day.weekday = APEXDateMath.isoWeekday(today); return day }
        data.profile?.trainingTime = "08:00"
        data.dailyLogs = []
        if habit { for ago in 1...3 { eat("breakfast", daysAgo: ago, in: &data) } }
        return data
    }

    private func eat(_ slot: String, daysAgo: Int, in data: inout DashboardData) {
        let id = UUID(), day = APEXDateMath.adding(days: -daysAgo, to: today)
        data.loggedMeals.append(LoggedMeal(
            id: id, userID: owner, localDate: day, mealSlot: slot, displayName: slot.capitalized,
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: "\(day)T06:10:00Z",
            clientIdempotencyKey: "ios-meal-op-\(id)", loggedAs: "custom",
            totalKcal: 0, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
        ))
        for (order, food) in [(skyr, 250.0), (oats, 60)].enumerated() {
            data.loggedFoodEntries.append(LoggedFoodEntry(
                id: UUID(), mealID: id, userID: owner, foodID: food.0, sortOrder: order,
                snapshotName: food.0 == skyr ? "Skyr" : "Oats", snapshotBrand: nil, snapshotPreparationState: "as_sold",
                snapshotNutritionBasis: "per_100g", snapshotKcal100: 100, snapshotProtein100: 10,
                snapshotCarbs100: 10, snapshotFat100: 2, quantity: food.1, unit: "g", equivalentAmount: food.1,
                kcal: food.1, proteinG: 0, carbsG: 0, fatG: 0
            ))
        }
    }

    private func planned(_ name: String, at time: String) -> Meal {
        Meal(id: UUID(), userID: owner, time: time, name: name, foods: "4 eggs + 60 g oats", kcal: 610,
             proteinG: 42, fatG: 28, carbsG: 50, fullDaysOnly: false, sortOrder: 1)
    }

    // MARK: Their phone

    private func session(_ data: DashboardData, storage: URL? = nil, signedIn: Bool = true) -> AppSession {
        let root = storage ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { @MainActor [owner] in
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
            UserDefaults.standard.removeObject(forKey: "apex.simple.next-card-skipped.\(owner.uuidString.lowercased())")
        }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        session.data = data
        if signedIn { session.debugConfigureSignedInOwner(owner) }
        session.debugReplayOverride = { _ in }
        session.route = .portal
        return session
    }

    private lazy var centre: NudgeCenter = {
        let suite = "StepOrdersTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let centre = NudgeCenter(notificationScheduler: scheduler, defaults: UserDefaults(suiteName: suite)!)
        centre.activate(ownerID: owner)
        return centre
    }()

    private func at(_ clock: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        return calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now)!
    }

    private func say(_ order: StepOrder, to session: AppSession, at clock: String, in language: AppLanguage = .english) async -> StepAnswer {
        await session.answerLoaded(order, now: at(clock), centre: centre, language: LanguageState(language))
    }

    private func meals(_ session: AppSession) -> [LoggedMeal] { session.data.loggedMeals.filter { $0.localDate == today } }

    private func receipts() throws -> [ReminderTopic.Subject] {
        try scheduler.addedRequests.map { try XCTUnwrap(ReminderTopic(userInfo: $0.content.userInfo)).subject }
    }

    // MARK: The usual meal

    func testTheUsualBreakfastIsSavedOnceAndNamedWithItsCalories() async throws {
        let session = session(person())
        let first = await say(.meal("breakfast"), to: session, at: "07:30")
        XCTAssertEqual(first, StepAnswer(words: "Logged: Breakfast, Skyr and Oats, 310 kcal"))
        XCTAssertEqual(meals(session).count, 1)
        XCTAssertEqual(session.data.loggedFoodEntries.filter { $0.mealID == meals(session)[0].id }.map(\.snapshotName).sorted(), ["Oats", "Skyr"])
        guard case .savedMeal(today, "breakfast", meals(session)[0].id, _) = try receipts().first else { return XCTFail("no receipt with Undo") }
        XCTAssertEqual(scheduler.addedRequests.map(\.content.title), ["Breakfast"])
        XCTAssertEqual(scheduler.addedRequests.map(\.content.body), ["Logged, 310 kcal"])
        XCTAssertEqual(scheduler.addedRequests.first?.content.interruptionLevel, .passive)

        let second = await say(.meal("breakfast"), to: session, at: "07:31")
        XCTAssertEqual(second, StepAnswer(words: "Breakfast: Already logged. Nothing was added."))
        XCTAssertEqual(meals(session).count, 1)
        XCTAssertEqual(scheduler.addedRequests.count, 1, "Nothing was added, so there is nothing to undo")
    }

    func testWithoutNotificationsTheMealIsSavedAndNoReceiptIsSent() async {
        scheduler.permission = NudgeNotificationPermission(authorised: false, canAsk: true)
        let session = session(person())
        let answer = await say(.meal(nil), to: session, at: "07:30")
        XCTAssertEqual(answer.words, "Logged: Breakfast, Skyr and Oats, 310 kcal")
        XCTAssertEqual(meals(session).count, 1)
        XCTAssertTrue(scheduler.addedRequests.isEmpty)
        XCTAssertEqual(scheduler.requestPermissionCallCount, 0, "Nobody is asked in the middle of a sentence")
    }

    func testAPlannedMealCountsAsTheUsualOne() async throws {
        var data = person()
        data.meals = [planned("Breakfast", at: "07:00")]
        let session = session(data)
        let plan = try XCTUnwrap(session.plannedMeals(on: today).first), language = LanguageState(.english)
        let first = await say(.meal("breakfast"), to: session, at: "07:30")
        XCTAssertEqual(first.words, "Logged: Breakfast, 4 eggs + 60 g oats, " + language.format("%d kcal", plan.kcal))
        XCTAssertEqual(meals(session).map(\.totalKcal), [Double(plan.kcal)])
        XCTAssertEqual(meals(session).map(\.sourcePlannedMealID), [data.meals[0].id])
        let second = await say(.meal("breakfast"), to: session, at: "07:31")
        XCTAssertEqual(second.words, "Breakfast: Already logged. Nothing was added.")
        XCTAssertEqual(meals(session).count, 1, "The switch of a planned meal would take it away again")
    }

    func testAnUnknownMealIsNeverGuessedAndOpensItsPage() async {
        let session = session(person(habit: false))
        let answer = await say(.meal("lunch"), to: session, at: "13:00")
        XCTAssertEqual(answer, StepAnswer(
            words: "Nothing was saved. Your usual meal is not known yet. Log it once in FITR MAX.", opensApp: true
        ))
        XCTAssertTrue(meals(session).isEmpty)
        XCTAssertEqual(session.reminderVisit, ReminderTopic(ownerID: owner, subject: .meal(day: today, kind: "lunch", usual: nil)))
        XCTAssertEqual(session.reminderVisit?.place(in: session.data), .meal(day: today, kind: "lunch", usual: nil))
    }

    func testAMealOfItsOwnIsAlreadyLoggedToo() async {
        var data = person(habit: false)
        eat("lunch", daysAgo: 0, in: &data)
        let session = session(data)
        let answer = await say(.meal("lunch"), to: session, at: "13:30")
        XCTAssertEqual(answer, StepAnswer(words: "Lunch: Already logged. Nothing was added."))
        XCTAssertNil(session.reminderVisit)
        XCTAssertEqual(meals(session).count, 1)
    }

    func testTheMealOfTheHour() async {
        var data = person()
        func meal(_ clock: String) -> String? {
            let session = self.session(data)
            return session.nextStepInput(now: at(clock)).flatMap(NextStep.mealNow)
        }
        XCTAssertNil(meal("00:20"), "At night nobody means the breakfast of the new day")
        XCTAssertNil(meal("03:59"))
        XCTAssertEqual(meal("04:00"), "breakfast", "An early riser")
        XCTAssertEqual(meal("12:29"), "breakfast", "Lunch is not due, and breakfast is still open")
        XCTAssertEqual(meal("12:30"), "lunch")
        XCTAssertEqual(meal("23:50"), "dinner")
        eat("breakfast", daysAgo: 0, in: &data)
        XCTAssertEqual(meal("08:00"), "breakfast", "It is logged already, and lunch is far away")
        XCTAssertEqual(meal("11:30"), "lunch")
    }

    func testAtNightNothingIsSaved() async {
        let session = session(person())
        let answer = await say(.meal(nil), to: session, at: "00:20")
        XCTAssertEqual(answer, StepAnswer(words: "Nothing was saved. No meal is due right now."))
        XCTAssertTrue(meals(session).isEmpty)
    }

    func testEveryMealAPersonCanNameIsAMealOfTheApp() {
        XCTAssertEqual(Set(MealName.allCases.map(\.rawValue)), Set(MealBlocks.normalized(nil).map(\.kind)))
    }

    // MARK: Water and supplements

    func testWaterIsAlwaysOneMoreGlassOfThePersonsOwnSize() async throws {
        let session = session(person())
        let glass = session.glassML
        for count in 1...2 {
            let answer = await say(.water, to: session, at: "10:00")
            XCTAssertEqual(answer.words, "Logged: Water, \(glass) ml")
            XCTAssertEqual(session.data.hydrationEvents?.map(\.amountML), Array(repeating: glass, count: count))
        }
        XCTAssertEqual(try receipts().count, 2)
        XCTAssertEqual(scheduler.addedRequests.map(\.content.title), ["Water", "Water"])
    }

    func testOnlyTheSupplementsDueNowAreTaken() async {
        let session = session(person([creatine, zinc, magnesium]))
        let early = await say(.supplements, to: session, at: "06:50")
        XCTAssertEqual(early.words, "Nothing was saved. No supplements are due right now.")
        let morning = await say(.supplements, to: session, at: "08:00")
        XCTAssertEqual(morning.words, "Taken: Creatine and Zinc")
        XCTAssertEqual(Set(session.data.supplementLogs.map(\.supplementID)), [creatine.id, zinc.id], "Magnesium is for the evening")
        XCTAssertEqual(scheduler.addedRequests.map(\.content.body), ["Taken: Creatine and Zinc"])
        let again = await say(.supplements, to: session, at: "08:05")
        XCTAssertEqual(again.words, "Supplements: Already logged. Nothing was added.")
        let afternoon = await say(.supplements, to: session, at: "15:00")
        XCTAssertEqual(afternoon.words, "Nothing was saved. No supplements are due right now.")
        XCTAssertEqual(session.data.supplementLogs.count, 2)
        XCTAssertEqual(scheduler.addedRequests.count, 1)
    }

    // MARK: The next step

    func testTheNextStepIsWhatTheCardOffers() async {
        let session = session(person([creatine]))
        let meal = await say(.nextStep, to: session, at: "07:30")
        XCTAssertEqual(meal.words, "Logged: Breakfast, Skyr and Oats, 310 kcal")
        let supplements = await say(.nextStep, to: session, at: "07:31")
        XCTAssertEqual(supplements.words, "Taken: Creatine")
        // Lunch is five hours away. A press nobody can see must not log it.
        let coming = await say(.nextStep, to: session, at: "07:32")
        XCTAssertEqual(coming, StepAnswer(words: "There is nothing to log right now. Next at 12:30: Lunch"))
        XCTAssertEqual(meals(session).count, 1)
        let unknown = await say(.nextStep, to: session, at: "12:30")
        XCTAssertTrue(unknown.opensApp)
        XCTAssertEqual(meals(session).count, 1)
    }

    func testTheNextStepIsWaterWhenTheCardOffersIt() async {
        var data = person()
        data.settings?.addons["simple_next_card_water"] = .bool(true)
        for slot in ["breakfast", "lunch", "dinner"] { eat(slot, daysAgo: 0, in: &data) }
        let session = session(data)
        let answer = await say(.nextStep, to: session, at: "20:00")
        XCTAssertEqual(answer.words, "Logged: Water, \(session.glassML) ml")
        XCTAssertEqual(session.data.hydrationEvents?.count, 1)
    }

    func testAFinishedDayAndAMissedDaySayWhatIsTrue() async {
        var data = person()
        for slot in ["breakfast", "lunch", "dinner"] { eat(slot, daysAgo: 0, in: &data) }
        let done = await say(.nextStep, to: session(data), at: "20:00")
        XCTAssertEqual(done.words, "Everything essential is logged")

        NextStep.skip("meal:dinner", on: today, ownerID: owner)
        let missed = await say(.nextStep, to: session(person()), at: "20:00")
        XCTAssertEqual(missed.words, "There is nothing to log right now.")
    }

    func testTheSwitchOfTheCardCountsOutsideTheAppToo() async {
        var data = person()
        data.settings?.addons["simple_show_next_card"] = .bool(false)
        let session = session(data)
        let next = await say(.nextStep, to: session, at: "07:30")
        XCTAssertEqual(next.words, "Nothing was saved. The Next card is switched off in FITR MAX.")
        XCTAssertTrue(meals(session).isEmpty)
        let named = await say(.meal("breakfast"), to: session, at: "07:30")
        XCTAssertEqual(named.words, "Logged: Breakfast, Skyr and Oats, 310 kcal", "Who names the meal needs no card")
    }

    // MARK: The workout

    func testAWorkoutOpensAtItsPlaceUntilItIsDone() async throws {
        var data = person(habit: false, trains: true)
        for slot in ["breakfast", "lunch", "dinner"] { eat(slot, daysAgo: 0, in: &data) }
        let workout = try XCTUnwrap(session(data).nextStepInput()?.workouts.first)
        for order in [StepOrder.workout, .nextStep] {
            let session = session(data)
            let answer = await say(order, to: session, at: "20:00")
            XCTAssertTrue(answer.opensApp)
            XCTAssertTrue(answer.words.hasPrefix("Today’s workout: "), answer.words)
            let visit = try XCTUnwrap(session.reminderVisit)
            XCTAssertEqual(visit, ReminderTopic(ownerID: owner, subject: .workout(day: today, id: workout)))
            XCTAssertEqual(visit.place(in: session.data), .workout(day: today, id: workout))
            XCTAssertEqual(session.data.workoutSessions.count, 0)
            // Finished on the Watch while the app opened.
            session.data.workoutSessions = [WorkoutSession(
                id: UUID(), userID: owner, date: today, programDayID: workout, isLite: false, isDeload: false, isEventRecovery: false,
                completed: true, qualityScore: 1, startedAt: nil, completedAt: "\(today)T05:30:00Z", notes: ""
            )]
            XCTAssertEqual(visit.place(in: session.data), .day(today))
            let done = await say(.workout, to: session, at: "20:10")
            XCTAssertEqual(done, StepAnswer(words: "Today’s workout is done."))
        }
    }

    func testADayWithoutAWorkoutSaysSo() async {
        let answer = await say(.workout, to: session(person()), at: "10:00")
        XCTAssertEqual(answer, StepAnswer(words: "No workout is planned for today."))
    }

    // MARK: When nothing can be saved

    private let everyOrder: [StepOrder] = [.meal(nil), .meal("breakfast"), .water, .supplements, .nextStep]

    private func refuses(
        _ reason: String, signedIn: Bool = true, file: StaticString = #filePath, line: UInt = #line, _ change: (AppSession) -> Void
    ) async {
        let session = session(person([creatine]), signedIn: signedIn)
        change(session)
        for order in everyOrder {
            let answer = await say(order, to: session, at: "07:30")
            XCTAssertEqual(answer, StepAnswer(words: "Nothing was saved. " + reason), file: file, line: line)
        }
        let workout = await say(.workout, to: session, at: "07:30")
        XCTAssertEqual(workout, StepAnswer(words: reason), file: file, line: line)
        XCTAssertTrue(meals(session).isEmpty, file: file, line: line)
        XCTAssertTrue(session.data.supplementLogs.isEmpty && session.data.hydrationEvents?.isEmpty != false, file: file, line: line)
        XCTAssertNil(session.reminderVisit, file: file, line: line)
        XCTAssertTrue(scheduler.addedRequests.isEmpty, file: file, line: line)
    }

    func testEveryReasonWhyNothingWasSavedIsNamed() async {
        await refuses("You are signed out of FITR MAX.", signedIn: false) { $0.route = .welcome }
        await refuses("Your account is still loading. Try again in a moment.", signedIn: false) { $0.route = .launching }
        await refuses("Your account is still loading. Try again in a moment.") { $0.route = .launching }
        await refuses("Could not reach FITR MAX. Try again when you are online.") { $0.route = .loadFailed }
        await refuses("Your account is not set up yet.") { $0.route = .induction }
        await refuses("Your account is not set up yet.") { $0.route = .consent }
        let access = EntitlementStore.shared
        func asksAgain() { access.resetAccount(); access.prepareForAccount(owner) }
        await refuses("Your account is still loading. Try again in a moment.") { _ in asksAgain() }
        await refuses("FITR MAX could not confirm access for this account. Your account data has not been changed.") { _ in
            asksAgain()
            access.markUnavailable(expectedUserID: owner)
        }
        func answers(_ state: AccountAccessEnvelope.State, updateRequired: Bool = false) {
            asksAgain()
            access.resolve(envelope: AccountAccessEnvelope(
                userID: owner, state: state, expiresAt: nil, updatedAt: nil, serverNow: Date().ISO8601Format(), sponsoredSeatActive: false,
                minimumBuild: 0, updateRequired: updateRequired, webBetaCodesEnabled: false
            ), expectedUserID: owner)
        }
        await refuses("Access for this account has expired. Your account data has not been changed.") { _ in answers(.expired) }
        await refuses("Access for this account has been revoked. Your account data has not been changed.") { _ in answers(.revoked) }
        await refuses("This account does not currently have access. Your account data has not been changed.") { _ in answers(.missing) }
        await refuses("This version of FITR MAX needs an update before it can open this account. Your account data has not been changed.") { _ in
            answers(.granted, updateRequired: true)
        }
    }

    /// The phone's storage is full: a file stands where the folder of the account should be.
    func testNothingIsCalledLoggedWhenThePhoneCannotStoreIt() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("full".utf8).write(to: file)
        var plan = person([creatine])
        plan.meals = [planned("Lunch", at: "12:30")]
        for (order, clock) in [(StepOrder.meal("breakfast"), "07:30"), (.meal("lunch"), "07:30"), (.water, "07:30"), (.supplements, "07:30"),
                               (.nextStep, "07:30")] {
            let session = session(plan, storage: file.appendingPathComponent("store"))
            let answer = await say(order, to: session, at: clock)
            XCTAssertEqual(answer, StepAnswer(words: "That could not be saved. Please try again."), "\(order)")
            XCTAssertTrue(meals(session).isEmpty, "\(order)")
            XCTAssertTrue(session.data.supplementLogs.isEmpty, "\(order)")
            XCTAssertEqual(session.data.hydrationEvents ?? [], [], "\(order)")
        }
        XCTAssertTrue(scheduler.addedRequests.isEmpty)
        try FileManager.default.removeItem(at: file)
    }

    /// Without a connection the entry waits on the phone, so "Logged" is true.
    func testOfflineTheMealIsStoredOnThePhone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = session(person(), storage: root)
        session.debugReplayOverride = { _ in throw URLError(.notConnectedToInternet) }
        let answer = await say(.meal("breakfast"), to: session, at: "07:30")
        XCTAssertEqual(answer.words, "Logged: Breakfast, Skyr and Oats, 310 kcal")
        XCTAssertEqual(meals(session).count, 1)
        let waiting = try await OfflineStore(rootURL: root).pendingOperations(for: owner)
        XCTAssertFalse(waiting.isEmpty)
    }

    // MARK: Two orders at the same moment

    func testTwoOrdersAtTheSameMomentSaveOneMeal() async {
        let session = session(person()), router = ReminderRouter.shared
        let now = at("07:30"), centre = centre
        func order(_ order: StepOrder) async -> StepAnswer {
            await router.inTurn(order) { await session.answerLoaded(order, now: now, centre: centre, language: LanguageState(.english)) }
        }
        async let first = order(.meal("breakfast"))
        async let same = order(.meal("breakfast"))
        async let other = order(.meal(nil))
        let answers = await [first, same, other].map(\.words)
        XCTAssertEqual(meals(session).count, 1)
        XCTAssertEqual(answers.filter { $0 == "Breakfast: Already logged. Nothing was added." }.count, 1)
        XCTAssertEqual(answers.filter { $0 == "Logged: Breakfast, Skyr and Oats, 310 kcal" }.count, 2, "A double press is one order")

        async let press = order(.water)
        async let doublePress = order(.water)
        _ = await (press, doublePress)
        XCTAssertEqual(session.data.hydrationEvents?.count, 1)
        _ = await order(.water)
        XCTAssertEqual(session.data.hydrationEvents?.count, 2, "Later it is another glass")
    }

    // MARK: Words

    func testTheAnswerIsInTheLanguageOfThePhoneAndTheAppKeepsItsOwn() async {
        let session = session(person())
        let stored = UserDefaults.standard.string(forKey: "apex.language")
        let answer = await say(.meal("breakfast"), to: session, at: "07:30", in: .german)
        XCTAssertEqual(answer.words, "Erfasst: Frühstück, Skyr und Oats, 310 kcal")
        XCTAssertEqual(scheduler.addedRequests.map(\.content.title), ["Breakfast"], "The note is the app's")
        XCTAssertEqual(LanguageState.shared.language, .english)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "apex.language"), stored)
    }

    func testEverySentenceIsTranslated() {
        for language in AppLanguage.allCases where language != .english {
            let words = LanguageState(language)
            for text in ["Nothing was saved.", "Logged: %@", "You are signed out of FITR MAX.", "Your account is not set up yet.",
                         "No meal is due right now.", "There is nothing to log right now.", "Already logged. Nothing was added."] {
                XCTAssertNotEqual(words.text(text), text, language.rawValue)
            }
        }
    }
}
