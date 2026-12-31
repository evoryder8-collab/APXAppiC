import XCTest

/// One dinner cooked to its end by someone whose app is closed in between. Chicken from the grill with slaw and potatoes: 1 goes into the
/// fridge for 20 minutes and then calls for 6, 4 goes into the oven for 30, 6 is turned after 12 and cut open after 25.
@MainActor
final class CookAlongUITests: XCTestCase {
    private var owner = UUID().uuidString

    override func setUp() async throws { continueAfterFailure = false }

    /// The same person again, so many minutes after the first time.
    private func open(_ dinner: String = "PU072", minutes: Int = 0, language: String = "en", arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-next-card", "plan", "-fitr-ui-test-dinner", dinner, "-fitr-ui-test-owner", owner,
                                "-fitr-ui-test-cook-minutes", "\(minutes)", "-apex.ui-test-language", language] + arguments
        app.launch()
        return app
    }

    private func tap(_ names: String..., in app: XCUIApplication) {
        for name in names {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(scrollUntilVisible(button, in: app), name)
            XCTAssertTrue(becomes(button, "isHittable == true"), name)
            if name == "ingredients-cook" { lift(button, in: app) }
            button.tap()
        }
    }

    /// iOS 27 also calls a button hittable that stands behind the footer, and the tap lands on the footer.
    private func lift(_ button: XCUIElement, in app: XCUIApplication) {
        let footer = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'ingredients-add', 'ingredients-added'}")).firstMatch
        for _ in 0..<4 where footer.exists && button.frame.maxY > footer.frame.minY {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -90)), withVelocity: 200, thenHoldForDuration: 0.1)
        }
    }

    private func openDinner(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["meal-plan-next"].waitForExistence(timeout: 12))
        tap("meal-plan-next", in: app)
        XCTAssertTrue(app.scrollViews["meal-plan-week-page"].waitForExistence(timeout: 6))
        openFoods(in: app)
    }

    /// The dish of today's dinner, eaten or not.
    private func openFoods(in app: XCUIApplication) {
        let dinner = app.buttons["meal-plan-meal-\(calendarKey(offset: 0))-dinner"], foods = app.buttons["meal-plan-foods"], breakfast = app.buttons["meal-plan-meal-\(calendarKey(offset: 0))-breakfast"]
        XCTAssertTrue(dinner.waitForExistence(timeout: 6))
        func isOpen() -> Bool { foods.exists && foods.frame.minY > dinner.frame.minY && foods.frame.minY < breakfast.frame.minY }
        if !isOpen() { tap(dinner.identifier, in: app) }
        sleep(1) // the row unfolds
        XCTAssertTrue(isOpen(), "The dinner is open, and no other meal")
        tap("meal-plan-foods", in: app)
        XCTAssertTrue(app.buttons["plate-close"].waitForExistence(timeout: 8))
    }

    /// A finger that rests on a food and then scrolls the sheet has pressed nothing, on the way down and on the way up.
    func testASlowScrollOverTheFoodsOpensNoneAndATapOpensOne() {
        let app = open(), foods = app.buttons.matching(identifier: "ingredients-food"), opened = app.buttons["ingredients-leave-out"]
        openDinner(in: app)
        for up in [true, false, true, false, true, false] {
            XCTAssertTrue(scrollUntilVisible(foods.element(boundBy: 2), in: app))
            let before = foods.firstMatch.frame.minY
            let start = foods.element(boundBy: up ? 2 : 1).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            start.press(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: 0, dy: up ? -120 : 120)), withVelocity: 200, thenHoldForDuration: 0)
            XCTAssertFalse(opened.waitForExistence(timeout: 1.5), "Only scrolled")
            XCTAssertNotEqual(foods.firstMatch.frame.minY, before, accuracy: 40, "And it did scroll")
        }
        tap("ingredients-food", in: app)
        XCTAssertTrue(opened.waitForExistence(timeout: 4), "A tap still opens it")
    }

    private func cookTonight(in app: XCUIApplication) {
        openDinner(in: app)
        tap("ingredients-cook", in: app)
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
    }

    private func go(to tile: String, in app: XCUIApplication) {
        let photo = app.buttons["cook-tile-\(tile)"]
        photo.tap() // brings a photo at the side into view by itself
        XCTAssertTrue(becomes(photo, "isSelected == true"), "The page goes to \(tile)")
        sleep(1) // the page moves
    }

    private func start(_ card: Int, in app: XCUIApplication) {
        go(to: "\(card)", in: app)
        tap("cook-start-\(card)", in: app)
        // iOS asks once whether it may call.
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if question.waitForExistence(timeout: 2) { question.buttons.allElementsBoundByIndex.last?.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["cook-on-\(card)"].firstMatch.waitForExistence(timeout: 4), "\(card)")
    }

    private func calls(_ words: String, in app: XCUIApplication) -> Bool {
        // In the call itself. The step on the page says the same words.
        cookCall(in: app).staticTexts[words].waitForExistence(timeout: 8) && cookCall(in: app).buttons["cook-yes"].exists
    }

    func testADinnerIsCookedToTheEndAcrossAClosedAppAndIsLoggedOnce() {
        var app = open()
        cookTonight(in: app)
        XCTAssertTrue(app.staticTexts["I only need a tap when something goes on the stove or into the oven."].exists || app.staticTexts["Just scroll"].exists)
        capture("cook-start")
        start(1, in: app)
        tap("cook-undo", in: app)
        XCTAssertTrue(app.buttons["cook-start-1"].waitForExistence(timeout: 4), "A mistaken tap goes back")
        start(1, in: app)
        XCTAssertTrue(becomes(app.buttons["cook-tile-2"], "isSelected == true"), "The page goes on by itself")
        start(4, in: app)
        XCTAssertTrue(app.buttons["cook-clock-1"].exists && app.buttons["cook-clock-4"].exists)
        capture("cook-two-clocks")
        app.terminate()

        app = open(minutes: 21)
        XCTAssertTrue(calls("Go on here", in: app), "The Simple page calls too")
        capture("cook-home-call")
        cookCall(in: app).buttons["cook-yes"].firstMatch.tap()
        XCTAssertTrue(app.buttons["cook-clock-4"].waitForExistence(timeout: 4), "The oven is still on")
        capture("cook-home-clock")
        openCooking(in: app)
        XCTAssertTrue(becomes(app.buttons["cook-tile-5"], "isSelected == true"), "It opens at the first step nobody can have finished")
        start(6, in: app)
        app.terminate()

        app = open(minutes: 34)
        openCooking(in: app)
        XCTAssertTrue(calls("Turn it over", in: app), "What can burn comes before the oven")
        capture("cook-call")
        cookCall(in: app).buttons["cook-yes"].firstMatch.tap()
        XCTAssertTrue(calls("Take it out of the oven", in: app))
        cookCall(in: app).buttons["cook-no"].firstMatch.tap()
        XCTAssertTrue(cookCall(in: app).buttons["cook-yes"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["cook-clock-4"].waitForExistence(timeout: 4), "Not yet means a little later")
        capture("cook-again")
        cookCall(in: app).buttons["plate-reason-stove_learns"].tap()
        sleep(8)
        XCTAssertTrue(app.buttons["guide-done"].isHittable, "Its page of the guide outlasts the line that led there")
        app.buttons["guide-done"].tap()
        app.terminate()

        app = open(minutes: 60)
        openCooking(in: app)
        for words in ["Cut the thickest piece open", "Take it out of the oven"] {
            XCTAssertTrue(calls(words, in: app), words)
            cookCall(in: app).buttons["cook-yes"].firstMatch.tap()
        }
        XCTAssertTrue(cookCall(in: app).buttons["cook-yes"].waitForNonExistence(timeout: 4))
        app.buttons["cook-close"].tap()
        XCTAssertTrue(app.buttons["cooking-card-open"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["meal-plan-next"].exists, "Nothing is on a clock any more, so the next step is there as well")
        capture("cook-home-quiet")
        openCooking(in: app)
        let line = eat(in: app, picture: "cook-end")
        XCTAssertEqual(line.label, "Added. You can still change every amount in your day.")
        sleep(2)
        XCTAssertTrue(app.buttons["cook-tile-end"].isSelected && app.buttons["cook-done"].isHittable, "The page stays where the meal ended")
        capture("cook-eaten")
        tap("cook-done", in: app)
        XCTAssertTrue(app.buttons["cooking-card-open"].waitForNonExistence(timeout: 4), "The stove is free")
        tap("meal-plan-next", in: app)
        let row = app.buttons["meal-plan-meal-\(calendarKey(offset: 0))-dinner"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(becomes(row, "label CONTAINS %@", "Eaten"), row.label)
    }

    private func eat(in app: XCUIApplication, picture: String? = nil) -> XCUIElement {
        go(to: "end", in: app)
        XCTAssertTrue(becomes(app.buttons["cook-eat"], "isHittable == true"))
        if let picture { capture(picture) }
        app.buttons["cook-eat"].tap()
        let line = app.descendants(matching: .any)["cook-eaten"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        return line
    }

    /// Somebody logs first and cooks afterwards.
    func testADinnerThatIsInTheDayAlreadyIsNotLoggedAgain() {
        let app = open(), added = app.descendants(matching: .any)["ingredients-added"].firstMatch
        openDinner(in: app)
        tap("ingredients-add", in: app)
        XCTAssertTrue(added.waitForExistence(timeout: 6))
        XCTAssertTrue(scrollUntilVisible(app.buttons["ingredients-cook"], in: app), "The recipe is still there")
        app.buttons["plate-close"].tap()
        let dinner = app.buttons["meal-plan-meal-\(calendarKey(offset: 0))-dinner"]
        XCTAssertTrue(becomes(dinner, "label CONTAINS %@", "Eaten"), dinner.label)
        openFoods(in: app)
        XCTAssertTrue(added.waitForExistence(timeout: 6), "It is not offered a second time")
        tap("ingredients-cook", in: app)
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
        XCTAssertEqual(eat(in: app).label, "It was in your day already.")
    }

    private func tapACall(in app: XCUIApplication) {
        // Not `app.open`, which starts the app again.
        XCUIDevice.shared.system.open(URL(string: "apex://cook")!)
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if ask.waitForExistence(timeout: 3) { ask.tap() }
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
    }

    func testATappedCallOpensOverWhateverIsOpen() {
        let app = open()
        cookTonight(in: app)
        start(4, in: app)
        app.buttons["cook-close"].tap()
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["plate-close"].exists, "The page of the dish is still open")
        tapACall(in: app)
        XCTAssertTrue(app.buttons["cook-clock-4"].exists)
        app.buttons["cook-close"].tap()
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["plate-close"].exists, "And it is still open afterwards")
    }

    /// Every place of the page in English and German, with ordinary and the largest text.
    func testPicturesOfCookAlong() {
        for (language, size) in [("en", "L"), ("de", "L"), ("en", "AccessibilityXXXL"), ("de", "AccessibilityXXXL")] {
            owner = UUID().uuidString
            let name = "cook-\(language)-\(size == "L" ? "text" : "largest")", text = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
            var app = open(language: language, arguments: text)
            openDinner(in: app)
            _ = scrollUntilVisible(app.buttons["ingredients-cook"], in: app)
            capture("\(name)-door")
            tap("ingredients-cook", in: app)
            XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
            sleep(1)
            capture("\(name)-top")
            for card in 0..<8 {
                go(to: "\(card)", in: app)
                capture("\(name)-card-\(card)")
            }
            start(1, in: app)
            start(4, in: app)
            sleep(2)
            capture("\(name)-two-clocks")
            app.buttons["cook-clock-4"].tap()
            sleep(1)
            capture("\(name)-early")
            app.terminate()

            app = open(minutes: 21, language: language, arguments: text)
            XCTAssertTrue(cookCall(in: app).buttons["cook-yes"].waitForExistence(timeout: 12))
            capture("\(name)-home-call")
            cookCall(in: app).buttons["cook-yes"].firstMatch.tap()
            sleep(1)
            capture("\(name)-home-clock")
            openCooking(in: app)
            start(6, in: app)
            app.terminate()

            app = open(minutes: 48, language: language, arguments: text)
            openCooking(in: app)
            XCTAssertTrue(cookCall(in: app).buttons["cook-yes"].waitForExistence(timeout: 8))
            sleep(1)
            capture("\(name)-call")
            while cookCall(in: app).buttons["cook-yes"].waitForExistence(timeout: 2) { cookCall(in: app).buttons["cook-yes"].firstMatch.tap() }
            go(to: "end", in: app)
            capture("\(name)-end")
            app.buttons["cook-eat"].tap()
            XCTAssertTrue(app.buttons["cook-done"].waitForExistence(timeout: 8))
            capture("\(name)-eaten")
            app.terminate()
        }
    }

    func testASecondDishAsksBeforeItTakesTheStove() {
        var app = open()
        cookTonight(in: app)
        start(4, in: app)
        app.terminate()

        app = open("BR151")
        cookTonight(in: app)
        ask(in: app)
        capture("cook-second")
        app.buttons["Back to what is cooking"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["cook-on-4"].firstMatch.waitForExistence(timeout: 6), "The first dish is there again")
        app.buttons["cook-close"].tap()

        tap("ingredients-cook", in: app)
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
        let card = ask(in: app)
        app.buttons["Stop those clocks and start this"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["cook-on-\(card)"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["cook-clock-4"].exists)
    }

    /// Wants the stove for a card of this dish further down while the oven of the first one is on. Not for card 4, which is that oven's number.
    @discardableResult
    private func ask(in app: XCUIApplication) -> String {
        XCTAssertTrue(app.buttons["cook-clock-4"].waitForExistence(timeout: 4), "The first dish still calls here")
        let starts = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cook-start-' AND identifier != 'cook-start-4'")).allElementsBoundByIndex
        let card = starts.last?.identifier.replacingOccurrences(of: "cook-start-", with: "") ?? "0"
        XCTAssertNotEqual(card, "0", "The top would not show whether the page moved")
        go(to: card, in: app)
        tap("cook-start-\(card)", in: app)
        XCTAssertTrue(app.buttons["Back to what is cooking"].waitForExistence(timeout: 4))
        sleep(2)
        XCTAssertTrue(app.buttons["Stop those clocks and start this"].exists, "The question waits for its answer")
        XCTAssertTrue(app.buttons["cook-tile-\(card)"].isSelected, "The page stays where it was under its question")
        return card
    }

    /// From the dish, from the Simple page, from a tapped call and from the plate.
    func testThePageStaysAsItIsUnderWhatItOpens() {
        var app = open()
        cookTonight(in: app)
        start(4, in: app)
        guideLeavesTheCookingAlone(in: app)
        app.terminate()

        app = open("BR151")
        openCooking(in: app)
        guideLeavesTheCookingAlone(in: app)
        app.buttons["cook-close"].tap()
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForNonExistence(timeout: 4))
        tapACall(in: app)
        guideLeavesTheCookingAlone(in: app)
        app.buttons["cook-close"].tap()
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForNonExistence(timeout: 4))

        tap("meal-plan-next", "meal-plan-simpler", "plate-ingredients", "ingredients-cook", in: app)
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
        guideLeavesTheCookingAlone(in: app)
        ask(in: app)
    }
}
