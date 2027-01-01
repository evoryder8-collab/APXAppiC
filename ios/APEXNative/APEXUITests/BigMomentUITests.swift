import XCTest

/// The one big moment of a day: it opens over the page of the save, stands in nobody's way and leaves the page complete.
@MainActor
final class BigMomentUITests: XCTestCase {
    private let firstWorkout = ["-fitr-ui-test-next-card", "workout"]
    private let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func moment(in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["big-moment"].firstMatch }
    private func card(in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["celebration"].firstMatch }

    /// On the stage beside the object, where nothing but the stage is.
    private func tapTheStage(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.12)).tap()
    }

    // MARK: Real saves

    func testTheFirstWorkoutOpensBigAndATapLeavesTheReceiptComplete() {
        let app = openFinishedLSitReceipt(firstWorkout)
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 4))
        XCTAssertEqual(moment(in: app).label, "First workout, 1 set. Gold medal, L-Sit.")
        XCTAssertFalse(card(in: app).exists, "VoiceOver reads the moment, not the page under it.")
        sleep(3)
        capture("big-first-workout")
        tapTheStage(app)
        XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 2))
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 2))
        XCTAssertEqual(card(in: app).label, "First workout, 1 set. Gold medal, L-Sit.")
        XCTAssertTrue(app.switches["Completed"].firstMatch.exists, "The whole receipt stands there.")
        capture("big-first-workout-receipt")
        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(scrollUntilVisible(done, in: app))
        tapClearOfDock(done)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    }

    func testAFirstQuickLogOpensBigAndTheNextRareThingOfTheDayIsTheCard() {
        let app = openQuickLog(firstWorkout)
        func log(_ search: String, _ id: String, _ value: String, in field: String) {
            app.buttons["manual-workout-add"].tap()
            let find = app.searchFields.firstMatch
            XCTAssertTrue(find.waitForExistence(timeout: 4))
            find.tap()
            // Return puts the keyboard away. On a small phone the last rows lie behind it.
            find.typeText(search + "\n")
            let movement = app.buttons["movement-picker-item-\(id)"]
            XCTAssertTrue(movement.waitForExistence(timeout: 4))
            movement.tap()
            let number = app.textFields[field]
            XCTAssertTrue(number.waitForExistence(timeout: 4))
            number.tap()
            app.typeText(value)
            app.buttons["Save"].tap()
        }
        log("Walking", "walk", "45", in: "exercise-fact-duration-minutes")
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(moment(in: app).label.hasPrefix("First workout"), moment(in: app).label)
        app.buttons["big-moment-continue"].tap()
        XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 2))
        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(scrollUntilVisible(done, in: app))
        tapClearOfDock(done)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))

        let quickLog = app.buttons["simple-quick-log"]
        XCTAssertTrue(scrollUntilVisible(quickLog, in: app, attempts: 30))
        quickLog.tap()
        XCTAssertTrue(app.buttons["manual-workout-add"].waitForExistence(timeout: 4))
        log("Push-Up", "push_up", "12", in: "exercise-fact-reps")
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(card(in: app).label.contains("Rank up"), card(in: app).label)
        XCTAssertFalse(moment(in: app).exists, "One big moment a day.")
        sleep(3)
        capture("big-second-is-the-card")
    }

    func testARankTestOpensBigOnceAndTheSecondRankOfTheDayStaysOnThePage() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "ranks"]
        app.launch()
        func test(_ rank: String, _ movement: String, _ reps: String) {
            let open = app.buttons["ranks.\(rank)"]
            XCTAssertTrue(scrollUntilVisible(open, in: app, attempts: 14))
            tapClearOfDock(open)
            let variation = app.buttons["ranks.\(movement)"]
            if movement != rank, variation.waitForExistence(timeout: 5) { variation.tap() }
            let start = app.buttons["ranks.start"]
            XCTAssertTrue(scrollUntilVisible(start, in: app, attempts: 8))
            start.tap()
            let field = app.textFields["ranks.reps"]
            XCTAssertTrue(field.waitForExistence(timeout: 6))
            field.tap()
            field.typeText(reps)
            app.buttons["ranks.submit"].tap()
        }
        func finish() {
            app.buttons["ranks.done"].tap()
            let close = app.buttons["ranks.close"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
        }
        test("push_up", "feet_elevated_push_up", "32")
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(moment(in: app).label.hasPrefix("Skilled, Rank up: "), moment(in: app).label)
        XCTAssertFalse(moment(in: app).label.contains("Apprentice"), "The highest rank stands for those below it.")
        sleep(3)
        capture("big-rank-test")
        tapTheStage(app)
        XCTAssertTrue(app.staticTexts["ranks.promoted.3"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["ranks.promoted.2"].exists)
        capture("big-rank-test-page")
        finish()

        test("pull_up", "pull_up", "20")
        XCTAssertTrue(app.staticTexts["ranks.result"].waitForExistence(timeout: 8))
        XCTAssertFalse(moment(in: app).waitForExistence(timeout: 2), "One big moment a day.")
        capture("big-rank-test-second")
        finish()
    }

    func testTheQuestThatWinsTheLastMedalOfTheChapterOpensBig() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "one-left"]
        app.launch()
        let hero = app.buttons["medals.featured"]
        XCTAssertTrue(scrollUntilVisible(hero, in: app, attempts: 12))
        tapClearOfDock(hero)
        let start = app.buttons["quest.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let value = app.textFields["quest.value"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap()
        value.typeText("30")
        app.buttons["quest.submit"].tap()
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(moment(in: app).label, "Chapter 1 complete, Chapter 2 unlocked. Gold medal, L-Sit.")
        sleep(3)
        capture("big-quest")
        // Done stands under Continue: a double tap ends the moment and leaves the result.
        app.buttons["big-moment-continue"].doubleTap()
        XCTAssertTrue(app.buttons["quest.done"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["quest.medal.3"].exists)
        capture("big-quest-page")
        app.buttons["quest.done"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
    }

    // MARK: A moment that comes late

    func testALateMomentOpensBigOverAReceiptNobodyTouched() {
        let app = openFinishedLSitReceipt(firstWorkout + ["-fitr-ui-test-late-moment"])
        XCTAssertFalse(moment(in: app).exists)
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 10))
        tapTheStage(app)
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 2))
    }

    func testALateMomentIsTheCardOnAReceiptThatIsInUse() {
        let app = openFinishedLSitReceipt(firstWorkout + ["-fitr-ui-test-late-moment"])
        app.swipeUp()
        app.swipeDown()
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(moment(in: app).exists)
        sleep(2)
        capture("big-late-is-the-card")
    }

    // MARK: What must wait

    func testAJoinLinkWaitsForTheBigMomentAndForItsReceipt() {
        let app = openFinishedLSitReceipt(firstWorkout)
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 4))
        XCUIDevice.shared.system.open(URL(string: "apex://join/ABC234")!)
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if ask.waitForExistence(timeout: 3) { ask.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        let join = app.buttons["train-together-join-confirm"]
        XCTAssertFalse(join.waitForExistence(timeout: 2.5))
        XCTAssertTrue(moment(in: app).exists, "It is still there.")
        app.buttons["big-moment-continue"].tap()
        XCTAssertFalse(join.waitForExistence(timeout: 2.5))
        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(scrollUntilVisible(done, in: app))
        tapClearOfDock(done)
        for _ in 0..<4 where !join.waitForExistence(timeout: 3) { tapBack(in: app) }
        XCTAssertTrue(join.exists, "The link was kept.")
    }

    // MARK: On the gallery page

    private let kinds = ["first", "rank", "chapter", "week", "many"]

    private func openGallery(_ kind: String, language: String = "en", arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-celebration", kind, "-fitr-ui-test-celebration-style", "big",
                                "-apex.ui-test-language", language] + arguments
        app.launch()
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 20), kind)
        return app
    }

    func testShareLeavesTheMomentOpenAndContinueEndsIt() {
        let app = openGallery("rank")
        app.buttons["big-moment-share"].tap()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        sleep(2)
        capture("big-share-sheet")
        app.swipeDown(velocity: .fast)
        let close = app.buttons["header.closeButton"].firstMatch
        if sheet.exists, close.exists { close.tap() }
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(moment(in: app).exists, "Sharing does not end it.")
        app.buttons["big-moment-continue"].tap()
        XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 2))
        XCTAssertTrue(card(in: app).exists)
    }

    func testTheFirstTapEndsItWhileEverythingStillMoves() {
        let app = openGallery("chapter")
        tapTheStage(app)
        XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 2))
        app.buttons["gallery-big"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 2), "On the object as well")
        app.buttons["gallery-big"].tap()
        XCTAssertTrue(moment(in: app).waitForExistence(timeout: 2))
        moment(in: app).tap()
        XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 2), "And on the words")
        for edge in [0.01, 0.995] {
            app.buttons["gallery-big"].tap()
            XCTAssertTrue(moment(in: app).waitForExistence(timeout: 2))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: edge)).tap()
            XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 2), "And at the very edge \(edge)")
        }
    }

    /// Nothing is cut: the words scroll, the object gets smaller, both buttons stay on the screen.
    func testEveryBigMomentFitsAlsoWithTheLargestText() {
        for (language, name, arguments) in [("en", "en", []), ("de", "de-largest", largest), ("th", "th-largest", largest),
                                            ("en", "still", ["-fitr-ui-test-reduce-motion"])] {
            let app = openGallery(kinds[0], language: language, arguments: arguments)
            for kind in kinds {
                if kind != kinds[0] {
                    let next = app.buttons["gallery-next"]
                    for _ in 0..<20 where next.label != kind { next.tap() }
                    XCTAssertEqual(next.label, kind)
                    app.buttons["gallery-big"].tap()
                    XCTAssertTrue(moment(in: app).waitForExistence(timeout: 5), "\(name) \(kind)")
                }
                sleep(3)
                capture("big-\(name)-\(kind)")
                let said = moment(in: app).frame, share = app.buttons["big-moment-share"], end = app.buttons["big-moment-continue"]
                for button in [share, end] {
                    XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(name) \(kind)")
                    XCTAssertGreaterThanOrEqual(button.frame.minX, 0, "\(name) \(kind)")
                    XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, "\(name) \(kind)")
                    XCTAssertLessThanOrEqual(button.frame.maxY, app.frame.maxY, "\(name) \(kind)")
                }
                XCTAssertLessThanOrEqual(said.maxY, share.frame.minY + 1, "The words end above the buttons: \(name) \(kind)")
                XCTAssertLessThanOrEqual(share.frame.maxY, end.frame.minY + 1, "Neither button lies on the other: \(name) \(kind)")
                XCTAssertGreaterThanOrEqual(said.minX, 0, "\(name) \(kind)")
                XCTAssertLessThanOrEqual(said.maxX, app.frame.maxX, "\(name) \(kind)")
                moment(in: app).swipeUp()
                XCTAssertTrue(moment(in: app).exists, "Reading on is no tap: \(name) \(kind)")
                if name.hasSuffix("largest") { capture("big-\(name)-\(kind)-end") }
                // iOS 27 may call a button not hittable while it takes taps. The tap itself tells.
                print("HITTABLE \(name) \(kind) \(end.isHittable)")
                end.tap()
                XCTAssertTrue(moment(in: app).waitForNonExistence(timeout: 2), "\(name) \(kind)")
            }
            app.terminate()
        }
    }
}
