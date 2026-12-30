import XCTest

/// From the card on the Simple page to a week that runs, the way someone goes who eats everything and eats alone.
@MainActor
final class MealPlanUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testFiveTapsToAWeekOfMeals() {
        let app = openDoor()
        capture("door")
        let start = Date()
        var taps = 0
        for name in ["meal-plan-door", "meal-plan-next", "meal-plan-none", "meal-plan-next", "plate-done"] {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), name)
            XCTAssertTrue(becomes(button, "isHittable == true"), name)
            if name == "plate-done" { capture("setup") }
            button.tap()
            taps += 1
        }
        XCTAssertTrue(app.buttons["meal-plan-cards"].waitForExistence(timeout: 12))
        print("MEAL PLAN: \(taps) taps, \(Date().timeIntervalSince(start)) seconds")
        capture("ready")

        app.buttons["meal-plan-week"].tap()
        let week = app.scrollViews["meal-plan-week-page"]
        XCTAssertTrue(week.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'meal-plan-day-'")).count, 5)
        capture("week")

        app.buttons["meal-plan-shopping"].tap()
        let item = app.buttons["meal-plan-item"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 6))
        XCTAssertFalse(item.isSelected)
        item.tap()
        XCTAssertTrue(becomes(item, "isSelected == true"), "One tap crosses a food off")
        capture("shopping")
    }

    func testADoctorsWordComesBeforeThePlan() {
        let app = openDoor()
        app.buttons["meal-plan-door"].tap()
        app.buttons["meal-plan-next"].tap()
        let insulin = app.buttons["I use insulin"]
        XCTAssertTrue(insulin.waitForExistence(timeout: 6))
        insulin.tap()
        XCTAssertTrue(app.buttons["Back to my day"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["meal-plan-none"].exists, "There is no way on to a plan")
        app.buttons["Back to my day"].tap()
        XCTAssertTrue(app.buttons["meal-plan-door"].waitForExistence(timeout: 6))
        app.buttons["meal-plan-door"].tap()
        app.buttons["meal-plan-next"].tap()
        XCTAssertTrue(app.buttons["meal-plan-none"].waitForExistence(timeout: 6), "Nothing kept the answer")
    }

    private func openDoor(_ language: String = "en") -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-apex.ui-test-language", language]
        app.launch()
        openSimpleHome(app)
        XCTAssertTrue(scrollUntilVisible(app.buttons["meal-plan-door"], in: app))
        return app
    }
}
