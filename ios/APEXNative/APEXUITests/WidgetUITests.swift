import XCTest

/// The lock screen and the home screen, drawn by iOS itself.
@MainActor
final class WidgetUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .dark
    }

    // MARK: The workout

    func testTheLockScreenCountsTheSameSecondsAsThePlayer() throws {
        let app = configuredApp()
        // A start clears what a run that broke off left standing. iOS starts the app for it while the next one is installed,
        // and that run never begins.
        addTeardownBlock { @MainActor in
            app.launch()
            app.terminate()
        }
        app.launch()
        XCTAssertTrue(expandFitnessPlan(in: app))
        app.buttons["portal.transition"].tap()
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")).firstMatch
        XCTAssertTrue(scrollUntilVisible(day, in: app))
        day.tap()
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)
        XCTAssertTrue(app.buttons["workout-skip-warmup"].waitForExistence(timeout: 8))
        let warmup = app.descendants(matching: .any)["workout-phase-warmup"].staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+:[0-9][0-9]")).firstMatch
        try compare(app, warmup, "warm-up")

        // Paused, the lock screen stands still like the player does.
        app.buttons["Pause"].firstMatch.tap()
        let standing = try XCTUnwrap(seconds(warmup.label))
        openCover()
        // Only the very first time does iOS ask here.
        let allow = springboard.buttons["Allow"].firstMatch
        if allow.exists { allow.tap() }
        XCTAssertTrue(lockCountdown.waitForExistence(timeout: 5))
        XCTAssertEqual(seconds(lockCountdown.label), standing)
        capture("lock-paused")
        sleep(3)
        XCTAssertEqual(seconds(lockCountdown.label), standing)
        comeBack(to: app)
        XCTAssertEqual(try XCTUnwrap(seconds(warmup.label)), standing)
        app.buttons["Resume"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 3))
        try compare(app, warmup, "after a pause")

        app.buttons["workout-skip-warmup"].tap()
        XCTAssertTrue(app.buttons["workout-end-set"].waitForExistence(timeout: 5))
        app.buttons["workout-end-set"].tap()
        let rest = app.staticTexts["workout-rest-countdown"]
        XCTAssertTrue(rest.waitForExistence(timeout: 4))
        try compare(app, rest, "rest")
        app.buttons["workout-extend-rest"].tap()
        try compare(app, rest, "a longer rest")

        // Out of the app the number runs in the island, and held down it shows the exercise.
        if !hasHomeButton {
            XCUIDevice.shared.press(.home)
            sleep(2)
            capture("island")
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.2)
            sleep(1)
            capture("island-open")
            // A tap there opens the app where it is.
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.09)).tap()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            sleep(1)
            XCTAssertTrue(rest.exists)
        }

        // The next set waits for what the last one was.
        let reps = app.textFields["exercise-fact-reps"]
        XCTAssertTrue(scrollUntilVisible(reps, in: app))
        retype(reps, "12")
        app.buttons["workout-skip-rest"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 4))
        openCover()
        XCTAssertTrue(springboard.staticTexts["SET 2 OF 3"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertNil(seconds(lockCountdown.label), "A skipped rest is gone there too")
        capture("lock-set")
        comeBack(to: app)

        // Closed in the app switcher, nothing may stand there for hours.
        app.buttons["Resume"].firstMatch.tap()
        app.buttons["workout-end-set"].tap()
        XCTAssertTrue(rest.waitForExistence(timeout: 4))
        openCover()
        XCTAssertTrue(lockCountdown.waitForExistence(timeout: 5))
        XCTAssertNotNil(seconds(lockCountdown.label))
        XCTAssertFalse(springboard.staticTexts["PAUSED"].exists, "The card of the paused set has made room")
        comeBack(to: app)
        if hasHomeButton { return }
        closeInTheSwitcher(app)
        openCover()
        sleep(3)
        capture("lock-after-close")
        XCTAssertFalse(lockCountdown.exists)
    }

    /// Both ends of the rest by the clock of this Mac, taken in the moment in which each number changes.
    private func compare(_ app: XCUIApplication, _ number: XCUIElement, _ name: String) throws {
        let inside = try end(number)
        openCover()
        XCTAssertTrue(lockCountdown.waitForExistence(timeout: 5), "\(name)\n\(springboard.debugDescription)")
        capture("lock-\(name)")
        let outside = try end(lockCountdown)
        comeBack(to: app)
        let again = try end(number)
        print("REST ENDS \(name): lock screen \(outside.timeIntervalSince(inside)) s, player after the return \(again.timeIntervalSince(inside)) s")
        XCTAssertEqual(outside.timeIntervalSince(inside), 0, accuracy: 1, name)
        XCTAssertEqual(again.timeIntervalSince(outside), 0, accuracy: 1, name)
    }

    private func end(_ number: XCUIElement) throws -> Date {
        // The first change can be the jump of a page that just came back, in the middle of a second.
        var last = number.label, changes = 0
        for _ in 0..<120 {
            let label = number.label
            guard label != last else { continue }
            (last, changes) = (label, changes + 1)
            if changes == 2, let left = seconds(label) { return .now + Double(left) }
        }
        XCTFail("The number stands still: \(last)")
        throw CancellationError()
    }

    private func seconds(_ label: String) -> Int? {
        let parts = label.split(separator: ":").compactMap { Int($0) }
        return parts.isEmpty ? nil : parts.reduce(0) { $0 * 60 + $1 }
    }

    /// Such a phone has no island, and its app switcher opens with a double press that a test cannot do.
    private var hasHomeButton: Bool { springboard.frame.height < 700 }

    private var lockCountdown: XCUIElement { springboard.descendants(matching: .any)["workout-lock-countdown"].firstMatch }

    /// While iOS still opens the app, it takes no tap.
    private func comeBack(to app: XCUIApplication) {
        app.activate()
        sleep(1)
    }

    private func closeInTheSwitcher(_ app: XCUIApplication) {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.998)).press(
            forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)),
            withVelocity: .slow, thenHoldForDuration: 1
        )
        let card = springboard.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "card:ch.apexperformance.APEX")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), springboard.debugDescription)
        card.swipeUp(velocity: .fast)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
    }

    private func openCover() {
        XCUIDevice.shared.press(.home)
        sleep(1)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.003)).press(
            forDuration: 0.02, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.85)),
            withVelocity: .fast, thenHoldForDuration: 0
        )
        sleep(1)
    }

    // MARK: The home screen

    /// Puts the widgets on the home screen like a person does, and presses their buttons there.
    func testTheWidgetsLogFromTheHomeScreen() throws {
        continueAfterFailure = true
        let app = openNextCard("usual")
        XCUIDevice.shared.press(.home)
        sleep(2)
        let yes = springboard.buttons["Yes, log it"].firstMatch
        // A phone that ran this test before has them already.
        if !yes.waitForExistence(timeout: 8) { for page in 0..<3 { add(page: page) } }
        capture("home")
        XCTAssertTrue(yes.waitForExistence(timeout: 10))
        // Twice, as fast as this Mac can.
        yes.doubleTap()
        let receipt = springboard.staticTexts["Logged, 330 kcal"].firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout: 15))
        capture("home-logged")
        springboard.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(yes.waitForExistence(timeout: 15), "Undo brings the step back")
        capture("home-undone")

        let glass = springboard.buttons["+ 250\u{00A0}ml"].firstMatch
        XCTAssertTrue(glass.waitForExistence(timeout: 5))
        glass.tap()
        XCTAssertTrue(springboard.staticTexts["1.50\u{00A0}L"].firstMatch.waitForExistence(timeout: 15))
        capture("home-glass")

        // With the app closed iOS starts it for the tap, and nobody sees it.
        app.terminate()
        app.launchArguments = configuredApp().launchArguments + ["-fitr-ui-test-closed", "usual", "-fitr-ui-test-owner", UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["next-card-words"].firstMatch.waitForExistence(timeout: 15))
        sleep(2)
        app.terminate()
        turnToTheWidgets()
        // The button of the person before is still there until iOS has drawn the new one. Their glass is a sign of it.
        XCTAssertTrue(springboard.staticTexts["1.50\u{00A0}L"].firstMatch.waitForNonExistence(timeout: 20))
        XCTAssertTrue(yes.waitForExistence(timeout: 15))
        yes.tap()
        XCTAssertTrue(receipt.waitForExistence(timeout: 30), "Saved with the app closed")
        XCTAssertNotEqual(app.state, .runningForeground)
        capture("home-closed-app")

        // At the next start by iOS nobody is signed in, so nothing is saved and nothing of the example person stays.
        app.launchArguments = configuredApp().launchArguments
        app.launch()
        sleep(3)
        app.terminate()
        turnToTheWidgets()
        XCTAssertTrue(glass.waitForExistence(timeout: 15))
        glass.tap()
        XCTAssertTrue(springboard.staticTexts["Open FITR MAX"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(glass.waitForNonExistence(timeout: 15))
        capture("home-signed-out")
    }

    /// When an app ends, iOS 27 shows the page with its icon, and the widgets have pushed that to the next page.
    private func turnToTheWidgets() {
        if !springboard.buttons["+ 250\u{00A0}ml"].firstMatch.waitForExistence(timeout: 5) { springboard.swipeRight() }
    }

    private func add(page: Int) {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 1.8)
        let edit = springboard.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        edit.tap()
        let new = springboard.buttons["Add Widget"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 8))
        new.tap()
        let search = springboard.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 12))
        search.tap()
        search.typeText("FITR")
        sleep(2)
        let found = springboard.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'FITR MAX' AND NOT identifier CONTAINS 'icon'"))
            .allElementsBoundByIndex.last { $0.isHittable }
        capture("gallery-\(page)")
        found?.tap()
        sleep(2)
        for _ in 0..<page { springboard.swipeLeft() }
        sleep(1)
        capture("gallery-page-\(page)")
        springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).allElementsBoundByIndex.last?.tap()
        sleep(2)
        let done = springboard.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() } else { XCUIDevice.shared.press(.home) }
        sleep(1)
    }
}
