import XCTest

/// Cooked once and eaten for days, by someone whose app is closed in between: six dinners of turkey and bean chili. And the simple plate,
/// which is the same in every kitchen.
@MainActor
final class MealPrepUITests: XCTestCase {
    private var owner = UUID().uuidString

    override func setUp() async throws { continueAfterFailure = false }

    /// The same person again, so many minutes after the first time.
    private func open(_ dinner: String = "TX136", minutes: Int = 0, language: String = "en", arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-next-card", "plan", "-fitr-ui-test-dinner", dinner, "-fitr-ui-test-owner", owner,
                                "-fitr-ui-test-cook-minutes", "\(minutes)", "-apex.ui-test-language", language] + arguments
        app.launch()
        return app
    }

    private func tap(_ names: String..., in app: XCUIApplication) {
        for name in names {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 12), name)
            XCTAssertTrue(scrollUntilVisible(button, in: app), name)
            XCTAssertTrue(becomes(button, "isHittable == true"), name)
            lift(button, in: app)
            button.tap()
        }
    }

    private func any(_ name: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }

    /// The plate of tonight's dinner.
    private func openPlate(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["meal-plan-next"].waitForExistence(timeout: 12))
        tap("meal-plan-next", in: app)
        XCTAssertTrue(app.scrollViews["meal-plan-week-page"].waitForExistence(timeout: 6))
        // The dinner is the next meal, so it is open from the start.
        tap("meal-plan-simpler", in: app)
        XCTAssertTrue(any("plate-title", in: app).waitForExistence(timeout: 12))
    }

    private func openPrep(in app: XCUIApplication) {
        openPlate(in: app)
        tap("plate-prep", in: app)
        XCTAssertTrue(any("prep-title", in: app).waitForExistence(timeout: 12))
        XCTAssertTrue(becomes(app.buttons["prep-cook"], "isEnabled == true"))
    }

    /// The numbers stand below the slider, from 2 to 7.
    private func slide(to count: Int, in app: XCUIApplication) {
        let slider = any("prep-slider", in: app), inset: CGFloat = 27
        XCTAssertTrue(slider.exists)
        let main = app.buttons["prep-cook"].frame, day = app.buttons["prep-day"].frame
        XCTAssertLessThanOrEqual(slider.frame.maxY, main.minY - 8, "The whole choice is in sight above the button")
        XCTAssertLessThan(day.width, main.width / 2, "One button leads on, the day is beside it")
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1))
            .withOffset(CGVector(dx: inset + (slider.frame.width - 2 * inset) * CGFloat(count - 2) / 5, dy: -22)).tap()
        XCTAssertTrue(becomes(slider, "value == %@", "\(count)"), "\(count)")
    }

    /// From the stove to the boxes. `minutes` later everything has called.
    private func cook(minutes: Int, language: String = "en", arguments: [String] = [], picture: String? = nil) -> XCUIApplication {
        var app = open(language: language, arguments: arguments)
        openPrep(in: app)
        if let picture { capture("\(picture)-choose") }
        tap("prep-cook", in: app)
        XCTAssertTrue(app.buttons["prep-cook-now"].waitForExistence(timeout: 20))
        if let picture { capture("\(picture)-pot") }
        tap("prep-cook-now", in: app)
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cook-start-'")).firstMatch.identifier, in: app)
        // iOS asks once whether it may call.
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if question.waitForExistence(timeout: 2) { question.buttons.allElementsBoundByIndex.last?.tap() }
        sleep(1)
        if picture == nil { guideLeavesTheCookingAlone(in: app) }
        app.terminate()

        app = open(minutes: minutes, language: language, arguments: arguments)
        openCooking(in: app)
        while cookCall(in: app).buttons["cook-yes"].waitForExistence(timeout: 3) { cookCall(in: app).buttons["cook-yes"].firstMatch.tap() }
        app.buttons["cook-tile-end"].tap()
        tap("cook-fill", in: app)
        XCTAssertTrue(any("prep-fill-title", in: app).waitForExistence(timeout: 8))
        return app
    }

    private func says(_ name: String, _ words: String, in app: XCUIApplication) -> Bool {
        any(name, in: app).waitForExistence(timeout: 8) && becomes(any(name, in: app), "label CONTAINS %@", words)
    }

    func testSixDinnersAreChosenCookedPutAwayAndEatenAndTheCountStaysRight() {
        var app = open()
        openPrep(in: app)
        XCTAssertTrue(says("prep-title", "chili", in: app), "The dish of the plate it was opened from")
        slide(to: 4, in: app)
        slide(to: 6, in: app)
        XCTAssertTrue(says("prep-places", "3 go in the fridge, 3 in the freezer", in: app), any("prep-places", in: app).label)
        capture("prep-choose")
        app.terminate()

        app = cook(minutes: 240)
        capture("prep-fill")
        let each = any("prep-in-each", in: app).label
        let weight = app.textFields["prep-weight"]
        weight.tap()
        weight.typeText("3000")
        capture("prep-weighing")
        app.buttons["prep-weighed"].tap()
        XCTAssertTrue(becomes(any("prep-in-each", in: app), "label != %@", each), "What each box gets comes from the scale")
        tap("prep-away", in: app)
        XCTAssertTrue(any("prep-fill-title", in: app).waitForNonExistence(timeout: 6))

        XCTAssertTrue(says("boxes-left", "6", in: app))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'box-mark-'")).count, 6)
        XCTAssertTrue(scrollUntilVisible(app.buttons["boxes-eat"], in: app))
        capture("prep-card")
        tap("boxes-eat", in: app)
        XCTAssertTrue(says("boxes-logged", "protein", in: app))
        XCTAssertTrue(says("boxes-left", "5", in: app))
        capture("prep-eaten")
        tap("boxes-undo", in: app)
        XCTAssertTrue(says("boxes-left", "6", in: app))
        tap("boxes-eat", in: app)
        XCTAssertTrue(says("boxes-left", "5", in: app))
        app.terminate()

        app = open(minutes: 241)
        XCTAssertTrue(says("boxes-left", "5", in: app), "Closing the app changes nothing")
        XCTAssertTrue(says("box-mark-me-1", "already eaten", in: app))
        XCTAssertTrue(says("box-mark-me-6", "in the freezer", in: app), "Every mark says its day and its place")
    }

    func testTomorrowsBoxGoesIntoTheFridgeAndTheSameDishIsCookedAgain() {
        var app = open(arguments: ["-fitr-ui-test-boxes", "2"])
        XCTAssertTrue(says("boxes-left", "4", in: app))
        capture("prep-tonight")
        tap("boxes-moved", in: app)
        XCTAssertTrue(app.buttons["boxes-moved"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(says("box-mark-me-4", "in the fridge", in: app))
        app.terminate()

        owner = UUID().uuidString
        app = open(arguments: ["-fitr-ui-test-boxes", "5"])
        XCTAssertTrue(says("boxes-left", "1", in: app))
        XCTAssertTrue(app.buttons["boxes-same"].waitForExistence(timeout: 8))
        capture("prep-again")
        tap("boxes-same", in: app)
        XCTAssertTrue(app.buttons["prep-cook-now"].waitForExistence(timeout: 20), "One tap, and the pot stands on its day")
        capture("prep-same")
    }

    func testTheSimplePlateIsTheSameInThreeKitchens() {
        let app = open("PU072")
        openPlate(in: app)
        tap("plate-switch-simple", in: app)
        XCTAssertTrue(app.buttons["plate-simple-parts"].waitForExistence(timeout: 12))
        let name = any("plate-title", in: app).label
        capture("simple-first")
        tap("plate-simple-parts", in: app)
        XCTAssertTrue(app.buttons["simple-potato"].waitForExistence(timeout: 12))
        capture("simple-parts")
        tap("simple-potato", "simple-use", in: app)
        XCTAssertTrue(becomes(any("plate-title", in: app), "label != %@", name), "Another side has another name")
        let mine = any("plate-title", in: app).label
        for (region, kitchen) in [("asian", "thai"), ("european", "mediterranean"), ("latin-american", "mexican")] {
            tap("plate-region-\(region)", "plate-kitchen-\(kitchen)", in: app)
            XCTAssertTrue(becomes(app.buttons["plate-kitchen-\(kitchen)"].firstMatch, "isSelected == true"), kitchen)
            XCTAssertTrue(scrollUpUntilVisible(app.buttons["plate-switch-simple"], in: app), kitchen)
            XCTAssertTrue(becomes(any("plate-title", in: app), "label == %@", mine), kitchen)
            capture("simple-\(kitchen)")
        }
        tap("plate-take", in: app)
        XCTAssertTrue(says("meal-plan-meal-\(calendarKey(offset: 0))-dinner", mine, in: app), "It is tonight's dinner now")
    }

    /// Every page in English and German, with ordinary and the largest text.
    /// A finger that rests before it moves is what the app takes back on a scroll. A slider in a sheet has to follow it all the same.
    func testBothSlidersFollowAFingerThatRestedFirst() {
        let app = open("PU072")
        openPlate(in: app)
        let simple = any("plate-slider", in: app)
        XCTAssertTrue(scrollUntilVisible(simple, in: app))
        lift(simple, in: app)
        for rest in [0.05, 0.4] {
            drag(simple, from: 1, to: 0, rest: rest)
            XCTAssertTrue(becomes(simple, "value BEGINSWITH 'Almost none'"), "\(rest)")
            drag(simple, from: 0, to: 1, rest: rest)
            XCTAssertTrue(becomes(simple, "value BEGINSWITH 'I like cooking'"), "\(rest)")
        }
        tap("plate-prep", in: app)
        let boxes = any("prep-slider", in: app)
        XCTAssertTrue(boxes.waitForExistence(timeout: 12))
        for rest in [0.05, 0.4] {
            drag(boxes, from: 1, to: 0.2, rest: rest)
            XCTAssertTrue(becomes(boxes, "value == '3'"), "\(rest)")
            drag(boxes, from: 0.2, to: 0.6, rest: rest)
            XCTAssertTrue(becomes(boxes, "value == '5'"), "\(rest)")
        }
    }

    /// Both sliders are built alike: the middle of the first and the last stop is 27 points from the sides, and the rail stands above the names.
    private func drag(_ slider: XCUIElement, from: CGFloat, to: CGFloat, rest: TimeInterval) {
        func place(_ at: CGFloat) -> XCUICoordinate {
            slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1)).withOffset(CGVector(dx: 27 + (slider.frame.width - 54) * at, dy: -67))
        }
        place(from).press(forDuration: rest, thenDragTo: place(to), withVelocity: 300, thenHoldForDuration: 0.1)
    }

    func testPicturesOfMealPrep() {
        for (language, size) in [("en", "L"), ("de", "L"), ("en", "AccessibilityXXXL"), ("de", "AccessibilityXXXL")] {
            owner = UUID().uuidString
            let name = "prep-\(language)-\(size == "L" ? "text" : "largest")", text = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
            var app = open("PU072", language: language, arguments: text)
            openPlate(in: app)
            tap("plate-switch-simple", in: app)
            XCTAssertTrue(app.buttons["plate-simple-parts"].waitForExistence(timeout: 12))
            sleep(1)
            capture("\(name)-simple")
            tap("plate-simple-parts", in: app)
            XCTAssertTrue(app.buttons["simple-potato"].waitForExistence(timeout: 12))
            sleep(1)
            capture("\(name)-simple-parts")
            app.terminate()

            owner = UUID().uuidString
            app = cook(minutes: 240, language: language, arguments: text, picture: name)
            sleep(1)
            capture("\(name)-fill")
            XCTAssertTrue(scrollUntilVisible(any("box-clock", in: app), in: app))
            capture("\(name)-fill-end")
            tap("prep-away", in: app)
            XCTAssertTrue(scrollUntilVisible(any("boxes-left", in: app), in: app))
            capture("\(name)-card")
            tap("boxes-eat", in: app)
            XCTAssertTrue(any("boxes-logged", in: app).waitForExistence(timeout: 8))
            sleep(1)
            capture("\(name)-eaten")
            XCTAssertTrue(scrollUntilVisible(app.buttons["meal-plan-next"], in: app))
            capture("\(name)-home")
            app.terminate()

            // Cooked two days ago, tomorrow's box is still frozen. Five days ago, the last one is left.
            for (days, question) in [(2, "boxes-moved"), (5, "boxes-same")] {
                owner = UUID().uuidString
                app = open(language: language, arguments: text + ["-fitr-ui-test-boxes", "\(days)"])
                XCTAssertTrue(app.buttons[question].waitForExistence(timeout: 12), question)
                XCTAssertTrue(scrollUntilVisible(app.buttons[question], in: app))
                capture("\(name)-\(question)")
                app.terminate()
            }
        }
    }
}
