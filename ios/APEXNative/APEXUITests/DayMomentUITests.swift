import XCTest

/// The day that is complete, the first day, and the hints that help on the day they are needed.
@MainActor
final class DayMomentUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func moment(in app: XCUIApplication) -> XCUIElement { element("celebration", in: app) }
    private func tip(in app: XCUIApplication) -> XCUIElement { element("tip", in: app) }

    /// The words of the hint, whichever way iOS joins them.
    private func tip(says words: String, in app: XCUIApplication) -> Bool {
        tip(in: app).descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists
    }

    // MARK: - The day is complete

    func testTheLastStepOfTheDayPlaysItsCountOnceAndNotAgain() {
        let app = openNextCard("evening")
        XCTAssertTrue(nextCardSays("2 supplements", in: app))
        app.buttons["next-card-yes"].tap()
        let undo = app.buttons["next-card-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertFalse(moment(in: app).exists, "Undo keeps its six seconds first")
        undo.tap()
        XCTAssertTrue(nextCardSays("2 supplements", in: app))
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 12), "It never played before that Undo")
        XCTAssertTrue(becomes(moment(in: app), "label CONTAINS %@", "5 of 5"), moment(in: app).label)
        sleep(1)
        capture("day-moment")
        XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 12))
        XCTAssertTrue(nextCardSays("Everything essential is logged", in: app))
        XCTAssertTrue(app.buttons["View progress"].exists)
        capture("day-done")

        // A supplement is taken back in the list, and the day completed a second time.
        let first = openSupplements(app)
        XCTAssertTrue(first.isSelected)
        first.tap()
        XCTAssertTrue(becomes(first, "selected == false"))
        capture("day-supplement-open")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(nextCardSays("Taurine", in: app), "The card asks for it again")
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertTrue(undo.waitForNonExistence(timeout: 12))
        XCTAssertFalse(moment(in: app).waitForExistence(timeout: 3), "Once a day")
        XCTAssertTrue(nextCardSays("Everything essential is logged", in: app))
    }

    /// The row under the card stays where it is while the card changes its face, so a tap on its way there lands.
    func testNothingUnderTheCardMovesWhenTheMomentAppears() {
        for (language, size) in [("en", "L"), ("ro", "XXXL"), ("de", "AccessibilityXXXL")] {
            let app = openNextCard("evening", language: language,
                                   arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"])
            let yes = app.buttons["next-card-yes"], below = app.buttons["morning-check-summary"]
            XCTAssertTrue(scrollUntilVisible(yes, in: app, attempts: 12))
            yes.tap()
            XCTAssertTrue(app.buttons["next-card-undo"].waitForExistence(timeout: 4))
            sleep(1)
            XCTAssertFalse(element("next-card-words", in: app).exists, "The last face only keeps its room, VoiceOver does not meet it")
            capture("still-receipt-\(language)-\(size)")
            let receipt = below.frame.minY
            XCTAssertTrue(moment(in: app).waitForExistence(timeout: 14))
            sleep(1)
            capture("still-moment-\(language)-\(size)")
            XCTAssertEqual(below.frame.minY, receipt, accuracy: 1, "\(language) \(size)")
            XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 12))
            sleep(1)
            capture("still-done-\(language)-\(size)")
            XCTAssertEqual(below.frame.minY, receipt, accuracy: 1, "\(language) \(size)")
        }
    }

    func testTheMomentWaitsForTheWaterPageToClose() {
        let app = openNextCard("water")
        app.buttons["next-card-change"].tap()
        let field = app.textFields["hydration-custom-ml"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("2000")
        app.buttons["hydration-custom-add"].tap()
        capture("water-tick")
        XCTAssertFalse(moment(in: app).waitForExistence(timeout: 4), "The page lies over the card")
        capture("water-saved")
        app.buttons["hydration-done"].tap()
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 6))
        capture("water-day-moment")
    }

    func testTheMomentWaitsUnderTheSupplementCard() {
        let app = openNextCard("evening")
        app.buttons["next-card-change"].tap()
        for name in ["Taurine", "Fish oil"] { supplement(name, in: app).tap() }
        XCTAssertTrue(becomes(supplement("Fish oil", in: app), "selected == true"))
        capture("supplements-ticked")
        XCTAssertFalse(moment(in: app).waitForExistence(timeout: 4), "The small card lies over the page")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 6))
    }

    func testASupplementTakenAwayIsNoSuccess() {
        let app = openNextCard("supplements")
        app.buttons["next-card-change"].tap()
        let first = supplement("Taurine", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertFalse(first.isSelected)
        first.tap()
        XCTAssertTrue(becomes(first, "selected == true"))
        first.tap()
        XCTAssertTrue(becomes(first, "selected == false"))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(nextCardSays("2 supplements", in: app))
        XCTAssertFalse(moment(in: app).exists)
    }

    func testTheDayMomentAndTheHintsFitLargeTextAndLongLanguages() {
        for (language, size) in [("de", "L"), ("ro", "XXXL"), ("de", "AccessibilityXXXL")] {
            let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
            var app = openNextCard("joined", language: language, arguments: large)
            capture("joined-\(language)-\(size)")
            XCTAssertTrue(scrollUntilVisible(app.buttons["next-card-yes"], in: app, attempts: 12))

            app = openNextCard("evening", language: language, arguments: large)
            XCTAssertTrue(scrollUntilVisible(app.buttons["next-card-yes"], in: app, attempts: 12))
            app.buttons["next-card-yes"].tap()
            XCTAssertTrue(moment(in: app).waitForExistence(timeout: 14), "\(language) \(size)")
            sleep(2)
            capture("day-moment-\(language)-\(size)")
            XCTAssertGreaterThanOrEqual(moment(in: app).frame.minX, 0)
            XCTAssertLessThanOrEqual(moment(in: app).frame.maxX, app.frame.maxX)

            app = openNextCard("usual", language: language, arguments: large + ["-fitr-ui-test-hints", "meal-time"])
            checkTip(in: app, "hint-meal-time-\(language)-\(size)")
            app = openNextCard("usual", language: language,
                               arguments: large + ["-fitr-ui-test-hints", "reminder", "-fitr-ui-test-never-asked"])
            checkTip(in: app, "hint-reminder-\(language)-\(size)")
            app = openNextCard("water", language: language, arguments: large + ["-fitr-ui-test-hints", "water"])
            XCTAssertTrue(scrollUntilVisible(app.buttons["next-card-change"], in: app, attempts: 12))
            app.buttons["next-card-change"].tap()
            XCTAssertTrue(app.buttons["hydration-done"].waitForExistence(timeout: 6))
            checkTip(in: app, "hint-water-\(language)-\(size)")
        }
    }

    private func checkTip(in app: XCUIApplication, _ name: String) {
        capture(name)
        for id in ["tip-action", "tip-close"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 4), "\(name) \(id)")
            XCTAssertTrue(scrollUntilVisible(button, in: app, attempts: 12), "\(name) \(id)")
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.9, "\(name) \(id)")
            XCTAssertGreaterThanOrEqual(button.frame.minX, 0, "\(name) \(id)")
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, "\(name) \(id)")
        }
        capture("\(name)-buttons")
    }

    // MARK: - The first day

    func testTheFirstCardSaysWelcomeAndTakesOneTap() {
        var app = openNextCard("joined")
        XCTAssertTrue(nextCardSays("Welcome, Sam. Start with this.", in: app))
        XCTAssertTrue(nextCardSays("0.00 of", in: app), "Water goes before the workout that is due")
        capture("joined")
        app.buttons["next-card-yes"].tap()
        let undo = app.buttons["next-card-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertTrue(undo.waitForNonExistence(timeout: 12))
        XCTAssertTrue(becomes(element("next-card-words", in: app), "NOT (label CONTAINS %@)", "Welcome"))
        capture("joined-after")

        app = openNextCard("joined", arguments: ["-fitr-ui-test-no-name"])
        XCTAssertTrue(nextCardSays("Welcome. Start with this.", in: app))
        XCTAssertFalse(openNextCard("first").staticTexts["Welcome, Sam. Start with this."].exists, "Not on a later day")
    }

    // MARK: - Three hints

    func testAnAmountTypedOnThreeDaysBecomesAButton() {
        var app = openNextCard("water", arguments: ["-fitr-ui-test-hints", "water-short"])
        app.buttons["next-card-change"].tap()
        XCTAssertTrue(app.buttons["hydration-done"].waitForExistence(timeout: 6))
        XCTAssertFalse(tip(in: app).exists, "A day short")

        app = openNextCard("water", arguments: ["-fitr-ui-test-hints", "water"])
        app.buttons["next-card-change"].tap()
        XCTAssertTrue(app.buttons["hydration-done"].waitForExistence(timeout: 6))
        XCTAssertTrue(tip(says: "You often drink 330\u{00A0}mL.", in: app))
        capture("hint-water")
        let button = app.buttons["Add 330 millilitres of Glass"]
        XCTAssertFalse(button.exists)
        app.buttons["tip-action"].tap()
        XCTAssertTrue(tip(in: app).waitForNonExistence(timeout: 4))
        XCTAssertTrue(button.waitForExistence(timeout: 4))
        XCTAssertTrue(becomes(button, "isHittable == true"), "The row moves to the new button")
        capture("hint-water-followed")
        button.tap()
        XCTAssertTrue(app.staticTexts["1.58"].waitForExistence(timeout: 4), "One tap instead of typing")
    }

    func testABreakfastThatIsAlwaysLateIsMovedWithOneTap() {
        var app = openNextCard("usual", arguments: ["-fitr-ui-test-hints", "meal-time-short"])
        XCTAssertFalse(tip(in: app).waitForExistence(timeout: 2), "A day short")

        app = openNextCard("usual", arguments: ["-fitr-ui-test-hints", "meal-time"])
        XCTAssertTrue(tip(says: "You eat breakfast around 08:30. It is planned for 07:00.", in: app))
        capture("hint-meal-time")

        // A page over the card changes nothing under it, not even after a look at another app.
        app.buttons["next-card-change"].tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 6))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertFalse(app.buttons["tip-action"].exists && app.buttons["tip-action"].isHittable)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(becomes(app.buttons["tip-action"], "isHittable == true"))

        app.buttons["tip-action"].tap()
        XCTAssertTrue(tip(in: app).waitForNonExistence(timeout: 4))
        capture("hint-meal-time-followed")
        XCTAssertTrue(scrollUntilVisible(element("meal-dayline-breakfast", in: app), in: app))
        XCTAssertTrue(app.staticTexts["08:30"].waitForExistence(timeout: 4), "The day line has breakfast there too")
        XCTAssertFalse(app.staticTexts["07:00"].exists)
        capture("hint-meal-time-dayline")
    }

    func testABreakfastAtItsTimeOffersAReminderAndIOSAsksAfterTheTap() {
        var app = openNextCard("usual", arguments: ["-fitr-ui-test-hints", "reminder-short", "-fitr-ui-test-never-asked"])
        XCTAssertFalse(tip(in: app).waitForExistence(timeout: 2), "A day short")

        app = openNextCard("usual", arguments: ["-fitr-ui-test-hints", "reminder", "-fitr-ui-test-never-asked"])
        XCTAssertTrue(tip(says: "A reminder at 07:00 lets you log breakfast from the lock screen.", in: app))
        capture("hint-reminder")
        app.buttons["tip-action"].tap()
        // This phone may have answered in an earlier test.
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if question.waitForExistence(timeout: 5) { question.buttons["Allow"].tap() }
        XCTAssertTrue(tip(in: app).waitForNonExistence(timeout: 6))
        app.buttons["portal.settings"].tap()
        let reminders = app.switches["Meal and supplement reminders"]
        XCTAssertTrue(scrollUntilVisible(reminders, in: app))
        XCTAssertTrue(becomes(reminders, "value == '1'"))
    }

    func testAReminderHintLeavesOnceRemindersAreSwitchedOnInSettings() {
        let app = openNextCard("usual", arguments: ["-fitr-ui-test-hints", "reminder", "-fitr-ui-test-never-asked"])
        XCTAssertTrue(tip(says: "A reminder at 07:00", in: app))
        app.buttons["portal.settings"].tap()
        let reminders = app.switches["Meal and supplement reminders"]
        XCTAssertTrue(scrollUntilVisible(reminders, in: app))
        reminders.tap()
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if question.waitForExistence(timeout: 5) { question.buttons["Allow"].tap() }
        XCTAssertTrue(becomes(reminders, "value == '1'"))
        tapBack(in: app)
        XCTAssertTrue(becomes(app.buttons["portal.settings"], "isHittable == true"))
        XCTAssertTrue(tip(in: app).waitForNonExistence(timeout: 4), "What it offers is done")
    }

    func testOnlyOneHintADayAndAClosedOneStaysAway() {
        let arguments = ["-fitr-ui-test-hints", "water+meal-time", "-fitr-ui-test-owner", UUID().uuidString]
        var app = openNextCard("usual", arguments: arguments)
        XCTAssertTrue(tip(says: "You eat breakfast around 08:30.", in: app))
        app.buttons["tip-close"].tap()
        XCTAssertTrue(tip(in: app).waitForNonExistence(timeout: 4))
        app = openNextCard("usual", arguments: arguments)
        XCTAssertFalse(tip(in: app).waitForExistence(timeout: 2), "Closed it stays away after a restart")
        openWater(app)
        XCTAssertFalse(tip(in: app).exists, "The day had its hint")
    }

    // MARK: - Helpers

    private func openWater(_ app: XCUIApplication) {
        let water = app.buttons["simple-water-metric"]
        XCTAssertTrue(scrollUntilVisible(water, in: app))
        tapClearOfDock(water)
        XCTAssertTrue(app.buttons["hydration-done"].waitForExistence(timeout: 6))
    }

    private func supplement(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// The list of the day from its own tile, and the first supplement in it.
    private func openSupplements(_ app: XCUIApplication) -> XCUIElement {
        let tile = app.buttons["simple-supplements-metric"]
        XCTAssertTrue(scrollUntilVisible(tile, in: app))
        tapClearOfDock(tile)
        let first = supplement("Taurine", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        return first
    }
}
