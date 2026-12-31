import XCTest

/// The first look at the own plan, and what may open by itself.
@MainActor
final class FirstDayUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    // MARK: One thing at a time

    /// A join link is tapped while the person is in the app.
    private func openJoinLink(in app: XCUIApplication) {
        // Not `app.open`, which starts the app again.
        XCUIDevice.shared.system.open(URL(string: "apex://join/ABC234")!)
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        // iOS asks only the first time on a phone. A longer wait for nothing would miss the six seconds of a moment.
        let patience: TimeInterval = 3
        if ask.waitForExistence(timeout: patience) { ask.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
    }

    private func joinSheet(in app: XCUIApplication) -> XCUIElement { app.buttons["train-together-join-confirm"] }

    private func assertNothingOpens(_ app: XCUIApplication, over place: String) {
        XCTAssertFalse(joinSheet(in: app).waitForExistence(timeout: 2.5), "a sheet opened over \(place)")
    }

    private func assertJoinSheetOpens(_ app: XCUIApplication, after place: String) {
        XCTAssertTrue(joinSheet(in: app).waitForExistence(timeout: 6), "no sheet after \(place)")
        XCTAssertEqual(app.textFields["train-together-code"].value as? String, "ABC234")
        // One look can miss the button while its words change. A sheet that closed does not come back.
        _ = joinSheet(in: app).waitForNonExistence(timeout: 2)
        XCTAssertTrue(joinSheet(in: app).waitForExistence(timeout: 2), "the sheet stays while it joins")
    }

    func testAJoinLinkWaitsForTheEndOfAWorkout() {
        let app = configuredApp()
        app.launch()
        openSimpleHome(app)
        // Started by hand: the player of the `-fitr-ui-test-player` fixture can never close.
        let tile = app.buttons["simple-training-metric"]
        XCTAssertTrue(scrollUntilVisible(tile, in: app))
        tapClearOfDock(tile)
        let start = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'simple-training-start-'")).firstMatch
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        start.tap()
        let phase = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'workout-phase-'")).firstMatch
        XCTAssertTrue(phase.waitForExistence(timeout: 8))
        openJoinLink(in: app)
        assertNothingOpens(app, over: "a workout")
        capture("join-link-in-a-workout")
        app.buttons["Exit"].firstMatch.tap()
        let leave = app.buttons["Leave workout"]
        if leave.waitForExistence(timeout: 3) { leave.tap() }
        XCTAssertTrue(phase.waitForNonExistence(timeout: 5))
        assertJoinSheetOpens(app, after: "the workout")
        capture("join-link-after-the-workout")
    }

    func testAJoinLinkWaitsForAnOpenMealAndKeepsItsFood() {
        let app = configuredApp()
        app.launch()
        openMeal("lunch", in: app)
        app.buttons["meal-food-picker-open"].tap()
        let search = app.textFields["food-memory-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        if !becomes(search, "hasKeyboardFocus == true") { search.tap() }
        search.typeText("oats")
        app.buttons["Quick add Swiss rolled oats"].tap()
        app.buttons["Done"].firstMatch.tap()
        openJoinLink(in: app)
        assertNothingOpens(app, over: "a meal")
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save changes & close'")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 4), "the food is still in the open meal")
        capture("join-link-in-a-meal")
        save.tap()
        assertJoinSheetOpens(app, after: "the meal")
    }

    func testAJoinLinkWaitsForASmallCardAndForAKeyboard() {
        let app = configuredApp()
        app.launch()
        openSimpleHome(app)
        let training = app.buttons["simple-training-metric"]
        XCTAssertTrue(scrollUntilVisible(training, in: app))
        tapClearOfDock(training)
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        openJoinLink(in: app)
        assertNothingOpens(app, over: "a small card")
        capture("join-link-over-a-small-card")
        close.tap()
        assertJoinSheetOpens(app, after: "the small card")
        app.terminate()

        // The weight is typed on the page itself, with nothing presented.
        app.launch()
        openSimpleHome(app)
        let morning = app.buttons["morning-check-summary"]
        XCTAssertTrue(scrollUntilVisible(morning, in: app))
        tapClearOfDock(morning)
        let weight = app.textFields["morning-weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 4))
        weight.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        openJoinLink(in: app)
        assertNothingOpens(app, over: "a keyboard on the page")
        app.buttons["morning-keyboard-dismiss"].tap()
        assertJoinSheetOpens(app, after: "the keyboard")
        app.terminate()

        app.launchArguments.append("-apex-ui-test-open-water")
        app.launch()
        openSimpleHome(app)
        let water = app.textFields["hydration-custom-ml"]
        XCTAssertTrue(water.waitForExistence(timeout: 6))
        water.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        openJoinLink(in: app)
        assertNothingOpens(app, over: "the water keyboard")
        app.buttons["hydration-keyboard-dismiss"].tap()
        assertNothingOpens(app, over: "the water page")
        app.buttons["hydration-done"].firstMatch.tap()
        assertJoinSheetOpens(app, after: "the water page")
    }

    func testAJoinLinkWaitsForTheEndOfARun() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-run")
        app.launch()
        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 10))
        openJoinLink(in: app)
        assertNothingOpens(app, over: "the page behind a run")
        openOrbit(in: app)
        let location = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if location.waitForExistence(timeout: 3) { location.buttons.element(boundBy: 1).tap() }
        let run = app.buttons["Free run"].firstMatch
        scrollPastMap(to: run, in: app)
        tapClearOfDock(run)
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        assertNothingOpens(app, over: "the run page")
        capture("join-link-in-a-run")
        close.tap()
        let discard = app.buttons["Discard run"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4), "the run is still going")
        discard.tap()
        assertJoinSheetOpens(app, after: "the run")
    }

    func testAJoinLinkWaitsForTheMomentOfTheDay() {
        var app = openNextCard("evening")
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(app.buttons["next-card-undo"].waitForExistence(timeout: 4))
        openJoinLink(in: app)
        let moment = app.descendants(matching: .any)["celebration"].firstMatch
        XCTAssertTrue(moment.waitForExistence(timeout: 12), "the day's moment came first")
        capture("join-link-in-the-day-moment")
        while moment.exists {
            let opened = joinSheet(in: app).exists
            XCTAssertFalse(opened && moment.exists, "a sheet opened over the day's moment")
        }
        assertJoinSheetOpens(app, after: "the day's moment")
        app.terminate()

        // In Advanced no card plays it, and the link still opens.
        app = openNextCard("evening")
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(app.buttons["next-card-undo"].waitForExistence(timeout: 4))
        app.buttons["ADVANCED"].tap()
        openJoinLink(in: app)
        XCTAssertTrue(joinSheet(in: app).waitForExistence(timeout: 15), "a moment nobody can see blocks nothing")
    }

    func testAReminderComesBeforeAJoinLinkAndNeverWithIt() {
        let app = configuredApp()
        app.launchArguments += [
            "-fitr-ui-test-reminders", "-fitr-ui-test-visit", "breakfast", "-fitr-ui-test-join-code", "ABC234",
            "-fitr-ui-test-health-question",
        ]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["meal-composer-name"].firstMatch.waitForExistence(timeout: 12))
        assertNothingOpens(app, over: "the meal of a reminder")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture("reminder-first")
        app.buttons["Close"].firstMatch.tap()
        assertJoinSheetOpens(app, after: "the meal of a reminder")
        XCTAssertFalse(app.alerts.firstMatch.exists, "the Health question waits for the sheet")
        capture("join-sheet-second")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["Link Apple Health"].waitForExistence(timeout: 6))
        capture("health-question-third")
        app.alerts.buttons["Not this session"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 4))
        XCTAssertFalse(joinSheet(in: app).waitForExistence(timeout: 2), "an answered code does not come back")
    }

    // MARK: The first look at the plan

    /// Opens the page after the questions for one of the five persons.
    private func openReveal(_ person: String, language: String = "en", size: String = "L") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-apex-preview", "consent", "-apex-ui-test-first-run", "-fitr-ui-test-reveal", person,
            "-apex.ui-test-language", language, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size,
            "-AppleLanguages", "(en)",
        ]
        app.launchEnvironment["APEX_UI_TESTING"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["reveal-title"].waitForExistence(timeout: 12), person)
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    func testEveryPersonSeesOnlyWhatTheirPlanHolds() {
        let titles = [
            "plan": "Your plan is ready", "cautious": "Your plan is ready", "clearance": "Your plan waits for your clinician.",
            "skipped": "Your targets are ready", "blocked": "Your plan is ready",
        ]
        for (person, title) in titles {
            let app = openReveal(person)
            XCTAssertEqual(app.staticTexts["reveal-title"].label, title, person)
            XCTAssertEqual(element("reveal-week", in: app).exists, person != "skipped", person)
            XCTAssertEqual(element("reveal-fewer-sessions", in: app).exists, person == "cautious", person)
            let note = element("reveal-clinician", in: app)
            XCTAssertEqual(note.exists, person == "clearance", person)
            if note.exists { XCTAssertLessThan(note.frame.maxY, element("reveal-week", in: app).frame.minY) }
            let kcal = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'kcal'")).firstMatch
            XCTAssertEqual(kcal.exists, person != "blocked", person)
            let water = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'More water on training days, up to'")).firstMatch
            XCTAssertEqual(water.exists, person != "skipped", person)
            app.terminate()
        }
    }

    /// Photographs every page of every version, and proves that the button is reached and no line is cut at the side.
    private func photograph(_ language: String, _ size: String) {
        for person in ["plan", "cautious", "clearance", "skipped", "blocked"] {
            let app = openReveal(person, language: language, size: size)
            sleep(1)
            let width = app.frame.width, name = "reveal-\(person)-\(language)-\(size)"
            capture("\(name)-1")
            for page in 2...7 {
                for text in app.staticTexts.allElementsBoundByIndex where text.exists && text.frame.width > 0 {
                    XCTAssertGreaterThanOrEqual(text.frame.minX, 0, text.label)
                    XCTAssertLessThanOrEqual(text.frame.maxX, width + 1, text.label)
                }
                let last = person == "skipped" ? element("reveal-avatar", in: app) : app.buttons["reveal-plan-guide"]
                let next = app.buttons["reveal-continue"]
                if last.exists, last.frame.maxY <= next.frame.minY { break }
                app.swipeUp()
                capture("\(name)-\(page)")
            }
            let next = app.buttons["reveal-continue"]
            XCTAssertTrue(next.isHittable, name)
            XCTAssertGreaterThanOrEqual(next.frame.height, 44)
            app.terminate()
        }
    }

    func testTheFivePlansInEnglish() { photograph("en", "L") }
    func testTheFivePlansInGerman() { photograph("de", "L") }
    func testTheFivePlansAtTheLargestText() { photograph("en", "AccessibilityXXXL") }

    func testThePlanGuideOpensFromTheRevealAndComesBackToIt() {
        let app = openReveal("plan")
        let guide = app.buttons["reveal-plan-guide"]
        XCTAssertTrue(scrollUntilVisible(guide, in: app, attempts: 8))
        XCTAssertGreaterThanOrEqual(guide.frame.height, 44)
        guide.tap()
        let close = app.buttons["plan-briefing-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        capture("reveal-plan-guide")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reveal-continue"].isHittable)
        app.buttons["reveal-continue"].tap()
        XCTAssertTrue(app.buttons["consent-finish"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Apple Health"].exists)
        XCTAssertFalse(app.staticTexts["Evening reminder"].exists)
        capture("health-page")
    }

    func testAnEnergyChoiceInTheGuideReachesThePage() {
        let app = openReveal("plan")
        let kcal = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'kcal'")).firstMatch
        XCTAssertTrue(kcal.waitForExistence(timeout: 4))
        let before = kcal.label
        let guide = app.buttons["reveal-plan-guide"]
        XCTAssertTrue(scrollUntilVisible(guide, in: app, attempts: 8))
        guide.tap()
        let close = app.buttons["plan-briefing-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let others = app.buttons.matching(NSPredicate(format: "label CONTAINS '%' AND NOT label CONTAINS 'SELECTED'"))
        guard let other = others.allElementsBoundByIndex.last else { return XCTFail("The guide offers no other energy choice") }
        XCTAssertTrue(scrollUntilVisible(other, in: app, attempts: 6))
        other.tap()
        XCTAssertTrue(becomes(others.element(boundBy: 0), "exists == true"))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(becomes(kcal, "label != '\(before)'"), "The page keeps \(before)")
        capture("reveal-after-energy-choice")
    }

    func testWhoeverQuitsOnTheRevealSeesItOnceMoreInTheApp() {
        openReveal("plan").terminate()
        let app = configuredApp()
        // The account the first run of the fixture makes.
        app.launchArguments += ["-apex-ui-test-installed-plan", "-fitr-ui-test-owner", "7d3e70bf-c420-4b66-90ae-5a103465f1c1"]
        app.launch()
        XCTAssertTrue(app.staticTexts["reveal-title"].waitForExistence(timeout: 12))
        capture("reveal-in-the-portal")
        app.buttons["reveal-continue"].tap()
        XCTAssertTrue(app.staticTexts["reveal-title"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["reveal-title"].waitForExistence(timeout: 3), "it comes once")
    }

    // MARK: The first page of the questions

    func testContinueSaysWhatIsMissingAndGoesThere() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-apex-preview", "induction", "-apex-ui-test-first-run", "-apex.ui-test-language", "en", "-AppleLanguages", "(en)",
        ]
        app.launchEnvironment["APEX_UI_TESTING"] = "1"
        app.launch()
        let next = app.buttons["induction-next"], privacy = app.buttons["induction-privacy-consent"]
        XCTAssertTrue(app.buttons["induction-terms-consent"].waitForExistence(timeout: 10))
        app.buttons["induction-terms-consent"].tap()
        XCTAssertTrue(next.isEnabled)
        next.tap()
        XCTAssertTrue(element("induction-required-answer", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Tick both boxes to continue."].exists)
        XCTAssertTrue(becomes(privacy, "hittable == true"))
        XCTAssertLessThan(privacy.frame.midY, next.frame.minY)
        capture("setup-says-what-is-missing")
        privacy.tap()
        XCTAssertTrue(element("induction-required-answer", in: app).waitForNonExistence(timeout: 3))
        next.tap()
        XCTAssertTrue(app.buttons["induction-baseline-sex-female"].waitForExistence(timeout: 4))
    }
}
