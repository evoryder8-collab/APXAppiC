import XCTest

/// One dinner cooked to its end by someone whose app is closed in between. Chicken from the grill with slaw and potatoes: 1 goes into the
/// fridge for 20 minutes and then calls for 6, 4 goes into the oven for 30, 6 is turned after 12 and cut open after 25.
@MainActor
final class CookAlongUITests: XCTestCase {
    private let owner = UUID().uuidString

    override func setUp() async throws { continueAfterFailure = false }

    /// The same person again, so many minutes after the first time.
    private func open(_ dinner: String = "PU072", minutes: Int = 0, arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-next-card", "plan", "-fitr-ui-test-dinner", dinner, "-fitr-ui-test-owner", owner,
                                "-fitr-ui-test-cook-minutes", "\(minutes)", "-apex.ui-test-language", "en"] + arguments
        app.launch()
        return app
    }

    private func tap(_ names: String..., in app: XCUIApplication) {
        for name in names {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(scrollUntilVisible(button, in: app), name)
            XCTAssertTrue(becomes(button, "isHittable == true"), name)
            button.tap()
        }
    }

    private func cookTonight(in app: XCUIApplication) {
        tap("meal-plan-next", "meal-plan-meal-\(calendarKey(offset: 0))-dinner", "meal-plan-foods", "ingredients-cook", in: app)
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
    }

    private func start(_ card: Int, in app: XCUIApplication) {
        tap("cook-tile-\(card)", in: app)
        let button = app.buttons["cook-start-\(card)"]
        XCTAssertTrue(becomes(button, "isHittable == true"), "\(card)")
        sleep(1) // the page still moves
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cook-on-\(card)"].firstMatch.waitForExistence(timeout: 4), "\(card)")
    }

    private func calls(_ words: String, in app: XCUIApplication) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label == %@", words)).firstMatch.waitForExistence(timeout: 6) && app.buttons["cook-yes"].exists
    }

    func testADinnerIsCookedToTheEndAcrossAClosedAppAndIsLoggedOnce() {
        var app = open()
        cookTonight(in: app)
        XCTAssertTrue(app.staticTexts["I only need a tap when something goes on the stove or into the oven."].exists || app.staticTexts["Just scroll"].exists)
        capture("cook-start")
        start(1, in: app)
        XCTAssertTrue(becomes(app.buttons["cook-tile-2"], "isSelected == true"), "The page goes on by itself")
        start(4, in: app)
        XCTAssertTrue(app.buttons["cook-clock-1"].exists && app.buttons["cook-clock-4"].exists)
        capture("cook-two-clocks")
        app.terminate()

        app = open(minutes: 21)
        XCTAssertTrue(calls("Go on here", in: app), "The Simple page calls too")
        capture("cook-home-call")
        app.buttons["cook-yes"].tap()
        XCTAssertTrue(app.buttons["cook-clock-4"].waitForExistence(timeout: 4), "The oven is still on")
        capture("cook-home-clock")
        app.buttons["cooking-card-open"].tap()
        XCTAssertTrue(becomes(app.buttons["cook-tile-6"], "isSelected == true"), "It opens where the hands are needed")
        start(6, in: app)
        app.terminate()

        app = open(minutes: 34)
        tap("cooking-card-open", in: app)
        XCTAssertTrue(calls("Turn it over", in: app), "What can burn comes before the oven")
        capture("cook-call")
        app.buttons["cook-yes"].tap()
        XCTAssertTrue(calls("Take it out of the oven", in: app))
        app.buttons["cook-no"].tap()
        XCTAssertTrue(app.buttons["cook-yes"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["cook-clock-4"].waitForExistence(timeout: 4), "Not yet means a little later")
        capture("cook-again")
        app.terminate()

        app = open(minutes: 60)
        tap("cooking-card-open", in: app)
        for words in ["Cut the thickest piece open", "Take it out of the oven"] {
            XCTAssertTrue(calls(words, in: app), words)
            app.buttons["cook-yes"].tap()
        }
        XCTAssertTrue(app.buttons["cook-yes"].waitForNonExistence(timeout: 4))
        tap("cook-tile-end", in: app)
        XCTAssertTrue(becomes(app.buttons["cook-eat"], "isHittable == true"))
        capture("cook-end")
        app.buttons["cook-eat"].tap()
        let line = app.descendants(matching: .any)["cook-eaten"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        XCTAssertEqual(line.label, "Added. You can still change every amount in your day.")
        capture("cook-eaten")
        tap("cook-done", in: app)
        XCTAssertTrue(app.buttons["cooking-card-open"].waitForNonExistence(timeout: 4), "The stove is free")

        cookTonight(in: app)
        tap("cook-tile-end", in: app)
        XCTAssertTrue(becomes(app.buttons["cook-eat"], "isHittable == true"))
        app.buttons["cook-eat"].tap()
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        XCTAssertEqual(line.label, "It was in your day already.")
    }

    func testASecondDishAsksBeforeItTakesTheStove() {
        var app = open()
        cookTonight(in: app)
        start(4, in: app)
        app.terminate()

        app = open("BR151")
        cookTonight(in: app)
        XCTAssertTrue(app.buttons["cook-clock-4"].waitForExistence(timeout: 4), "The first dish still calls here")
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cook-start-'")).firstMatch, id = first.identifier
        func ask() {
            tap(id.replacingOccurrences(of: "start", with: "tile"), in: app)
            XCTAssertTrue(becomes(first, "isHittable == true"))
            sleep(1)
            first.tap()
        }
        ask()
        let back = app.buttons["Back to what is cooking"], stop = app.buttons["Stop those clocks and start this"]
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        capture("cook-second")
        back.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cook-on-4"].firstMatch.waitForExistence(timeout: 6), "The first dish is there again")
        app.buttons["cook-close"].tap()

        tap("ingredients-cook", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        ask()
        XCTAssertTrue(stop.waitForExistence(timeout: 4))
        stop.tap()
        XCTAssertTrue(app.descendants(matching: .any)[id.replacingOccurrences(of: "start", with: "on")].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["cook-clock-4"].exists)
    }
}
