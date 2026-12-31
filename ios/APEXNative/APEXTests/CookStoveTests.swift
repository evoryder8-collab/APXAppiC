import SwiftUI
import UserNotifications
import XCTest
@testable import APEX

/// What rings while someone cooks along: each call twice at most, nothing old and nothing twice, whoever changed what is on.
@MainActor
final class CookStoveTests: XCTestCase {
    private let owner = UUID()

    // The phone may have been used in another language before.
    override func setUp() async throws { LanguageState.shared.language = .english }

    // MARK: When it rings

    func testACallRingsWhenItIsDueAndOnceMoreAMinuteLater() {
        let now = Date.now, sign = sign([call(0, at: now + 300)])
        let rings = CookRing.plan(sign, after: [], now: now)
        XCTAssertEqual(rings.map(\.at), [now + 300, now + 360])
        XCTAssertEqual(rings.map(\.words), ["Chicken: Turn it over", "Chicken: Turn the heat down first"])
        XCTAssertEqual(CookRing.plan(sign, after: rings, now: now + 60), rings, "the same state makes the same rings")
        // The first one has rung, the second one is still to come, and after that it is quiet.
        XCTAssertEqual(CookRing.plan(sign, after: rings, now: now + 310), rings)
        XCTAssertTrue(CookRing.plan(sign, after: rings, now: now + 400).allSatisfy { $0.at <= now + 400 })
    }

    func testTheOneThatBurnsGetsItsSecondAndTheOthersMoveAside() {
        let now = Date.now
        let rings = CookRing.plan(sign([call(0, at: now + 295, rank: 5), call(1, at: now + 300, rank: 0), call(2, at: now + 302, rank: 0)]), after: [], now: now)
        XCTAssertEqual(rings.first { $0.call.card == 1 && !$0.isLate }?.at, now + 300)
        let times = rings.map(\.at).sorted()
        XCTAssertEqual(rings.count, 6)
        for (one, next) in zip(times, times.dropFirst()) { XCTAssertGreaterThanOrEqual(next.timeIntervalSince(one), CookRing.apart) }
        for ring in rings { XCTAssertGreaterThanOrEqual(ring.at, ring.call.at) }
        for ring in rings where !ring.isLate { XCTAssertLessThanOrEqual(ring.at, ring.call.at + 2 * CookRing.apart + 5, "no second ring comes before a first") }
    }

    func testAMovedCallAndOtherWordsAreOtherRings() {
        let now = Date.now, first = CookRing.plan(sign([call(0, at: now + 300)]), after: [], now: now)
        let moved = CookRing.plan(sign([call(0, at: now + 420)]), after: first, now: now + 310)
        XCTAssertEqual(moved.map(\.at), [now + 420, now + 480])
        let german = CookRing.plan(sign([call(0, at: now + 300, title: "Wenden")]), after: first, now: now)
        XCTAssertTrue(Set(german.map(\.id)).isDisjoint(with: first.map(\.id)))
    }

    func testACallThatWasCoveredByAnotherRingsAsSoonAsThatOneIsAnswered() {
        let now = Date.now, pan = call(0, at: now + 100), rice = call(1, at: now + 100, rank: 5)
        let both = CookRing.plan(sign([pan, rice]), after: [], now: now)
        XCTAssertEqual(both.first { $0.call.card == 1 }?.at, now + 120)
        let left = CookRing.plan(sign([rice]), after: both, now: now + 105)
        XCTAssertEqual(left.first?.at, now + 107)
    }

    // MARK: Who rings

    func testAlarmsRingWhereTheyMayAndNothingIsSetTwice() async {
        let (calls, alarms, notices, _, _) = calls()
        let now = Date.now, sign = sign([call(0, at: now + 300), call(1, at: now + 600)])
        await calls.set(sign)
        await calls.set(sign)
        let (set, times) = (await alarms.rings, await alarms.sets)
        XCTAssertEqual(set.values.map(\.at).sorted(), [now + 300, now + 360, now + 600, now + 660])
        XCTAssertEqual(times, 4)
        XCTAssertTrue(notices.addedRequests.isEmpty)
        // One was answered, and one is left over from an app that was stopped halfway.
        await alarms.leave(CookRing(call(7, at: now + 30), owner: owner, isLate: false, at: now + 30))
        await calls.set(self.sign([call(1, at: now + 600)]))
        let left = await alarms.rings
        XCTAssertEqual(left.values.map(\.at).sorted(), [now + 600, now + 660])
        await calls.set(nil)
        let none = await alarms.rings
        XCTAssertTrue(none.isEmpty)
        XCTAssertTrue(calls.planned.isEmpty)
    }

    func testWithoutAlarmsNotificationsCallWithBothAnswers() async throws {
        let (calls, alarms, notices, _, _) = calls()
        await alarms.forbid()
        let now = Date.now, turn = call(0, at: now + 300), next = call(1, at: now + 600, title: "Go on here", yes: "On it", no: nil)
        notices.pendingIdentifiers = ["apex.nudge.lunch"]
        await calls.set(sign([turn, next]))
        XCTAssertEqual(notices.addedRequests.count, 4)
        let requests = notices.addedRequests.map(\.content)
        XCTAssertEqual(requests.map(\.title), ["Turn it over", "Go on here", "Turn it over", "Go on here"])
        XCTAssertEqual(requests.map(\.body), ["Golden underneath.", "Golden underneath.", "Turn the heat down first.", "Turn the heat down first."])
        XCTAssertTrue(requests.allSatisfy { $0.subtitle == "Chicken" && $0.sound != nil && $0.interruptionLevel == .timeSensitive })
        XCTAssertEqual(CookCalls.call(in: requests[0].userInfo)?.owner, owner)
        XCTAssertEqual(CookCalls.call(in: requests[0].userInfo)?.id, turn.id)
        let buttons = Dictionary(uniqueKeysWithValues: notices.categories.map { ($0.identifier, $0.actions.map(\.title)) })
        XCTAssertEqual(buttons[requests[0].categoryIdentifier], ["Turned it", "Still pale"])
        XCTAssertEqual(buttons[requests[1].categoryIdentifier], ["On it"])
        // iOS shows them without opening the app.
        XCTAssertTrue(notices.categories.flatMap(\.actions).allSatisfy { !$0.options.contains(.foreground) && !$0.options.contains(.authenticationRequired) })

        await calls.set(sign([turn, next]))
        XCTAssertEqual(notices.addedRequests.count, 4, "nothing twice")
        let first = notices.addedIdentifiers[0]
        await calls.set(sign([next]))
        XCTAssertEqual(notices.pendingIdentifiers.count, 3)
        XCTAssertTrue(notices.removedDelivered.contains(first), "the shown one goes as well")
        await calls.set(nil)
        XCTAssertEqual(notices.pendingIdentifiers, ["apex.nudge.lunch"], "reminders are none of its business")
    }

    func testANotificationCallsWhenIOSHasNoRoomForAnAlarm() async {
        let (calls, alarms, notices, _, _) = calls()
        await alarms.fill(at: 3)
        await calls.set(sign([call(0, at: .now + 300), call(1, at: .now + 600)]))
        let set = await alarms.rings
        XCTAssertEqual(set.count, 3)
        XCTAssertEqual(notices.addedRequests.count, 1)
        XCTAssertFalse(set.keys.contains { notices.addedIdentifiers[0].contains($0.uuidString) }, "never both")
    }

    /// The cookbook can take a moment, and nobody wants to hear for so long what they have answered.
    func testAnAnsweredCallIsQuietBeforeAnythingElseIsKnown() async {
        for hasAlarms in [true, false] {
            let (calls, alarms, notices, _, _) = calls(), turn = call(0, at: .now + 300), rice = call(1, at: .now + 600)
            if !hasAlarms { await alarms.forbid() }
            await calls.set(sign([turn, rice]))
            await calls.hush(turn.id)
            let left = await alarms.rings.values.map(\.call.id)
            XCTAssertEqual(left, hasAlarms ? [rice.id, rice.id] : [])
            XCTAssertEqual(notices.pendingIdentifiers.count, hasAlarms ? 0 : 2)
        }
    }

    func testAMovedClockSetsEverythingAnewButWhatRings() async {
        let (calls, alarms, _, _, _) = calls()
        let now = Date.now, sign = sign([call(0, at: now + 5), call(1, at: now + 600)])
        await calls.set(sign, now: now)
        await calls.set(sign, isAnew: true, now: now + 6)
        let (set, times, removed) = (await alarms.rings, await alarms.sets, await alarms.removed)
        XCTAssertEqual(set.count, 4)
        XCTAssertEqual(times, 7)
        XCTAssertEqual(removed, 3)
    }

    // MARK: The question

    func testTheQuestionComesOnceAndNotificationsOnlyWhereAlarmsAreRefused() async {
        let (calls, alarms, notices, _, defaults) = calls()
        var said: [CookCalls.Note?] = []
        await alarms.neverAsked(saysYes: true)
        await calls.ask { said.append($0) }
        XCTAssertEqual(said, [nil])
        XCTAssertEqual(notices.readPermissionCallCount, 0, "one question is enough")

        await alarms.neverAsked(saysYes: false)
        notices.permission = NudgeNotificationPermission(authorised: false, canAsk: true)
        said = []
        await calls.ask { said.append($0) }
        await calls.ask { said.append($0) }
        XCTAssertEqual(said, [.why, .silent, nil], "why first, and once that it only vibrates")
        XCTAssertEqual(notices.requestPermissionCallCount, 1)
        // A yes to the stove is none to reminders in the evening.
        let reminders = NudgeCenter(notificationScheduler: notices, defaults: defaults)
        reminders.activate(ownerID: owner)
        await reminders.readPermission(ownerID: owner)
        XCTAssertFalse(reminders.authorised)
        XCTAssertTrue(reminders.canAskForPermission)
        await reminders.requestPermission(ownerID: owner)
        await reminders.readPermission(ownerID: owner)
        XCTAssertTrue(reminders.authorised)

        notices.permission = NudgeNotificationPermission(authorised: false, canAsk: false)
        said = []
        await calls.ask { said.append($0) }
        XCTAssertEqual(said, [.refused])
        let mayNot = await calls.mayCall()
        XCTAssertFalse(mayNot)
        notices.permission = NudgeNotificationPermission(authorised: true, canAsk: false)
        let may = await calls.mayCall()
        XCTAssertTrue(may, "allowed in Settings meanwhile")
    }

    // MARK: The open page

    func testTheOpenPageRingsItselfAndOnlyThenIsTheAlarmTakenAway() async throws {
        for (isSeen, isHeard) in [(true, true), (true, false), (false, true)] {
            let (calls, alarms, notices, bell, _) = calls(isPageSeen: isSeen)
            bell.isHeard = isHeard
            let turn = call(0, at: .now + 2.5)
            await calls.set(sign([turn]))
            try await Task.sleep(for: .seconds(2))
            let left = await alarms.rings.values.map(\.isLate)
            XCTAssertEqual(bell.isRinging, isSeen && isHeard)
            XCTAssertEqual(left.sorted { !$0 && $1 }, isSeen && isHeard ? [true] : [false, true])
            // Whatever is told again meanwhile, it rang already.
            await calls.set(sign([turn]))
            let again = await alarms.rings
            XCTAssertEqual(again.count, isSeen && isHeard ? 1 : 2)
            await calls.set(nil)
            XCTAssertFalse(bell.isRinging)
            XCTAssertTrue(notices.addedRequests.isEmpty)
        }
    }

    // MARK: The stove

    func testAnAnswerFromOutsideClearsTheCallEverywhereAndCountsFromTheTap() async throws {
        let (stove, alarms, shown, _) = stove(), meal = try meal()
        stove.open(owner)
        stove.start(meal.card, of: meal.cooking, now: .now - Double(meal.turn * 60) - 30)
        await stove.renew().value
        let sign = try XCTUnwrap(stove.sign), call = try XCTUnwrap(sign.callNow(.now)), before = await alarms.rings
        XCTAssertEqual(call.title, "Turn it over")
        XCTAssertNotNil(call.photo)
        XCTAssertFalse(sign.dish.isEmpty)
        XCTAssertTrue(before.values.contains { $0.call.id == call.id })

        await stove.answer(call.id, of: UUID(), isDone: true)
        await stove.answer("9.9.9", of: owner, isDone: true)
        XCTAssertEqual(stove.sign, sign, "somebody else's answer, and one for a call that is not there")

        // It was tapped twenty seconds ago, and the app needed that long to start.
        await stove.answer(call.id, of: owner, isDone: true, at: call.at + 10)
        let next = try XCTUnwrap(stove.sign?.calls.first { $0.card == call.card }), old = try XCTUnwrap(sign.calls.first { $0.card == call.card && $0.call == next.call })
        XCTAssertEqual(next.at.timeIntervalSince(old.at), 10, accuracy: 0.01)
        let after = await alarms.rings
        XCTAssertFalse(after.values.contains { $0.call.id == call.id })
        let sign2 = stove.sign
        await stove.answer(call.id, of: owner, isDone: true)
        await stove.answer(call.id, of: owner, isDone: false)
        XCTAssertEqual(stove.sign, sign2, "a second tap on the same button")
        let lock = await shown.all
        XCTAssertEqual(lock.filter(\.mayBegin).count, 1, "only the tap that starts a clock puts it on the lock screen")
        XCTAssertEqual(lock.last?.sign, stove.sign)

        stove.wantsPage = true
        stove.finish()
        XCTAssertFalse(stove.wantsPage, "the page does not come back once everything is off")
        await stove.renew().value
        let (none, last) = (await alarms.rings, await shown.all.last)
        XCTAssertTrue(none.isEmpty)
        XCTAssertNil(stove.sign)
        XCTAssertNil(last?.sign)
    }

    func testFilledBoxesCallWhenTheyHaveToBeCold() async throws {
        let (stove, alarms, _, defaults) = stove(), day = "2026-12-31", from = Date.now
        stove.open(owner)
        stove.cool(.init(batch: "b1", dish: "TX136", day: day, fridge: 3, freezer: 3, from: from, at: from + 5_400))
        await stove.renew().value
        let call = try XCTUnwrap(stove.sign?.calls.first), rings = await alarms.rings
        XCTAssertEqual(stove.sign?.calls.count, 1)
        XCTAssertEqual(call.title, "The boxes go into the cold now")
        XCTAssertEqual(call.at.timeIntervalSince(from), 5_400, accuracy: 0.01)
        XCTAssertTrue(rings.values.contains { $0.call.id == call.id })

        await stove.answer(call.id, of: owner, isDone: false, at: from + 5_410)
        let later = try XCTUnwrap(stove.sign?.calls.first)
        XCTAssertEqual(later.at.timeIntervalSince(from), 5_710, accuracy: 0.01, "not yet means five minutes more")
        XCTAssertNotEqual(later.id, call.id)

        // The app is closed and opened again: the clock still runs.
        let again = CookStove(defaults: defaults, calls: calls(alarms, defaults), show: { _, _ in })
        again.open(owner)
        XCTAssertEqual(again.cooling?.batch, "b1")
        await again.answer(later.id, of: owner, isDone: true, at: from + 5_720)
        let quiet = await alarms.rings
        XCTAssertNil(again.cooling)
        XCTAssertNil(again.sign)
        XCTAssertTrue(quiet.isEmpty)
    }

    func testTheCallForTheBoxesSpeaksOfThoseThatAreLeft() async throws {
        let (stove, alarms, _, _) = stove(), day = "2026-12-31", from = Date.now
        func pot(eaten: Int, in place: String? = nil) -> MealPlan.Batch {
            let boxes = (1...5).map { number in
                MealPlan.Batch.Box(id: "me-\(number)", of: "me", place: place ?? (number > 3 ? "freezer" : "fridge"),
                                   gone: number <= eaten ? MealPlan.Batch.Box.Gone(day: day, how: "eaten") : nil)
            }
            return MealPlan.Batch(id: "b1", dish: "TX136", meal: "dinner", day: day, portions: [:], boxes: boxes)
        }
        stove.open(owner)
        stove.cool(.init(batch: "b1", dish: "TX136", day: day, fridge: 3, freezer: 2, from: from, at: from + 5_400))
        stove.recount([pot(eaten: 1)])
        await stove.renew().value
        let looks = await alarms.rings.values.map(\.call.look)
        XCTAssertEqual(Set(looks), ["Lids on. " + PrepSay.places(fridge: 2, freezer: 2)], "no alarm is left with the old numbers")
        stove.recount([])
        stove.recount([pot(eaten: 0, in: "pot")])
        XCTAssertEqual(stove.cooling?.fridge, 2, "whoever cannot find the boxes does not stop their clock")
        stove.recount([pot(eaten: 5)])
        await stove.renew().value
        let quiet = await alarms.rings
        XCTAssertNil(stove.cooling)
        XCTAssertTrue(quiet.isEmpty)
    }

    func testStillPaleCallsAgain() async throws {
        let (stove, alarms, _, _) = stove(), meal = try meal()
        stove.open(owner)
        stove.start(meal.card, of: meal.cooking, now: .now - Double(meal.turn * 60) - 5)
        await stove.renew().value
        let call = try XCTUnwrap(stove.sign?.callNow(.now))
        await stove.answer(call.id, of: owner, isDone: false)
        let again = try XCTUnwrap(stove.sign?.calls.first { $0.card == call.card && $0.call == call.call })
        XCTAssertGreaterThan(again.at, .now + 50)
        let rings = await alarms.rings.values.filter { $0.call.id == again.id }
        XCTAssertEqual(rings.count, 2)
        XCTAssertFalse(stove.learned.isEmpty)
    }

    func testAStartTakenBackLeavesNothingOn() async throws {
        let (stove, alarms, shown, defaults) = stove(), meal = try meal()
        stove.open(owner)
        XCTAssertFalse(stove.canTakeBack)
        stove.start(meal.card, of: meal.cooking)
        await stove.renew().value
        let on = await alarms.rings
        XCTAssertFalse(on.isEmpty)
        XCTAssertTrue(stove.canTakeBack)
        stove.takeBack()
        await stove.renew().value
        let (rings, last) = (await alarms.rings, await shown.all.last)
        XCTAssertTrue(rings.isEmpty)
        XCTAssertNil(last?.sign)
        XCTAssertNil(stove.cooking, "another dish may take the stove without a question")
        XCTAssertNil(defaults.data(forKey: "apex.cook-along.cooking.\(owner.uuidString)"))
        XCTAssertFalse(stove.canTakeBack)
    }

    func testAnAnswerTakenBackRingsAgainAlsoAfterARestart() async throws {
        let (first, alarms, _, defaults) = stove(), meal = try meal(), early = 40.0
        first.open(owner)
        // The call is still to come, and someone turned it already.
        first.start(meal.card, of: meal.cooking, now: .now - Double(meal.turn * 60) + early)
        await first.renew().value
        let before = first.sign, rings = await alarms.rings, call = try XCTUnwrap(before?.calls.first { $0.card == meal.card })
        await first.answer(call.id, of: owner, isDone: true)
        XCTAssertNotEqual(first.sign, before)

        let second = CookStove(defaults: defaults, calls: calls(alarms, defaults), show: { _, _ in })
        second.open(owner)
        XCTAssertTrue(second.canTakeBack)
        second.takeBack()
        await second.renew().value
        let back = await alarms.rings
        XCTAssertEqual(second.sign, before)
        XCTAssertEqual(back, rings, "at its old time")
        XCTAssertFalse(second.canTakeBack, "one tap and no more")
        second.takeBack()
        XCTAssertNotNil(second.cooking)
    }

    func testNotYetTakenBackRingsAtOnceAndTeachesNothing() async throws {
        let (stove, alarms, _, _) = stove(), meal = try meal()
        stove.open(owner)
        stove.start(meal.card, of: meal.cooking, now: .now - Double(meal.turn * 60) - 5)
        await stove.renew().value
        let call = try XCTUnwrap(stove.sign?.callNow(.now)), learned = stove.learned
        await stove.answer(call.id, of: owner, isDone: false)
        XCTAssertNotEqual(stove.learned, learned)
        let began = Date.now
        stove.takeBack()
        await stove.renew().value
        XCTAssertEqual(stove.learned, learned)
        let rings = await alarms.rings.values.filter { $0.call.id == call.id }.map(\.at).sorted()
        XCTAssertEqual(rings.count, 2)
        XCTAssertEqual(try XCTUnwrap(rings.first).timeIntervalSince(began), 2, accuracy: 1.5)
        // The next tap is the one that goes back from here on.
        await stove.answer(call.id, of: owner, isDone: true)
        XCTAssertEqual(stove.cooking?.before?.run.openCalls(try page(meal.cooking)).contains { $0.card == call.card && $0.call == call.call }, true)
    }

    func testNothingIsLostWhenTheAppIsClosedInBetween() async throws {
        let (first, alarms, _, defaults) = stove(), meal = try meal()
        first.open(owner)
        first.start(meal.card, of: meal.cooking, now: .now - Double(meal.turn * 60) - 5)
        await first.renew().value
        let call = try XCTUnwrap(first.sign?.callNow(.now)), rings = await alarms.rings
        // iOS stopped the app after the tap and before the cookbook was read.
        let tap = "[{\"call\":\"\(call.id)\",\"isDone\":true,\"at\":\(Date.now.timeIntervalSinceReferenceDate)}]"
        defaults.set(Data(tap.utf8), forKey: "apex.cook-along.answers.\(owner.uuidString)")
        let second = CookStove(defaults: defaults, calls: calls(alarms, defaults), show: { _, _ in })
        second.wake()
        await second.renew().value
        XCTAssertEqual(second.owner, owner, "the last account, before its sign-in is read")
        let sign = try XCTUnwrap(second.sign), after = await alarms.rings
        XCTAssertFalse(sign.calls.contains { $0.id == call.id })
        XCTAssertFalse(after.values.contains { $0.call.id == call.id })
        XCTAssertNil(defaults.data(forKey: "apex.cook-along.answers.\(owner.uuidString)"))
        XCTAssertNotEqual(Set(after.keys), Set(rings.keys))
    }

    /// The tap on the lock screen started the app. Nobody has opened an account yet, and what only an unlocked phone can read is closed.
    func testAnAnswerThatStartsTheAppBehindALockedScreenCounts() async throws {
        let (first, alarms, _, defaults) = stove(), meal = try meal()
        first.open(owner)
        first.start(meal.card, of: meal.cooking, now: .now - Double(meal.turn * 60) - 5)
        await first.renew().value
        let call = try XCTUnwrap(first.sign?.callNow(.now))
        let second = CookStove(defaults: defaults, calls: calls(alarms, defaults), isUnlocked: { false }, show: { _, _ in })
        await second.answer(call.id, of: owner, isDone: true)
        XCTAssertEqual(second.owner, owner)
        XCTAssertNotNil(second.sign)
        XCTAssertFalse(second.sign?.calls.contains { $0.id == call.id } ?? true)
        let after = await alarms.rings
        XCTAssertFalse(after.isEmpty, "the next call still comes")
        XCTAssertFalse(after.values.contains { $0.call.id == call.id })
    }

    /// Before the first unlock after a restart nothing can be read. An empty stove would take the alarms away.
    func testBeforeTheFirstUnlockNothingIsTakenAway() async throws {
        let (first, alarms, _, _) = stove(), meal = try meal()
        first.open(owner)
        first.start(meal.card, of: meal.cooking)
        await first.renew().value
        let on = await alarms.rings
        let nothing = calls().4, second = CookStove(defaults: nothing, calls: calls(alarms, nothing), isUnlocked: { false }, show: { _, _ in })
        second.wake()
        try await Task.sleep(for: .milliseconds(200))
        await second.settled()
        let left = await alarms.rings
        XCTAssertFalse(on.isEmpty)
        XCTAssertEqual(left, on)
    }

    func testMeatFromAScanIsCalledLikeTheMeatItStandsInForAndByItsOwnName() async throws {
        let (stove, _, _, defaults) = stove(), book = try XCTUnwrap(Cookbook.shared), scanned = CookPageTests.scanned("a5ca44ed-0000-4000-8000-000000000001")
        // Minced beef, known by its name alone.
        var pot = CookPageTests.pot(try XCTUnwrap(book.dishes.first { $0.id == "US138" }))
        pot.foods = pot.foods.map { .init($0.food == "beef_mince_lean_raw" ? scanned.id : $0.food, $0.grams) }
        pot.instead = ["beef_mince_lean_raw": scanned.id]
        let meal = CookStove.Meal(day: "2026-12-31", meal: "dinner", pot: pot, appliances: Cookbook.appliances, learned: [:], others: [scanned], touched: .now)
        let page = try XCTUnwrap(CookStove.page(meal, meal.knowing(book))), card = try XCTUnwrap(page.cards.firstIndex { $0.start?.look == "no_pink" })
        stove.open(owner)
        stove.start(card, of: meal)
        await stove.renew().value
        XCTAssertEqual(stove.sign?.calls.map(\.title), ["Cut the thickest piece open"])
        XCTAssertEqual(stove.sign?.calls.map(\.food), ["Village meat"])
        // Also for an app that only an alarm has started.
        let second = CookStove(defaults: defaults, calls: calls().0, show: { _, _ in })
        second.open(owner)
        await second.renew().value
        XCTAssertEqual(second.sign, stove.sign)
    }

    func testSigningOutIsQuietAndTheNextAccountHearsNothing() async throws {
        let (stove, alarms, shown, _) = stove(), meal = try meal()
        stove.open(owner)
        stove.start(meal.card, of: meal.cooking)
        await stove.renew().value
        let on = await alarms.rings
        XCTAssertFalse(on.isEmpty)
        for next in [UUID?.none, UUID()] {
            stove.open(next)
            await stove.renew().value
            let (rings, last) = (await alarms.rings, await shown.all.last)
            XCTAssertTrue(rings.isEmpty)
            XCTAssertNil(last?.sign)
        }
        stove.open(owner)
        await stove.renew().value
        let back = await alarms.rings
        XCTAssertEqual(Set(back.keys), Set(on.keys), "the pan is still on")
    }

    func testYesterdaysRiceDoesNotRing() async throws {
        let (stove, alarms, _, defaults) = stove(), meal = try meal()
        stove.open(owner)
        stove.start(meal.card, of: meal.cooking, now: .now - 13 * 3_600)
        await stove.renew().value
        XCTAssertNil(stove.cooking)
        let (rings, kept) = (await alarms.rings, defaults.data(forKey: "apex.cook-along.cooking.\(owner.uuidString)"))
        XCTAssertTrue(rings.isEmpty)
        XCTAssertNil(kept)
    }

    func testAnotherLanguageChangesWhatRings() async throws {
        let words = LanguageState.shared, before = words.language
        defer { words.language = before }
        words.language = .english
        let (stove, alarms, _, _) = stove(), meal = try meal()
        stove.open(owner)
        stove.start(meal.card, of: meal.cooking)
        await stove.renew().value
        words.language = .german
        await stove.renew().value
        let rings = await alarms.rings
        XCTAssertEqual(stove.sign?.calls.first { $0.card == meal.card }?.title, "Wenden")
        XCTAssertEqual(rings.count, (stove.sign?.calls.count ?? 0) * 2)
        XCTAssertTrue(rings.values.allSatisfy { !$0.words.contains("Turn it") })
    }

    // MARK: The lock screen

    /// iOS takes 4 KB and cuts at 160 points. No word of any call may be lost there, in any language, and no clock that runs.
    func testEveryCallFitsOnTheLockScreen() throws {
        let book = try XCTUnwrap(Cookbook.shared), now = Date.now, began = ContinuousClock.now
        var bytes = 0, most = 0, rows: CGFloat = 0, words: CGFloat = 0, large: CGFloat = 0, alarm: CGFloat = 0, seen: Set<String> = []
        let tables = try AppLanguage.allCases.map { try XCTUnwrap(Cookbook.words($0)) }
        for dish in book.dishes {
            let pot = CookPageTests.pot(dish)
            let meal = CookStove.Meal(day: "2026-12-31", meal: "dinner", pot: pot, appliances: Cookbook.appliances, learned: [:], touched: now)
            guard let page = CookStove.page(meal, book) else { continue }
            var run = CookRun()
            for card in page.cards.indices where page.cards[card].start != nil { run.start(card, Int(now.timeIntervalSince1970 * 1000)) }
            let photos = CookPhotos.shared?.of(page, PlanTools.inKitchen(dish, Cookbook.appliances, book), book) ?? []
            for table in tables {
                let all = run.openCalls(page).map { CookSign.Call($0, page, photos, pot, book, table) }
                guard !all.isEmpty else { continue }
                let sign = CookSign(owner: owner, dish: table.dishes[dish.id] ?? "", calls: all), clocks = sign.onLockScreen.calls
                most = max(most, Set(all.map(\.card)).count)
                bytes = max(bytes, try JSONEncoder().encode(sign.onLockScreen).count)
                if seen.insert(clocks.map { $0.food + $0.title }.joined()).inserted {
                    let view = CookRows(calls: clocks, now: now, side: clocks.count > 2 ? 36 : 54)
                    rows = max(rows, height(view.rows(clocks[...], hasWhat: false), .large))
                }
                for call in all where seen.insert(call.food + call.title + call.look).inserted {
                    for isLate in [false, true] {
                        words = max(words, height(CallWords(call: call, isLate: isLate, title: .headline, look: .footnote), .large))
                        // What is left for the largest letters.
                        large = max(large, height(CallWords(call: call, isLate: isLate, title: .headline, look: nil), .xLarge))
                        let ring = CookRing(call, owner: owner, isLate: isLate, at: now).words
                        XCTAssertTrue(isLate ? call.late.contains(ring.replacing("\(call.food): ", with: "")) : ring.hasSuffix(call.title), ring)
                        alarm = max(alarm, height(Text(ring).font(.system(size: 31, weight: .medium)).frame(width: 290), .large))
                    }
                }
            }
        }
        print("COOK LOCK SCREEN: \(bytes) bytes, at most \(most) at once, rows \(rows), words \(words) and \(large) points, alarm \(alarm), \(seen.count) different, took \(ContinuousClock.now - began)")
        XCTAssertLessThan(bytes, 4_000)
        XCTAssertLessThanOrEqual(rows, 160 - 2 * CookLockFace.edge)
        XCTAssertLessThanOrEqual(max(words, large), CookLockFace.wordsHeight)
        XCTAssertLessThan(alarm, 3 * UIFont.systemFont(ofSize: 31, weight: .medium).lineHeight - 1, "iOS shows two lines of an alarm")
        let due = CookLockFace(sign: sign([call(0, at: now)]), isStale: false)
        XCTAssertLessThanOrEqual(UIHostingController(rootView: due).sizeThatFits(in: CGSize(width: 353, height: 1_000)).height, 160)
    }

    /// How much room something needs whole on the narrowest iPhone, which has 375 points. Apple names 22 less for the lock screen.
    private func height(_ view: some View, _ size: DynamicTypeSize) -> CGFloat {
        let width = 353 - 2 * CookLockFace.margin
        // Thousands of them in one test would fill the memory of a small test machine.
        return autoreleasepool {
            UIHostingController(rootView: view.dynamicTypeSize(size).fixedSize(horizontal: false, vertical: true).frame(width: width))
                .sizeThatFits(in: CGSize(width: width, height: 4_000)).height
        }
    }

    /// The small photo is the middle of the large one, not a corner of it.
    func testTheLockScreenShowsTheFoodOfThePhoto() throws {
        for name in ["cook-photos/chicken-breast-golden", "cook-photos/check-chicken-breast"] {
            let small = try XCTUnwrap(CookPhoto.image(name, pixels: 132, isSquare: true)), large = try XCTUnwrap(CookPhoto.image(name, pixels: 1_000))
            XCTAssertEqual(small.width, small.height)
            XCTAssertEqual(Double(small.width), 132, accuracy: 3)
            let off = zip(try dots(small), try dots(large)).map { abs(Int($0) - Int($1)) }
            XCTAssertLessThan(off.reduce(0, +) / off.count, 12, name)
        }
    }

    /// The middle square of a photo as eight times eight dots.
    private func dots(_ photo: CGImage) throws -> [UInt8] {
        var dots = [UInt8](repeating: 0, count: 8 * 8 * 4)
        let brush = try XCTUnwrap(CGContext(data: &dots, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let width = 8 * CGFloat(photo.width) / CGFloat(photo.height)
        brush.draw(photo, in: CGRect(x: (8 - width) / 2, y: 0, width: width, height: 8))
        return dots
    }

    /// For the eye: how it runs and how it calls, in every language.
    func testPicturesOfTheLockScreen() async throws {
        for language in AppLanguage.allCases {
            let words = try XCTUnwrap(Cookbook.words(language)), all = try running(words)
            let faces = [Array(all.prefix(1)), Array(all.prefix(2)), all, [all[0].due(2)] + all.dropFirst(), [all[0].due(75)], [all[all.count - 1].due(2)]]
            let sheet = VStack(spacing: 10) {
                ForEach([DynamicTypeSize.large, .accessibility1], id: \.self) { size in
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(faces.indices, id: \.self) { index in
                            CookLockFace(sign: CookSign(owner: self.owner, dish: "", calls: faces[index]), isStale: false)
                                .frame(width: 370).frame(maxHeight: 160).background(APEXColor.ink)
                                .clipShape(RoundedRectangle(cornerRadius: 26))
                        }
                    }
                    .dynamicTypeSize(size)
                }
            }
            picture(sheet.padding(20), named: "cook-lock-\(language.rawValue)")
        }
    }

    func testTheLockScreenKeepsTheNextOfEachPlaceAndKnowsWhenItChanges() {
        let now = Date.now
        let sign = sign([call(0, at: now + 60), call(0, 1, at: now + 90), call(1, at: now + 120), call(2, at: now + 200), call(3, at: now + 300)])
        XCTAssertEqual(sign.onLockScreen.calls.map(\.card), [0, 1, 2])
        XCTAssertEqual(sign.nextChange(after: now), now + 60)
        XCTAssertEqual(sign.nextChange(after: now + 61), now + 90)
        XCTAssertEqual(self.sign([call(0, at: now)]).nextChange(after: now + 1), now + 60, "after a minute it says what saves the food")
        XCTAssertNil(self.sign([call(0, at: now)]).nextChange(after: now + 61))
    }

    // MARK: What the tests bring

    private func call(_ card: Int, _ at: Int = 0, at due: Date, rank: Int = 0, title: String = "Turn it over", yes: String = "Turned it", no: String? = "Still pale") -> CookSign.Call {
        CookSign.Call(card: card, call: at, from: due - 240, at: due, rank: rank, food: "Chicken", title: title, look: "Golden underneath.",
                      late: "Turn the heat down first.", yes: yes, no: no, photo: nil)
    }

    private func sign(_ calls: [CookSign.Call]) -> CookSign { CookSign(owner: owner, dish: "Chicken and rice", calls: calls) }

    private func calls(isPageSeen: Bool = false) -> (CookCalls, RecordingCookAlarms, RecordingNudgeNotificationScheduler, RecordingCookBell, UserDefaults) {
        let suite = "CookStoveTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let alarms = RecordingCookAlarms(), notices = RecordingNudgeNotificationScheduler(), bell = RecordingCookBell()
        return (CookCalls(alarms: alarms, notices: notices, bell: bell, defaults: defaults, isPageSeen: { isPageSeen }), alarms, notices, bell, defaults)
    }

    /// The next start of the same app, with the alarms the last one left.
    private func calls(_ alarms: RecordingCookAlarms, _ defaults: UserDefaults) -> CookCalls {
        CookCalls(alarms: alarms, notices: RecordingNudgeNotificationScheduler(), bell: RecordingCookBell(), defaults: defaults, isPageSeen: { false })
    }

    private func page(_ meal: CookStove.Meal) throws -> CookPage { try XCTUnwrap(CookStove.page(meal, XCTUnwrap(Cookbook.shared))) }

    private func stove() -> (CookStove, RecordingCookAlarms, ShownOnLock, UserDefaults) {
        let (calls, alarms, _, _, defaults) = calls(), shown = ShownOnLock()
        return (CookStove(defaults: defaults, calls: calls, show: { await shown.add($0, $1) }), alarms, shown, defaults)
    }

    /// A dish with a side to turn, and after how many minutes that is.
    private func meal() throws -> (cooking: CookStove.Meal, card: Int, turn: Int) {
        let book = try XCTUnwrap(Cookbook.shared)
        for dish in book.dishes {
            let meal = CookStove.Meal(day: "2026-12-31", meal: "dinner", pot: CookPageTests.pot(dish), appliances: Cookbook.appliances, learned: [:], touched: .now)
            guard let page = CookStove.page(meal, book) else { continue }
            for (card, each) in page.cards.enumerated() {
                if let start = each.start, start.calls.count > 1, let turn = start.calls.first, turn.what == .turn { return (meal, card, turn.after) }
            }
        }
        throw XCTSkip("no dish is turned")
    }

    /// The dish with the most on at once, with real words and photos.
    private func running(_ words: Cookbook.Words) throws -> [CookSign.Call] {
        let book = try XCTUnwrap(Cookbook.shared), now = Date.now
        var most: [CookSign.Call] = []
        for dish in book.dishes {
            let meal = CookStove.Meal(day: "2026-12-31", meal: "dinner", pot: CookPageTests.pot(dish), appliances: Cookbook.appliances, learned: [:], touched: now)
            guard let page = CookStove.page(meal, book), page.cards.contains(where: { $0.start?.calls.first?.what == .turn }) else { continue }
            var run = CookRun()
            for card in page.cards.indices where page.cards[card].start != nil { run.start(card, Int((now.timeIntervalSince1970 - 65) * 1000)) }
            let photos = CookPhotos.shared?.of(page, PlanTools.inKitchen(dish, Cookbook.appliances, book), book) ?? []
            let calls = CookSign(owner: owner, dish: "", calls: run.openCalls(page).filter { $0.at > Int(now.timeIntervalSince1970 * 1000) + 60_000 }.map {
                CookSign.Call($0, page, photos, meal.pot, book, words)
            }).onLockScreen.calls
            if calls.count > most.count { most = calls }
            if most.count == 3 { break }
        }
        XCTAssertGreaterThan(most.count, 1)
        return most
    }

    private func picture(_ page: some View, named name: String) {
        // Nine of these sheets kept at once take more than a gigabyte.
        autoreleasepool {
            let host = UIHostingController(rootView: page.background(.gray))
            host.safeAreaRegions = []
            let window = UIWindow(windowScene: UIApplication.shared.connectedScenes.first as! UIWindowScene)
            window.frame = CGRect(origin: .zero, size: host.sizeThatFits(in: CGSize(width: 4000, height: 4000)))
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.4)
            let format = UIGraphicsImageRendererFormat()
            (format.scale, format.preferredRange) = (2, .standard)
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            window.isHidden = true
            let picture = XCTAttachment(image: image)
            (picture.name, picture.lifetime) = (name, .keepAlways)
            add(picture)
        }
    }
}

private extension CookSign.Call {
    /// The same call, for so many seconds already.
    func due(_ seconds: Double) -> Self {
        Self(card: card, call: call, from: .now - 300, at: .now - seconds, rank: rank, food: food, title: title, look: look, late: late, yes: yes, no: no, photo: photo)
    }
}

private actor ShownOnLock {
    private(set) var all: [(sign: CookSign?, mayBegin: Bool)] = []
    func add(_ sign: CookSign?, _ mayBegin: Bool) { all.append((sign, mayBegin)) }
}

private actor RecordingCookAlarms: CookAlarms {
    struct Full: Error {}
    private(set) var rings: [UUID: CookRing] = [:]
    private(set) var sets = 0
    private(set) var removed = 0
    private var allowed = NudgeNotificationPermission(authorised: true, canAsk: false)
    private var saysYes = true
    private var room = Int.max

    func forbid() { allowed = NudgeNotificationPermission(authorised: false, canAsk: false) }
    func neverAsked(saysYes: Bool) { (allowed, self.saysYes) = (NudgeNotificationPermission(authorised: false, canAsk: true), saysYes) }
    func fill(at room: Int) { self.room = room }
    func leave(_ ring: CookRing) { rings[ring.id] = ring }

    func permission() -> NudgeNotificationPermission { allowed }
    func requestPermission() -> Bool {
        allowed = NudgeNotificationPermission(authorised: saysYes, canAsk: false)
        return saysYes
    }
    func standing() -> Set<UUID> { Set(rings.keys) }
    func set(_ ring: CookRing) throws {
        guard rings.count < room else { throw Full() }
        rings[ring.id] = ring
        sets += 1
    }
    func remove(_ id: UUID) { if rings.removeValue(forKey: id) != nil { removed += 1 } }
}

@MainActor
private final class RecordingCookBell: CookBell {
    var isHeard = true
    private(set) var isRinging = false
    func ring() async -> Bool { isRinging = isHeard; return isHeard }
    func stop() { isRinging = false }
}
