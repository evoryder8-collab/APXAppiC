import XCTest

/// Every kind of moment on the gallery page, photographed at rest.
@MainActor
final class CelebrationCardUITests: XCTestCase {
    private let kinds = ["workout", "sets", "nosets", "best", "first", "bronze", "silver", "gold", "rank", "chapter", "week", "day", "many"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testEveryMomentSaysItsOwnNumberOnce() {
        let app = openGallery()
        let spoken = photographEveryKind(in: app, "en")
        XCTAssertEqual(spoken["workout"], "Workout saved, 4,320 kilograms.")
        XCTAssertEqual(spoken["sets"], "Workout saved, 18 sets.")
        XCTAssertEqual(spoken["nosets"], "Workout saved.")
        XCTAssertEqual(spoken["best"], "New personal record, 22.5 kilograms, 8 reps, Dumbbell Overhead Press. Workout saved, 4,320 kilograms.")
        XCTAssertEqual(spoken["first"], "First workout, 4,320 kilograms. Bronze medal, L-Sit.")
        XCTAssertEqual(spoken["chapter"], "Chapter 1 complete, Chapter 2 unlocked. Gold medal, Single-Leg Stand. Workout saved, 4,320 kilograms.")
        XCTAssertEqual(spoken["week"], "Full week, 3 of 3. Workout saved, 4,320 kilograms.")
        XCTAssertEqual(spoken["day"], "Routine complete, 9 of 9.")
        XCTAssertTrue(spoken["many"]?.hasSuffix(". and 2 more.") == true, spoken["many"] ?? "")

        app.buttons["gallery-style"].tap()
        photographEveryKind(in: app, "en-light")
    }

    func testEveryMomentFitsTheLargestTextInGerman() {
        let app = openGallery(language: "de", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        photographEveryKind(in: app, "de-largest")
        app.buttons["gallery-style"].tap()
        photographEveryKind(in: app, "de-largest-light")
    }

    func testReduceMotionShowsTheSameCard() {
        let app = openGallery(arguments: ["-fitr-ui-test-reduce-motion"])
        photographEveryKind(in: app, "still")
    }

    func testATapFinishesTheCardAndItStays() {
        let app = openGallery("best")
        app.buttons["gallery-play"].tap()
        let card = app.descendants(matching: .any)["celebration"].firstMatch
        card.tap()
        capture("card-tapped")
        XCTAssertTrue(card.label.hasPrefix("New personal record"))
        app.swipeUp()
        app.swipeDown()
        XCTAssertTrue(card.isHittable)
        capture("card-back")
    }

    func testTheTickAndTheHintStayWithinReach() {
        for (language, size) in [("en", "L"), ("de", "XXXL"), ("ro", "AccessibilityXXXL")] {
            let app = openGallery("small", language: language, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"])
            let ticks = app.descendants(matching: .any)["gallery-ticks"].firstMatch
            XCTAssertTrue(ticks.waitForExistence(timeout: 10))
            capture("small-\(language)-\(size)-off")
            ticks.tap()
            capture("small-\(language)-\(size)-on")
            for id in ["tip-action", "tip-close"] {
                let button = app.buttons[id].firstMatch
                XCTAssertTrue(scrollUntilVisible(button, in: app, attempts: 8), "\(id) \(size)")
                XCTAssertGreaterThanOrEqual(button.frame.height, 43.9, "\(id) \(size)")
                XCTAssertGreaterThanOrEqual(button.frame.width, 43.9, "\(id) \(size)")
                XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, "\(id) \(size)")
            }
            app.buttons["tip-close"].firstMatch.tap()
            XCTAssertTrue(app.buttons["tip-action"].waitForNonExistence(timeout: 4))
        }
    }

    private func openGallery(_ kind: String = "workout", language: String = "en", arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-celebration", kind, "-apex.ui-test-language", language] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["gallery-next"].waitForExistence(timeout: 20))
        return app
    }

    /// Goes once around the page and gives back what VoiceOver says for each kind.
    @discardableResult
    private func photographEveryKind(in app: XCUIApplication, _ name: String) -> [String: String] {
        var spoken: [String: String] = [:]
        let next = app.buttons["gallery-next"]
        for kind in kinds {
            XCTAssertTrue(becomes(next, "label == %@", kind), kind)
            let card = app.descendants(matching: .any)["celebration"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 6), kind)
            XCTAssertGreaterThanOrEqual(card.frame.minX, 0, kind)
            XCTAssertLessThanOrEqual(card.frame.maxX, app.frame.maxX, kind)
            spoken[kind] = card.label
            sleep(2)
            capture("\(name)-\(kind)")
            if card.frame.maxY > next.frame.minY {
                app.swipeUp()
                capture("\(name)-\(kind)-end")
                app.swipeDown()
            }
            next.tap()
        }
        // Past the page with the tick and the hint, back to the first kind.
        next.tap()
        return spoken
    }
}
