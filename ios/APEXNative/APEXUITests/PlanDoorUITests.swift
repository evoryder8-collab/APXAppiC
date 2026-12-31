import XCTest

/// Someone who never logged a meal and has a meal plan logs tonight's dinner without looking for the plan.
@MainActor
final class PlanDoorUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private func words(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["next-card-words"].firstMatch }

    func testThePlannedDinnerIsOneTapOnTheNextCardAndUndoTakesItBack() {
        let app = openNextCard("plan")
        XCTAssertTrue(nextCardSays("From your plan", in: app))
        let planned = words(app).label
        capture("plan-next")
        app.buttons["next-card-yes"].tap()
        let saved = app.descendants(matching: .any)["next-card-saved"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
        XCTAssertTrue(becomes(saved, "label CONTAINS %@", "Dinner · "), saved.label)
        capture("plan-saved")
        app.buttons["next-card-undo"].tap()
        XCTAssertTrue(nextCardSays("From your plan", in: app))
        XCTAssertEqual(words(app).label, planned, "The same dinner is offered again")
    }

    func testTheMealPageAndItsListHaveThePlannedDinner() {
        let app = openNextCard("plan")
        XCTAssertTrue(nextCardSays("From your plan", in: app))
        openMeal("dinner", in: app)
        let row = app.buttons["usual-meal-0"], toggle = app.buttons["meal-guide-toggle"]
        XCTAssertTrue(row.label.contains("From your plan"), row.label)
        toggle.tap()
        let dish = app.staticTexts["meal-guide-plan"]
        XCTAssertTrue(dish.waitForExistence(timeout: 4))
        XCTAssertTrue(row.label.hasPrefix(dish.label), "\(row.label) is not \(dish.label)")
        capture("plan-list")
        // One food of the dish, with the grams of the plan.
        let add = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add: ' AND label MATCHES %@", ".*[0-9]+\u{00A0}g .*")).firstMatch
        XCTAssertTrue(scrollUntilVisible(add, in: app))
        add.tap()
        let foods = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal-item-delete-"))
        XCTAssertTrue(foods.firstMatch.waitForExistence(timeout: 4))
        XCTAssertEqual(foods.count, 1)
    }
}
