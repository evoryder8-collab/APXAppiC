import XCTest

/// What every screen test needs to open, find and tap things.
@MainActor
extension XCTestCase {
    /// Opens the Simple page of an account whose Next card shows one kind of step.
    func openNextCard(_ kind: String, language: String = "en", arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-next-card", kind, "-apex.ui-test-language", language] + arguments
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["next-card-words"].firstMatch.waitForExistence(timeout: 10), kind)
        return app
    }

    func nextCardSays(_ words: String, in app: XCUIApplication) -> Bool {
        becomes(app.descendants(matching: .any)["next-card-words"].firstMatch, "label CONTAINS %@", words)
    }

    func openSimpleHome(_ app: XCUIApplication) {
        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 8))
        tapClearOfDock(simpleMode)
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) { syncAlert.buttons["OK"].tap() }
    }

    /// Opens a day or time and turns its wheels, in the order they stand.
    func chooseDate(_ identifier: String, _ values: [String], in app: XCUIApplication) {
        let row = app.buttons[identifier]
        XCTAssertTrue(scrollUntilVisible(row, in: app), identifier)
        tapClearOfDock(row)
        let save = app.buttons["stored-date-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 4), identifier)
        XCTAssertTrue(save.isEnabled, "\(identifier): the wheels open on a value that can be saved")
        for (index, value) in values.enumerated() {
            app.pickerWheels.element(boundBy: index).adjust(toPickerWheelValue: value)
        }
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 4), identifier)
    }

    func configuredApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-apex-ui-test", "-AppleLanguages", "(en)"]
        app.launchEnvironment["APEX_UI_TESTING"] = "1"
        return app
    }

    func calendarKey(offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Opens the Fitness Plan disclosure and leaves it open.
    @discardableResult
    func expandFitnessPlan(in app: XCUIApplication) -> Bool {
        let toggle = app.buttons["portal.fitness-plan"]
        guard scrollUntilVisible(toggle, in: app), isReachable(toggle) else { return false }
        if toggle.value as? String == "Expanded" { return true }
        tapClearOfDock(toggle)
        let expanded = NSPredicate(format: "value == %@", "Expanded")
        return XCTWaiter().wait(
            for: [XCTNSPredicateExpectation(predicate: expanded, object: toggle)],
            timeout: 4
        ) == .completed
    }

    /// Opens a collapsible section and leaves it open. The disclosure's unique
    /// accessibility identifier and value are a stable contract; visible copy
    /// can be duplicated or remain outside the accessibility viewport.
    @discardableResult
    func expandSection(
        _ id: String,
        in app: XCUIApplication
    ) -> Bool {
        let toggle = app.buttons["section-toggle-\(id)"]
        guard scrollUntilVisible(toggle, in: app), isReachable(toggle) else { return false }
        /* The open/closed state persists between launches, so never blind-tap:
           that would close a section a previous run left open. */
        if toggle.value as? String == "Expanded" { return true }
        toggle.tap()
        let expanded = NSPredicate(format: "value == %@", "Expanded")
        return XCTWaiter().wait(
            for: [XCTNSPredicateExpectation(predicate: expanded, object: toggle)],
            timeout: 4
        ) == .completed
    }

    @discardableResult
    func collapseSection(_ id: String, in app: XCUIApplication) -> Bool {
        let toggle = app.buttons["section-toggle-\(id)"]
        let scrollViewport = app.scrollViews.firstMatch
        let clearTop = scrollViewport.exists
            ? scrollViewport.frame.minY + 8
            : CGFloat(320)
        /* SwiftUI can clamp an expanded disclosure's accessibility frame to
           the top of the scroll viewport even after its header has moved
           behind the pinned date controls. Move the real header clear of that
           clipping boundary before tapping it. */
        guard scrollUpUntilVisible(toggle, in: app, minimumY: clearTop), isReachable(toggle) else {
            return false
        }
        if toggle.value as? String == "Collapsed" { return true }
        /* The persistent profile dock can cover the centre of a disclosure
           that has just moved after its content was scrolled. Use the same
           settled upper-half tap as other dock-adjacent controls. */
        tapClearOfDock(toggle)
        let collapsed = NSPredicate(format: "value == %@", "Collapsed")
        let result = XCTWaiter().wait(
            for: [XCTNSPredicateExpectation(predicate: collapsed, object: toggle)],
            timeout: 4
        )
        if result != .completed {
            print("Disclosure \(id) failed to collapse; value=\(String(describing: toggle.value)); \(toggle.debugDescription)")
        }
        return result == .completed
    }

    /*
     * Asking XCUITest about an element off the screen raises rather than
     * answering, and so does asking about a query that matches more than one
     * element. Resolve to a single match and check it has a real frame before
     * asking anything else.
     */
    func isReachable(_ element: XCUIElement) -> Bool {
        let target = element.firstMatch
        guard target.exists else { return false }
        let frame = target.frame
        guard frame.width > 0, frame.height > 0 else { return false }
        return target.isHittable
    }

    /*
     * A centred flick lands on whatever card happens to be mid-screen, and a
     * card that runs its own gestures gives up less of the scroll. Alternate a
     * plain flick with a drag along the left gutter, which on every screen is
     * label space rather than anything interactive.
     */
    func scrollUntilVisible(_ element: XCUIElement, in app: XCUIApplication, attempts: Int = 60) -> Bool {
        if isReachable(element) { return true }
        for _ in 0..<attempts {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.68))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.48))
            start.press(
                forDuration: 0.05,
                thenDragTo: end,
                withVelocity: 200,
                thenHoldForDuration: 0
            )
            let settled = XCTestExpectation(description: "incremental scroll settled")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { settled.fulfill() }
            _ = XCTWaiter().wait(for: [settled], timeout: 1)
            if isReachable(element) { return true }
        }
        return element.firstMatch.exists
    }

    /// A button behind the bar at the bottom may count as hittable, on iOS 27 always, and the tap lands on the bar. Scrolls it clear.
    /// What does not move with the page belongs to the bar, or the page has ended.
    func lift(_ button: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 {
            let before = button.frame
            guard before.maxY > app.frame.height * 0.72 else { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -90)), withVelocity: 200, thenHoldForDuration: 0.1)
            if abs(button.frame.minY - before.minY) < 4 { return }
        }
    }

    func scrollUpUntilVisible(
        _ element: XCUIElement,
        in app: XCUIApplication,
        attempts: Int = 20,
        minimumY: CGFloat = 0
    ) -> Bool {
        let isClearOfTopClipping: () -> Bool = {
            self.isReachable(element) && element.firstMatch.frame.minY >= minimumY
        }
        if isClearOfTopClipping() { return true }
        for _ in 0..<attempts {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.48))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.68))
            start.press(
                forDuration: 0.05,
                thenDragTo: end,
                withVelocity: 200,
                thenHoldForDuration: 0
            )
            let settled = XCTestExpectation(description: "incremental reverse scroll settled")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { settled.fulfill() }
            _ = XCTWaiter().wait(for: [settled], timeout: 1)
            if isClearOfTopClipping() { return true }
        }
        return isClearOfTopClipping()
    }

    /// Large phase cards need each drag to settle before the next one starts;
    /// otherwise XCTest queues flicks faster than the outer ScrollView can move.
    func scrollUntilReachableSettled(
        _ element: XCUIElement,
        in app: XCUIApplication,
        attempts: Int
    ) -> Bool {
        if isReachable(element) { return true }
        let outerScrollView = app.scrollViews.firstMatch
        for _ in 0..<attempts {
            outerScrollView.swipeUp()
            let settled = XCTestExpectation(description: "phase scroll settled")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { settled.fulfill() }
            _ = XCTWaiter().wait(for: [settled], timeout: 1)
            if isReachable(element) { return true }
        }
        return isReachable(element)
    }

    /// The profile dock floats over the bottom of every screen and takes any
    /// tap that lands on it, so tap a control through its own upper half.
    /// A flick keeps travelling after the swipe ends, so a tap issued straight
    /// away lands wherever the content has drifted to. Wait for the frame to
    /// stop moving, then aim at the control's upper half to clear the dock.
    func tapClearOfDock(_ element: XCUIElement) {
        let target = element.firstMatch
        var previous = target.exists ? target.frame : .zero
        for _ in 0..<10 {
            let expectation = XCTestExpectation(description: "settle")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { expectation.fulfill() }
            _ = XCTWaiter().wait(for: [expectation], timeout: 1)
            guard target.exists else { break }
            let current = target.frame
            if current == previous { break }
            previous = current
        }
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
    }

    func openOrbit(in app: XCUIApplication) {
        let orbit = app.buttons["portal.orbit"]
        XCTAssertTrue(scrollUntilVisible(orbit, in: app))
        tapClearOfDock(orbit)
        XCTAssertTrue(app.staticTexts["FITR MAX ORBIT · RUN INTELLIGENCE"].waitForExistence(timeout: 5))
    }

    /// A map keeps a drag that starts on it. Two starting heights further apart than the map is high get past it.
    func scrollPastMap(to element: XCUIElement, in app: XCUIApplication) {
        func isClear() -> Bool { isReachable(element) && element.frame.maxY < app.frame.height * 0.85 }
        for attempt in 0..<40 where !isClear() {
            let start = attempt.isMultiple(of: 2) ? 0.72 : 0.3
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: start)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: start - 0.2)),
                withVelocity: 300, thenHoldForDuration: 0.1
            )
        }
        XCTAssertTrue(isClear())
    }

    func scrollToTop(in app: XCUIApplication) {
        let firstPortalTile = app.buttons["portal.avatar"]
        func firstTileIsOnScreen() -> Bool {
            guard firstPortalTile.exists else { return false }
            let frame = firstPortalTile.frame
            return frame.width > 0
                && frame.height > 0
                && frame.minY >= app.frame.minY
                && frame.maxY <= app.frame.maxY
        }

        if firstTileIsOnScreen() { return }
        for _ in 0..<8 {
            app.swipeDown()
            if firstTileIsOnScreen() { return }
        }
        XCTFail("Avatar must become reachable when returning to the top of Advanced")
    }

    /// A slow Mac shows what a tap did seconds later: wait for the new state, never read it once.
    func becomes(_ element: XCUIElement, _ state: String, _ arguments: Any...) -> Bool {
        let predicate = NSPredicate(format: state, argumentArray: arguments)
        // A wait looks for the first time after a full second.
        if element.exists && predicate.evaluate(with: element) { return true }
        let reached = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [reached], timeout: 10) == .completed
    }

    /// From the Simple page to the dish on the stove.
    func openCooking(in app: XCUIApplication) {
        let card = app.buttons["cooking-card-open"]
        XCTAssertTrue(card.waitForExistence(timeout: 12))
        XCTAssertTrue(scrollUntilVisible(card, in: app))
        card.tap()
        XCTAssertTrue(app.buttons["cook-tile-0"].waitForExistence(timeout: 8))
    }

    /// Where a call shows: on the cooking page, or on the Simple page while that is closed. Under a page that has just opened, the
    /// Simple page still has the same buttons.
    func cookCall(in app: XCUIApplication) -> XCUIElement {
        let page = app.descendants(matching: .any)["cook-tray"].firstMatch
        return page.exists ? page : app.descendants(matching: .any)["cooking-card"].firstMatch
    }

    /// The clock somebody turned to is still in front of them after a look into the guide, so the page did not start afresh.
    func guideLeavesTheCookingAlone(in app: XCUIApplication) {
        let guide = app.buttons["plate-reason-cook_along"], tray = app.descendants(matching: .any)["cook-tray"].firstMatch, done = app.buttons["guide-done"]
        sleep(1) // the page goes on by itself after a start
        let strip = app.buttons["cook-close"].frame.maxY
        for _ in 0..<12 where guide.frame.minY < strip { app.scrollViews["cook-page"].swipeDown(velocity: .fast) }
        XCTAssertTrue(guide.isHittable && guide.frame.minY > strip,
                      "Clear of the photos above the steps: \(guide.frame), photos to \(strip), tray \(tray.frame), hittable \(guide.isHittable)")
        tray.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cook-clock-'")).firstMatch.tap()
        XCTAssertTrue(tray.buttons["cook-back"].waitForExistence(timeout: 4))
        guide.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        sleep(2)
        XCTAssertTrue(done.exists, "The guide stays open")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 4))
        XCTAssertTrue(tray.buttons["cook-back"].exists, "The page is as it was")
        tray.buttons["cook-back"].tap()
    }

    /// A run that starts asks for the location in the background, and that question covers the screen.
    func answerBackgroundLocation() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 8) { alert.buttons.element(boundBy: 0).tap() }
    }

    func tapBack(in app: XCUIApplication) {
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 2))
        back.tap()
    }

    func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func tapOnceSettled(_ button: XCUIElement) {
        sleep(1)
        button.tap()
    }

    func openFirstTrainingDay(_ app: XCUIApplication) {
        openPlan("portal.transition", in: app)
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")).firstMatch
        XCTAssertTrue(scrollUntilVisible(day, in: app))
        tapClearOfDock(day)
    }

    /// Not `expandFitnessPlan`, which reads the toggle's English value.
    func openPlan(_ identifier: String, in app: XCUIApplication) {
        let toggle = app.buttons["portal.fitness-plan"], plan = app.buttons[identifier]
        XCTAssertTrue(scrollUntilVisible(toggle, in: app))
        if !plan.exists { tapClearOfDock(toggle) }
        XCTAssertTrue(plan.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(plan, in: app))
        tapClearOfDock(plan)
    }

    /// Scrolls in the part of the form the keyboard leaves free.
    /// Replaces a short number: the caret goes behind it first.
    func retype(_ field: XCUIElement, _ text: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        XCTAssertTrue(becomes(field, "hasKeyboardFocus == true"))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + text)
    }

    func openMeal(_ slot: String, in app: XCUIApplication) {
        let meal = app.buttons["meal-dayline-\(slot)"]
        if !meal.exists, app.buttons["portal.nutrition"].waitForExistence(timeout: 8) { app.buttons["portal.nutrition"].tap() }
        XCTAssertTrue(meal.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollUntilVisible(meal, in: app))
        tapClearOfDock(meal)
        XCTAssertTrue(app.buttons["meal-food-picker-open"].waitForExistence(timeout: 5))
    }

    /// Every tap of a new meal with two foods, from its open page to the saved meal.

    /// The second of the two ways to train, on the day's page and in the calendar alike.
    func trackedButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["workout-start-session", "day-sheet-start"]))
            .element(boundBy: 1)
    }

    func openTrackedForm(_ app: XCUIApplication) {
        let start = trackedButton(in: app)
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        if start.frame.maxY > app.frame.height * 0.8 { app.swipeUp() }
        tapClearOfDock(start)
        XCTAssertTrue(app.textFields["exercise-fact-reps"].firstMatch.waitForExistence(timeout: 6))
    }

    func openTrackedDay(_ app: XCUIApplication) {
        openFirstTrainingDay(app)
        openTrackedForm(app)
    }

    func openQuickLog(_ arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += arguments
        app.launch()
        let simple = app.buttons[arguments.contains("de") ? "EINFACH" : "SIMPLE"]
        XCTAssertTrue(simple.waitForExistence(timeout: 8))
        simple.tap()
        let quickLog = app.buttons["simple-quick-log"]
        XCTAssertTrue(scrollUntilVisible(quickLog, in: app, attempts: 30))
        quickLog.tap()
        XCTAssertTrue(app.buttons["manual-workout-add"].waitForExistence(timeout: 4))
        return app
    }

    func openFinishedLSitReceipt(_ flags: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medal-receipt"] + flags
        app.launch()
        if flags.contains("-fitr-ui-test-next-card") {
            let advanced = app.buttons["ADVANCED"]
            XCTAssertTrue(advanced.waitForExistence(timeout: 10), "These examples open on the Simple page.")
            advanced.tap()
        }
        openFirstTrainingDay(app)
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-complete"].waitForExistence(timeout: 8))
        let save = app.buttons["workout-save"]
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        tapClearOfDock(save)
        // Under a big moment the receipt is hidden from VoiceOver, and so from a test.
        let receipt = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ["workout-receipt-done", "big-moment"]))
        XCTAssertTrue(receipt.firstMatch.waitForExistence(timeout: 8))
        return app
    }
}
