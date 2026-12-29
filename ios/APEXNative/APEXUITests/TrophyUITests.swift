import XCTest

/// The objects of the big moments, photographed on the real view.
@MainActor
final class TrophyUITests: XCTestCase {
    private let kinds = ["first", "rank1", "rank2", "rank3", "rank4", "rank5", "rank6", "rank7", "chapter", "week"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testEveryObjectLandsAndStandsStill() {
        photographEveryKind("rest", in: openGallery("first"))
        photographEveryKind("light", in: openGallery("first", "-fitr-ui-test-trophy-page", "light"))
    }

    func testReduceMotionShowsTheFinishedObject() {
        photographEveryKind("still", in: openGallery("first", "-fitr-ui-test-reduce-motion"))
    }

    func testEveryObjectOnItsWayIn() {
        for kind in ["first", "rank4", "chapter", "week"] {
            for moment in ["0.12", "0.55", "0.95"] {
                _ = openGallery(kind, "-fitr-ui-test-trophy-pause", moment)
                sleep(1)
                capture("turn-\(kind)-\(moment.dropFirst(2))")
            }
        }
    }

    func testWithoutMetalTheKnownDrawingsStandIn() {
        photographEveryKind("flat", in: openGallery("first", "-fitr-ui-test-trophy-flat", "YES"))
    }

    func testAFingerTurnsItItSwingsBackAndATapReachesThePage() throws {
        let app = openGallery("chapter")
        let events = app.staticTexts["trophy-events"]
        XCTAssertTrue(becomes(events, "label == %@", "landed 1 tapped 0"))
        sleep(1)
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        middle.tap()
        XCTAssertTrue(becomes(events, "label == %@", "landed 1 tapped 1 turned 0 now 0"))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 130, dy: 20)), withVelocity: .slow, thenHoldForDuration: 0)
        capture("finger-let-go")
        sleep(2)
        capture("finger-back")
        middle.tap()
        XCTAssertTrue(becomes(events, "label BEGINSWITH %@", "landed 1 tapped 2 "))
        let turned = try XCTUnwrap(events.label.firstMatch(of: /turned (\d+) now 0$/).flatMap { Int($0.1) }, events.label)
        XCTAssertTrue((15...46).contains(turned), events.label)
    }

    /// The numbers go to the report. What has to hold: it stops drawing, it is gone when closed, and nothing piles up.
    func testSixOpeningsLeaveNothingBehind() throws {
        let app = openGallery("rank4", "-fitr-ui-test-trophy-measure", "YES")
        let costs = app.staticTexts["trophy-costs"]
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label ENDSWITH %@", "done"), object: costs)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 60), .completed)
        capture("costs")
        let lines = costs.label.split(separator: "\n").map(String.init)
        print("TROPHY COSTS\n" + costs.label)
        let left = lines.dropFirst().dropLast().compactMap { line in
            line.firstMatch(of: /left (\d+)/).flatMap { Int($0.1) }
        }
        XCTAssertEqual(left.count, 6, costs.label)
        for line in lines.dropFirst().dropLast() {
            XCTAssertTrue(line.contains("idle frames 0,"), line)
            XCTAssertTrue(line.contains("landed 1,"), line)
            XCTAssertTrue(line.hasSuffix("views 0"), line)
        }
        XCTAssertLessThanOrEqual(try XCTUnwrap(left.last) - left[1], 6, costs.label)
    }

    private func openGallery(_ kind: String, _ arguments: String...) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-trophy", kind] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["trophy-next"].waitForExistence(timeout: 20))
        return app
    }

    private func photographEveryKind(_ name: String, in app: XCUIApplication) {
        let next = app.buttons["trophy-next"], events = app.staticTexts["trophy-events"]
        for kind in kinds {
            XCTAssertTrue(becomes(next, "label == %@", kind), kind)
            XCTAssertTrue(becomes(events, "label BEGINSWITH %@", "landed 1 "), kind)
            sleep(1)
            XCTAssertTrue(events.label.hasPrefix("landed 1 "), kind)
            capture("\(name)-\(kind)")
            next.tap()
        }
    }
}
