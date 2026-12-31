import XCTest
@testable import APEX

/// Cook along on the Watch: the phone's news on the wrist, and an answer that counts exactly once.
@MainActor
final class WatchCookTests: XCTestCase {
    private let owner = UUID(uuidString: "7B2D3E4F-5061-4B7C-9D8E-0F1A2B3C4D5E")!
    private let start = Date(timeIntervalSince1970: 1_798_700_000)

    // MARK: Fixtures

    private func call(_ card: Int, _ call: Int, from: Double = 0, at: Double, rank: Int = 0, no: String? = "Still pale", photo: String? = nil, more: Int = 2) -> CookSign.Call {
        CookSign.Call(card: card, call: call, from: start + from, at: start + at, rank: rank, food: "Chicken", title: "Turn it over",
                      look: "Golden brown underneath?", late: "Turn it now", yes: "Turned", no: no, photo: photo, more: more)
    }

    private func news(_ calls: [CookSign.Call]?, _ revision: Double = 0, owner: UUID? = nil, heard: [UUID] = []) -> WatchCookNews {
        let owner = owner ?? self.owner
        return WatchCookNews(ownerID: owner, revision: Int((start + revision).timeIntervalSince1970 * 1000),
                             sign: calls.map { CookSign(owner: owner, dish: "Chicken and rice", calls: $0) }, heard: heard)
    }

    private func wrist(_ calls: [CookSign.Call]?) -> WatchCookState {
        var state = WatchCookState()
        XCTAssertTrue(state.accept(news(calls)))
        return state
    }

    private func meal(_ dish: Cookbook.Dish) -> CookStove.Meal {
        CookStove.Meal(day: "2026-12-31", meal: "dinner", pot: .init(dish: dish.id, foods: dish.foods, way: .original),
                       appliances: Cookbook.appliances, learned: [:], touched: start)
    }

    // MARK: From the phone

    func testTheNewsArriveAsTheyWereSentAndOnlyAChangeMakesNewOnes() throws {
        let first = WatchCookNews.next(after: nil, ownerID: owner, sign: news([call(0, 0, at: 480)]).sign, now: start)
        XCTAssertEqual(WatchCookNews.decode(try first.encoded()), first)
        XCTAssertNil(WatchCookNews.decode(Data("another version".utf8)))
        XCTAssertEqual(WatchCookNews.next(after: first, ownerID: owner, sign: first.sign, now: start + 60), first)
        // Also when the clock of the phone was set back in between.
        let nothing = WatchCookNews.next(after: first, ownerID: owner, sign: nil, now: start - 3600)
        XCTAssertGreaterThan(nothing.revision, first.revision)
        XCTAssertGreaterThan(WatchCookNews.next(after: nothing, ownerID: owner, sign: first.sign, now: start).revision, nothing.revision)
    }

    func testASignOfAnOlderPhoneAppWithoutMinutesIsRefusedWhole() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(news([call(0, 0, at: 480)]))) as? [String: Any])
        json["sign"] = ["owner": owner.uuidString]
        let data = try (JSONSerialization.data(withJSONObject: json) as NSData).compressed(using: .lzfse) as Data
        XCTAssertNil(WatchCookNews.decode(data))
    }

    func testOlderNewsAndNewsOfAnotherAccountChangeNothing() {
        var state = wrist([call(0, 0, at: 480)])
        let before = state
        XCTAssertFalse(state.accept(news(nil, -10)))
        XCTAssertFalse(state.accept(news(nil, 10, owner: UUID())))
        XCTAssertFalse(state.accept(WatchCookNews(ownerID: owner, revision: .max, sign: CookSign(owner: UUID(), dish: "", calls: []), heard: [])))
        XCTAssertEqual(state, before)
        XCTAssertTrue(state.accept(news(nil, 10)))
        XCTAssertNil(state.face(at: start + 11))
    }

    // MARK: What is shown at which moment

    func testThePageAtEveryMoment() throws {
        let pan = call(0, 0, at: 480), pot = call(1, 0, at: 480, rank: 5), last = call(2, 0, at: 900)
        let state = wrist([pan, pot, last])
        XCTAssertEqual(state.face(at: start + 479), .clocks([pan, pot, last]))
        XCTAssertEqual(state.face(at: start + 480), .call(pan, isLate: false), "what can burn comes first")
        XCTAssertEqual(state.face(at: start + 539), .call(pan, isLate: false))
        XCTAssertEqual(state.face(at: start + 540), .call(pan, isLate: true))
        // The page redraws only at these moments, so each change has to be one of them.
        XCTAssertTrue(Set([480, 540, 900, 960].map { start + $0 }).isSubset(of: state.moments))
        XCTAssertLessThan(try XCTUnwrap(state.moments.first), start)
        XCTAssertNil(state.face(at: start + 13 * 3600), "nobody stands at the stove for so long")
        XCTAssertNil(WatchCookState().face(at: start))
    }

    func testWithoutAClockThePageSaysSoAndThenMakesRoom() {
        let state = wrist([])
        XCTAssertEqual(state.face(at: start + 60), .quiet)
        XCTAssertNil(state.face(at: start + 16 * 60))
    }

    func testTheWristIsTappedAtTheCallAndOnceMoreAMinuteLater() {
        let pan = call(0, 0, at: 480), pot = call(1, 0, at: 485, rank: 5), both = wrist([pan, pot])
        XCTAssertEqual(both.rings(after: start).map { $0.at.timeIntervalSince(start) }, [480, 500, 540, 560])
        XCTAssertEqual(both.rings(after: start + 500).map(\.isLate), [true, true])
        // The iPhone gives its notifications the same names, so that watchOS shows one of the two.
        let phone = CookRing.plan(CookSign(owner: owner, dish: "", calls: [pan, pot]), after: [], now: start + 60)
        XCTAssertEqual(Set(both.rings(after: start).map(\.name)), Set(phone.map { CookCalls.request($0).identifier }))
        XCTAssertEqual(wrist(nil).rings(after: start), [])
    }

    // MARK: Answers

    func testAnAnswerShowsAtOnceWhatComesNextAndWaitsForThePhone() throws {
        let turn = call(0, 0, at: 480), check = call(0, 1, from: 480, at: 840)
        var state = wrist([turn, check])
        // Twenty seconds late, so the other side gets its whole six minutes from now.
        let done = try XCTUnwrap(state.answer(turn.id, isDone: true, now: start + 500))
        XCTAssertEqual(state.calls.map { $0.at.timeIntervalSince(start) }, [860])
        XCTAssertNil(state.answer(turn.id, isDone: true, now: start + 501), "a second tap")
        XCTAssertFalse(state.isWaitingForPhone(at: start + 501))
        XCTAssertTrue(state.isWaitingForPhone(at: start + 505))
        XCTAssertEqual(try JSONDecoder().decode(WatchCookState.self, from: JSONEncoder().encode(state)), state, "a closed app keeps it")

        // The phone says something else first: the answer is still on its way, and still counts here.
        XCTAssertTrue(state.accept(news([turn, check, call(1, 0, at: 1200)], 502)))
        XCTAssertEqual(state.pending, [done])
        XCTAssertEqual(state.calls.map { $0.at.timeIntervalSince(start) }, [860, 1200])
        // Now it has it, and its time is the one that counts.
        XCTAssertTrue(state.accept(news([call(0, 1, from: 500, at: 861)], 510)))
        XCTAssertEqual(state.pending, [])
        XCTAssertEqual(state.calls.map { $0.at.timeIntervalSince(start) }, [861])
    }

    func testNotYetGivesTheMinutesOfThisFoodAndTwiceCountsTwice() throws {
        let rice = call(0, 0, at: 600, more: 10)
        var state = wrist([rice])
        _ = try XCTUnwrap(state.answer(rice.id, isDone: false, now: start + 600))
        XCTAssertEqual(state.calls.map { $0.at.timeIntervalSince(start) }, [1200])
        let second = try XCTUnwrap(state.answer(XCTUnwrap(state.calls.first).id, isDone: false, now: start + 1230))
        XCTAssertEqual(state.calls.map { $0.at.timeIntervalSince(start) }, [1830])
        // The phone has only the first.
        XCTAssertTrue(state.accept(news([call(0, 0, at: 1200, more: 10)], 1231)))
        XCTAssertEqual(state.pending, [second])
        XCTAssertEqual(state.calls.map { $0.at.timeIntervalSince(start) }, [1830])
    }

    func testAnAnswerSomebodyGaveOnThePhoneFirstIsDropped() throws {
        let pan = call(0, 0, at: 480)
        var state = wrist([pan])
        _ = try XCTUnwrap(state.answer(pan.id, isDone: false, now: start + 480))
        XCTAssertTrue(state.accept(news(nil, 481)))
        XCTAssertEqual(state.pending, [])
        XCTAssertNil(state.face(at: start + 482))
    }

    func testATapThatWasTakenBackOnThePhoneReplacesWhatTheWatchShows() throws {
        let pan = call(0, 0, at: 480), check = call(0, 1, from: 480, at: 840), pot = call(1, 0, at: 900)
        var state = wrist([pan, check, pot])
        let done = try XCTUnwrap(state.answer(pan.id, isDone: true, now: start + 485))
        let later = try XCTUnwrap(state.answer(pot.id, isDone: false, now: start + 486))
        // The phone took the first answer in and back again before the Watch heard of either, so its call stands there as before.
        let held = news([pan, check, pot])
        let back = WatchCookNews.next(after: held, ownerID: owner, sign: held.sign, heard: [done.id], now: start + 490)
        XCTAssertGreaterThan(back.revision, held.revision)
        XCTAssertTrue(state.accept(back))
        XCTAssertEqual(state.pending, [later], "the answer it has not heard still counts")
        XCTAssertEqual(state.face(at: start + 491), .call(pan, isLate: false))
        // A clock that was started by mistake goes, and the one before it comes back.
        XCTAssertTrue(state.accept(news([check], 495, heard: [done.id, later.id])))
        XCTAssertEqual(state.face(at: start + 496), .clocks([check]))
        XCTAssertTrue(state.accept(news(nil, 500)))
        XCTAssertNil(state.face(at: start + 501))
    }

    func testThePhoneKnowsTheLastAnswersItHasHeard() throws {
        let suite = "watch-cook-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let answers = (0..<25).map { WatchCookAnswer(ownerID: owner, card: 0, call: $0, calledAt: start, isDone: true, at: start) }
        answers.forEach { WatchCook.hear($0, in: defaults) }
        XCTAssertEqual(WatchCook.heard(in: defaults), answers.suffix(20).map(\.id))
    }

    /// Every dish of the book, every call answered with "Not yet" and then with yes, forty seconds late: what the Watch shows before
    /// the phone has replied is what the phone then says.
    func testTheWatchGuessesWhatThePhoneWillSay() async throws {
        let opened = await Cookbook.open(in: .english)
        let (book, words) = try XCTUnwrap(opened)
        var asked = 0
        for dish in book.dishes {
            let meal = meal(dish)
            guard let page = CookStove.page(meal, book) else { continue }
            var run = CookRun()
            for card in page.cards.indices where page.cards[card].start != nil { run.start(card, Int(start.timeIntervalSince1970 * 1000)) }
            func signs() -> [CookSign.Call] { run.openCalls(page).map { CookSign.Call($0, page, [], meal.pot, book, words) } }
            var shown = signs(), refused: Set<String> = []
            while let open = shown.first {
                asked += 1
                XCTAssertLessThan(asked, 20_000)
                let isDone = open.no == nil || !refused.insert("\(open.card).\(open.call)").inserted, now = open.at + 40
                let answer = WatchCookAnswer(ownerID: owner, card: open.card, call: open.call, calledAt: open.at, isDone: isDone, at: now)
                let guess = try XCTUnwrap(answer.applied(to: shown))
                run.answer(page, card: open.card, call: open.call, isDone: isDone, Int(now.timeIntervalSince1970 * 1000))
                shown = signs()
                XCTAssertEqual(guess.map(Self.short), shown.map(Self.short), "\(dish.id) \(open.id) \(isDone)")
                XCTAssertNil(answer.applied(to: shown), "\(dish.id): the same answer once more finds nothing")
                guard guess.map(Self.short) == shown.map(Self.short) else { break }
            }
        }
        XCTAssertGreaterThan(asked, 500)
    }

    /// Few words fit on a wrist, so they have to belong together: the fish flakes, not the heavier potato in the same oven.
    func testWordsAboutFishStandBesideTheFish() async throws {
        let opened = await Cookbook.open(in: .english)
        let (book, words) = try XCTUnwrap(opened), meal = meal(try XCTUnwrap(book.dishes.first { $0.id == "BA121" }))
        let page = try XCTUnwrap(CookStove.page(meal, book)), card = try XCTUnwrap(page.cards.firstIndex { $0.start?.look == "flakes" })
        var run = CookRun()
        run.start(card, 0)
        let call = CookSign.Call(try XCTUnwrap(run.openCalls(page).last), page, [], meal.pot, book, words)
        let fish = meal.pot.foods.map(\.food).filter { book.foods[$0]?.tags.contains("fish") == true }.compactMap { words.foods[$0] }
        XCTAssertTrue(fish.contains { $0.hasPrefix(call.food) }, call.food)
    }

    private static func short(_ call: CookSign.Call) -> String {
        "\(call.card).\(call.call) \(Int(call.from.timeIntervalSince1970.rounded()))-\(Int(call.at.timeIntervalSince1970.rounded()))"
    }

    // MARK: On the phone

    /// The whole way: the stove in words, over to the Watch, a tap there, and back to the stove, twice and from another account.
    func testAnAnswerOfTheWatchReachesTheStoveOnce() async throws {
        let stove = CookStove.shared
        let opened = await Cookbook.open(in: .english)
        let (book, _) = try XCTUnwrap(opened)
        let (dish, page) = try XCTUnwrap(book.dishes.lazy.compactMap { dish in
            CookStove.page(self.meal(dish), book).map { (dish, $0) }
        }.first { $0.1.cards.contains { $0.start?.calls.first?.what == .turn } })
        let card = try XCTUnwrap(page.cards.firstIndex { $0.start?.calls.first?.what == .turn })
        // On the stove for so long that the first call is ten seconds old.
        let first = try XCTUnwrap(page.cards[card].start?.calls.first), began = Date.now - Double(first.after * 60 + 10)
        // Another stove writes it down, because the one of the app would ask for its alarms.
        let writer = CookStove(calls: CookCalls(alarms: nil, notices: RecordingNudgeNotificationScheduler(), isPageSeen: { false }), show: { _, _ in })
        writer.open(owner)
        writer.start(card, of: meal(dish), now: began)
        await writer.settled()
        let session = try await signedIn()
        await stove.settled()
        let sign = try XCTUnwrap(stove.sign)
        XCTAssertFalse(sign.dish.isEmpty)
        XCTAssertTrue(sign.calls.allSatisfy { !$0.title.isEmpty && !$0.yes.isEmpty && $0.photo != nil })
        var wrist = WatchCookState()
        let sent = WatchCookNews.next(after: nil, ownerID: owner, sign: sign)
        XCTAssertTrue(wrist.accept(try XCTUnwrap(WatchCookNews.decode(sent.encoded()))))
        guard case .call(let call, _) = wrist.face(at: .now) else { return XCTFail("nothing calls") }

        let before = stove.cooking
        await session.handleWatchCookAnswer(WatchCookAnswer(ownerID: UUID(), card: call.card, call: call.call, calledAt: call.at, isDone: false, at: .now))
        XCTAssertEqual(stove.cooking, before, "of another account")

        let answer = try XCTUnwrap(wrist.answer(call.id, isDone: false))
        let carried = try JSONDecoder().decode(WatchCookAnswer.self, from: JSONEncoder().encode(answer))
        await session.handleWatchCookAnswer(carried)
        let after = try XCTUnwrap(stove.cooking)
        XCTAssertNotEqual(after, before)
        XCTAssertEqual(try XCTUnwrap(after.run.openCalls(page).first { $0.call == call.call }).at / 1000, Int(try XCTUnwrap(wrist.calls.first { $0.call == call.call }).at.timeIntervalSince1970), accuracy: 1)
        await session.handleWatchCookAnswer(carried)
        XCTAssertEqual(stove.cooking, after, "the same answer once more")
        // Taken back on the iPhone: the same call is open again.
        stove.takeBack()
        let again = try XCTUnwrap(stove.cooking)
        XCTAssertEqual(again.run, before?.run)
        await session.handleWatchCookAnswer(carried)
        XCTAssertEqual(stove.cooking, again, "its second copy may not undo that")
        // Answered on the iPhone, and the Watch had not heard of it when somebody tapped there.
        await stove.answer(call.id, of: owner, isDone: true, at: .now)
        await stove.settled()
        let done = try XCTUnwrap(stove.cooking)
        XCTAssertNotEqual(done.run, again.run)
        await session.handleWatchCookAnswer(WatchCookAnswer(ownerID: owner, card: call.card, call: call.call, calledAt: call.at, isDone: false, at: .now))
        XCTAssertEqual(stove.cooking, done, "a late tap for a call that is answered already")
        XCTAssertTrue(wrist.accept(WatchCookNews.next(after: sent, ownerID: owner, sign: stove.sign, heard: WatchCook.heard(), now: .now + 1)))
        XCTAssertFalse(wrist.rings(after: .distantPast).contains { $0.call.id == call.id }, "and once they hear each other the Watch leaves it alone")
    }

    /// What the Watch gets to see. Small enough for its screen, and a file the Watch can read.
    func testAPhotoForTheWatchIsSmall() throws {
        let file = try XCTUnwrap(CookPhoto.jpeg("cook-photos/check-pork", for: UUID(), pixels: 422))
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let image = try XCTUnwrap(UIImage(contentsOfFile: file.path)?.cgImage)
        XCTAssertEqual(max(image.width, image.height), 422)
        XCTAssertLessThan(try Data(contentsOf: file).count, 60_000)
    }

    private func signedIn() async throws -> AppSession {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), owner = owner
        CookStove.shared.open(nil)
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: root)
            CookStove.shared.finish()
            CookStove.shared.open(nil)
            UserDefaults.standard.removeObject(forKey: "apex.cook-along.learned.\(owner.uuidString)")
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
        }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        // An answer starts an app that has not started yet, and that start would find nobody signed in here.
        await session.bootstrap()
        session.route = .portal
        session.data = APEXDebugFixture.dashboard(userID: owner)
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in }
        return session
    }
}
