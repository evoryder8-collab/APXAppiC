import XCTest

/// From the card on the Simple page to one meal, one pot or a week that runs, the way someone goes who eats everything and eats alone.
@MainActor
final class MealPlanUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The questions on the way to the plate of a whole week.
    private static let week = ["meal-plan-door", "meal-plan-wish-week", "meal-plan-next", "meal-plan-next", "meal-plan-next", "meal-plan-none", "meal-plan-next"]

    func testEightTapsToAWeekOfMeals() {
        let app = openDoor()
        capture("door")
        let start = Date()
        var taps = 0
        for name in Self.week + ["plate-done"] {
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

    /// Somebody who cooks once: one dinner out of many, no week around it. The photo leads to all dishes, and a pot is one tap away.
    func testOneDinnerIsChosenOutOfManyAndNoWeekIsMade() {
        let app = openDoor(), title = app.descendants(matching: .any)["plate-title"].firstMatch
        tap(["meal-plan-door"], in: app)
        XCTAssertTrue(app.buttons["meal-plan-wish-one"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["meal-plan-next"].isEnabled, "Nothing is chosen for anyone")
        capture("wish")
        tap(["meal-plan-wish-one", "meal-plan-wish-dinner"], in: app)
        capture("wish-one")
        tap(["meal-plan-next", "meal-plan-next", "meal-plan-next", "meal-plan-none"], in: app)
        XCTAssertTrue(app.buttons["Show me the dishes"].waitForExistence(timeout: 6))
        tap(["meal-plan-next"], in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["plate-meal"].label.hasSuffix("Dinner"))
        sleep(1)
        capture("one-plate")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'plate-row-'"))
        XCTAssertGreaterThanOrEqual(row.count, 3)
        let next = row.element(boundBy: 1), name = next.label.components(separatedBy: ", ")[0]
        XCTAssertTrue(scrollUntilVisible(next, in: app))
        lift(next, in: app)
        next.tap()
        XCTAssertTrue(becomes(next, "isSelected == true"))
        XCTAssertTrue(becomes(title, "label CONTAINS %@", name), name)
        capture("one-row")

        // The photo stands right above the name.
        XCTAssertTrue(scrollUpUntilVisible(app.staticTexts["plate-meal"], in: app))
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -70)).tap()
        let library = app.scrollViews["plate-library"]
        XCTAssertTrue(library.waitForExistence(timeout: 6))
        capture("library")
        // The plate behind it has the same kitchens.
        for name in ["plate-region-asian", "plate-kitchen-indian", "library-lunch"] { library.buttons[name].tap() }
        XCTAssertTrue(becomes(library.buttons["library-lunch"], "isSelected == true"))
        let dish = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'plate-dish-IN'")).firstMatch
        XCTAssertTrue(dish.waitForExistence(timeout: 8))
        capture("library-indian")
        let lunch = dish.label.components(separatedBy: ", ")[0]
        XCTAssertTrue(scrollUntilVisible(dish, in: app))
        dish.tap()
        tap(["ingredients-take"], in: app)
        func meal(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'meal-plan-meal-' AND identifier ENDSWITH 'lunch' AND label CONTAINS %@", name)).firstMatch
        }
        XCTAssertTrue(meal(lunch).waitForExistence(timeout: 10), lunch)
        capture("taken")
        XCTAssertTrue(app.staticTexts["Your meals"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'meal-plan-meal-'")).count, 1, "Nobody asked for more")
        XCTAssertTrue(scrollUpUntilVisible(app.staticTexts["Your meals"], in: app))
        capture("your-meals")

        // A week that was looked at and closed again is forgotten, so it cannot bring back what stood there before.
        tap(["meal-plan-wish-week", "meal-plan-wish-go"], in: app)
        let slider = app.otherElements["plate-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        let before = slider.value as? String ?? ""
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 1)).withOffset(CGVector(dx: 0, dy: -67)).tap()
        XCTAssertTrue(becomes(slider, "value != %@", before))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(slider.waitForNonExistence(timeout: 6))
        XCTAssertTrue(scrollUpUntilVisible(app.buttons["meal-plan-library"], in: app))
        tap(["meal-plan-library"], in: app)
        for name in ["plate-region-asian", "plate-kitchen-thai", "library-lunch"] {
            XCTAssertTrue(library.buttons[name].waitForExistence(timeout: 6), name)
            library.buttons[name].tap()
        }
        let other = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'plate-dish-TH'")).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 8))
        let second = other.label.components(separatedBy: ", ")[0]
        XCTAssertTrue(scrollUntilVisible(other, in: app))
        other.tap()
        tap(["ingredients-take"], in: app)
        XCTAssertTrue(meal(second).waitForExistence(timeout: 10), second)

        tap(["meal-plan-wish-go", "plate-done"], in: app)
        XCTAssertTrue(app.staticTexts["Your week"].waitForExistence(timeout: 40)) // 0.4 s at most in the shipped app, over 12 s without the optimiser
        XCTAssertGreaterThanOrEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'meal-plan-day-'")).count, 5)
        XCTAssertTrue(scrollUpUntilVisible(app.buttons["meal-plan-settings"], in: app))
        tap(["meal-plan-settings", "meal-plan-no-week"], in: app)
        XCTAssertTrue(app.staticTexts["Your meals"].waitForExistence(timeout: 12))
        XCTAssertTrue(becomes(meal(second), "exists == true"), "What they chose stays")
        XCTAssertFalse(meal(lunch).exists, "And nothing older comes back")
        if !app.buttons["meal-plan-take-out"].exists { meal(second).tap() } // it is open already where it was put last
        tap(["meal-plan-take-out"], in: app)
        XCTAssertTrue(meal(second).waitForNonExistence(timeout: 8))
        capture("taken-out")
    }

    /// "Cook once, eat for days" right from the first question, for a batch of lunches.
    func testAPotOfLunchesIsChosenRightFromTheStart() {
        let app = openDoor()
        tap(["meal-plan-door", "meal-plan-wish-pot", "meal-plan-wish-lunch", "meal-plan-next", "meal-plan-next", "meal-plan-next", "meal-plan-none"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["prep-title"].firstMatch.waitForExistence(timeout: 20), "Nobody is asked who else eats lunch")
        XCTAssertTrue(app.buttons["prep-lunch"].isSelected)
        sleep(1)
        capture("pot-first")
        XCTAssertTrue(scrollUntilVisible(app.buttons["plate-region-asian"], in: app), "Another kitchen is one tap away")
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

        for name in Self.week.prefix(3) { tap(name) }
        XCTAssertTrue(oven.waitForExistence(timeout: 8))
        capture("kitchen-question")
        oven.tap()
        XCTAssertTrue(becomes(oven, "isSelected == false"))
        // A tap while the pages still change places is lost.
        for (name, page) in [("next", "What's in your kitchen?"), ("next", "What do you eat?"), ("none", "Does any of this apply to you?"), ("next", "Who else eats dinner?")] {
            tap("meal-plan-\(name)")
            XCTAssertTrue(app.staticTexts[page].waitForNonExistence(timeout: 8), page)
        }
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
        if !dinner.waitForExistence(timeout: 2) { tap("meal-plan-day-\(day)") }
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

    /// A title was measured on another thread while the page under it still moved, and the app stopped.
    func testTheFirstQuestionsTurnBackAndForthInAHurry() {
        let app = openDoor(), next = app.buttons["meal-plan-next"]
        tap(["meal-plan-door"], in: app)
        XCTAssertTrue(app.buttons["meal-plan-wish-week"].waitForExistence(timeout: 8))
        for round in 0..<12 {
            for name in ["one", "week", "pot", "week"] { app.buttons["meal-plan-wish-\(name)"].tap() }
            next.tap()
            XCTAssertTrue(app.buttons["tool-oven"].waitForExistence(timeout: 6), "\(round)")
            app.buttons["Back"].tap()
            XCTAssertTrue(app.buttons["meal-plan-wish-week"].waitForExistence(timeout: 6), "\(round)")
        }
    }

    /// The button stands at the same place on every page, and a second quick tap answered a question nobody had read.
    func testTwoQuickTapsAnswerOneQuestion() {
        let app = openDoor(), next = app.buttons["meal-plan-next"]
        tap(["meal-plan-door", "meal-plan-wish-week"], in: app)
        next.doubleTap()
        XCTAssertTrue(app.buttons["tool-oven"].waitForExistence(timeout: 8), "The kitchen was asked")
        XCTAssertFalse(app.staticTexts["What do you eat?"].exists)
        next.doubleTap()
        XCTAssertTrue(app.staticTexts["What do you eat?"].waitForExistence(timeout: 4), "The allergies were asked")
        XCTAssertFalse(app.buttons["meal-plan-none"].exists)
        next.doubleTap()
        XCTAssertTrue(app.buttons["meal-plan-none"].waitForExistence(timeout: 4), "The health question was asked")
        XCTAssertFalse(app.staticTexts["Who else eats dinner?"].exists)
        app.buttons["meal-plan-none"].doubleTap()
        XCTAssertTrue(app.staticTexts["Who else eats dinner?"].waitForExistence(timeout: 4))
        next.doubleTap()
        XCTAssertTrue(app.buttons["plate-done"].waitForExistence(timeout: 8), "The plate is seen before the week is made")
        XCTAssertFalse(app.buttons["meal-plan-cards"].waitForExistence(timeout: 2))
    }

    /// The plate stays open while the week is filled again around it, so a dish taken after that must land in the new week.
    func testADishTakenAfterAToolWasTakenAwayStaysInTheWeek() {
        let app = openDoor(), day = calendarKey(offset: 1), oven = app.buttons["tool-oven"], dinner = app.buttons["meal-plan-meal-\(day)-dinner"]
        openWeek(app, day)
        let before = dinner.label
        tap(["meal-plan-simpler", "plate-equipment", "tool-oven"], in: app)
        XCTAssertTrue(becomes(oven, "isSelected == false"))
        tap(["plate-close"], in: app)
        XCTAssertTrue(oven.waitForNonExistence(timeout: 6))
        XCTAssertTrue(scrollUpUntilVisible(app.buttons["plate-more"], in: app))
        tap(["plate-more"], in: app)
        let dish = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'plate-dish-'")).firstMatch
        XCTAssertTrue(dish.waitForExistence(timeout: 6))
        let name = dish.label.components(separatedBy: ", ")[0]
        XCTAssertFalse(before.contains(name), "Another dish than the one the week has")
        dish.tap()
        tap(["ingredients-take"], in: app)
        XCTAssertTrue(dinner.waitForExistence(timeout: 6))
        XCTAssertTrue(becomes(dinner, "label CONTAINS %@", name), "\(name) was chosen, and the week says: \(dinner.label)")
        capture("taken-after-a-tool-went")
    }

    /// A drink is no food a plate can be weighed with, and the page says so. A food of the cookbook stays in the plan, one from
    /// the shelf only goes into the day.
    func testAnotherFoodStaysInThePlanOrThePageSaysThatItDoesNot() {
        let app = openDoor(arguments: ["-fitr-ui-test-barcode", "7610000000017"]), day = calendarKey(offset: 1)
        openWeek(app, day)
        tap(["meal-plan-foods", "ingredients-food"], in: app)
        app.buttons["Scan barcode"].tap()
        tap(["own-food-add"], in: app)
        let name = app.descendants(matching: .any)["own-food-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertTrue(becomes(name, "hasKeyboardFocus == true"))
        name.typeText("Apple juice")
        app.buttons["own-food-basis"].tap()
        app.buttons["Per 100 ml"].tap()
        for (field, value) in [("kcal", "46"), ("protein", "0"), ("carbs", "11"), ("fat", "0")] {
            let input = app.textFields["own-food-\(field)"]
            XCTAssertTrue(scrollUntilVisible(input, in: app, attempts: 8), field)
            input.tap()
            input.typeText(value)
        }
        tap(["own-food-save", "food-amount-confirm"], in: app)
        XCTAssertTrue(app.staticTexts["This label is not complete, so the plan cannot weigh it."].waitForExistence(timeout: 8))
        capture("foods-incomplete")

        let search = app.textFields["ingredients-search"]
        search.tap()
        search.typeText("turkey")
        let turkey = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ingredients-instead-' AND label CONTAINS[c] 'turkey'")).firstMatch
        XCTAssertTrue(turkey.waitForExistence(timeout: 6), "The cookbook answers first")
        XCTAssertFalse(app.staticTexts["This label is not complete, so the plan cannot weigh it."].exists)
        capture("foods-search")
        turkey.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'ingredients-food' AND label CONTAINS[c] 'turkey'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["ingredients-only-day"].exists)
        tap(["ingredients-original", "plate-close"], in: app)
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
        tap(["meal-plan-foods"], in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 8), "It is in the plan now")
        XCTAssertTrue(app.buttons["ingredients-original"].isSelected)

        tap(["ingredients-food"], in: app)
        search.tap()
        search.typeText("swiss rolled")
        let shelf = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Swiss rolled oats'")).firstMatch
        XCTAssertTrue(shelf.waitForExistence(timeout: 8))
        shelf.tap()
        XCTAssertTrue(app.staticTexts["ingredients-only-day"].waitForExistence(timeout: 6))
        capture("foods-only-day")
    }

    func testATypedRecipeIsNotLostByASwipe() {
        let app = openDoor(), day = calendarKey(offset: 1), name = app.textFields["meal-plan-recipe-name"]
        func swipeAway() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.1))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95)), withVelocity: .fast, thenHoldForDuration: 0)
        }
        openWeek(app, day)
        XCTAssertTrue(scrollUpUntilVisible(app.buttons["meal-plan-settings"], in: app))
        tap(["meal-plan-settings", "meal-plan-recipes", "meal-plan-add-recipe"], in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        swipeAway()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6), "An empty page closes with a swipe")
        tap(["meal-plan-add-recipe"], in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("Sunday pasta\n")
        swipeAway()
        sleep(1)
        XCTAssertEqual(name.value as? String, "Sunday pasta")
        let discard = app.buttons["Discard"]
        func shut() { app.buttons.matching(NSPredicate(format: "label == 'Close'")).allElementsBoundByIndex.last { $0.isHittable }?.tap() }
        shut()
        XCTAssertTrue(discard.waitForExistence(timeout: 6), "The cross asks first")
        capture("recipe-discard")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.84)).tap() // beside the question means no
        XCTAssertTrue(discard.waitForNonExistence(timeout: 6))
        XCTAssertEqual(name.value as? String, "Sunday pasta")
        shut()
        XCTAssertTrue(discard.waitForExistence(timeout: 6))
        discard.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
    }

    /// "Rice with furikake" was read as rice, and saved like that. The food someone finds for it later is not weighed next to it.
    func testALineOfASavedRecipeStandsAtItsFoodAndAnotherFoodTakesItsPlace() {
        let app = openDoor(), name = app.textFields["meal-plan-recipe-name"], line = "200 g rice with furikake", field = app.textFields["meal-plan-food-search"]
        let foods = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Grams of'")), signs = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", line))
        func reopen() {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Seaweed rice'")).firstMatch.tap()
            XCTAssertTrue(name.waitForExistence(timeout: 6))
            XCTAssertTrue(becomes(foods.element(boundBy: 1), "exists == true"))
        }
        openWeek(app, calendarKey(offset: 1))
        XCTAssertTrue(scrollUpUntilVisible(app.buttons["meal-plan-settings"], in: app))
        tap(["meal-plan-settings", "meal-plan-recipes", "meal-plan-add-recipe"], in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.tap()
        name.typeText("Seaweed rice\n")
        tap(["meal-plan-paste"], in: app)
        let paper = app.textViews["meal-plan-recipe-text"]
        XCTAssertTrue(paper.waitForExistence(timeout: 6))
        paper.typeText("\(line)\n2 eggs")
        tap(["Read it", "meal-plan-save-recipe"], in: app)
        XCTAssertTrue(name.waitForNonExistence(timeout: 8))

        reopen()
        XCTAssertTrue(signs.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual([foods.count, signs.count, app.buttons["Leave it out"].exists ? 1 : 0], [2, 1, 0], "The line stands at the rice, and nowhere else")
        capture("recipe-line-at-its-food")
        app.buttons.matching(NSPredicate(format: "label == 'Close'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6), "Opening it changed nothing, so nobody is asked")

        reopen()
        tap(["Search: \(line)"], in: app)
        XCTAssertTrue(becomes(field, "value == 'rice'"), "The search starts with the food")
        XCTAssertTrue(scrollUntilVisible(field, in: app))
        field.tap()
        field.typeText(" noodles")
        tap(["meal-plan-found"], in: app)
        let noodles = foods.matching(NSPredicate(format: "placeholderValue == 'Grams of Rice noodles, dry'")).firstMatch
        XCTAssertTrue(noodles.waitForExistence(timeout: 6))
        XCTAssertEqual([foods.count, signs.count], [2, 0])
        XCTAssertEqual(noodles.value as? String, "200")
        capture("recipe-other-food")
    }

    private func tap(_ names: [String], in app: XCUIApplication) {
        for name in names {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 12), name)
            XCTAssertTrue(scrollUntilVisible(button, in: app), name)
            XCTAssertTrue(becomes(button, "isHittable == true"), name)
            button.tap()
        }
    }

    /// The shortest way to a running week, with the dinner of `day` open.
    private func openWeek(_ app: XCUIApplication, _ day: String) {
        tap(Self.week + ["plate-done", "meal-plan-week"], in: app)
        // Late in the evening today is over, and the week opens tomorrow by itself.
        if !app.buttons["meal-plan-meal-\(day)-dinner"].waitForExistence(timeout: 2) { tap(["meal-plan-day-\(day)"], in: app) }
        tap(["meal-plan-meal-\(day)-dinner"], in: app)
    }

    /// Past the kitchen and the diet.
    private func openSafety(_ app: XCUIApplication) {
        tap(Array(Self.week.prefix(3)), in: app)
        XCTAssertTrue(app.buttons["tool-oven"].waitForExistence(timeout: 8))
        app.buttons["meal-plan-next"].tap()
        XCTAssertTrue(app.buttons["tool-oven"].waitForNonExistence(timeout: 4))
        app.buttons["meal-plan-next"].tap()
    }

    private func openDoor(_ language: String = "en", arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-apex.ui-test-language", language] + arguments
        app.launch()
        openSimpleHome(app)
        XCTAssertTrue(scrollUntilVisible(app.buttons["meal-plan-door"], in: app))
        return app
    }
}
