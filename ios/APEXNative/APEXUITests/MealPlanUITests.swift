import XCTest

/// From the card on the Simple page to a week that runs, the way someone goes who eats everything and eats alone.
@MainActor
final class MealPlanUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSixTapsToAWeekOfMeals() {
        let app = openDoor()
        capture("door")
        let start = Date()
        var taps = 0
        for name in ["meal-plan-door", "meal-plan-next", "meal-plan-next", "meal-plan-none", "meal-plan-next", "plate-done"] {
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
        openSafety(app)
        let insulin = app.buttons["I use insulin"]
        XCTAssertTrue(insulin.waitForExistence(timeout: 6))
        insulin.tap()
        XCTAssertTrue(app.buttons["Back to my day"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["meal-plan-none"].exists, "There is no way on to a plan")
        app.buttons["Back to my day"].tap()
        XCTAssertTrue(app.buttons["meal-plan-door"].waitForExistence(timeout: 6))
        openSafety(app)
        XCTAssertTrue(app.buttons["meal-plan-none"].waitForExistence(timeout: 6), "Nothing kept the answer")
    }

    /// Every place that shows a dish, for someone who has no oven. In the end they have one after all, and the week stays.
    func testADishForAMissingToolHasASignAndCanBePicked() {
        let app = openDoor(), oven = app.buttons["tool-oven"], needs = "Needs an oven", close = "Close"
        func tap(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(scrollUntilVisible(button, in: app), name)
            XCTAssertTrue(becomes(button, "isHittable == true"), name)
            button.tap()
        }
        func shut() { app.buttons.matching(NSPredicate(format: "label == %@", close)).allElementsBoundByIndex.last { $0.isHittable }?.tap() }
        func first(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", name, needs)).firstMatch
        }

        tap("meal-plan-door")
        XCTAssertTrue(oven.waitForExistence(timeout: 8))
        capture("kitchen-question")
        oven.tap()
        XCTAssertTrue(becomes(oven, "isSelected == false"))
        for name in ["meal-plan-next", "meal-plan-next", "meal-plan-none", "meal-plan-next"] { tap(name) }
        // Normal cooking in the mixed kitchen has many dishes for an oven, and photos of them.
        let slider = app.otherElements["plate-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        let before = slider.value as? String ?? ""
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 1)).withOffset(CGVector(dx: 0, dy: -67)).tap()
        XCTAssertTrue(becomes(slider, "value != %@", before))
        tap("plate-kitchen-mixed")
        XCTAssertTrue(becomes(app.buttons["plate-kitchen-mixed"], "isSelected == true"))
        tap("plate-done")
        XCTAssertTrue(app.buttons["meal-plan-cards"].waitForExistence(timeout: 12))
        tap("meal-plan-week")
        let day = calendarKey(offset: 1), dinner = app.buttons["meal-plan-meal-\(day)-dinner"]
        tap("meal-plan-day-\(day)")
        tap("meal-plan-meal-\(day)-dinner")
        XCTAssertFalse(dinner.label.contains(needs), "The app never plans a dish nobody here can cook")
        tap("meal-plan-swap")
        XCTAssertTrue(app.buttons["meal-plan-offer"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollUntilVisible(first("meal-plan-offer"), in: app))
        capture("kitchen-swap")
        first("meal-plan-offer").tap()
        XCTAssertTrue(app.buttons["tool-anyway"].waitForExistence(timeout: 6))
        capture("kitchen-swap-card")
        app.buttons["tool-anyway"].tap()
        XCTAssertTrue(becomes(dinner, "label CONTAINS %@", needs))
        capture("kitchen-week")
        tap("meal-plan-simpler")
        XCTAssertTrue(app.buttons["tool-line"].waitForExistence(timeout: 6))
        capture("kitchen-plate")
        tap("plate-ingredients")
        XCTAssertTrue(app.buttons["plate-close"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["tool-anyway"].exists, "Nobody is asked twice")
        capture("kitchen-ingredients")
        app.buttons["plate-close"].tap()
        tap("plate-done")

        let dish = dinner.label.components(separatedBy: needs)[0].trimmingCharacters(in: CharacterSet(charactersIn: ", "))
        for _ in 0..<12 where !app.buttons["meal-plan-settings"].isHittable { app.swipeDown() }
        capture("kitchen-week-top")
        tap("meal-plan-settings")

        tap("meal-plan-cooking")
        tap("plate-more")
        XCTAssertTrue(app.buttons["plate-close"].waitForExistence(timeout: 6))
        capture("kitchen-list-top")
        XCTAssertTrue(scrollUntilVisible(first("plate-dish-"), in: app), "The dishes for an oven are further down")
        capture("kitchen-list")
        first("plate-dish-").tap()
        XCTAssertTrue(app.buttons["tool-anyway"].waitForExistence(timeout: 6))
        capture("kitchen-dish")
        app.buttons["tool-anyway"].tap()
        XCTAssertTrue(app.buttons["tool-line"].waitForExistence(timeout: 4))
        tapBack(in: app)
        XCTAssertTrue(app.buttons["plate-close"].waitForExistence(timeout: 4))
        app.buttons["plate-close"].tap()
        tap("plate-equipment")
        XCTAssertTrue(oven.waitForExistence(timeout: 6))
        capture("kitchen-sheet")
        app.buttons["plate-close"].tap()
        tap("plate-done")

        tap("meal-plan-tools")
        XCTAssertTrue(oven.waitForExistence(timeout: 6))
        capture("kitchen-settings")
        oven.tap()
        XCTAssertTrue(becomes(oven, "isSelected == true"))
        shut()
        XCTAssertTrue(oven.waitForNonExistence(timeout: 6))
        shut()
        XCTAssertTrue(scrollUntilVisible(dinner, in: app))
        XCTAssertTrue(becomes(dinner, "NOT label CONTAINS %@", needs))
        XCTAssertTrue(dinner.label.hasPrefix(dish), "One tool more leaves the week as it is")
    }

    /// Past the kitchen and the diet.
    private func openSafety(_ app: XCUIApplication) {
        app.buttons["meal-plan-door"].tap()
        XCTAssertTrue(app.buttons["tool-oven"].waitForExistence(timeout: 8))
        app.buttons["meal-plan-next"].tap()
        XCTAssertTrue(app.buttons["tool-oven"].waitForNonExistence(timeout: 4))
        app.buttons["meal-plan-next"].tap()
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
