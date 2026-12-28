import XCTest

/// The two hints of a meal: what the ready row does, and that a favourite comes first.
@MainActor
final class FoodHintUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// The lunch page of a person who had oats and milk for lunch on these days before today.
    private func launch(lunches days: String, _ arguments: [String] = [], owner: UUID = UUID()) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-same-lunch", days, "-fitr-ui-test-owner", owner.uuidString] + arguments
        app.launch()
        return app
    }

    private func tip(in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["tip"].firstMatch }

    private func openPicker(in app: XCUIApplication) {
        app.buttons["meal-food-picker-open"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
    }

    private func foods(in app: XCUIApplication) -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'food-row-'")).allElementsBoundByIndex.map(\.identifier)
    }

    private func star(_ row: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons[row.replacingOccurrences(of: "food-row-", with: "food-favourite-")]
    }

    /// A finger that lands beside the cross still closes the hint, once the page that slid in stands still.
    private func closeAtItsEdge(_ tip: XCUIElement) {
        var last = CGRect.null
        while tip.frame != last { last = tip.frame; usleep(300_000) }
        tip.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0)).withOffset(CGVector(dx: -36, dy: 36)).tap()
    }

    /// Yesterday's lunch is put together food by food although the ready row may offer it. Then today's page opens.
    func testAUsualMealBuiltByHandIsExplainedTheNextTimeAndTheRowFillsIt() {
        for (days, meets) in [("2", false), ("23", true)] {
            let app = launch(lunches: days)
            XCTAssertTrue(app.buttons["Previous day"].firstMatch.waitForExistence(timeout: 10))
            app.buttons["Previous day"].firstMatch.tap()
            openMeal("lunch", in: app)
            XCTAssertTrue(app.buttons["usual-meal-0"].exists)
            XCTAssertFalse(tip(in: app).exists, "Nothing was built by hand before")
            openPicker(in: app)
            XCTAssertFalse(tip(in: app).exists, "No food was eaten three days running")
            for name in ["Swiss rolled oats", "High protein milk"] {
                app.buttons["Quick add \(name)"].tap()
                XCTAssertTrue(app.staticTexts["\(name) added"].waitForExistence(timeout: 3))
                capture("plus-after-\(name)-\(days)")
            }
            app.buttons["Done"].firstMatch.tap()
            let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save changes & close ·'")).firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 4))
            save.tap()
            XCTAssertTrue(app.buttons["meal-food-picker-open"].waitForNonExistence(timeout: 6))

            XCTAssertTrue(scrollUpUntilVisible(app.buttons["Next day"].firstMatch, in: app))
            app.buttons["Next day"].firstMatch.tap()
            openMeal("lunch", in: app)
            let ready = app.buttons["usual-meal-0"]
            XCTAssertTrue(ready.label.contains("Your usual"), ready.label)
            XCTAssertEqual(tip(in: app).exists, meets, days)
            capture("usual-meal-hint-\(days)")
            guard meets else { continue }
            XCTAssertGreaterThanOrEqual(tip(in: app).frame.minY, ready.frame.maxY, "It lies under the row it is about")
            ready.tap()
            XCTAssertTrue(save.waitForExistence(timeout: 3), "Every food is filled in")
            XCTAssertFalse(tip(in: app).exists)
            app.buttons["Close"].firstMatch.tap()
            app.buttons["Discard"].firstMatch.tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 5))
            openMeal("lunch", in: app)
            XCTAssertTrue(ready.waitForExistence(timeout: 3))
            XCTAssertFalse(tip(in: app).exists, "Followed once, it does not come back")
        }
    }

    func testAFoodOfThreeDaysRunningIsOfferedAsAFavouriteAndFavouritesComeFirstTheNextTime() {
        var app = launch(lunches: "12")
        openMeal("lunch", in: app)
        openPicker(in: app)
        XCTAssertEqual(foods(in: app).count, 2)
        XCTAssertFalse(tip(in: app).exists, "Two days are one short")

        app = launch(lunches: "123")
        openMeal("lunch", in: app)
        openPicker(in: app)
        let order = foods(in: app)
        XCTAssertEqual(order.count, 2)
        XCTAssertTrue(tip(in: app).exists)
        capture("favourite-hint")
        app.buttons["tip-action"].tap()
        XCTAssertTrue(becomes(star(order[0], in: app), "selected == true"))
        XCTAssertTrue(tip(in: app).waitForNonExistence(timeout: 3))
        capture("favourite-hint-followed")

        // Now the other food is the only star. No row moves while the page is open.
        star(order[0], in: app).tap()
        star(order[1], in: app).tap()
        XCTAssertTrue(becomes(star(order[1], in: app), "selected == true"))
        XCTAssertEqual(foods(in: app), order)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.textFields["food-memory-search"].waitForNonExistence(timeout: 5))
        openPicker(in: app)
        XCTAssertEqual(foods(in: app), order.reversed())
        XCTAssertFalse(tip(in: app).exists)
        capture("favourite-first")
    }

    /// The condition is still met after a restart, so only the memory of this phone keeps the hint away.
    func testAClosedHintStaysAwayAfterARestartAndADayHasOnlyOne() {
        for byHand in [true, false] {
            let owner = UUID()
            for isFirstStart in [true, false] {
                let app = launch(lunches: "123", byHand ? ["-fitr-ui-test-built-by-hand"] : [], owner: owner)
                openMeal("lunch", in: app)
                XCTAssertTrue(app.buttons["usual-meal-0"].exists)
                XCTAssertEqual(tip(in: app).exists, byHand && isFirstStart)
                if byHand, isFirstStart {
                    closeAtItsEdge(tip(in: app))
                    XCTAssertTrue(tip(in: app).waitForNonExistence(timeout: 3))
                }
                openPicker(in: app)
                XCTAssertEqual(tip(in: app).exists, !byHand && isFirstStart, "The other hint of the day was the first one")
                if !byHand, isFirstStart {
                    closeAtItsEdge(tip(in: app))
                    XCTAssertTrue(tip(in: app).waitForNonExistence(timeout: 3))
                }
            }
        }
    }

    /// Both conditions are met. Whoever goes on to the food list has seen the first hint or never will today.
    func testOneVisitNeverShowsBothHints() {
        let app = launch(lunches: "123", ["-fitr-ui-test-built-by-hand"])
        openMeal("lunch", in: app)
        openPicker(in: app)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.textFields["food-memory-search"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["usual-meal-0"].exists)
        XCTAssertFalse(tip(in: app).exists)
    }

    /// At the largest text both hints lie further down: one below the fold, the other behind the keyboard.
    func testOnlyAHintThatCouldBeSeenTakesTheDay() {
        for (size, isSeen) in [("AccessibilityXXXL", false), ("L", true)] {
            for byHand in [true, false] {
                let owner = UUID(), mark = ["-fitr-ui-test-built-by-hand"]
                var app = launch(lunches: "123", (byHand ? mark : []) + [
                    "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)",
                ], owner: owner)
                openMeal("lunch", in: app)
                if !byHand { openPicker(in: app) }
                capture("first-hint-\(byHand ? "usual" : "favourite")-\(size)")
                sleep(3)
                app = launch(lunches: "123", byHand ? [] : mark, owner: owner)
                openMeal("lunch", in: app)
                if byHand { openPicker(in: app) }
                XCTAssertEqual(tip(in: app).exists, !isSeen, "\(byHand) \(size)")
            }
        }
    }

    func testBothHintsAreWholeInEveryLanguageAndAtTheLargestText() {
        for (language, size) in [("en", "L"), ("de", "L"), ("ro", "L"), ("th", "L"), ("de", "AccessibilityXXXL")] {
            for byHand in [true, false] {
                let app = launch(lunches: "123", (byHand ? ["-fitr-ui-test-built-by-hand"] : []) + [
                    "-apex.ui-test-language", language, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)",
                ])
                let name = "\(byHand ? "usual" : "favourite")-\(language)-\(size)", screen = app.windows.firstMatch.frame
                openMeal("lunch", in: app)
                capture("page-\(name)")
                if !byHand { openPicker(in: app); capture("picker-\(name)") }
                let close = app.buttons["tip-close"]
                if byHand {
                    XCTAssertTrue(scrollUntilVisible(close, in: app, attempts: 25), name)
                } else {
                    // The keyboard is up, so the finger stays above it.
                    let search = app.textFields["food-memory-search"]
                    for _ in 0..<12 where !close.exists || close.frame.maxY > search.frame.minY {
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.44))
                            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.3)))
                    }
                    XCTAssertLessThanOrEqual(close.frame.maxY, search.frame.minY, name)
                }
                capture("hint-\(name)")
                let frame = tip(in: app).frame
                XCTAssertTrue(screen.minX <= frame.minX && frame.maxX <= screen.maxX, "\(name) \(frame)")
                XCTAssertGreaterThanOrEqual(min(close.frame.width, close.frame.height), 43.9, name)
                if !byHand { XCTAssertGreaterThanOrEqual(app.buttons["tip-action"].frame.height, 43.9, name) }
            }
        }
    }
}
