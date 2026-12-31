import SwiftUI
import XCTest
@testable import APEX

@MainActor
final class WidgetTests: XCTestCase {
    private let owner = UUID()
    private var store = URL.temporaryDirectory

    override func setUp() async throws {
        let language = LanguageState.shared.language
        addTeardownBlock { @MainActor in LanguageState.shared.language = language }
        LanguageState.shared.language = .english
    }

    private func signedIn(_ data: DashboardData? = nil) async throws -> (AppSession, AccountOperationLease) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = root
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
        }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root), service: SupabaseService(localOnly: true))
        // The start of the app is over. A tap from outside waits for it, and it would find nobody signed in.
        await session.bootstrap()
        session.data = data ?? APEXDebugFixture.dashboard(userID: owner)
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in }
        session.route = .portal
        return (session, try XCTUnwrap(session.accountOperationLease()))
    }

    // MARK: A tap from outside

    /// Every link but an invitation used to be taken for the return from a sign-in, which puts the account off the screen
    /// and with it whatever is open on it.
    func testOnlyTheReturnFromASignInTouchesTheAccount() async throws {
        for link in ["apex://next", "apex://join/nonsense", "apex://workout", "apex:///"] {
            let (session, _) = try await signedIn()
            session.open(try XCTUnwrap(URL(string: link)))
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(session.isAuthenticated, link)
            XCTAssertEqual(session.route, .portal, link)
            XCTAssertEqual(session.data.profile?.userID, owner, link)
        }
        let (session, _) = try await signedIn()
        session.open(try XCTUnwrap(URL(string: "apex://auth-callback?error=access_denied")))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(session.isAuthenticated, "A sign-in that comes back still ends the account before it")
    }

    // MARK: The file of the widgets

    /// A session whose widgets write to a file of their own, and that file.
    private func outside(_ step: String) async throws -> (AppSession, URL) {
        var data = APEXDebugFixture.dashboard(userID: owner)
        // The fixture lives in Zurich and gets the date of this phone, which in Auckland is tomorrow for half of each day.
        data.settings?.addons["time_zone"] = .string(TimeZone.current.identifier)
        APEXDebugFixture.nextCard(step, in: &data)
        let (session, _) = try await signedIn(data)
        if step == "plan" {
            await APEXDebugFixture.planMeals(in: session)
            await session.readPlanMenu()
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        session.widgets = WidgetWriter(file: file, reload: {})
        session.widgets?.write(session.widgetDay())
        return (session, file)
    }

    private func face(_ file: URL, at now: Date = .now) -> WidgetDay.Face? { WidgetDay.read(from: file)?.face(at: now) }

    private func topic(_ data: Data?) throws -> ReminderTopic {
        try XCTUnwrap(ReminderTopic(try XCTUnwrap(data)))
    }

    func testTheWidgetSaysWhatTheCardSaysAtEveryHourOfTodayAndTomorrow() async throws {
        for step in ["usual", "plan", "coming", "supplements", "workout", "water", "done"] {
            let (session, file) = try await outside(step)
            let calendar = session.data.accountCalendar, today = calendar.startOfDay(for: .now)
            let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
            let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: today))
            var now = Date.now, compared = 0
            while now < end {
                let input = try XCTUnwrap(session.nextStepInput(now: now)), shown = try XCTUnwrap(face(file, at: now)?.moment)
                if case .step(let next) = NextStep.current(input) {
                    let words = session.words(for: next, on: input.day, workout: session.stepWorkout(next, on: input.day))
                    XCTAssertEqual([shown.eyebrow, shown.title, shown.detail], [words.eyebrow, words.title, shown.kind == .water ? nil : words.detail], "\(step) \(now)")
                } else {
                    XCTAssertTrue([.done, .nothing].contains(shown.kind), "\(step) \(now)")
                }
                compared += 1
                now += 17 * 60
            }
            XCTAssertGreaterThan(compared, 80)
            XCTAssertEqual(face(file, at: tomorrow)?.water.drunkML, 0, "A new day starts with an empty glass")
            XCTAssertNil(face(file, at: end), "Later than that nothing was prepared, so it says Open FITR MAX")
            let changes = try XCTUnwrap(WidgetDay.read(from: file)).changes(after: .now)
            XCTAssertTrue(changes.contains(tomorrow) && changes.contains(end), "Midnight redraws the widget by itself")
        }
    }

    func testAYesIsSavedOnceHoweverOftenItIsPressedAndUndoTakesItBack() async throws {
        let (session, file) = try await outside("usual")
        let day = session.data.accountDay(), offer = try topic(face(file)?.moment?.offer)
        func meals() -> Int { session.data.loggedMeals.filter { $0.localDate == day }.count }
        XCTAssertEqual(meals(), 0)

        let first = Task { await session.answerWidget(offer, undo: false) }
        let second = Task { await session.answerWidget(offer, undo: false, after: first) }
        await second.value
        XCTAssertEqual(meals(), 1)
        let answer = try XCTUnwrap(face(file)?.answer)
        XCTAssertTrue(answer.isSaved)
        XCTAssertTrue(answer.words.hasPrefix("Logged, "), answer.words)
        XCTAssertNotEqual(face(file)?.moment?.offer, face(file)?.answer?.topic, "The file already carries the step after it")
        XCTAssertNil(face(file, at: .now + 25)?.answer, "The receipt makes room by itself")

        await session.answerWidget(try topic(answer.undo), undo: true)
        XCTAssertEqual(meals(), 0)
        XCTAssertNil(face(file)?.answer)
        XCTAssertEqual(try topic(face(file)?.moment?.offer), offer, "The step is back")
    }

    /// Each of them alone looks first whether the meal is there. At the same moment none of them would find it.
    func testAYesFromTheWidgetTheWatchAndSiriAtTheSameMomentSavesOneMeal() async throws {
        for turn in 0..<6 {
            let order = turn % 3, (session, file) = try await outside(turn < 3 ? "usual" : "plan")
            let moment = try XCTUnwrap(face(file)?.moment), offer = try topic(moment.offer), day = session.data.accountDay()
            guard case .meal(_, let kind, _) = offer.subject else { return XCTFail("The card offers the usual meal") }
            addTeardownBlock { [owner] in UserDefaults.standard.removeObject(forKey: WatchMealKeys.journal(ownerID: owner)) }
            let wrist = WatchMealMutation(
                ownerID: owner, day: day, block: kind, addedAt: .now, items: [],
                answer: WatchMealAnswer(offer: try XCTUnwrap(moment.offer), title: "", detail: nil)
            )
            let router = ReminderRouter.shared
            let answers: [@MainActor () async -> Void] = [
                { await router.inTurn { await session.answerWidget(offer, undo: false, after: $0) } },
                { await session.handleWatchMealMutation(wrist) },
                { _ = await router.inTurn(.meal(kind)) { await session.answer(.meal(kind), language: LanguageState(.english)) } },
            ]
            let running = (0..<3).map { place in Task { await answers[(place + order) % 3]() } }
            for answer in running { await answer.value }
            XCTAssertEqual(session.data.loggedMeals.filter { $0.localDate == day }.count, 1, "The first was number \(order) of turn \(turn)")
            if turn >= 3 { XCTAssertEqual(session.data.loggedMeals.first { $0.localDate == day }?.displayName, moment.title) }
        }
    }

    /// Away from the phone the person said yes to breakfast and then added a food to it on the Watch. Both arrive together.
    func testFoodsFromTheWatchThatFollowAYesJoinItsMeal() async throws {
        let (session, file) = try await outside("usual")
        // Without a connection the first meal is still on its way when the foods come. A sent one is read from the server first.
        session.debugReplayOverride = { _ in throw URLError(.notConnectedToInternet) }
        let moment = try XCTUnwrap(face(file)?.moment), day = session.data.accountDay()
        guard case .meal(_, let kind, let usual?) = try topic(moment.offer).subject else { return XCTFail("The card offers the usual meal") }
        addTeardownBlock { [owner] in UserDefaults.standard.removeObject(forKey: WatchMealKeys.journal(ownerID: owner)) }
        let offered = try XCTUnwrap(session.watchDaySnapshot(ownerID: owner, supportsAccountDay: true)?.meals)
        let portion = try XCTUnwrap(offered.memory[kind]?.first), food = try XCTUnwrap(offered.foods.first { $0.id == portion.foodID })
        func fromTheWatch(_ items: [WatchMealItem], _ answer: WatchMealAnswer? = nil) -> WatchMealMutation {
            WatchMealMutation(ownerID: owner, day: day, block: kind, addedAt: .now, items: items, answer: answer)
        }
        let yes = fromTheWatch([], WatchMealAnswer(offer: try XCTUnwrap(moment.offer), title: "", detail: nil))
        let more = fromTheWatch([WatchMealItem(id: UUID(), food: food, portion: portion)])
        let first = Task { await session.handleWatchMealMutation(yes) }
        await Task.yield()
        await session.handleWatchMealMutation(more)
        await first.value
        let meals = session.data.loggedMeals.filter { $0.localDate == day }
        XCTAssertEqual(meals.count, 1)
        XCTAssertEqual(session.data.loggedFoodEntries.filter { $0.mealID == meals.first?.id }.count, usual.foods.count + 1)
        let confirmed = try XCTUnwrap(session.watchDaySnapshot(ownerID: owner, supportsAccountDay: true)?.meals).acknowledgedIDs
        XCTAssertEqual(Set([yes.id, more.id]).subtracting(confirmed), [])
    }

    /// On a slow line a yes can take longer than the ten seconds that every other answer waits.
    func testFoodsFromTheWatchWaitForTheAnswerBeforeThemHoweverLongItTakes() async throws {
        let (session, _) = try await outside("usual")
        var isAnswered = false
        let slow = Task { await ReminderRouter.shared.inTurn { _ in
            try? await Task.sleep(for: .seconds(11))
            isAnswered = true
        } }
        await Task.yield()
        await session.handleWatchMealMutation(
            WatchMealMutation(ownerID: owner, day: session.data.accountDay(), block: "breakfast", addedAt: .now, items: [])
        )
        XCTAssertTrue(isAnswered)
        await slow.value
    }

    func testASecondPressOnTheSameGlassAddsNothingAndTheNextGlassIsANewOne() async throws {
        let (session, file) = try await outside("water")
        func drunk() -> Int { session.hydrationIntakeML(on: session.data.accountCalendarDate()) }
        let before = drunk(), glass = try topic(face(file)?.water.offer)
        session.widgets?.write(session.widgetDay())
        XCTAssertEqual(try topic(face(file)?.water.offer), glass, "Writing the day again does not make a new glass of it")
        for _ in 0..<3 { await session.answerWidget(glass, undo: false) }
        XCTAssertEqual(drunk() - before, session.glassML)
        XCTAssertEqual(face(file)?.water.drunkML, drunk())
        XCTAssertNotEqual(try topic(face(file)?.water.offer), glass)
        await session.answerWidget(try topic(face(file)?.water.offer), undo: false)
        XCTAssertEqual(drunk() - before, 2 * session.glassML)
    }

    func testWithoutANetworkItIsSavedOnThePhoneAndSaidSo() async throws {
        let (session, file) = try await outside("usual")
        session.debugReplayOverride = { _ in throw URLError(.notConnectedToInternet) }
        let day = session.data.accountDay()
        await session.answerWidget(try topic(face(file)?.moment?.offer), undo: false)
        XCTAssertEqual(session.data.loggedMeals.filter { $0.localDate == day }.count, 1)
        XCTAssertEqual(face(file)?.answer?.isSaved, true)
        await session.answerWidget(try topic(face(file)?.water.offer), undo: false)
        XCTAssertEqual(face(file)?.answer?.isSaved, true)
    }

    func testAStepLoggedElsewhereIsNotLoggedAgain() async throws {
        let (session, file) = try await outside("usual")
        let offer = try topic(face(file)?.moment?.offer), day = session.data.accountDay()
        let operation = try XCTUnwrap(session.accountOperationLease())
        _ = try await session.saveReminderAnswer(offer, with: .log, body: "", operation: operation)
        await session.answerWidget(offer, undo: false)
        XCTAssertEqual(session.data.loggedMeals.filter { $0.localDate == day }.count, 1)
        XCTAssertEqual(face(file)?.answer?.words, "Already logged. Nothing was added.")
        XCTAssertNil(face(file)?.answer?.undo, "What was not saved here is not taken back here")
    }

    func testWhatCouldNotBeSavedIsNeverShownAsSaved() async throws {
        // A phone without room: the folder of the account cannot be written.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: root)
        for step in ["usual", "supplements", "water"] {
            let (healthy, file) = try await outside(step)
            let session = AppSession(offlineStore: OfflineStore(rootURL: root), service: SupabaseService(localOnly: true))
            await session.bootstrap()
            session.data = healthy.data
            session.debugConfigureSignedInOwner(owner)
            session.debugReplayOverride = { _ in }
            session.route = .portal
            session.widgets = WidgetWriter(file: file, reload: {})
            let offer = try topic(step == "water" ? face(file)?.water.offer : face(file)?.moment?.offer), drunk = face(file)?.water.drunkML
            await session.answerWidget(offer, undo: false)
            XCTAssertEqual(face(file)?.water.drunkML, drunk, "A glass that is not saved is not counted")
            let answer = try XCTUnwrap(face(file)?.answer, step)
            XCTAssertFalse(answer.isSaved, step)
            XCTAssertNil(answer.undo, step)
            XCTAssertEqual(answer.words, "Not saved yet. Open FITR MAX to finish.")
            XCTAssertEqual(session.reminderVisit, offer, "The app opens at the place where it can be finished")
        }
        try FileManager.default.removeItem(at: root)
    }

    func testAGlassThatCannotBeTakenBackStaysAndSaysSo() async throws {
        let (session, file) = try await outside("water")
        await session.answerWidget(try topic(face(file)?.water.offer), undo: false)
        let drunk = try XCTUnwrap(face(file)?.water.drunkML), undo = try topic(face(file)?.answer?.undo)
        // The phone is full from here on.
        try? FileManager.default.removeItem(at: store)
        try Data().write(to: store)
        await session.answerWidget(undo, undo: true)
        XCTAssertEqual(face(file)?.answer?.words, "Still logged. Open FITR MAX to change it.")
        XCTAssertEqual(face(file)?.water.drunkML, drunk)
        XCTAssertEqual(session.hydrationIntakeML(on: session.data.accountCalendarDate()), drunk)
    }

    /// The sentence asks for the app. Once the app was open it has done its work, whatever the person did there.
    func testTheSentenceThatAsksForTheAppEndsWithTheApp() async throws {
        for opens in [true, false] {
            let (session, file) = try await outside("usual")
            await session.answerWidget(ReminderTopic(ownerID: owner, subject: .plannedMeal(day: "2026-01-01", kind: "lunch", id: UUID())), undo: false)
            XCTAssertEqual(face(file)?.answer?.isSaved, false)
            // The answer can also come after the app was opened, so leaving it counts as well.
            if opens { await session.onAppBecameActive() } else { session.onAppEnteredBackground() }
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertNil(face(file)?.answer)

            await session.answerWidget(try topic(face(file)?.moment?.offer), undo: false)
            if opens { await session.onAppBecameActive() } else { session.onAppEnteredBackground() }
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(face(file)?.answer?.isSaved, true, "A receipt keeps its Undo")
        }
    }

    func testTheReceiptOfAMealIsShownAlsoWhenOnlyWaterIsLeft() async throws {
        let (_, file) = try await outside("water")
        var face = try XCTUnwrap(face(file))
        XCTAssertEqual(face.moment?.kind, .water)
        XCTAssertTrue(face.isOnlyWater)
        for (isWater, isSaved, isOnlyWater) in [(false, true, false), (false, false, false), (true, true, true), (true, false, false)] {
            let answer = WidgetDay.Answer(topic: Data(), isWater: isWater, isSaved: isSaved, words: "", undo: nil, undoWord: "", until: .distantFuture)
            face = WidgetDay.Face(moment: face.moment, water: face.water, answer: answer)
            XCTAssertEqual(face.isOnlyWater, isOnlyWater, "water \(isWater), saved \(isSaved)")
        }
    }

    /// iOS counts how often the widgets are drawn while the app is closed.
    func testAnUnchangedDayIsNotWrittenAgain() async throws {
        let (session, file) = try await outside("usual")
        var drawn = 0
        let writer = try XCTUnwrap(WidgetWriter(file: file, reload: { drawn += 1 }))
        session.widgets = writer
        for _ in 0..<20 { writer.write(session.widgetDay()) }
        XCTAssertLessThanOrEqual(drawn, 1, "One, because a minute can pass meanwhile")
    }

    func testAStartWithoutASignInLeavesNoDayOutside() async throws {
        let (_, file) = try await outside("usual")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let next = AppSession(offlineStore: OfflineStore(rootURL: root), service: SupabaseService(localOnly: true))
        next.widgets = WidgetWriter(file: file, reload: {})
        await next.bootstrap()
        XCTAssertEqual(next.route, .welcome)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// The step got new fields for the Watch. A file from before them stays readable.
    func testAFileWithoutTheFieldsOfTheWatchStaysReadable() throws {
        let moment = #"{"from":0,"kind":"meal","isDue":true,"eyebrow":"Breakfast","title":"Your usual breakfast","yes":"Yes","offer":"e30="}"#
        let read = try JSONDecoder().decode(NextStepDay.Moment.self, from: Data(moment.utf8))
        XCTAssertEqual(read.title, "Your usual breakfast")
        XCTAssertNil(read.early)
        XCTAssertNil(read.supplementIDs)
    }

    func testAnAccountThatEndsLeavesNothingOutside() async throws {
        for ending in ["signed out", "no access"] {
            let (session, file) = try await outside("usual")
            let offer = try topic(face(file)?.moment?.offer)
            if ending == "signed out" {
                session.beginAccountBoundary()
            } else {
                EntitlementStore.shared.resetAccount()
                EntitlementStore.shared.prepareForAccount(owner)
                await session.onAppBecameActive()
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), ending)
            // The old widget can still be pressed in that moment.
            await session.answerWidget(offer, undo: false)
            session.updateWidgets()
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "\(ending): a tap must not bring the day back")
            XCTAssertNil(session.widgets?.answer, "\(ending): the next account must not read this one's answer")
        }
    }

    func testWithoutTheGroupTheAppRunsAsBefore() async throws {
        XCTAssertNil(WidgetWriter(file: nil))
        let (session, file) = try await outside("usual")
        let offer = try topic(face(file)?.moment?.offer), day = session.data.accountDay()
        session.widgets = nil
        session.updateWidgets()
        await session.answerWidget(offer, undo: false)
        XCTAssertEqual(session.data.loggedMeals.filter { $0.localDate == day }.count, 1)
    }

    /// The lock screen shows the small line above the step, and never the step itself.
    func testTheLineForTheLockScreenNamesNoFoodAndNoPerson() async throws {
        var lines: [AnyView] = []
        for step in ["usual", "yesterday", "planned", "coming", "supplements", "workout", "water"] {
            for language in AppLanguage.allCases {
                let before = LanguageState.shared.language
                LanguageState.shared.language = language
                defer { LanguageState.shared.language = before }
                let (session, file) = try await outside(step)
                let secrets = session.data.foods.map(\.name) + session.data.foods.map { LanguageState.shared.text($0.name) }
                    + session.data.supplements.map(\.name) + session.data.meals.flatMap { [$0.name, $0.foods] }
                    + [session.data.profile?.displayName ?? "", "kg"]
                if let face = face(file) {
                    lines.append(AnyView(HStack {
                        NextStepLine(moment: face.moment?.kind == .water ? nil : face.moment, water: face.water).frame(width: 160, height: 72)
                        WaterRing(water: face.water).frame(width: 72, height: 72)
                    }))
                }
                let isMeal = Set(["breakfast", "lunch", "dinner", "snack"].map { LanguageState.shared.text(MealBlocks.label(for: $0)) })
                for moment in try XCTUnwrap(WidgetDay.read(from: file)).days.flatMap(\.moments) {
                    for secret in secrets where secret.count > 1 && !isMeal.contains(LanguageState.shared.text(secret)) {
                        XCTAssertFalse(moment.eyebrow.localizedCaseInsensitiveContains(secret), "\(language) \(step): \(moment.eyebrow)")
                    }
                }
            }
        }
        show(LazyVGrid(columns: Array(repeating: GridItem(.fixed(260)), count: 5)) {
            ForEach(lines.indices, id: \.self) { lines[$0] }
        }.frame(width: 1_340).environment(\.colorScheme, .dark).padding(20), named: "lock-lines")
    }

    /// Runs on the main thread after every change of the data.
    func testTheFileCostsNothingNoticeableAfterTwoYears() async throws {
        var data = APEXDebugFixture.dashboard(userID: owner)
        APEXDebugFixture.nextCard("coming", in: &data)
        let meals = data.loggedMeals, entries = data.loggedFoodEntries, today = data.accountDay()
        for ago in 5..<730 {
            let day = APEXDateMath.adding(days: -ago, to: today)
            for meal in meals.prefix(2) {
                let id = UUID()
                data.loggedMeals.append(LoggedMeal(
                    id: id, userID: owner, localDate: day, mealSlot: meal.mealSlot, displayName: meal.displayName, sourcePresetID: nil,
                    sourcePlannedMealID: nil, loggedAt: "\(day)T06:10:00Z", clientIdempotencyKey: "two-years-\(id)", loggedAs: "custom",
                    totalKcal: meal.totalKcal, totalProteinG: meal.totalProteinG, totalCarbsG: meal.totalCarbsG, totalFatG: meal.totalFatG
                ))
                data.loggedFoodEntries += entries.filter { $0.mealID == meal.id }.map {
                    LoggedFoodEntry(
                        id: UUID(), mealID: id, userID: owner, foodID: $0.foodID, sortOrder: $0.sortOrder, snapshotName: $0.snapshotName,
                        snapshotBrand: $0.snapshotBrand, snapshotPreparationState: $0.snapshotPreparationState,
                        snapshotNutritionBasis: $0.snapshotNutritionBasis, snapshotKcal100: $0.snapshotKcal100,
                        snapshotProtein100: $0.snapshotProtein100, snapshotCarbs100: $0.snapshotCarbs100, snapshotFat100: $0.snapshotFat100,
                        quantity: $0.quantity, unit: $0.unit, equivalentAmount: $0.equivalentAmount, kcal: $0.kcal, proteinG: $0.proteinG,
                        carbsG: $0.carbsG, fatG: $0.fatG
                    )
                }
            }
            data.dailyLogs.append(DailyLog(id: UUID(), userID: owner, date: day, waterL: 2, activityMode: "quick", weightKG: 70))
        }
        let (session, _) = try await signedIn(data)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try XCTUnwrap(WidgetWriter(file: file, reload: {}))
        session.widgets = writer
        var card = Duration.seconds(9), all = card, day: WidgetDay?
        for round in 0..<10 {
            card = min(card, ContinuousClock().measure { _ = session.nextStepInput().map(NextStep.current) })
            all = min(all, ContinuousClock().measure {
                day = session.widgetDay()
                day?.answer = WidgetDay.Answer(topic: Data(), isWater: false, isSaved: true, words: "\(round)", undo: nil, undoWord: "", until: .now)
                try? day?.write(to: file)
            })
        }
        let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0
        print("WIDGET COST: day and file \(all), the card on the page \(card), \(size) bytes, \(session.data.loggedMeals.count) meals")
        // A frame has 16 ms, and this is a debug build. The page's own card asks the same question of the same data.
        XCTAssertLessThan(all, .milliseconds(60) + card * 4)
        XCTAssertLessThan(size, 40_000)
    }

    // MARK: The workout on the lock screen

    func testTheLockScreenIsToldOnlyWhatChanged() async throws {
        actor Told {
            var states: [WorkoutActivity.ContentState?] = [], isNew: [Bool] = [], isLast: [Bool] = []
            func add(_ state: WorkoutActivity.ContentState?, _ isNew: Bool, _ isLast: Bool) {
                states.append(state); self.isNew.append(isNew); self.isLast.append(isLast)
            }
        }
        let told = Told()
        let screen = WorkoutLockScreen { await told.add($0, $1, $2) }
        let end = Date.now + 90
        func rest(_ end: Date) -> WorkoutActivity.ContentState {
            WorkoutActivity.ContentState(heading: "REST", exercise: "Row", detail: "SET 2 OF 4", countdown: end - 90 ... end, over: "REST OVER.")
        }
        // The player speaks every five seconds, and its clock is a few milliseconds off each time.
        for late in 0..<12 { screen.show(rest(end + Double(late) * 0.01)) }
        screen.show(rest(end + 30))
        var paused = rest(end)
        (paused.countdown, paused.standing, paused.isPaused) = (nil, 61, true)
        screen.show(paused)
        // A sleeping app may never wake again. Its countdown goes on, and what only stands gets an end.
        for _ in 0..<2 { screen.show(paused, asleep: true) }
        screen.show(paused)
        screen.show(rest(end), asleep: true)
        screen.show(nil)
        screen.show(nil)
        try await Task.sleep(for: .milliseconds(300))
        let states = await told.states, isNew = await told.isNew, isLast = await told.isLast
        XCTAssertEqual(states, [rest(end), rest(end + 30), paused, paused, paused, rest(end), nil])
        XCTAssertEqual(isNew, [true, false, false, false, true, false, false])
        XCTAssertEqual(isLast, [false, false, false, true, false, false, false])

        // The player says it with every save of its draft.
        screen.show(rest(end))
        let cost = ContinuousClock().measure { for late in 0..<1_000 { screen.show(rest(end + Double(late % 9) * 0.01)) } }
        print("LOCK SCREEN COST: \(cost / 1_000) for a state that says nothing new")
        XCTAssertLessThan(cost / 1_000, .milliseconds(1))
    }

    /// iOS cuts everything below 160 points, so the longest name at the largest text must fit in there.
    func testTheWorkoutFitsOnTheLockScreenInEveryLanguageAndTextSize() throws {
        let words = LanguageState.shared, before = words.language, now = Date.now
        defer { words.language = before }
        for language in AppLanguage.allCases {
            words.language = language
            var states: [WorkoutActivity.ContentState] = []
            for name in ["Single-Leg Romanian Deadlift · Two Dumbbells", "Single-Arm Dumbbell Press", "Row"] {
                states.append(WorkoutActivity.ContentState(
                    heading: words.text("REST AFTER ROUND"), exercise: words.text(name),
                    detail: "A1 · \(words.text("ROUND")) 2 \(words.text("OF")) 4", countdown: now - 30 ... now + 87,
                    over: words.text("Rest over.").uppercased(with: language.locale)
                ))
            }
            states.append(WorkoutActivity.ContentState(heading: words.text("PAUSED"), exercise: words.text("Bench Press"),
                                                       detail: words.format("%@ %d OF %d", "SET", 2, 4), standing: 61, isPaused: true))
            let sheet = VStack(spacing: 10) {
                ForEach([DynamicTypeSize.large, .accessibility1, .accessibility5], id: \.self) { size in
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(states.indices, id: \.self) { index in
                            WorkoutLockFace(state: states[index], isStale: index == 2)
                                .frame(width: 361).frame(maxHeight: 160).background(APEXColor.ink)
                                .environment(\.isLuminanceReduced, index == 1)
                                .clipShape(RoundedRectangle(cornerRadius: 26))
                        }
                    }
                    .dynamicTypeSize(size)
                }
            }
            show(sheet.padding(20), named: "lock-\(language.rawValue)")
            for size in [DynamicTypeSize.large, .xxxLarge, .accessibility2, .accessibility5] {
                for state in states {
                    let page = UIHostingController(rootView: WorkoutLockFace(state: state, isStale: false).dynamicTypeSize(size))
                    let height = page.sizeThatFits(in: CGSize(width: 361, height: 160)).height
                    XCTAssertLessThanOrEqual(height, 160, "\(language) \(size) \(state.exercise)")
                }
            }
        }
    }

    private func show(_ page: some View, named name: String) {
        let host = UIHostingController(rootView: page.background(.gray))
        host.safeAreaRegions = []
        let window = UIWindow(windowScene: UIApplication.shared.connectedScenes.first as! UIWindowScene)
        window.frame = CGRect(origin: .zero, size: host.sizeThatFits(in: CGSize(width: 4000, height: 4000)))
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        RunLoop.main.run(until: .now + 0.4)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        let picture = XCTAttachment(image: image)
        (picture.name, picture.lifetime) = (name, .keepAlways)
        add(picture)
    }
}
