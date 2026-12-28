import XCTest

/// The card at the top of a receipt that opens straight after a workout was saved.
@MainActor
final class WorkoutMomentUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func card(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["celebration"].firstMatch
    }

    private func cards(in app: XCUIApplication) -> Int {
        app.descendants(matching: .any).matching(identifier: "celebration").count
    }

    /// One set done with one plate more than last time, the other fourteen saved as skipped.
    private func finishTrackedWorkout(_ arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-last-time"] + arguments
        app.launch()
        openTrackedDay(app)
        app.buttons["exercise-fact-signed-load-plus"].tap()
        app.buttons["tracked-set-done"].tap()
        XCTAssertTrue(becomes(app.buttons["tracked-set-1-1"], "value == %@", "Done"))
        capture("moment-tracked-tick")
        let finish = app.buttons["tracked-workout-finish"], question = app.alerts.firstMatch
        for _ in 0..<8 where finish.frame.maxY > app.buttons["tracked-set-done"].frame.minY - 30 { app.swipeUp() }
        tapClearOfDock(finish)
        XCTAssertTrue(question.waitForExistence(timeout: 4))
        XCTAssertFalse(card(in: app).exists, "Nothing is praised before it is saved.")
        question.buttons["Save as skipped"].tap()
        XCTAssertTrue(app.buttons["workout-receipt-done"].waitForExistence(timeout: 8))
        return app
    }

    func testTheCardShowsTheReceiptsOwnNumberAndANewBest() {
        let app = finishTrackedWorkout()
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 4))
        sleep(3)
        capture("moment-tracked-receipt")
        let volume = app.staticTexts["workout-receipt-loaded-volume"]
        XCTAssertTrue(volume.waitForExistence(timeout: 3))
        XCTAssertEqual(volume.label, "625 kg")
        // The card is read as a sentence, so the unit is a word there.
        let spoken = card(in: app).label
        XCTAssertTrue(spoken.contains("625 kilograms"), spoken)
        XCTAssertTrue(spoken.contains("62.5 kilograms, 10 reps"), "The new best stands above the workout's number: \(spoken)")
        XCTAssertEqual(cards(in: app), 1)
    }

    func testDoneClosesTheReceiptWhileTheCardIsStillMoving() {
        let app = openFinishedLSitReceipt()
        let done = app.buttons["workout-receipt-done"]
        for _ in 0..<6 where !done.isHittable { app.swipeUp(velocity: .fast) }
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 4))
        XCTAssertFalse(card(in: app).exists)
    }

    func testAMedalAndTheWorkoutShareOneCard() {
        let app = openFinishedLSitReceipt()
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 4))
        // A 32-second L-Sit passes the 30-second Gold time on the first try.
        let spoken = card(in: app).label
        XCTAssertTrue(spoken.contains("Gold medal, L-Sit"), spoken)
        XCTAssertFalse(spoken.contains("Bronze") || spoken.contains("Silver"), "Three medals of one movement are one line: \(spoken)")
        XCTAssertTrue(spoken.contains("Workout saved, 1 set"), spoken)
        XCTAssertEqual(cards(in: app), 1)
        let completed = app.switches["Completed"].firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 5), "The receipt comes in under the card by itself.")
        XCTAssertEqual(completed.value as? String, "1")
        sleep(3)
        capture("moment-medal-receipt")
    }

    func testChangingASetOnTheOpenReceiptNeverPlaysTheCardAgain() {
        let app = openFinishedLSitReceipt()
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 4))
        let spoken = card(in: app).label
        let remove = app.buttons["workout-remove-set"].firstMatch, second = app.staticTexts["SET 2"]
        func addSet() {
            let add = app.buttons["workout-add-set"].firstMatch
            XCTAssertTrue(scrollUntilVisible(add, in: app, attempts: 12))
            tapClearOfDock(add)
            XCTAssertTrue(second.waitForExistence(timeout: 5))
        }
        func removeSet() {
            XCTAssertTrue(scrollUntilVisible(remove, in: app, attempts: 12))
            tapClearOfDock(remove)
            let confirm = app.buttons["Remove"].firstMatch
            XCTAssertTrue(confirm.waitForExistence(timeout: 4))
            confirm.tap()
            XCTAssertTrue(confirm.waitForNonExistence(timeout: 4))
        }
        addSet()
        removeSet()
        XCTAssertTrue(second.waitForNonExistence(timeout: 5))
        addSet()
        for _ in 0..<6 { app.swipeDown(velocity: .fast) }
        XCTAssertEqual(cards(in: app), 1)
        XCTAssertEqual(card(in: app).label, spoken, "The card is a picture of the save.")
        capture("moment-after-changing-sets")
    }

    func testTheSameWorkoutOpenedLaterHasNoCard() {
        let app = openFinishedLSitReceipt()
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 4))
        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(scrollUntilVisible(done, in: app, attempts: 20))
        tapClearOfDock(done)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        let simple = app.buttons["SIMPLE"]
        for _ in 0..<4 where !simple.exists { tapBack(in: app) }
        // The page behind keeps its place, so on a small phone the switch stands under the clock.
        app.swipeDown()
        openSimpleHome(app)
        XCTAssertTrue(app.descendants(matching: .any)["simple-training-metric"].firstMatch.waitForExistence(timeout: 5))
        // The example day has another finished workout.
        let workouts = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'completed-workout-' AND NOT identifier BEGINSWITH 'completed-workout-delete-'"))
        let hold = app.staticTexts["L-Sit"].firstMatch
        XCTAssertTrue(scrollUntilVisible(workouts.firstMatch, in: app))
        XCTAssertFalse(card(in: app).exists, "A plain workout day has its moment on the receipt only.")
        capture("moment-simple-page")
        for index in 0..<workouts.count where !hold.exists {
            let workout = workouts.element(boundBy: index)
            XCTAssertTrue(scrollUntilVisible(workout, in: app, attempts: 6))
            tapClearOfDock(workout)
            if !hold.waitForExistence(timeout: 3) { tapClearOfDock(workout) }
        }
        let open = app.buttons["View and edit sets"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(open, in: app, attempts: 8))
        tapClearOfDock(open)
        XCTAssertTrue(app.staticTexts["workout-receipt-loaded-volume"].waitForExistence(timeout: 6))
        XCTAssertTrue(hold.exists, "It is the workout that earned the medal.")
        XCTAssertFalse(card(in: app).exists)
        capture("moment-opened-later")
    }

    func testAFailedSavePraisesNothingAndKeepsTheWorkout() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medal-receipt", "-fitr-ui-test-save-failure"]
        app.launch()
        openFirstTrainingDay(app)
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)
        let page = app.descendants(matching: .any)["workout-phase-complete"], save = app.buttons["workout-save"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Check and save"].exists)
        capture("moment-check-and-save")
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        tapClearOfDock(save)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(card(in: app).exists)
        XCTAssertFalse(app.buttons["workout-receipt-done"].exists)
        capture("moment-save-failed")
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(page.exists, "The workout is still there.")
        // The medal was not used up by the save that failed.
        tapClearOfDock(save)
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(card(in: app).label.contains("Gold medal, L-Sit"), card(in: app).label)
    }

    func testAWorkoutWithoutRecordedSetsHasNoNumberOnItsCard() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-finished-without-sets")
        app.launch()
        openFirstTrainingDay(app)
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)
        let finished = app.buttons["workout-already-finished"]
        XCTAssertTrue(finished.waitForExistence(timeout: 10))
        finished.tap()
        let confirm = app.buttons["workout-already-finished-without-wearable"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(app.buttons["workout-receipt-done"].waitForExistence(timeout: 10))
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["workout-planned-sets-added"].waitForExistence(timeout: 4))
        let spoken = card(in: app).label
        XCTAssertFalse(spoken.contains("kilogram") || spoken.contains(" set"), "Nobody recorded a set: \(spoken)")
        sleep(3)
        capture("moment-without-sets")
    }

    func testTheCardFitsTheLargestTextInGerman() {
        let app = openFinishedLSitReceipt([
            "-apex.ui-test-language", "de", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let card = card(in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(card.frame.minX, 0)
        XCTAssertLessThanOrEqual(card.frame.maxX, app.frame.maxX)
        sleep(3)
        capture("moment-largest-de")
        app.swipeUp()
        capture("moment-largest-de-below")
        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(scrollUntilVisible(done, in: app))
        XCTAssertLessThanOrEqual(done.frame.maxX, app.frame.maxX)
        tapClearOfDock(done)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    }

    /// A workout logged afterwards opens its receipt only when it earned something besides its own number.
    func testAQuickLogThatEarnsAMedalOpensItsReceipt() {
        let app = openQuickLog(["-fitr-ui-test-last-time"])
        app.buttons["manual-workout-add"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("L-Sit")
        let hold = app.buttons["movement-picker-item-l_sit"]
        XCTAssertTrue(hold.waitForExistence(timeout: 4))
        hold.tap()
        let seconds = app.textFields["exercise-fact-duration-seconds"]
        XCTAssertTrue(seconds.waitForExistence(timeout: 4))
        seconds.tap()
        app.typeText("32")
        capture("moment-quick-log")
        app.buttons["Save"].tap()
        XCTAssertTrue(card(in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(card(in: app).label.contains("Gold medal, L-Sit"), card(in: app).label)
        sleep(3)
        capture("moment-quick-log-receipt")
        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(scrollUntilVisible(done, in: app))
        tapClearOfDock(done)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["simple-quick-log"].waitForExistence(timeout: 5), "One tap leads back to the page it started from.")
        XCTAssertFalse(app.buttons["manual-workout-add"].exists)
    }
}
