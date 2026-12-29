import UserNotifications
import XCTest
@testable import APEX

@MainActor
final class MealRemindersTests: XCTestCase {
    private let owner = UUID()
    private let skyr = UUID(), oats = UUID()
    /// Six in the morning in Zurich on Monday 28 December.
    private let early = Date(timeIntervalSince1970: 1_798_434_000)
    private let today = "2026-12-28", tomorrow = "2026-12-29"
    private lazy var creatine = supplement("Creatine", timing: "training", group: "After training")
    private lazy var magnesium = supplement("Magnesium", timing: "clock", at: "21:30", group: "Before bed")
    private lazy var zinc = supplement("Zinc", timing: "clock", at: "21:30", group: "Minerals")

    override func setUp() async throws { LanguageState.shared.language = .english }

    private func supplement(
        _ name: String, timing: String, at clock: String? = nil, offset: Int? = nil, group: String, trainingDaysOnly: Bool = false
    ) -> Supplement {
        Supplement(
            id: UUID(), userID: owner, name: name, dose: "", timing: timing, clockTime: clock, offsetMinutes: offset,
            groupLabel: group, trainingDaysOnly: trainingDaysOnly, sortOrder: 0
        )
    }

    private func account(_ supplements: [Supplement] = [], wantsReminders: Bool = true, zone: String = "Europe/Zurich") -> DashboardData {
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.profile?.trainingTime = "18:00"
        data.settings?.notificationsOn = wantsReminders
        data.settings?.addons["time_zone"] = .string(zone)
        data.settings?.addons["meal_blocks"] = .object(["blocks": .array([
            ("breakfast", "07:00", true), ("lunch", "12:30", true), ("dinner", "19:00", false),
            ("snack", "16:00", false), ("post_workout", "21:00", false),
        ].map { .object(["id": .string($0.0), "kind": .string($0.0), "time": .string($0.1), "enabled": .bool($0.2)]) })])
        (data.loggedMeals, data.loggedFoodEntries, data.supplements, data.supplementLogs) = ([], [], supplements, [])
        data.meals = []
        return data
    }

    private lazy var plannedBreakfast = Meal(
        id: UUID(), userID: owner, time: "07:00", name: "Breakfast", foods: "4 eggs + 60 g oats", kcal: 610,
        proteinG: 42, fatG: 28, carbsG: 50, fullDaysOnly: false, sortOrder: 1
    )

    @discardableResult
    private func eat(_ foods: [(UUID, Double)], on day: String, slot: String = "breakfast", in data: inout DashboardData) -> UUID {
        let id = UUID()
        data.loggedMeals.append(LoggedMeal(
            id: id, userID: owner, localDate: day, mealSlot: slot, displayName: slot.capitalized,
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: "\(day)T06:10:00Z",
            clientIdempotencyKey: "ios-meal-op-\(id)", loggedAs: "custom",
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

    /// Skyr and oats on the last three mornings.
    private func habit(in data: inout DashboardData, before day: String = "2026-12-28") {
        for ago in 1...3 { eat([(skyr, 250), (oats, 60)], on: APEXDateMath.adding(days: -ago, to: day), in: &data) }
    }

    private func keys(_ data: DashboardData, now: Date? = nil, trainsOn: (String) -> Bool = { _ in true }) -> [String] {
        MealReminders.open(ownerID: owner, data: data, now: now ?? early, trainsOn: trainsOn).map(\.key)
    }

    // MARK: Which reminders exist

    func testEachMealAndEachSupplementTimeOfTodayAndTomorrowHasOne() {
        let data = account([creatine, magnesium, zinc])
        XCTAssertEqual(keys(data), [today, tomorrow].flatMap {
            ["meal.\($0).breakfast", "meal.\($0).lunch", "stack.\($0).1080", "stack.\($0).1290"]
        }, "a meal that is switched off has none, and two groups at one time share one")
        let evening = MealReminders.open(ownerID: owner, data: data, now: early).first { $0.key == "stack.\(today).1290" }
        guard case .supplements(let ids) = evening?.subject else { return XCTFail("no evening supplements") }
        XCTAssertEqual(Set(ids), [magnesium.id, zinc.id])
    }

    func testWhatIsLoggedNeedsNoReminder() {
        var data = account([creatine, magnesium, zinc])
        eat([(skyr, 200)], on: today, in: &data)
        for item in [creatine, magnesium] {
            data.supplementLogs.append(SupplementLog(id: UUID(), userID: owner, date: today, supplementID: item.id, checkedAt: ""))
        }
        XCTAssertEqual(keys(data).filter { $0.contains(today) }, ["meal.\(today).lunch", "stack.\(today).1290"])
        XCTAssertEqual(keys(data).filter { $0.contains(tomorrow) }.count, 4, "tomorrow is untouched")
        let evening = MealReminders.open(ownerID: owner, data: data, now: early).first { $0.key == "stack.\(today).1290" }
        XCTAssertEqual(evening?.subject, .supplements([zinc.id]), "only what is still open is named")
    }

    /// The website ticks a planned meal and writes no meal of its own.
    func testAMealTickedOnTheWebsiteNeedsNoReminderAndIsNotAddedAgain() async throws {
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "Europe/Zurich")!).year().month().day())
        var data = account()
        habit(in: &data, before: day)
        let usual = try XCTUnwrap(MealReminders.usualMeal(kind: "breakfast", on: day, ownerID: owner, data: data))
        let planned = plannedBreakfast
        data.meals = [planned]
        data.mealLogs = [MealLog(id: UUID(), userID: owner, date: day, mealID: planned.id, checkedAt: "\(day)T07:00:00Z")]
        XCTAssertFalse(keys(data, now: .now).contains("meal.\(day).breakfast"))

        let (session, operation) = try signedIn(data)
        let topic = ReminderTopic(ownerID: owner, subject: .meal(day: day, kind: "breakfast", usual: usual.offer))
        let answer = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        XCTAssertEqual(answer?.body, "Already logged. Nothing was added.")
        XCTAssertEqual(session.data.loggedMeals.count, 3)
        XCTAssertEqual(topic.place(in: session.data), .day(day))
    }

    /// All five meals are switched on in a new account.
    func testASnackIsAskedForOnlyWhereThePersonHasSnacks() {
        var data = account()
        data.settings?.addons["meal_blocks"] = nil
        func asked() -> [String] { keys(data).filter { $0.contains(today) }.map { String($0.split(separator: ".")[2]) } }
        XCTAssertEqual(asked(), ["breakfast", "lunch", "dinner"])
        eat([(skyr, 200)], on: "2026-12-26", slot: "snack", in: &data)
        XCTAssertEqual(asked(), ["breakfast", "lunch", "snack", "dinner"])
        data.loggedMeals = []
        eat([(skyr, 200)], on: "2026-12-10", slot: "snack", in: &data)
        XCTAssertEqual(asked(), ["breakfast", "lunch", "dinner"], "a snack two weeks ago is no habit")
        var recovery = plannedBreakfast
        (recovery.name, recovery.time) = ("Evening recovery", "21:00")
        data.meals = [recovery]
        XCTAssertEqual(asked(), ["breakfast", "lunch", "dinner", "post_workout"])
    }

    /// The Next card offers the planned meal, so the reminder names the same one and leads to it.
    func testAPlannedMealGoesBeforeTheHabitAsOnTheNextCard() async throws {
        var data = account()
        habit(in: &data)
        data.meals = [plannedBreakfast]
        let scheduler = RecordingNudgeNotificationScheduler(), centre = centre(scheduler)
        await refresh(centre, data)?.value
        let breakfast = try XCTUnwrap(scheduler.addedRequests.first { $0.identifier == identifier("meal.\(today).breakfast") })
        XCTAssertEqual(breakfast.content.body, "Planned meal · 4 eggs + 60 g oats")
        XCTAssertEqual(scheduler.categories.first { $0.identifier == breakfast.content.categoryIdentifier }?.actions.count, 0)
        XCTAssertEqual(try XCTUnwrap(ReminderTopic(userInfo: breakfast.content.userInfo)).place(in: data), .day(today))
    }

    func testASupplementWithOnlyAPartOfTheDayRingsWhenTheSimplePageAsksForIt() {
        let data = account([
            supplement("Vitamin D", timing: "training", offset: 0, group: "Morning"),
            supplement("Glycine", timing: "training", offset: 0, group: "Before bed"),
        ])
        let card = SupplementGroup.all(ownerID: owner, data: data, trains: true).map(\.minute).sorted()
        XCTAssertEqual(keys(data).filter { $0.hasPrefix("stack.\(today)") }, card.map { "stack.\(today).\($0)" })
        XCTAssertLessThan(card[0], 12 * 60)
        XCTAssertGreaterThan(card[1], 18 * 60, "neither at training time")
    }

    func testASupplementForTrainingDaysStaysQuietOnARestDay() {
        let data = account([supplement("Citrulline", timing: "training", offset: -30, group: "Before training", trainingDaysOnly: true)])
        XCTAssertEqual(keys(data) { $0 == self.tomorrow }.filter { $0.hasPrefix("stack") }, ["stack.\(tomorrow).1050"])
    }

    func testAnArchivedSupplementAndAnotherPersonsRowsAreNotReminded() {
        var data = account([creatine])
        data.supplements[0].archived = true
        XCTAssertFalse(keys(data).contains { $0.hasPrefix("stack") })
        XCTAssertTrue(MealReminders.open(ownerID: UUID(), data: data, now: early).isEmpty)
        XCTAssertTrue(keys(account(wantsReminders: false)).isEmpty)
    }

    func testTheDaysAreThoseOfTheAccountsTimeZone() {
        // Midnight has passed in Auckland while it is still the evening before in Zurich.
        let late = early.addingTimeInterval(-10 * 3_600)
        XCTAssertEqual(keys(account(), now: late).first, "meal.2026-12-27.breakfast")
        XCTAssertEqual(keys(account(zone: "Pacific/Auckland"), now: late).first, "meal.2026-12-28.breakfast")
    }

    // MARK: What they say

    func testTheTextNamesTheUsualMealAndItsCaloriesOrAsks() async {
        var data = account([creatine, magnesium, zinc])
        habit(in: &data)
        eat([(oats, 90)], on: "2026-12-27", slot: "lunch", in: &data)
        let slots = MealReminders.open(ownerID: owner, data: data, now: early).filter { $0.day == today }
        let usual = await MealReminders.usualMeals(for: slots, ownerID: owner, data: data, language: .english)
        func text(_ key: String) -> String? {
            slots.first { $0.key == key }.map {
                MealReminderCopy.title($0.subject, .shared) + ". "
                    + MealReminderCopy.body($0, usual: usual[key], supplements: data.supplements, .shared)
            }
        }
        XCTAssertEqual(text("meal.\(today).breakfast"), "Breakfast. Your usual: Skyr, Oats, 310 kcal")
        XCTAssertEqual(text("meal.\(today).lunch"), "Lunch. What are you having?", "a lunch eaten once is no habit")
        XCTAssertEqual(text("stack.\(today).1080"), "Supplements. Creatine")
    }

    func testALongMealShowsThreeFoodsAndHowManyMore() {
        let slot = MealReminders.Slot(day: today, minute: 420, subject: .meal(kind: "breakfast"))
        let usual = MealReminders.Usual(offer: .init(foods: [], kcal: 612), foods: ["Skyr", "Oats", "Banana", "Honey", "Milk"])
        XCTAssertEqual(MealReminderCopy.body(slot, usual: usual, supplements: [], .shared), "Your usual: Skyr, Oats, Banana +2, 612 kcal")
    }

    // MARK: Handing them to iOS

    private func centre(_ scheduler: RecordingNudgeNotificationScheduler, defaults: UserDefaults? = nil, agreed: Bool = true) -> NudgeCenter {
        let centre = NudgeCenter(notificationScheduler: scheduler, defaults: defaults ?? isolatedDefaults())
        centre.activate(ownerID: owner)
        if agreed { centre.setMealReminders(agreed: true, ownerID: owner) }
        return centre
    }

    @discardableResult
    private func refresh(_ centre: NudgeCenter, _ data: DashboardData, now: Date? = nil) -> Task<Void, Never>? {
        let now = now ?? early
        return centre.refresh(
            [], slots: MealReminders.open(ownerID: owner, data: data, now: now), data: data, now: now, timeZone: data.accountTimeZone
        )
    }

    private func identifier(_ name: String) -> String { NudgeCenter.notificationIdentifier(ownerID: owner, name: name) }

    private func isolatedDefaults() -> UserDefaults {
        let suite = "MealRemindersTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return UserDefaults(suiteName: suite)!
    }

    func testTheReminderRingsAtThePersonsTimeWithItsButtonsAndWithoutASound() async throws {
        var data = account([creatine])
        habit(in: &data)
        let scheduler = RecordingNudgeNotificationScheduler()
        let centre = centre(scheduler)
        await refresh(centre, data)?.value

        func request(_ key: String) throws -> UNNotificationRequest {
            try XCTUnwrap(scheduler.addedRequests.first { $0.identifier == identifier(key) }, key)
        }
        func buttons(_ request: UNNotificationRequest) -> [String] {
            scheduler.categories.first { $0.identifier == request.content.categoryIdentifier }?.actions.map(\.title) ?? []
        }
        let breakfast = try request("meal.\(today).breakfast")
        let trigger = try XCTUnwrap(breakfast.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.timeZone, TimeZone(identifier: "Europe/Zurich"))
        XCTAssertEqual([trigger.dateComponents.month, trigger.dateComponents.day, trigger.dateComponents.hour, trigger.dateComponents.minute],
                       [12, 28, 7, 0])
        XCTAssertNil(breakfast.content.sound)
        XCTAssertEqual(buttons(breakfast), ["Log it", "Change"])
        XCTAssertEqual(try buttons(request("meal.\(today).lunch")), [], "nothing to log without a habit")
        XCTAssertEqual(try buttons(request("stack.\(today).1080")), ["Taken", "Later"])
        XCTAssertEqual(scheduler.categories.first { $0.identifier == breakfast.content.categoryIdentifier }?.hiddenPreviewsBodyPlaceholder,
                       "Meal reminder")
        let topic = try XCTUnwrap(ReminderTopic(userInfo: breakfast.content.userInfo))
        XCTAssertEqual(topic.ownerID, owner)
        guard case .meal(today, "breakfast", let offer?) = topic.subject, offer.kcal == 310 else { return XCTFail("\(topic.subject)") }
        // Six in the morning: everything of both days is still ahead.
        XCTAssertEqual(scheduler.pendingIdentifiers.count, 6)
    }

    func testANoteStaysOnlyWhileItIsTrue() async {
        var data = account()
        let scheduler = RecordingNudgeNotificationScheduler()
        let centre = centre(scheduler)
        await refresh(centre, data)?.value
        let warning = identifier("warning.meal.\(today).breakfast"), receipt = identifier("receipt.meal.\(today).breakfast")
        let asked = ReminderTopic(ownerID: owner, subject: .meal(day: today, kind: "breakfast", usual: .init(foods: ["Skyr"], kcal: 310)))
        await centre.post(title: "Breakfast", body: "Not saved yet.", topic: asked, after: 25)
        await refresh(centre, data)?.value
        XCTAssertTrue(scheduler.pendingIdentifiers.contains(warning), "nothing is logged yet")

        let meal = eat([(skyr, 250)], on: today, in: &data)
        await refresh(centre, data)?.value
        XCTAssertFalse(scheduler.pendingIdentifiers.contains(warning), "the meal is stored, however long the network takes")
        XCTAssertTrue(scheduler.removedDelivered.contains(warning), "also when the person logged it in the app")

        await centre.post(title: "Breakfast", body: "Logged", topic: ReminderTopic(
            ownerID: owner, subject: .savedMeal(day: today, kind: "breakfast", id: meal, version: "")
        ))
        await refresh(centre, data)?.value
        XCTAssertFalse(scheduler.removedDelivered.contains(receipt), "it stays with its way back")
        data.loggedMeals = []
        await refresh(centre, data)?.value
        XCTAssertTrue(scheduler.removedDelivered.contains(receipt), "the meal was taken away again")
    }

    func testANoteShownAtOnceTakesTheWaitingOneAway() async {
        let scheduler = RecordingNudgeNotificationScheduler()
        let centre = centre(scheduler)
        let asked = ReminderTopic(ownerID: owner, subject: .meal(day: today, kind: "breakfast", usual: .init(foods: ["Skyr"], kcal: 310)))
        await centre.post(title: "Breakfast", body: "Not saved yet.", topic: asked, after: 25)
        XCTAssertEqual(scheduler.pendingIdentifiers, [identifier("warning.meal.\(today).breakfast")])
        await centre.post(title: "Breakfast", body: "Already logged.", topic: asked)
        XCTAssertEqual(scheduler.addedRequests.last?.content.body, "Already logged.")
        XCTAssertEqual(scheduler.pendingIdentifiers, [], "a warning that rings later would call a logged meal unsaved")
    }

    func testAPhoneThatNeverAgreedStaysQuietAlthoughTheAccountSaysYes() async {
        let scheduler = RecordingNudgeNotificationScheduler()
        let quiet = centre(scheduler, agreed: false)
        await refresh(quiet, account([creatine]))?.value
        XCTAssertTrue(scheduler.addedRequests.isEmpty)
        XCTAssertEqual(MealReminders.delivery(wanted: true, agreedHere: false, allowed: true), .askHere)
        XCTAssertEqual(MealReminders.delivery(wanted: true, agreedHere: true, allowed: false), .refused)
        XCTAssertEqual(MealReminders.delivery(wanted: false, agreedHere: true, allowed: true), .off)
        XCTAssertEqual(MealReminders.delivery(wanted: true, agreedHere: true, allowed: true), .on)

        scheduler.permission = NudgeNotificationPermission(authorised: false, canAsk: false)
        quiet.setMealReminders(agreed: true, ownerID: owner)
        await refresh(quiet, account([creatine]))?.value
        XCTAssertTrue(scheduler.addedRequests.isEmpty, "and iOS decides")
    }

    func testCreatineRingsOnceAtItsOwnTimeAndStaysInTheBell() async {
        let data = account([creatine]), missed = DailyNudges.Nudge(kind: .creatineMissed, date: today)
        let evening = NudgeCenter.notificationIdentifier(ownerID: owner, kind: .creatineMissed)
        let scheduler = RecordingNudgeNotificationScheduler(), centre = centre(scheduler)
        let slots = MealReminders.open(ownerID: owner, data: data, now: early)
        await centre.refresh([missed], slots: slots, data: data, now: early, timeZone: data.accountTimeZone)?.value
        XCTAssertFalse(scheduler.pendingIdentifiers.contains(evening))
        XCTAssertTrue(scheduler.pendingIdentifiers.contains(identifier("stack.\(today).1080")))
        XCTAssertEqual(centre.pending.map(\.kind), [.creatineMissed])
        await centre.refresh([missed], data: data, now: early, timeZone: data.accountTimeZone)?.value
        XCTAssertTrue(scheduler.pendingIdentifiers.contains(evening), "without the other reminders it rings as before")
    }

    func testLoggingTakesTheReminderAwayAtOnceAlsoFromTheLockScreen() async {
        var data = account([creatine])
        let scheduler = RecordingNudgeNotificationScheduler(), centre = centre(scheduler)
        await refresh(centre, data)?.value
        // Ten past seven: breakfast has rung.
        scheduler.pendingIdentifiers.removeAll { $0 == identifier("meal.\(today).breakfast") }
        let after = early.addingTimeInterval(70 * 60)
        await refresh(centre, data, now: after)?.value
        XCTAssertFalse(scheduler.removedDelivered.contains(identifier("meal.\(today).breakfast")), "it still waits for an answer")

        eat([(skyr, 200)], on: today, in: &data)
        eat([(skyr, 200)], on: today, slot: "lunch", in: &data)
        data.supplementLogs.append(SupplementLog(id: UUID(), userID: owner, date: today, supplementID: creatine.id, checkedAt: ""))
        // Not awaited: the phone can be locked before iOS answers anything.
        let renewing = refresh(centre, data, now: after)
        XCTAssertEqual(scheduler.pendingIdentifiers.filter { $0.contains(today) }, [])
        XCTAssertTrue(scheduler.removedDelivered.contains(identifier("meal.\(today).breakfast")))
        await renewing?.value
        XCTAssertEqual(scheduler.pendingIdentifiers.count, 3, "tomorrow's stay")
    }

    func testTheNewDayGetsItsOwnReminders() async {
        let data = account(), scheduler = RecordingNudgeNotificationScheduler(), centre = centre(scheduler)
        await refresh(centre, data)?.value
        await refresh(centre, data, now: early.addingTimeInterval(86_400))?.value
        XCTAssertEqual(Set(scheduler.pendingIdentifiers), Set([tomorrow, "2026-12-30"].flatMap {
            [identifier("meal.\($0).breakfast"), identifier("meal.\($0).lunch")]
        }))
    }

    func testSwitchingOffAndLeavingTheAccountRemoveEveryReminder() async {
        let defaults = isolatedDefaults(), scheduler = RecordingNudgeNotificationScheduler()
        let centre = centre(scheduler, defaults: defaults)
        await refresh(centre, account())?.value
        XCTAssertEqual(scheduler.pendingIdentifiers.count, 4)
        centre.activate(ownerID: UUID())
        XCTAssertEqual(scheduler.pendingIdentifiers, [], "before the other account becomes usable")
        XCTAssertFalse(centre.mealRemindersAgreed, "the other account agreed to nothing")

        centre.activate(ownerID: owner)
        XCTAssertTrue(centre.mealRemindersAgreed)
        await refresh(centre, account())?.value
        XCTAssertEqual(scheduler.pendingIdentifiers.count, 4)
        refresh(centre, account(wantsReminders: false))
        XCTAssertEqual(scheduler.pendingIdentifiers, [])
    }

    func testAnotherAccountAfterARestartFindsNothingOfTheFormerOne() async {
        let defaults = isolatedDefaults()
        let former = centre(RecordingNudgeNotificationScheduler(), defaults: defaults)
        await refresh(former, account())?.value

        let scheduler = RecordingNudgeNotificationScheduler()
        let restarted = NudgeCenter(notificationScheduler: scheduler, defaults: defaults)
        restarted.activate(ownerID: UUID())
        for _ in 0..<100 where scheduler.removedDelivered.isEmpty { await Task.yield() }
        XCTAssertTrue(scheduler.removedDelivered.contains(identifier("meal.\(today).breakfast")))
    }

    func testAReminderCanBePutOffOnceForAnHour() async throws {
        let data = account([creatine]), scheduler = RecordingNudgeNotificationScheduler(), centre = centre(scheduler)
        await refresh(centre, data)?.value
        let key = "stack.\(today).1080", evening = early.addingTimeInterval(12 * 3_600 + 60)
        let rung = try XCTUnwrap(scheduler.addedRequests.first { $0.identifier == identifier(key) })
        scheduler.pendingIdentifiers.removeAll { $0 == rung.identifier }
        let topic = try XCTUnwrap(ReminderTopic(userInfo: rung.content.userInfo))
        await centre.remindAgain(title: rung.content.title, body: rung.content.body, topic: topic, now: evening)
        // The app is opened in between, and the second time is still an hour after the first answer.
        await refresh(centre, data, now: evening.addingTimeInterval(600))?.value
        let again = try XCTUnwrap(scheduler.addedRequests.last { $0.identifier == identifier(key + ".later") })
        let trigger = try XCTUnwrap(again.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 3_000, accuracy: 1)
        XCTAssertEqual(again.content.body, "Creatine")
        XCTAssertEqual(scheduler.categories.first { $0.identifier == again.content.categoryIdentifier }?.actions.map(\.title), ["Taken"])
        XCTAssertFalse(scheduler.pendingIdentifiers.contains(identifier(key)))
        // It rings, and nothing more follows that day.
        let later = evening.addingTimeInterval(3_700)
        scheduler.pendingIdentifiers.removeAll { $0 == again.identifier }
        await refresh(centre, data, now: later)?.value
        XCTAssertFalse(scheduler.pendingIdentifiers.contains { $0.contains("stack.\(today)") })
    }

    // MARK: Where a tap leads

    func testEachReminderOpensItsOwnPlace() throws {
        var data = account([creatine])
        habit(in: &data)
        let usual = try XCTUnwrap(MealReminders.usualMeal(kind: "breakfast", on: today, ownerID: owner, data: data))
        func place(_ subject: ReminderTopic.Subject, _ data: DashboardData) throws -> ReminderTopic.Place {
            // Through the notification and back, as after a cold start.
            let info = ReminderTopic(ownerID: owner, subject: subject).userInfo
            return try XCTUnwrap(ReminderTopic(userInfo: info)).place(in: data)
        }
        let breakfast = ReminderTopic.Subject.meal(day: today, kind: "breakfast", usual: usual.offer)
        guard case .meal(today, "breakfast", let offered) = try place(breakfast, data) else { return XCTFail("breakfast") }
        XCTAssertEqual(offered?.items.map(\.foodID), [skyr, oats])
        XCTAssertEqual(try place(.meal(day: today, kind: "lunch", usual: nil), data), .meal(day: today, kind: "lunch", usual: nil))
        XCTAssertEqual(try place(.supplements(day: tomorrow, slot: "", ids: [creatine.id]), data), .supplements(day: tomorrow))
        XCTAssertEqual(try place(.evening(.creatineMissed), data), .supplements(day: data.accountDay()))
        XCTAssertEqual(try place(.evening(.proteinShort), data), .reminders)

        let logged = eat([(skyr, 200)], on: today, in: &data)
        XCTAssertEqual(try place(breakfast, data), .day(today), "a second meal page would invite logging it twice")
        XCTAssertEqual(try place(.savedMeal(day: today, kind: "breakfast", id: logged, version: ""), data), .day(today))
        XCTAssertNil(ReminderTopic(userInfo: ["aps": ["alert": "Hello"]]))
    }

    func testTheTapWaitsInTheSessionUntilTheAppIsOpen() async {
        let session = AppSession(developerSandboxRole: .coach)
        XCTAssertNil(session.reminderVisit)
        let topic = ReminderTopic(ownerID: owner, subject: .meal(day: today, kind: "lunch", usual: nil))
        await session.answerReminder(topic, with: nil, title: "", body: "")
        XCTAssertEqual(session.reminderVisit, topic)
        session.reminderVisit = nil
        await session.answerReminder(topic, with: .change, title: "", body: "")
        XCTAssertEqual(session.reminderVisit, topic)
    }

    // MARK: Answers on the lock screen

    private func signedIn(_ data: DashboardData) throws -> (AppSession, AccountOperationLease) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
        }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        session.data = data
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in }
        return (session, try XCTUnwrap(session.accountOperationLease()))
    }

    func testLogItSavesTheMealOnceAndUndoTakesItBack() async throws {
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "Europe/Zurich")!).year().month().day())
        var data = account()
        habit(in: &data, before: day)
        let (session, operation) = try signedIn(data)
        let usual = try XCTUnwrap(MealReminders.usualMeal(kind: "breakfast", on: day, ownerID: owner, data: data))
        let topic = ReminderTopic(ownerID: owner, subject: .meal(day: day, kind: "breakfast", usual: usual.offer))
        func todaysMeals() -> [LoggedMeal] { session.data.loggedMeals.filter { $0.localDate == day } }

        // The meal behind it was changed since: what the person read is not what would be saved.
        let stale = ReminderTopic(ownerID: owner, subject: .meal(day: day, kind: "breakfast", usual: .init(foods: usual.offer.foods, kcal: 500)))
        do {
            _ = try await session.saveReminderAnswer(stale, with: .log, body: "", operation: operation)
            XCTFail("saved a meal the person did not read")
        } catch {}
        XCTAssertTrue(todaysMeals().isEmpty)

        let receipt = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        XCTAssertEqual(receipt?.body, "Logged, 310 kcal")
        XCTAssertEqual(todaysMeals().count, 1)
        let second = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        XCTAssertEqual(second?.body, "Already logged. Nothing was added.")
        XCTAssertEqual(second.map { ReminderTopic(ownerID: owner, subject: $0.subject).place(in: session.data) }, .day(day))
        XCTAssertEqual(todaysMeals().count, 1)

        let saved = ReminderTopic(ownerID: owner, subject: try XCTUnwrap(receipt).subject)
        let undone = try await session.saveReminderAnswer(saved, with: .undo, body: "", operation: operation)
        XCTAssertNil(undone)
        XCTAssertTrue(todaysMeals().isEmpty)
        XCTAssertEqual(session.data.loggedMeals.count, 3, "the earlier mornings stay")
    }

    /// The Next card, Siri and the Watch offer these two as well, and each may send its answer twice.
    func testAPlannedMealAndAGlassAreSavedOnceAndTakenBack() async throws {
        let fixture = APEXDebugFixture.dashboard(userID: owner)
        let (session, operation) = try signedIn(fixture)
        let day = session.data.accountDay()
        session.data.loggedMeals.removeAll { $0.localDate == day }
        session.data.mealLogs.removeAll { $0.date == day }
        let planned = try XCTUnwrap(session.plannedMeals(on: day).first)
        let kind = MealBlocks.kind(for: planned.source)
        let glass = UUID(), before = session.hydrationIntakeML(on: session.data.accountCalendarDate())
        func meals() -> Int { session.data.loggedMeals.filter { $0.localDate == day && $0.sourcePlannedMealID == planned.id }.count }
        func drunk() -> Int { session.hydrationIntakeML(on: session.data.accountCalendarDate()) - before }

        for (offer, count, saved) in [
            (.plannedMeal(day: day, kind: kind, id: planned.id), meals, 1),
            (.water(day: day, amountML: 250, id: glass), drunk, 250),
        ] as [(ReminderTopic.Subject, () -> Int, Int)] {
            let topic = ReminderTopic(ownerID: owner, subject: offer)
            let answer = try await session.saveReminderAnswer(topic, with: offer.yes, body: "", operation: operation)
            let receipt = try XCTUnwrap(answer)
            XCTAssertEqual(count(), saved)
            let second = try await session.saveReminderAnswer(topic, with: offer.yes, body: "", operation: operation)
            XCTAssertEqual(second?.subject, offer, "Nothing was added, so there is nothing to take back")
            XCTAssertEqual(count(), saved)
            let undo = ReminderTopic(ownerID: owner, subject: receipt.subject)
            for _ in 0..<2 {
                let left = try await session.saveReminderAnswer(undo, with: .undo, body: "", operation: operation)
                XCTAssertNil(left)
                XCTAssertEqual(count(), 0, "A second Undo must not log it again")
            }
        }
    }

    /// The receipt stays all day, so "Undo" can come after the person added a dessert to that lunch.
    func testUndoNeverTakesAPlannedMealThatWasChangedSince() async throws {
        let (session, operation) = try signedIn(APEXDebugFixture.dashboard(userID: owner))
        let day = session.data.accountDay()
        session.data.loggedMeals.removeAll { $0.localDate == day }
        session.data.mealLogs.removeAll { $0.date == day }
        let planned = try XCTUnwrap(session.plannedMeals(on: day).first)
        let topic = ReminderTopic(ownerID: owner, subject: .plannedMeal(day: day, kind: MealBlocks.kind(for: planned.source), id: planned.id))
        let answer = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        let undo = ReminderTopic(ownerID: owner, subject: try XCTUnwrap(answer).subject)
        let index = try XCTUnwrap(session.data.loggedMeals.firstIndex { $0.localDate == day }), meal = session.data.loggedMeals[index]
        for (key, stays) in [("ios-meal-op-edit", true), (meal.clientIdempotencyKey + "|apex-meal-block=lunch", false)] {
            session.data.loggedMeals = session.data.loggedMeals.filter { $0.localDate != day } + [LoggedMeal(
                id: meal.id, userID: owner, localDate: day, mealSlot: meal.mealSlot, displayName: meal.displayName,
                sourcePresetID: nil, sourcePlannedMealID: planned.id, loggedAt: meal.loggedAt, clientIdempotencyKey: key,
                loggedAs: meal.loggedAs, totalKcal: 900, totalProteinG: 0, totalCarbsG: 0, totalFatG: 0
            )]
            do {
                _ = try await session.saveReminderAnswer(undo, with: .undo, body: "", operation: operation)
                XCTAssertFalse(stays, "Said it was taken back")
            } catch {
                XCTAssertTrue(stays, "The plan's own meal, ticked on the website: \(error)")
            }
            XCTAssertEqual(session.data.loggedMeals.contains { $0.localDate == day }, stays, key)
        }
    }

    func testTheDayForOutsideNamesTheUsualMealAndCarriesItsAnswer() async throws {
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "Europe/Zurich")!).year().month().day())
        var data = account()
        habit(in: &data, before: day)
        let (session, operation) = try signedIn(data)
        let eight = try XCTUnwrap(session.data.accountCalendar.date(bySettingHour: 8, minute: 0, second: 0, of: .now))
        let rest = try XCTUnwrap(session.nextStepDay(now: eight))
        let now = try XCTUnwrap(rest.moment(at: eight))
        XCTAssertEqual(now.kind, .meal)
        XCTAssertEqual(now.eyebrow, "Your usual breakfast")
        XCTAssertEqual(now.detail, "310 kcal")
        XCTAssertNil(rest.moment(at: rest.until), "Yesterday's step must not stand there in the morning")
        let topic = try JSONDecoder().decode(ReminderTopic.self, from: try XCTUnwrap(now.offer))
        let answer = try await session.saveReminderAnswer(topic, with: topic.subject.yes, body: "", operation: operation)
        XCTAssertEqual(answer?.body, "Logged, 310 kcal")
        XCTAssertEqual(session.nextStepDay(now: eight)?.moment(at: eight)?.isDue, false, "Breakfast is answered, lunch is still to come")

        session.data.settings?.addons["simple_show_next_card"] = .bool(false)
        XCTAssertNil(session.nextStepDay(now: eight))
    }

    /// Opened too early, the meal page would invite saving the breakfast a second time.
    func testATapWaitsForAnAnswerThatIsStillSavingButNotForever() async throws {
        let (session, _) = try signedIn(account())
        let topic = ReminderTopic(ownerID: owner, subject: .meal(day: today, kind: "breakfast", usual: nil))
        var saved = false
        let earlier = Task<Void, Never> { try? await Task.sleep(for: .milliseconds(200)); saved = true }
        await session.answerReminder(topic, with: .change, title: "", body: "", after: earlier)
        XCTAssertTrue(saved)
        XCTAssertEqual(session.reminderVisit, topic)
        let stuck = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
        let started = ContinuousClock.now
        await stuck.wait(atMost: 0.05)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(10))
        stuck.cancel()
    }

    /// The note with "Undo" stays on the lock screen until the next evening.
    func testUndoOnAnOldNoteLeavesAMealThatWasChangedSince() async throws {
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "Europe/Zurich")!).year().month().day())
        var data = account()
        habit(in: &data, before: day)
        let (session, operation) = try signedIn(data)
        let usual = try XCTUnwrap(MealReminders.usualMeal(kind: "breakfast", on: day, ownerID: owner, data: data))
        let topic = ReminderTopic(ownerID: owner, subject: .meal(day: day, kind: "breakfast", usual: usual.offer))
        let answer = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        let receipt = ReminderTopic(ownerID: owner, subject: try XCTUnwrap(answer).subject)
        let meal = try XCTUnwrap(session.data.loggedMeals.first { $0.localDate == day })
        // The same meal with one food less, as the meal page saves it.
        var draft = UsualMeal.draft(usual, on: day, now: .now, data: session.data)
        (draft.id, draft.replaceMealID, draft.expectedMealVersion) = (meal.id, meal.id, meal.clientIdempotencyKey)
        draft.expectedEntryIDs = session.data.loggedFoodEntries.filter { $0.mealID == meal.id }.map(\.id)
        draft.items.removeLast()
        try await session.saveStructuredMeal(draft, operation: operation)
        do {
            _ = try await session.saveReminderAnswer(receipt, with: .undo, body: "", operation: operation)
            XCTFail("deleted what the person changed")
        } catch {}
        XCTAssertEqual(session.data.loggedFoodEntries.filter { $0.mealID == meal.id }.count, 1)
    }

    /// Logged on the website since, so the newest meal with these foods is another one.
    func testLogItStillFitsAfterTheSameBreakfastWasLoggedElsewhere() async throws {
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "Europe/Zurich")!).year().month().day())
        let yesterday = APEXDateMath.adding(days: -1, to: day)
        var data = account()
        habit(in: &data, before: yesterday)
        let read = try XCTUnwrap(MealReminders.usualMeal(kind: "breakfast", on: day, ownerID: owner, data: data))
        eat([(skyr, 250), (oats, 60)], on: yesterday, in: &data)
        XCTAssertNotEqual(MealReminders.usualMeal(kind: "breakfast", on: day, ownerID: owner, data: data)?.id, read.id)
        let (session, operation) = try signedIn(data)
        let topic = ReminderTopic(ownerID: owner, subject: .meal(day: day, kind: "breakfast", usual: read.offer))
        let answer = try await session.saveReminderAnswer(topic, with: .log, body: "", operation: operation)
        XCTAssertEqual(answer?.body, "Logged, 310 kcal")
    }

    /// The Food page ticks a planned meal and writes no meal of its own.
    func testATickOnTheFoodPageTakesTheReminderAwayAtOnce() async throws {
        var data = account()
        data.meals = [plannedBreakfast]
        let (session, operation) = try signedIn(data)
        let day = session.data.accountDay(), key = identifier("meal.\(day).breakfast")
        NudgeCenter.shared.activate(ownerID: owner)
        NudgeCenter.shared.setMealReminders(agreed: true, ownerID: owner)
        addTeardownBlock { @MainActor in NudgeCenter.shared.setMealReminders(agreed: false, ownerID: self.owner) }
        XCTAssertTrue(MealReminders.open(ownerID: owner, data: session.data).contains { identifier($0.key) == key })
        try await session.toggleMeal(plannedBreakfast, on: session.data.accountCalendarDate(), operation: operation)
        XCTAssertFalse(MealReminders.open(ownerID: owner, data: session.data).contains { identifier($0.key) == key })
    }

    func testTakenNeverUnticksAndUndoOnlyRemovesWhatItTicked() async throws {
        var data = account([creatine, magnesium])
        data.supplementLogs.append(SupplementLog(id: UUID(), userID: owner, date: today, supplementID: creatine.id, checkedAt: ""))
        let (session, operation) = try signedIn(data)
        func taken() -> Set<UUID> { Set(session.data.supplementLogs.map(\.supplementID)) }
        let topic = ReminderTopic(ownerID: owner, subject: .supplements(day: today, slot: "stack", ids: [creatine.id, magnesium.id]))
        let receipt = try await session.saveReminderAnswer(topic, with: .taken, body: "Creatine, Magnesium", operation: operation)
        XCTAssertEqual(receipt?.subject, .takenSupplements(day: today, slot: "stack", ids: [magnesium.id]))
        XCTAssertEqual(taken(), [creatine.id, magnesium.id])
        let second = try await session.saveReminderAnswer(topic, with: .taken, body: "", operation: operation)
        XCTAssertEqual(second?.body, "Already logged. Nothing was added.")
        XCTAssertEqual(taken(), [creatine.id, magnesium.id])
        _ = try await session.saveReminderAnswer(
            ReminderTopic(ownerID: owner, subject: try XCTUnwrap(receipt).subject), with: .undo, body: "", operation: operation
        )
        XCTAssertEqual(taken(), [creatine.id])
    }

    func testAnAnswerForAnotherAccountSavesNothing() async throws {
        let (session, operation) = try signedIn(account([creatine]))
        let topic = ReminderTopic(ownerID: UUID(), subject: .supplements(day: today, slot: "stack", ids: [creatine.id]))
        do {
            _ = try await session.saveReminderAnswer(topic, with: .taken, body: "", operation: operation)
            XCTFail("saved into the wrong account")
        } catch {}
        XCTAssertTrue(session.data.supplementLogs.isEmpty)
    }
}
