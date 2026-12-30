import XCTest

/// The pages that explain what the app does, opened the way a person finds them.
@MainActor
final class GuideUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSettingsLeadToTheGuideItsPagesAndTheTips() {
        let app = configuredApp()
        app.launchArguments += ["-apex.ui-test-language", "en"]
        app.launch()
        let settings = app.buttons["portal.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        let entry = app.buttons["settings-guide"]
        XCTAssertTrue(scrollUntilVisible(entry, in: app))
        capture("guide-settings")
        tapClearOfDock(entry)

        XCTAssertTrue(app.buttons["guide-topic-slider"].waitForExistence(timeout: 6), "The first page of the first chapter")
        app.buttons["guide-chapter-training"].tap()
        XCTAssertTrue(becomes(app.buttons["guide-topic-last_time"], "isHittable == true"), "A chapter's name leads to it")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("siri")
        XCTAssertTrue(app.buttons["guide-topic-slider"].waitForNonExistence(timeout: 4))
        app.buttons["guide-topic-siri"].tap()
        let story = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Log water in FITR MAX'")).firstMatch
        XCTAssertTrue(story.waitForExistence(timeout: 4), "The page has its everyday case")
        capture("guide-page")
        // The bar of Settings lies behind the sheet.
        app.navigationBars.containing(.button, identifier: "guide-done").buttons.firstMatch.tap()

        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.buttons["Clear text"].tap()
        search.typeText("flax")
        let tip = app.buttons["guide-advantage-the_seed_shot"]
        XCTAssertTrue(tip.waitForExistence(timeout: 4))
        tip.tap()
        XCTAssertTrue(app.staticTexts["What to do"].waitForExistence(timeout: 4))
        capture("guide-tip")
        app.buttons["guide-done"].tap()
        XCTAssertTrue(app.buttons["guide-done"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(entry.exists)
    }

    func testAHintLeadsToItsPage() {
        let app = openNextCard("usual", arguments: ["-fitr-ui-test-hints", "reminder", "-fitr-ui-test-never-asked"])
        let topic = app.buttons["tip-topic"]
        XCTAssertTrue(topic.waitForExistence(timeout: 6))
        capture("tip-topic")
        tapClearOfDock(topic)
        XCTAssertTrue(app.staticTexts["Reminders you can answer"].waitForExistence(timeout: 4))
        app.buttons["guide-done"].tap()
        XCTAssertTrue(app.buttons["guide-done"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(topic.exists, "Reading does not close the hint")
    }
}
