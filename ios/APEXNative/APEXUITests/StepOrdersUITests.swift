import XCTest

/// The orders as iOS carries them out while FITR MAX is closed: as the action of a shortcut. The app's own tiles in the
/// Shortcuts app and Siri run only an app that is signed by a team, which a test build is not.
@MainActor
final class StepOrdersUITests: XCTestCase {
    private let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }

    /// Without `-fitr-ui-test-closed` the next start by iOS is a real one again.
    override func tearDown() async throws {
        // The answer iOS shows stays over everything until somebody closes it, also over the next test.
        let done = springboard.buttons["Done"].firstMatch
        if !done.waitForNonExistence(timeout: 3) { done.tap() }
        let app = configuredApp()
        app.launch()
        app.terminate()
    }

    /// Leaves a person on the phone whose Next card shows this step, with the app closed.
    private func close(with card: String) {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-closed", card]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["next-card-words"].firstMatch.waitForExistence(timeout: 15))
        app.terminate()
        XCTAssertEqual(app.state, .notRunning)
    }

    /// The labels are those of Apple's own app.
    private func makeShortcut(_ action: String) {
        shortcuts.terminate()
        shortcuts.launch()
        // iOS 27 first tells what is new in its app.
        let news = shortcuts.buttons["Continue"]
        if news.waitForExistence(timeout: 3) {
            news.tap()
            XCTAssertTrue(news.waitForNonExistence(timeout: 5))
        }
        // "Create Shortcut" until iOS 26, "New Shortcut" since iOS 27.
        let new = shortcuts.buttons.matching(NSPredicate(format: "label IN {'Create Shortcut', 'New Shortcut'}")).firstMatch
        new.tap()
        // "Search Actions" until iOS 26, "Search" since iOS 27, and there the page just left has one of that name too.
        XCTAssertTrue(new.waitForNonExistence(timeout: 10))
        // With Apple Intelligence, iOS 27 first asks for a description in words.
        let editor = shortcuts.buttons["Editor"]
        if editor.waitForExistence(timeout: 2) { editor.tap() }
        let search = shortcuts.searchFields.matching(NSPredicate(format: "label IN {'Search Actions', 'Search'}")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText(action)
        // The middle of the row is one of its meals.
        let found = shortcuts.cells[action].firstMatch.staticTexts[action].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), action)
        found.tap()
        XCTAssertTrue(shortcuts.buttons["Remove Action"].waitForExistence(timeout: 8), action)
    }

    private func press() {
        shortcuts.buttons["play"].firstMatch.tap()
    }

    private func hears(_ words: String, line: UInt = #line) {
        let answer = springboard.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 20), words, line: line)
        keep(words)
        springboard.buttons["Done"].firstMatch.tap()
        XCTAssertNotEqual(app.state, .runningForeground, line: line)
    }

    func testAMealIsSavedOnceWhileTheAppStaysClosed() {
        close(with: "usual")
        makeShortcut("Log my usual meal")
        press()
        hears("Logged: Breakfast, ")
        XCTAssertTrue(shortcuts.buttons["play"].firstMatch.waitForExistence(timeout: 8))
        press()
        hears("Breakfast: Already logged.")
    }

    func testAnUnknownMealAndAWorkoutOpenTheAppAtTheirPlace() {
        close(with: "first")
        makeShortcut("Log my usual meal")
        press()
        XCTAssertTrue(app.staticTexts["Build this meal"].waitForExistence(timeout: 25))
        keep("Unknown meal")

        for action in ["Log the next step", "Start my workout"] {
            close(with: "workout")
            makeShortcut(action)
            press()
            XCTAssertTrue(app.buttons["Exit"].waitForExistence(timeout: 25), action)
            keep(action)
        }
    }

    private func keep(_ name: String) {
        let photo = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        photo.name = name
        photo.lifetime = .keepAlways
        add(photo)
    }
}
