import XCTest
@testable import APEX

/// Where the cooking page stands and where it goes on by itself. Roast chicken with potatoes and slaw: 0 blend, 1 marinate (20 min,
/// then card 6), 2 oven on, 3 cut, 4 potatoes into the oven (30 min), 5 mix, 6 grill (turn after 12, check after 25), 7 serve.
final class CookPlaceTests: XCTestCase {
    private let minute = 60_000

    private func page(_ id: String = "PU072") throws -> CookPage {
        let book = try XCTUnwrap(Cookbook.shared), dish = try XCTUnwrap(book.dishes.first { $0.id == id })
        return CookPage(dish, .init(dish: dish.id, foods: dish.foods, way: .original), book, try XCTUnwrap(Cooking.shared))
    }

    /// The run after a tap, and where the page goes then.
    private func after(_ run: CookRun, _ page: CookPage, at place: Int, _ tap: (inout CookRun) -> Void) -> (run: CookRun, next: Int?) {
        var next = run
        tap(&next)
        return (next, next.next(page, since: run, at: place))
    }

    func testAStepWithoutAClockIsDoneOnceSomebodyIsPastIt() throws {
        let page = try page(), run = CookRun()
        XCTAssertEqual(run.stand(page, 0, at: 0, 0), .open)
        XCTAssertEqual(run.stand(page, 0, at: 1, 0), .done)
        XCTAssertEqual(run.stand(page, 1, at: 5, 0), .open, "Nobody tapped that it is in the fridge")
        XCTAssertEqual(run.stand(page, 7, at: 8, 0), .open, "It waits for the potatoes")
    }

    func testAClockSaysWhatIsLeftThenCallsAndThenIsDone() throws {
        let page = try page()
        var run = CookRun()
        run.start(4, 0)
        XCTAssertEqual(run.stand(page, 4, at: 5, 0), .on(minutes: 30, part: 0))
        XCTAssertEqual(run.stand(page, 4, at: 5, 15 * minute), .on(minutes: 15, part: 0.5))
        XCTAssertEqual(run.stand(page, 4, at: 5, 30 * minute - 1), .on(minutes: 1, part: Double(30 * minute - 1) / Double(30 * minute)), "A minute that has begun")
        XCTAssertEqual(run.stand(page, 4, at: 5, 30 * minute), .calls)
        run.answer(page, card: 4, call: 0, isDone: true, 31 * minute)
        XCTAssertEqual(run.stand(page, 4, at: 4, 31 * minute), .done)
    }

    func testTheDinnerGoesOnByItselfFromTheMarinadeToThePlate() throws {
        let page = try page()
        var step = after(CookRun(), page, at: 1) { $0.start(1, 0) }
        XCTAssertEqual(step.next, 2, "Marinating leaves the hands free")
        step = after(step.run, page, at: 4) { $0.start(4, 5 * minute) }
        XCTAssertEqual(step.next, 5)
        XCTAssertTrue(step.run.isWaiting(page, 6))
        step = after(step.run, page, at: 5) { $0.answer(page, card: 1, call: 0, isDone: true, 20 * minute) }
        XCTAssertEqual(step.next, 6, "The marinade is ready, so the grill is next")
        XCTAssertFalse(step.run.isWaiting(page, 6))
        step = after(step.run, page, at: 6) { $0.start(6, 21 * minute) }
        XCTAssertNil(step.next, "Serving waits for the potatoes")
        XCTAssertEqual(step.run.place(page), 6, "Whoever opens the page again stands at the grill")
        step = after(step.run, page, at: 6) { $0.answer(page, card: 6, call: 0, isDone: true, 33 * minute) }
        XCTAssertNil(step.next, "Turning opens nothing")
        step = after(step.run, page, at: 6) { $0.answer(page, card: 4, call: 0, isDone: false, 35 * minute) }
        XCTAssertNil(step.next, "Not yet moves nothing")
        step = after(step.run, page, at: 6) { $0.answer(page, card: 4, call: 0, isDone: true, 37 * minute) }
        XCTAssertEqual(step.next, 7)
        XCTAssertNotEqual(step.run.place(page), 8, "The chicken is still on")
    }

    /// US132: corn in the microwave waits for a call, and the plate after it has the same corn on it.
    func testAMistakenTapLeadsBackToItsCard() throws {
        let page = try page()
        var on = CookRun()
        on.start(1, 0)
        XCTAssertEqual(CookRun().next(page, since: on, at: 2), 1, "Its button is there again")
        var answered = on
        answered.answer(page, card: 1, call: 0, isDone: true, 20 * minute)
        XCTAssertNil(on.next(page, since: answered, at: 6), "The call comes back by itself")
    }

    func testThePageNeverSkipsAStepThatWaitsForACall() throws {
        let page = try page("US132"), started = try XCTUnwrap(page.cards.indices.first { page.cards.indices.contains($0 + 1) && page.cards[$0 + 1].waits == $0 })
        XCTAssertNil(page.cards[started + 2].waits)
        var run = CookRun()
        for card in page.cards.indices where card < started && page.cards[card].start?.calls.isEmpty == false { run.start(card, 0) }
        XCTAssertNil(after(run, page, at: started) { $0.start(started, 0) }.next)
    }

    /// Whoever cooks any dish of the book and does what the page says comes to the plate, and no step is left out.
    func testEveryDishLeadsToThePlate() throws {
        let book = try XCTUnwrap(Cookbook.shared), cooking = try XCTUnwrap(Cooking.shared)
        for dish in book.dishes {
            let page = CookPage(dish, .init(dish: dish.id, foods: dish.foods, way: .original), book, cooking), end = page.cards.count
            var run = CookRun(), now = 0, place = 0, seen: Set<Int> = [0], turns = 0
            while place < end || !run.openCalls(page).isEmpty, turns < 60 {
                turns += 1
                let old = run
                var next: Int?
                if let call = run.callNow(page, now) {
                    run.answer(page, card: call.card, call: call.call, isDone: true, now)
                    next = run.next(page, since: old, at: place)
                } else if place < end, page.cards[place].start?.calls.isEmpty == false, run.clocks[place] == nil, !run.isWaiting(page, place) {
                    run.start(place, now)
                    next = run.next(page, since: old, at: place)
                } else if place + 1 < end, !run.isWaiting(page, place + 1) {
                    next = place + 1 // scrolled
                } else if let call = run.openCalls(page).first {
                    now = max(now, call.at)
                } else {
                    next = place + 1
                }
                place = next ?? place
                seen.insert(place)
            }
            XCTAssertLessThan(turns, 60, "\(dish.id) hangs at \(place)")
            XCTAssertEqual(seen.count, end + 1, "\(dish.id) skips a step")
        }
    }
}
