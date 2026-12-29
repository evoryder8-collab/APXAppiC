import XCTest
@testable import APEX

/// The Next card on the Watch: the phone's words on the wrist, and a yes that is saved exactly once.
@MainActor
final class WatchNextStepTests: XCTestCase {
    private let owner = UUID(uuidString: "7B2D3E4F-5061-4B7C-9D8E-0F1A2B3C4D5E")!
    private let skyr = UUID(), oats = UUID()
    private let zurich = TimeZone(identifier: "Europe/Zurich")!
    private lazy var day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: zurich).year().month().day())
    private lazy var eight: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zurich
        return calendar.date(bySettingHour: 8, minute: 0, second: 0, of: .now)!
    }()

    // MARK: Fixtures

    /// Breakfast at 07:00 and lunch at 12:30, with skyr and oats on the last three mornings.
    private func account(_ owner: UUID, supplements: [Supplement] = []) -> DashboardData {
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.settings?.addons["time_zone"] = .string("Europe/Zurich")
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array([
            ("breakfast", "07:00", true), ("lunch", "12:30", true), ("dinner", "19:00", false),
            ("snack", "16:00", false), ("post_workout", "21:00", false),
        ].map { .object(["id": .string($0.0), "kind": .string($0.0), "time": .string($0.1), "enabled": .bool($0.2)]) })])
        (data.loggedMeals, data.loggedFoodEntries, data.meals, data.mealLogs) = ([], [], [], [])
        (data.supplements, data.supplementLogs) = (supplements, [])
        for ago in 1...3 { eat([(skyr, 250), (oats, 60)], on: APEXDateMath.adding(days: -ago, to: day), owner: owner, in: &data) }
        return data
    }

    @discardableResult
    private func eat(_ foods: [(UUID, Double)], on day: String, owner: UUID, in data: inout DashboardData) -> UUID {
        let id = UUID()
        data.loggedMeals.append(LoggedMeal(
            id: id, userID: owner, localDate: day, mealSlot: "breakfast", displayName: "Breakfast",
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: "\(day)T06:10:00Z",
            clientIdempotencyKey: "web-meal-\(id)", loggedAs: "custom",
            totalKcal: 0, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
        ))
        for (order, food) in foods.enumerated() {
            data.loggedFoodEntries.append(LoggedFoodEntry(
                id: UUID(), mealID: id, userID: owner, foodID: food.0, sortOrder: order,
                snapshotName: food.0 == skyr ? "Skyr" : "Oats", snapshotBrand: nil, snapshotPreparationState: "as_sold",
                snapshotNutritionBasis: "per_100g", snapshotKcal100: 100, snapshotProtein100: 10,
                snapshotCarbs100: 10, snapshotFat100: 2, quantity: food.1, unit: "g", equivalentAmount: food.1,
                kcal: food.1, proteinG: 0, carbsG: 0, fatG: 0
            ))
        }
        return id
    }

    private func signedIn(_ data: DashboardData) throws -> (AppSession, AccountOperationLease) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let journal = WatchMealKeys.journal(ownerID: owner)
        UserDefaults.standard.removeObject(forKey: journal)
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: root)
            UserDefaults.standard.removeObject(forKey: journal)
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
        }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        session.data = data
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in }
        return (session, try XCTUnwrap(session.accountOperationLease()))
    }

    /// The Watch as the phone's last package left it.
    private struct Wrist {
        var days: [NextStepDay]
        var meals = WatchMealState()
        var supplements = WatchSupplementState()
        var drank = false

        @MainActor init(_ phone: AppSession, owner: UUID, at now: Date) throws {
            days = []
            try receive(from: phone, owner: owner, at: now)
        }

        @MainActor mutating func receive(from phone: AppSession, owner: UUID, at now: Date) throws {
            let package = try XCTUnwrap(phone.watchDaySnapshot(ownerID: owner, supportsAccountDay: true, now: now))
            meals.accept(try XCTUnwrap(package.meals), ownerID: owner)
            supplements.accept(package.supplements, ownerID: owner)
            days = WatchNextStep.decode(WatchNextStep.encoded(phone.nextStepDays(now: now)))
        }

        func step(at now: Date) -> (day: String, moment: NextStepDay.Moment)? {
            WatchNextStep.current(in: days, at: now) {
                WatchNextStep.isAnswered($0, on: $1, meals: meals, supplements: supplements, drank: drank)
            }
        }

        mutating func sayYes(at now: Date, tapped: Date? = nil) throws -> WatchMealMutation {
            let step = try XCTUnwrap(step(at: now))
            let answer = WatchMealAnswer(offer: try XCTUnwrap(step.moment.offer), title: step.moment.title, detail: step.moment.detail)
            let mutation = try XCTUnwrap(meals.answer(answer, block: try XCTUnwrap(step.moment.block), day: step.day, at: tapped ?? now))
            return try JSONDecoder().decode(WatchMealMutation.self, from: JSONEncoder().encode(mutation))
        }
    }

    private func breakfasts(_ session: AppSession) -> [LoggedMeal] {
        session.data.loggedMeals.filter { $0.localDate == day && MealBlocks.kind(for: $0) == "breakfast" }
    }

    private func isConfirmed(_ mutation: WatchMealMutation, by session: AppSession) throws -> Bool {
        try XCTUnwrap(session.watchDaySnapshot(ownerID: mutation.ownerID, supportsAccountDay: true)?.meals)
            .acknowledgedIDs.contains(mutation.id)
    }

    // MARK: A yes

    func testAYesFromTheWatchArrivesTwiceAndSavesTheUsualBreakfastOnce() async throws {
        let (session, operation) = try signedIn(account(owner))
        var wrist = try Wrist(session, owner: owner, at: eight)
        XCTAssertEqual(wrist.step(at: eight)?.moment.title, session.nextStepDay(now: eight)?.moment(at: eight)?.title)

        let tapped = min(eight, .now.addingTimeInterval(-90))
        let yes = try wrist.sayYes(at: eight, tapped: tapped)
        XCTAssertNil(wrist.meals.answer(WatchMealAnswer(offer: Data(), title: "", detail: nil), block: "breakfast", day: day), "Two taps are one yes")
        XCTAssertEqual(wrist.meals.waitingAnswer(day: day, block: "breakfast")?.detail, "310 kcal")
        let closed = try JSONEncoder().encode(wrist.meals)
        XCTAssertEqual(try JSONDecoder().decode(WatchMealState.self, from: closed).pending, [yes], "It still waits after the Watch app was closed")
        let next = try XCTUnwrap(wrist.step(at: eight)?.moment)
        XCTAssertEqual(next.block, "lunch", "Away from the phone the Watch goes on by itself")
        XCTAssertFalse(next.isDue)
        XCTAssertTrue(next.eyebrow.hasPrefix("Next at 12:30 · "), next.eyebrow)

        for _ in 0..<2 { try await session.saveWatchAnswer(yes, operation: operation) }
        XCTAssertEqual(breakfasts(session).map(\.totalKcal), [310])
        // Before four in the morning breakfast is more than three hours away, and it is written down at its own time.
        let eaten = MealBlocks.finishTime(of: "breakfast", on: day, now: tapped, data: session.data)
        XCTAssertEqual(breakfasts(session).first?.loggedAt, eaten.ISO8601Format(), "Eaten when the yes was given, not when it arrived")

        try wrist.receive(from: session, owner: owner, at: eight)
        XCTAssertTrue(wrist.meals.pending.isEmpty)
        XCTAssertFalse(wrist.meals.logged(day: day, block: "breakfast").isEmpty)
        XCTAssertEqual(wrist.step(at: eight)?.moment, session.nextStepDay(now: eight)?.moment(at: eight))
    }

    func testAMealLoggedOnThePhoneMeanwhileIsNotDoubled() async throws {
        let (session, operation) = try signedIn(account(owner))
        var wrist = try Wrist(session, owner: owner, at: eight)
        let yes = try wrist.sayYes(at: eight)
        let other = eat([(oats, 80)], on: day, owner: owner, in: &session.data)

        try await session.saveWatchAnswer(yes, operation: operation)
        XCTAssertEqual(breakfasts(session).map(\.id), [other])
        XCTAssertEqual(session.data.loggedFoodEntries.filter { $0.mealID == other }.count, 1, "Nothing was added to it either")
        XCTAssertTrue(try isConfirmed(yes, by: session))

        // Taking back a yes that added nothing takes nothing away.
        try await session.saveWatchAnswer(wrist.meals.takeBack(yes), operation: operation)
        XCTAssertEqual(breakfasts(session).map(\.id), [other])
    }

    /// The Watch's message starts the closed app, where no account is loaded, and the website knows of a breakfast.
    func testAYesThatStartsTheClosedAppSeesTheMealFromTheWebsite() async throws {
        for hasEaten in [false, true] {
            EntitlementStore.shared.resetAccount()
            let phone = try await StubPhone(signInAge: 60)
            let saved = account(phone.owner)
            var server = saved
            let web = hasEaten ? eat([(oats, 80)], on: day, owner: phone.owner, in: &server) : nil
            try await phone.store.saveDashboard(saved, for: phone.owner)
            let rows = ["logged_meals": try JSONEncoder().encode(server.loggedMeals),
                        "logged_food_entries": try JSONEncoder().encode(server.loggedFoodEntries)]
                .mapValues { StubServer.Reply.json(200, String(decoding: $0, as: UTF8.self)) }
            try phone.serverAnswers(server) { path, method in method == "GET" ? rows[String(path.split(separator: "/").last ?? "")] : nil }

            let usual = try XCTUnwrap(MealReminders.usualMeal(kind: "breakfast", on: day, ownerID: phone.owner, data: saved))
            let topic = ReminderTopic(ownerID: phone.owner, subject: .meal(day: day, kind: "breakfast", usual: usual.offer))
            let yes = WatchMealMutation(
                ownerID: phone.owner, day: day, block: "breakfast", addedAt: .now, items: [],
                answer: WatchMealAnswer(offer: try JSONEncoder().encode(topic), title: "", detail: nil)
            )
            let app = phone.app()
            XCTAssertNil(app.data.profile)
            let twice = [Task { await app.handleWatchMealMutation(yes) }, Task { await app.handleWatchMealMutation(yes) }]
            for task in twice { await task.value }

            let sent = phone.server.seen.filter { $0.contains("log_structured_meal") }.count
            if let web {
                XCTAssertEqual(breakfasts(app).map(\.id), [web])
                XCTAssertEqual(sent, 0)
            } else {
                XCTAssertEqual(breakfasts(app).count, 1)
                XCTAssertEqual(sent, 1)
            }
            XCTAssertTrue(try isConfirmed(yes, by: app))
            await app.signOut()
        }
    }

    /// Foods from the Watch do not load the account. They are not lost: unconfirmed, they come again.
    func testFoodsThatReachTheClosedAppStayOnTheWatchAndASavedCopyIsEnoughForAYes() async throws {
        EntitlementStore.shared.resetAccount()
        let phone = try await StubPhone(signInAge: 60)
        let saved = account(phone.owner)
        try await phone.store.saveDashboard(saved, for: phone.owner)
        let food = WatchMealFood(id: "rice", name: "Rice", kcal100: 130, protein100: 3, carbs100: 28, fat100: 0, basis: "per_100g", preparation: "cooked")
        let foods = WatchMealMutation(ownerID: phone.owner, day: day, block: "lunch", addedAt: .now, items: [
            WatchMealItem(id: UUID(), food: food, portion: WatchMealPortion(foodID: "rice", quantity: 200, unit: "g", gramsPerUnit: 1)),
        ])
        let app = phone.app()
        await app.handleWatchMealMutation(foods)
        XCTAssertNil(app.data.profile)

        // No network at all: the saved copy on the phone answers.
        let usual = try XCTUnwrap(MealReminders.usualMeal(kind: "breakfast", on: day, ownerID: phone.owner, data: saved))
        let topic = ReminderTopic(ownerID: phone.owner, subject: .meal(day: day, kind: "breakfast", usual: usual.offer))
        let yes = WatchMealMutation(
            ownerID: phone.owner, day: day, block: "breakfast", addedAt: .now, items: [],
            answer: WatchMealAnswer(offer: try JSONEncoder().encode(topic), title: "", detail: nil)
        )
        await app.handleWatchMealMutation(yes)
        XCTAssertEqual(breakfasts(app).count, 1)
        XCTAssertTrue(try isConfirmed(yes, by: app))
        XCTAssertFalse(try isConfirmed(foods, by: app))
        let waiting = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertEqual(waiting.filter { $0.rpcFunction == "log_structured_meal" }.count, 1)

        await app.handleWatchMealMutation(foods)
        XCTAssertTrue(try isConfirmed(foods, by: app))
        XCTAssertEqual(app.data.loggedMeals.filter { $0.localDate == day && MealBlocks.kind(for: $0) == "lunch" }.count, 1)
        await app.signOut()
    }

    func testAYesThatCanNoLongerBeSavedEndsAndTheNextListAsksAgain() async throws {
        let (session, operation) = try signedIn(account(owner))
        var wrist = try Wrist(session, owner: owner, at: eight)
        let old = try wrist.sayYes(at: eight)
        // The person corrected those mornings on the phone, so the usual breakfast is another one now.
        (session.data.loggedMeals, session.data.loggedFoodEntries) = ([], [])
        for ago in 1...3 { eat([(skyr, 500), (oats, 120)], on: APEXDateMath.adding(days: -ago, to: day), owner: owner, in: &session.data) }
        let stranger = try JSONEncoder().encode(ReminderTopic(ownerID: UUID(), subject: .plannedMeal(day: day, kind: "lunch", id: UUID())))
        let broken = [old] + [Data([1, 2, 3]), stranger].map {
            WatchMealMutation(ownerID: owner, day: day, block: "lunch", addedAt: eight, items: [], answer: WatchMealAnswer(offer: $0, title: "", detail: nil))
        }
        let scheduler = RecordingNudgeNotificationScheduler(), suite = "WatchNextStepTests.\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let centre = NudgeCenter(notificationScheduler: scheduler, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        centre.activate(ownerID: owner)
        for yes in broken {
            try await session.saveWatchAnswer(yes, operation: operation, centre: centre)
            XCTAssertTrue(try isConfirmed(yes, by: session))
        }
        XCTAssertEqual(scheduler.addedRequests.map(\.content.title), ["Breakfast"], "The Watch said it is logged, so the phone says that it is not")
        XCTAssertEqual(scheduler.addedRequests.map(\.content.body), ["Not saved yet. Open FITR MAX to finish."])
        XCTAssertEqual(session.data.loggedMeals.count, 3, "Only the earlier mornings")
        try wrist.receive(from: session, owner: owner, at: eight)
        XCTAssertTrue(wrist.meals.pending.isEmpty)
        XCTAssertEqual(wrist.step(at: eight)?.moment.block, "breakfast")
        XCTAssertEqual(wrist.step(at: eight)?.moment.detail, "620 kcal")
    }

    // MARK: Undo

    func testAYesIsTakenBackAlsoWhenTheUndoArrivesFirst() async throws {
        let (session, operation) = try signedIn(account(owner))
        var wrist = try Wrist(session, owner: owner, at: eight)
        let yes = try wrist.sayYes(at: eight)
        try await session.saveWatchAnswer(yes, operation: operation)
        let undo = wrist.meals.takeBack(yes)
        XCTAssertEqual(wrist.step(at: eight)?.moment.block, "breakfast", "The Watch asks again at once")
        try await session.saveWatchAnswer(undo, operation: operation)
        XCTAssertTrue(breakfasts(session).isEmpty)
        try await session.saveWatchAnswer(yes, operation: operation)
        XCTAssertTrue(breakfasts(session).isEmpty, "The second copy of the yes comes too late")

        try wrist.receive(from: session, owner: owner, at: eight)
        let early = try wrist.sayYes(at: eight)
        try await session.saveWatchAnswer(wrist.meals.takeBack(early), operation: operation)
        try await session.saveWatchAnswer(early, operation: operation)
        XCTAssertTrue(breakfasts(session).isEmpty)

        // Changed on the phone since: what was added there stays, and the Watch stops asking for the undo.
        try wrist.receive(from: session, owner: owner, at: eight)
        let kept = try wrist.sayYes(at: eight)
        try await session.saveWatchAnswer(kept, operation: operation)
        let index = try XCTUnwrap(session.data.loggedMeals.firstIndex { $0.localDate == day }), meal = session.data.loggedMeals[index]
        session.data.loggedMeals[index] = LoggedMeal(
            id: meal.id, userID: owner, localDate: day, mealSlot: meal.mealSlot, displayName: meal.displayName,
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: meal.loggedAt, clientIdempotencyKey: "changed",
            loggedAs: meal.loggedAs, totalKcal: 400, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
        )
        let late = wrist.meals.takeBack(kept)
        try await session.saveWatchAnswer(late, operation: operation)
        XCTAssertEqual(breakfasts(session).count, 1)
        XCTAssertTrue(try isConfirmed(late, by: session))
    }

    func testAPlannedMealIsSavedOnceAndTakenBack() async throws {
        var data = account(owner)
        let planned = Meal(id: UUID(), userID: owner, time: "07:00", name: "Breakfast", foods: "4 eggs + 60 g oats", kcal: 610,
                           proteinG: 42, fatG: 28, carbsG: 50, fullDaysOnly: false, sortOrder: 1)
        data.meals = [planned]
        let (session, operation) = try signedIn(data)
        var wrist = try Wrist(session, owner: owner, at: eight)
        XCTAssertEqual(wrist.step(at: eight)?.moment.title, planned.foods)
        let tapped = Date.now.addingTimeInterval(-90)
        let yes = try wrist.sayYes(at: eight, tapped: tapped)
        for _ in 0..<2 { try await session.saveWatchAnswer(yes, operation: operation) }
        XCTAssertEqual(breakfasts(session).map(\.sourcePlannedMealID), [planned.id])
        XCTAssertEqual(breakfasts(session).first?.loggedAt, tapped.ISO8601Format())
        for _ in 0..<2 { try await session.saveWatchAnswer(wrist.meals.takeBack(yes), operation: operation) }
        XCTAssertTrue(breakfasts(session).isEmpty)
    }

    // MARK: What the wrist shows

    func testTheWatchTurnsTheDayAloneAndNeverShowsYesterday() throws {
        let (session, _) = try signedIn(account(owner))
        var wrist = try Wrist(session, owner: owner, at: eight)
        let midnight = try XCTUnwrap(wrist.days.first?.until)
        XCTAssertEqual(wrist.step(at: eight.addingTimeInterval(6 * 3_600))?.moment.block, "lunch", "Six hours without the phone")

        let tomorrow = APEXDateMath.adding(days: 1, to: day)
        let morning = try XCTUnwrap(wrist.step(at: eight.addingTimeInterval(86_400)))
        XCTAssertEqual(morning.day, tomorrow)
        XCTAssertEqual(morning.moment.block, "breakfast")
        let topic = try JSONDecoder().decode(ReminderTopic.self, from: try XCTUnwrap(morning.moment.offer))
        guard case .meal(tomorrow, "breakfast", _) = topic.subject else { return XCTFail("\(topic.subject)") }

        wrist.days.removeLast()
        XCTAssertNotNil(wrist.step(at: midnight.addingTimeInterval(-1)))
        XCTAssertNil(wrist.step(at: midnight))
        session.data.settings?.addons["simple_show_next_card"] = .bool(false)
        XCTAssertTrue(session.nextStepDays(now: eight).isEmpty)
        XCTAssertTrue(WatchNextStep.isNewer([], than: wrist.days), "A card switched off on the phone leaves the Watch")
    }

    func testTheWristPassesWhatItHasAndWhatIsHiddenOnIt() throws {
        let creatine = Supplement(id: UUID(), userID: owner, name: "Creatine", dose: "5 g", timing: "", clockTime: "08:00",
                                  offsetMinutes: nil, groupLabel: "Morning", trainingDaysOnly: false, sortOrder: 0)
        let (session, _) = try signedIn(account(owner, supplements: [creatine]))
        var wrist = try Wrist(session, owner: owner, at: eight)
        let made = eight
        func moment(_ kind: NextStepDay.Kind, after hours: Double) -> NextStepDay.Moment {
            var moment = NextStepDay.Moment(from: made.addingTimeInterval(hours * 3_600), kind: kind, isDue: true, eyebrow: kind.rawValue,
                                            title: "", detail: nil, yes: "Yes", offer: nil)
            moment.early = "Next at"
            moment.supplementIDs = kind == .supplements ? [creatine.id] : nil
            return moment
        }
        wrist.days = [NextStepDay(ownerID: owner, day: day, until: made.addingTimeInterval(12 * 3_600),
                                  moments: [moment(.supplements, after: 0), moment(.water, after: 1), moment(.workout, after: 2)])]
        XCTAssertEqual(wrist.step(at: made.addingTimeInterval(-1))?.moment.kind, .supplements, "The Watch's clock may be a second behind")
        XCTAssertEqual(wrist.step(at: made)?.moment.kind, .supplements)

        var hidden = wrist
        hidden.supplements.preferences.hiddenIDs = [creatine.id]
        XCTAssertEqual(hidden.step(at: made)?.moment.kind, .workout)

        XCTAssertNotNil(wrist.supplements.setTaken(itemID: creatine.id, taken: true, day: day))
        let coming = try XCTUnwrap(wrist.step(at: made)?.moment)
        XCTAssertEqual(coming.kind, .workout, "Water is not announced ahead")
        XCTAssertEqual(coming.eyebrow, "Next at")
        XCTAssertFalse(coming.isDue)
        XCTAssertEqual(wrist.step(at: made.addingTimeInterval(3_600))?.moment.kind, .water)
        wrist.drank = true
        XCTAssertEqual(wrist.step(at: made.addingTimeInterval(3_600))?.moment.kind, .workout)
    }

    // MARK: Old and new together

    func testOldAndNewVersionsUnderstandEachOther() throws {
        // A journal written before this version keeps its confirmations, or old foods would be saved a second time.
        let id = UUID()
        let journal = try JSONDecoder().decode(WatchMealJournal.self, from: Data(#"{"revision":7,"acknowledgedIDs":["\#(id.uuidString)"]}"#.utf8))
        XCTAssertEqual(journal.acknowledgedIDs, [id])
        // Foods from an older Watch have none of the new fields.
        let foods = Data(#"{"id":"\#(id.uuidString)","ownerID":"\#(owner.uuidString)","day":"2026-12-29","block":"lunch","addedAt":0,"items":[]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(WatchMealMutation.self, from: foods).answer)
        // A package this Watch cannot read, or an empty one, is no card.
        XCTAssertTrue(WatchNextStep.decode(Data()).isEmpty)
        XCTAssertTrue(WatchNextStep.decode(Data([1, 2, 3])).isEmpty)
    }

    func testAnOlderListThatArrivesLateDoesNotReplaceANewerOne() throws {
        let (session, _) = try signedIn(account(owner))
        let first = session.nextStepDays(now: eight), second = session.nextStepDays(now: eight.addingTimeInterval(60))
        XCTAssertTrue(WatchNextStep.isNewer(second, than: first))
        XCTAssertFalse(WatchNextStep.isNewer(first, than: second))
        XCTAssertFalse(WatchNextStep.isNewer(second, than: second))
        XCTAssertTrue(WatchNextStep.isNewer(first, than: []))
    }

    // MARK: Cost

    /// The list is made on the main thread each time something goes to the Watch, so it must cost a moment, and it
    /// shares one small package with the water and the meals.
    func testTwoYearsOfMealsMakeASmallListQuickly() throws {
        var data = account(owner)
        for ago in 4...730 {
            let past = APEXDateMath.adding(days: -ago, to: day)
            for _ in 0..<3 { eat([(skyr, 250), (oats, 60), (skyr, Double(100 + ago % 50)), (oats, 40)], on: past, owner: owner, in: &data) }
        }
        let (session, _) = try signedIn(data)
        var quickest = Duration.seconds(60), days: [NextStepDay] = []
        for _ in 0..<5 { quickest = min(quickest, ContinuousClock().measure { days = session.nextStepDays(now: eight) }) }
        let size = WatchNextStep.encoded(days).count
        print("next steps for the Watch: \(quickest), \(size) bytes, \(days.map(\.moments.count)) moments")
        XCTAssertEqual(days.count, 2)
        XCTAssertLessThan(size, 8_000)
        XCTAssertLessThan(quickest, .milliseconds(250), "Measured on a debug build, several times slower than what people get")
    }
}
