import XCTest
import Vision

@MainActor
final class APEXSmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testQuickLogKeepsSelectedCalendarDateAcrossSimpleAndAdvanced() {
        let app = configuredApp()
        app.launch()
        XCTAssertTrue(app.buttons["SIMPLE"].waitForExistence(timeout: 8))
        app.buttons["SIMPLE"].tap()
        let previousDay = app.buttons["Previous day"].firstMatch
        XCTAssertTrue(previousDay.waitForExistence(timeout: 5))
        previousDay.tap()
        let yesterday = calendarKey(offset: -1)
        let quickLog = app.buttons["simple-quick-log"]
        XCTAssertTrue(scrollUntilVisible(quickLog, in: app, attempts: 10))
        quickLog.tap()
        let date = app.descendants(matching: .any)["manual-workout-date"].firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        XCTAssertEqual(date.value as? String, yesterday)
        app.buttons["Cancel"].tap()
        for _ in 0..<8 {
            if app.buttons["ADVANCED"].isHittable { break }
            app.swipeDown()
        }
        app.buttons["ADVANCED"].tap()
        let custom = app.buttons["portal.custom"]
        XCTAssertTrue(scrollUntilVisible(custom, in: app, attempts: 8))
        custom.tap()
        let advancedLog = app.buttons["training-quick-log"]
        XCTAssertTrue(scrollUntilVisible(advancedLog, in: app, attempts: 8))
        advancedLog.tap()
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        XCTAssertEqual(date.value as? String, yesterday)
        app.buttons["Cancel"].tap()
    }

    /// Opens the Simple page of an account whose Next card shows one kind of step.
    private func openNextCard(_ kind: String, language: String = "en", arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-next-card", kind, "-apex.ui-test-language", language] + arguments
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["next-card-words"].firstMatch.waitForExistence(timeout: 10), kind)
        return app
    }

    private func nextCardSays(_ words: String, in app: XCUIApplication) -> Bool {
        becomes(app.descendants(matching: .any)["next-card-words"].firstMatch, "label CONTAINS %@", words)
    }

    func testOneTapLogsTheUsualBreakfastAndUndoTakesItBack() {
        let app = openNextCard("usual")
        XCTAssertTrue(nextCardSays("Your usual breakfast", in: app))
        XCTAssertTrue(nextCardSays("Swiss rolled oats and High protein milk", in: app))
        XCTAssertTrue(nextCardSays("330 kcal", in: app))
        capture("next-usual")

        app.buttons["next-card-yes"].tap()
        let saved = app.descendants(matching: .any)["next-card-saved"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertTrue(becomes(saved, "label CONTAINS %@", "Breakfast · 330\u{00A0}kcal"), saved.label)
        capture("next-saved")
        app.buttons["next-card-undo"].tap()
        XCTAssertTrue(nextCardSays("Your usual breakfast", in: app), "The breakfast is gone, so it is offered again")

        // Left alone, the card moves on by itself, and the breakfast stays.
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertTrue(saved.waitForNonExistence(timeout: 10))
        XCTAssertTrue(nextCardSays("Everything essential is logged", in: app))
        capture("next-done")
    }

    func testChangeOpensTheUsualBreakfastOnTheMealPageAndLogsNothingYet() {
        let app = openNextCard("usual")
        app.buttons["next-card-change"].tap()
        let foods = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal-item-delete-"))
        XCTAssertTrue(foods.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(foods.count, 2, "Both foods of the usual breakfast are filled in")
        capture("next-change")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["next-card-words"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(nextCardSays("Your usual breakfast", in: app))
    }

    func testEveryKindOfNextCardSaysWhyAndDoesWhatItSays() {
        var app = openNextCard("yesterday")
        XCTAssertTrue(nextCardSays("Same as yesterday", in: app))
        capture("next-yesterday")
        app.buttons["next-card-not-now"].tap()
        XCTAssertTrue(app.buttons["next-card-yes"].waitForNonExistence(timeout: 4), "Put off, it is not asked again today")

        app = openNextCard("first")
        capture("next-first")
        XCTAssertEqual(app.buttons["next-card-yes"].label, "Log breakfast")
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 6))
        capture("next-first-page")

        app = openNextCard("planned")
        XCTAssertTrue(nextCardSays("Planned meal", in: app))
        capture("next-planned")
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(app.buttons["next-card-undo"].waitForExistence(timeout: 4))
        app.buttons["next-card-undo"].tap()
        XCTAssertTrue(nextCardSays("Planned meal", in: app))

        app = openNextCard("coming")
        XCTAssertTrue(nextCardSays("Next at 23:59 · Your usual lunch", in: app))
        capture("next-coming")

        app = openNextCard("supplements")
        XCTAssertTrue(nextCardSays("Taurine and Fish oil", in: app))
        capture("next-supplements")
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(app.buttons["next-card-undo"].waitForExistence(timeout: 4))
        app.buttons["next-card-undo"].tap()
        XCTAssertTrue(nextCardSays("Taurine and Fish oil", in: app))
        XCTAssertTrue(nextCardSays("2 supplements", in: app))

        app = openNextCard("water")
        XCTAssertTrue(nextCardSays("1.25 of 2.50 L", in: app))
        capture("next-water")
        app.buttons["next-card-yes"].tap()
        XCTAssertTrue(app.buttons["next-card-undo"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["simple-water-metric"].label.contains("Water"))
        capture("next-water-saved")
        app.buttons["next-card-undo"].tap()
        XCTAssertTrue(nextCardSays("1.25 of 2.50 L", in: app), "Exactly that glass is gone again")

        app = openNextCard("workout")
        XCTAssertTrue(nextCardSays("Dumbbell overhead press, Feet-elevated push-ups, Lateral raises", in: app), "The exercises are shown before Start")
        capture("next-workout")
        app.buttons["next-card-change"].tap()
        XCTAssertTrue(app.buttons["start-full"].waitForExistence(timeout: 6), "The preview, not the running workout")
        capture("next-workout-preview")
    }

    func testTheNextCardFitsEveryTextSizeAndLongLanguages() {
        for (language, size) in [("de", "L"), ("ro", "XXXL"), ("de", "AccessibilityXXXL")] {
            for kind in ["usual", "supplements", "water", "workout"] {
                let app = openNextCard(kind, language: language,
                                       arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"])
                capture("next-\(kind)-\(language)-\(size)")
                for id in ["next-card-yes", "next-card-change", "next-card-not-now"] {
                    let button = app.buttons[id]
                    XCTAssertTrue(scrollUntilVisible(button, in: app, attempts: 12), "\(kind) \(id) \(language) \(size)")
                    XCTAssertGreaterThanOrEqual(button.frame.height, 43.9, id)
                    XCTAssertGreaterThanOrEqual(button.frame.width, 43.9, id)
                    XCTAssertGreaterThanOrEqual(button.frame.minX, 0, id)
                    XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, id)
                }
                capture("next-\(kind)-\(language)-\(size)-buttons")
            }
        }
    }

    func testADHDModeLeavesOnlyWhatItsSentenceNames() {
        let app = openNextCard("usual")
        let extras = ["morning-check-summary", "simple-quick-log"].map { app.buttons[$0] }
        XCTAssertTrue(extras[0].exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Your body index")).firstMatch.exists)

        app.buttons["portal.settings"].tap()
        let toggle = app.switches["settings-adhd-mode"]
        XCTAssertTrue(scrollUntilVisible(toggle, in: app))
        capture("settings-simple-mode")
        XCTAssertTrue(app.switches["Show the Next card"].exists)
        XCTAssertTrue(app.switches["Show Body Index shortcut"].exists)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertTrue(becomes(toggle, "value == '1'"))
        XCTAssertTrue(app.switches["Show Body Index shortcut"].waitForNonExistence(timeout: 4), "It would do nothing now")
        capture("settings-simple-mode-adhd")
        tapBack(in: app)

        XCTAssertTrue(app.buttons["next-card-yes"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["simple-water-metric"].exists)
        for extra in extras { XCTAssertFalse(extra.exists) }
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Your body index")).firstMatch.exists)
        capture("next-adhd")
    }

    func testQuickLogRIRAllowsTypingTappingAndClearing() {
        let app = configuredApp()
        app.launch()
        XCTAssertTrue(app.buttons["SIMPLE"].waitForExistence(timeout: 8))
        app.buttons["SIMPLE"].tap()
        let quickLog = app.buttons["simple-quick-log"]
        XCTAssertTrue(scrollUntilVisible(quickLog, in: app, attempts: 10))
        quickLog.tap()
        let addExercise = app.buttons["manual-workout-add"]
        XCTAssertTrue(addExercise.waitForExistence(timeout: 4))
        XCTAssertEqual(addExercise.label, "Add exercise")
        addExercise.tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("Push-Up")
        let pushUp = app.buttons["movement-picker-item-push_up"]
        XCTAssertTrue(pushUp.waitForExistence(timeout: 4))
        pushUp.tap()

        let rir = app.textFields["exercise-fact-rir"]
        let load = app.textFields["exercise-fact-signed-load"]
        XCTAssertTrue(rir.waitForExistence(timeout: 4))
        XCTAssertEqual(rir.placeholderValue, "—")
        XCTAssertGreaterThan(rir.frame.minY, load.frame.maxY)
        XCTAssertNotEqual(rir.value as? String, "0")

        let five = app.buttons["exercise-fact-rir-option-5"]
        XCTAssertTrue(scrollUntilVisible(five, in: app, attempts: 5))
        XCTAssertEqual(five.label, "5+")
        five.tap()
        XCTAssertEqual(rir.value as? String, "5")

        let clear = app.buttons["exercise-fact-rir-clear"]
        clear.tap()
        XCTAssertFalse(clear.isEnabled)
        rir.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2))
        // The digits of an Arabic keyboard.
        rir.typeText("٣")
        XCTAssertTrue(becomes(app.buttons["exercise-fact-rir-option-3"], "selected == true"))
        load.tap()
        load.typeText("٤٢٫٥")

        // A RIR choice closes the keyboard of the load field too, and the field then shows the load that was stored.
        // On a 375 point phone the middle of the choices lies at the edge of that keyboard: tap their upper half.
        let zero = app.buttons["exercise-fact-rir-option-0"]
        XCTAssertTrue(zero.exists)
        for _ in 0..<4 where zero.frame.midY > app.keyboards.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        tapClearOfDock(zero)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 2))
        XCTAssertEqual(rir.value as? String, "0")
        XCTAssertEqual(load.value as? String, "42.5")
        capture("quick-log-rir-zero")
        clear.tap()
        XCTAssertFalse(clear.isEnabled)
        XCTAssertNotEqual(rir.value as? String, "0")
    }

    func testDecliningConsentCanSignOutWithoutSupplyingHealthData() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-apex-preview", "induction", "-apex-ui-test-first-run", "-AppleLanguages", "(en)",
        ]
        app.launchEnvironment["APEX_UI_TESTING"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["I don't accept"].waitForExistence(timeout: 8))
        app.buttons["I don't accept"].tap()
        let alert = app.alerts["FITR MAX cannot personalise without permission"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        XCTAssertTrue(alert.buttons["Review consent"].exists)
        XCTAssertTrue(alert.buttons["Sign out"].exists)
        alert.buttons["Sign out"].tap()

        XCTAssertTrue(
            app.buttons["Continue with eMail"].waitForExistence(timeout: 5),
            "declining consent must leave setup without collecting body, movement or safety answers"
        )
    }

    func testAFailedFirstLoadFitsEveryTextSizeAndOffersTryAgainAndSignOut() {
        continueAfterFailure = true
        for size in ["L", "XXXL", "AccessibilityM", "AccessibilityXXXL"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-apex-preview", "load-failed", "-apex-ui-test-first-run", "-AppleLanguages", "(en)",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size,
            ]
            app.launchEnvironment["APEX_UI_TESTING"] = "1"
            app.launch()

            let retry = app.buttons["Try again"], leave = app.buttons["Sign out"]
            XCTAssertTrue(retry.waitForExistence(timeout: 8), size)
            XCTAssertTrue(app.staticTexts["Could not reach FITR MAX. Try again when you are online."].exists, size)
            capture("load-failed-\(size)")
            let window = app.windows.firstMatch.frame
            for button in [retry, leave] {
                XCTAssertTrue(scrollUntilVisible(button, in: app), "\(size) \(button.label)")
                XCTAssertGreaterThanOrEqual(button.frame.height, 43.9, "\(size) \(button.label)")
                XCTAssertGreaterThanOrEqual(button.frame.minX, window.minX, "\(size) \(button.label)")
                XCTAssertLessThanOrEqual(button.frame.maxX, window.maxX, "\(size) \(button.label)")
            }
            capture("load-failed-\(size)-end")
            retry.tap()
            XCTAssertTrue(leave.waitForExistence(timeout: 8), "\(size): still without an answer, still the same screen")
            XCTAssertTrue(scrollUntilVisible(leave, in: app), size)
            leave.tap()
            XCTAssertTrue(app.buttons["Continue with eMail"].waitForExistence(timeout: 8), size)
            app.terminate()
        }
    }

    func testFirstRunDistillsAnswersIntoBroadStartingMapBeforePlanCreation() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-developer-mode")
        app.launch()
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 8))
        app.buttons["portal.settings"].tap()
        let modes = app.buttons["developer-mode-selector"]
        XCTAssertTrue(scrollUntilVisible(modes, in: app, attempts: 8))
        modes.tap()
        app.buttons["developer-mode-individual"].tap()
        XCTAssertTrue(app.buttons["induction-terms-consent"].waitForExistence(timeout: 5))

        app.buttons["induction-terms-consent"].tap()
        // Below the fold on the smallest iPhone.
        let privacy = app.buttons["induction-privacy-consent"]
        if privacy.frame.midY > app.buttons["induction-next"].frame.minY { app.swipeUp() }
        privacy.tap()
        app.buttons["induction-next"].tap()

        app.buttons["induction-baseline-sex-female"].tap()
        app.textFields["induction-baseline-weight"].tap()
        app.textFields["induction-baseline-weight"].typeText("64.5")
        app.buttons["induction-baseline-keyboard-next"].tap()
        app.textFields["induction-baseline-height"].typeText("169")
        app.buttons["induction-baseline-keyboard-next"].tap()
        chooseDate("induction-baseline-birthdate", ["18", "March", "1994"], in: app)
        app.buttons["induction-next"].tap()

        app.buttons["induction-choice-rebuild"].tap()
        app.buttons["induction-next"].tap()
        let health = app.textFields["avatar.points.health"]
        XCTAssertTrue(health.waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["induction-choice-rebuild"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["induction-skip"].exists)
        app.buttons["induction-next"].tap()
        XCTAssertTrue(health.waitForExistence(timeout: 5))
        // The digits of a Persian keyboard count too.
        retype(health, "۱۰۰")
        XCTAssertEqual(health.value as? String, "۱۰۰")
        let savePoints = app.buttons["avatar.starting-points.save"]
        XCTAssertFalse(savePoints.exists, "a button that saves once and for all stays away from the number pad")
        app.buttons["Hide keyboard"].tap()
        XCTAssertTrue(savePoints.waitForExistence(timeout: 3))
        XCTAssertFalse(savePoints.isEnabled)
        // One drag can stop short of the end.
        let joint = app.textFields["avatar.points.joint"]
        for _ in 0..<3 where joint.value as? String != "0" { app.sliders["Joint Health Balance"].adjust(toNormalizedSliderPosition: 0) }
        XCTAssertEqual(joint.value as? String, "0")
        XCTAssertTrue(savePoints.isEnabled)
        capture("onboarding-starting-points")
        savePoints.tap()
        app.buttons["induction-choice-mixed_day"].tap()
        capture("normal-week-after-activity-choice")
        XCTAssertTrue(app.buttons["induction-next"].isEnabled, "Continue must guide the user to the missing question, not silently disable itself")
        app.buttons["induction-next"].tap()
        let recency = app.buttons["induction-choice-six_to_twelve_months"]
        XCTAssertTrue(becomes(recency, "hittable == true"))
        XCTAssertLessThan(recency.frame.maxY, app.buttons["induction-next"].frame.minY)
        capture("normal-week-training-recency-guidance")
        app.buttons["induction-choice-six_to_twelve_months"].tap()
        app.buttons["induction-next"].tap()

        app.buttons["induction-movement-cardiorespiratory-capable"].tap()
        app.buttons["induction-next"].tap()
        XCTAssertTrue(becomes(app.buttons["induction-movement-upper_strength-developing"], "hittable == true"))
        app.buttons["induction-movement-upper_strength-developing"].tap()
        app.buttons["induction-next"].tap()
        app.buttons["induction-movement-lower_strength-strong"].tap()
        app.buttons["induction-next"].tap()
        app.buttons["induction-movement-mobility-not_tested"].tap()
        app.buttons["induction-next"].tap()

        app.buttons["induction-choice-home"].tap()
        app.buttons["induction-next"].tap()
        let sessions = app.buttons["induction-sessions-3"]
        XCTAssertTrue(becomes(sessions, "hittable == true"))
        sessions.tap()
        app.buttons["induction-next"].tap()
        let timeChoice = app.buttons["induction-time-45"]
        XCTAssertTrue(becomes(timeChoice, "hittable == true"))
        timeChoice.tap()
        app.buttons["induction-next"].tap()

        app.buttons["induction-next"].tap()
        let noConcerns = app.buttons["induction-health-none"]
        XCTAssertTrue(becomes(noConcerns, "hittable == true"))
        tapClearOfDock(noConcerns)
        app.buttons["induction-next"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["induction-starting-map"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Self-selected starting points"].exists)
        XCTAssertFalse(app.buttons["Set up later"].exists)
        XCTAssertEqual(app.buttons["induction-next"].label, "Build my plan")
        capture("distilled-onboarding-starting-map")
        app.buttons["induction-next"].tap()
        let permissionsDone = app.buttons["consent-finish"]
        XCTAssertTrue(permissionsDone.waitForExistence(timeout: 8))
        permissionsDone.tap()
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 8))
        capture("new-subscriber-generated-plan-home")
        app.buttons["developer-sandbox-return"].tap()
        XCTAssertTrue(modes.waitForExistence(timeout: 5))
    }

    func testInductionRequiresConsentBodyAndGoalBeforeSkipAndNoPlanAccountCanReturnToTheBuilder() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-apex-preview", "induction", "-apex-ui-test-first-run", "-AppleLanguages", "(en)",
        ]
        app.launchEnvironment["APEX_UI_TESTING"] = "1"
        app.launch()

        let skip = app.buttons["induction-skip"]
        XCTAssertFalse(skip.waitForExistence(timeout: 1), "consent cannot be skipped")
        app.buttons["induction-terms-consent"].tap()
        app.buttons["induction-privacy-consent"].tap()
        app.buttons["induction-next"].tap()

        XCTAssertFalse(skip.exists, "body measurements cannot be skipped")
        app.buttons["induction-baseline-sex-female"].tap()
        app.textFields["induction-baseline-weight"].tap()
        app.textFields["induction-baseline-weight"].typeText("64.5")
        app.buttons["induction-baseline-keyboard-next"].tap()
        app.textFields["induction-baseline-height"].typeText("169")
        app.buttons["induction-baseline-keyboard-next"].tap()
        chooseDate("induction-baseline-birthdate", ["18", "March", "1994"], in: app)
        app.buttons["induction-next"].tap()

        XCTAssertFalse(skip.exists, "goal selection cannot be skipped")
        app.buttons["induction-choice-fat_loss"].tap()
        app.buttons["induction-next"].tap()

        let savePoints = app.buttons["avatar.starting-points.save"]
        XCTAssertTrue(savePoints.waitForExistence(timeout: 3))
        savePoints.tap()
        XCTAssertTrue(skip.waitForExistence(timeout: 3), "optional workout questions may be skipped after the baseline")
        XCTAssertTrue(becomes(skip, "hittable == true"))
        skip.tap()

        let finishConsent = app.buttons["consent-finish"]
        XCTAssertTrue(finishConsent.waitForExistence(timeout: 4), "baseline-only setup must advance to optional permissions")
        finishConsent.tap()

        // A new account starts in Simple, and its Training tile leads to the builder.
        let training = app.buttons["simple-training-metric"]
        XCTAssertTrue(training.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollUntilVisible(training, in: app))
        tapClearOfDock(training)
        let build = app.buttons["Build plan"]
        XCTAssertTrue(build.waitForExistence(timeout: 4))
        capture("simple-without-a-plan")
        build.tap()
        XCTAssertTrue(
            app.buttons["induction-open"].waitForExistence(timeout: 4),
            "the same skipped account needs a route back with no generated rows"
        )
        XCTAssertTrue(app.staticTexts["training-no-plan"].exists)
        XCTAssertFalse(app.staticTexts["Rest day"].exists)
        XCTAssertFalse(
            app.staticTexts["TODAY'S SIGNAL"].exists,
            "a skipped induction must not fabricate a muscle signal"
        )
        XCTAssertFalse(app.descendants(matching: .any)["training-muscle-signal"].exists)

        app.buttons["induction-open"].tap()
        let allElements = app.descendants(matching: .any)
        let strength = allElements["induction-return-goal-strength"]
        XCTAssertTrue(strength.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(strength, in: app, attempts: 4))
        strength.tap()
        app.buttons["induction-next"].tap()

        XCTAssertTrue(allElements["induction-return-venue-outdoors"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Training days per week"].exists)
        allElements["induction-return-venue-outdoors"].tap()
        app.swipeUp()
        let sevenDays = app.buttons["7 training days per week"]
        XCTAssertTrue(scrollUntilVisible(sevenDays, in: app, attempts: 6))
        sevenDays.tap()
        capture("plan-builder-seven-day-guidance")

        let confirmFrequency = app.buttons["Use 7 training days"]
        XCTAssertTrue(
            scrollUntilVisible(confirmFrequency, in: app, attempts: 8),
            "seven days must remain available after informed guidance"
        )
        confirmFrequency.tap()
        XCTAssertFalse(
            confirmFrequency.waitForExistence(timeout: 1),
            "the advisory must dismiss before the wizard can advance"
        )
        app.buttons["induction-next"].tap()

        let equipment = allElements["induction-return-equipment-weighted_vest"]
        XCTAssertTrue(equipment.waitForExistence(timeout: 2))
        equipment.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(equipment.value as? String, "1")
        app.buttons["induction-next"].tap()

        let sixMonths = allElements["induction-return-duration-26"]
        XCTAssertTrue(sixMonths.waitForExistence(timeout: 2))
        sixMonths.tap()
        XCTAssertEqual(sixMonths.value as? String, "1")
        app.buttons["induction-next"].tap()

        let pain = allElements["induction-return-pain-knee"]
        XCTAssertTrue(
            scrollUntilVisible(pain, in: app, attempts: 12)
        )
        pain.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(pain.value as? String, "1")

        app.buttons["induction-install"].tap()
        let closeBriefing = app.buttons["plan-briefing-close"]
        XCTAssertTrue(
            closeBriefing.waitForExistence(timeout: 8),
            "a successfully installed plan must present its briefing before returning to training"
        )
        closeBriefing.tap()
        let rebuild = app.buttons["induction-rebuild"]
        XCTAssertTrue(
            scrollUntilReachableSettled(rebuild, in: app, attempts: 24),
            "an installed plan must move its rebuild action below the working phase content"
        )
        XCTAssertEqual(rebuild.label, "Build a new plan")
        let planGuide = app.buttons["induction-briefing-open"]
        XCTAssertTrue(scrollUntilReachableSettled(planGuide, in: app, attempts: 6))
        XCTAssertFalse(app.buttons["induction-restore"].exists, "a first plan has no original programme behind it")
        let installedState = app.staticTexts["induction-installed-state"]
        XCTAssertTrue(
            installedState.waitForExistence(timeout: 3),
            "the UI-selected answers must reach plan metadata and rows"
        )
        XCTAssertEqual(
            installedState.value as? String,
            "goal=strength;venue=outdoors;sessions=3;planWeeks=26;equipment=weighted_vest;pain=knee;transitionRows=3;mainRows=3"
        )

        tapClearOfDock(planGuide)
        let overviewSlide = allElements["plan-briefing-slide-overview"]
        XCTAssertTrue(overviewSlide.waitForExistence(timeout: 2))
        overviewSlide.swipeLeft()
        XCTAssertTrue(allElements["plan-briefing-slide-safety"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Know when to stop"].waitForExistence(timeout: 2))
        capture("plan-briefing-safety")
        let nextTip = app.buttons["Next tip"]
        XCTAssertTrue(nextTip.waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["Open my plan"].exists, "completion must remain gated until the final card")
        nextTip.tap()
        nextTip.tap()
        nextTip.tap()
        let done = app.buttons["Open my plan"]
        XCTAssertTrue(done.waitForExistence(timeout: 2))
        done.tap()

        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 5))
        XCTAssertTrue(simpleMode.isSelected, "Open my plan must select Simple Mode")
        XCTAssertFalse(app.buttons["ADVANCED"].isSelected)
        let nutritionCard = app.otherElements["nutrition-glance-card"]
        XCTAssertTrue(
            nutritionCard.waitForExistence(timeout: 3),
            "an installed plan must never leave a new account with blank Simple or Nutrition surfaces"
        )
        XCTAssertTrue(
            scrollUntilVisible(app.buttons["simple-training-metric"], in: app, attempts: 8),
            "Open my plan must expose the daily training tile below the nutrition dayline"
        )
        XCTAssertFalse(app.buttons["induction-rebuild"].exists)
    }

    func testIncompleteGeneratedPlanCannotExposeARunnableDay() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-incomplete-plan")
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        let transition = app.buttons["portal.transition"]
        XCTAssertTrue(transition.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(transition, in: app, attempts: 4))
        tapClearOfDock(transition)

        XCTAssertTrue(app.staticTexts["training-no-plan"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["training-today-open"].exists)
        XCTAssertFalse(app.otherElements["training-calendar"].exists)
        XCTAssertFalse(app.staticTexts["TODAY'S SIGNAL"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["training-muscle-signal"].exists)
    }

    func testInstalledPhaseLeadsWithSignalAndMovesPlanRebuildToTheBottom() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-installed-plan")
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        let transition = app.buttons["portal.transition"]
        XCTAssertTrue(scrollUntilVisible(transition, in: app, attempts: 4))
        tapClearOfDock(transition)

        let allElements = app.descendants(matching: .any)
        let signal = allElements["training-muscle-signal"].firstMatch
        let today = allElements["training-today-card"].firstMatch
        let mode = allElements["training-session-mode"].firstMatch
        let calendar = allElements["training-calendar"].firstMatch
        XCTAssertTrue(signal.waitForExistence(timeout: 5))
        XCTAssertTrue(today.exists)
        XCTAssertTrue(mode.exists)
        XCTAssertTrue(calendar.exists)
        XCTAssertLessThan(signal.frame.minY, today.frame.minY)
        XCTAssertLessThan(today.frame.minY, mode.frame.minY)
        XCTAssertLessThan(mode.frame.minY, calendar.frame.minY)

        let rebuild = app.buttons["induction-rebuild"]
        XCTAssertFalse(rebuild.isHittable, "the installed-plan builder must not clutter the top")
        XCTAssertTrue(scrollUntilReachableSettled(rebuild, in: app, attempts: 16))
        XCTAssertEqual(rebuild.label, "Build a new plan")

        let restore = app.buttons["induction-restore"]
        XCTAssertTrue(scrollUntilReachableSettled(restore, in: app, attempts: 6))
        tapClearOfDock(restore)
        let question = app.alerts["Restore your original programme?"]
        XCTAssertTrue(question.waitForExistence(timeout: 3), "one tap must not take the plan away")
        capture("plan-restore-question")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(rebuild.waitForExistence(timeout: 3))
    }

    func testWorkoutInsightsRangesAndExportsRoundedPNG() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-installed-plan")
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        let transition = app.buttons["portal.transition"]
        XCTAssertTrue(scrollUntilVisible(transition, in: app, attempts: 4))
        tapClearOfDock(transition)

        let insights = app.descendants(matching: .any)["workout-insights-card"]
        XCTAssertTrue(scrollUntilReachableSettled(insights, in: app, attempts: 24))

        let year = app.buttons["workout-insights-range-year"]
        XCTAssertTrue(scrollUntilVisible(year, in: app, attempts: 4))
        year.tap()
        XCTAssertEqual(year.value as? String, "Selected")

        let export = app.buttons["Export PNG"]
        XCTAssertTrue(scrollUpUntilVisible(export, in: app, attempts: 4))
        export.tap()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@", "Share PNG")
            ).firstMatch.waitForExistence(timeout: 5),
            "rendering must replace the export action with a shareable PNG"
        )
    }

    func testNutritionGoalInfoPresentsStablePopover() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()
        XCTAssertTrue(app.otherElements["nutrition-glance-card"].waitForExistence(timeout: 3))
        app.buttons["Nutrition at a glance"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 3))

        let info = app.buttons["nutrition-goal-info-recomp"]
        XCTAssertTrue(info.waitForExistence(timeout: 3))
        XCTAssertTrue(becomes(info, "hittable == true"))
        XCTAssertFalse(app.buttons["meal-dayline-breakfast"].exists, "VoiceOver must stay in the window")
        XCTAssertTrue(app.buttons["nutrition-goal-info-maintain"].exists)
        XCTAssertTrue(app.buttons["nutrition-goal-info-bulk"].exists)
        info.tap()

        let explanation = app.descendants(matching: .any)["nutrition-goal-explanation-recomp"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["A moderate deficit with extra protein support."].exists)
        capture("nutrition-goal-explanation")
    }

    func testSettingsIdentityKeepsConstantineOnOneLineWithoutADuplicatePersona() {
        let app = configuredApp()
        app.launch()

        let settings = app.buttons["portal.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 4))
        settings.tap()

        let name = app.staticTexts["settings-active-identity-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        XCTAssertEqual(name.label, "Constantine")
        XCTAssertLessThan(name.frame.height, 44, "the Active Identity name must remain one readable line")
        XCTAssertFalse(app.staticTexts["settings-active-identity-persona"].exists)
        capture("settings-active-identity")
    }

    /// The birthdate is stored in Gregorian years and picked in the phone's own calendar.
    func testSettingsPicksBirthdateAndTrainingTimeOnAnyPhone() throws {
        continueAfterFailure = true
        for (region, zone, wheels, shown) in [
            ("en_GB", "Pacific/Auckland", ["14", "March", "1990"], "14 Mar 1990"),
            ("ar_SA@calendar=islamic-umalqura", "Pacific/Honolulu", nil, nil),
            ("th_TH@calendar=buddhist", "Asia/Bangkok", ["14", "March", "2533"], nil),
        ] as [(String, String, [String]?, String?)] {
            let app = configuredApp()
            app.launchArguments += ["-AppleLocale", region]
            app.launchEnvironment["TZ"] = zone
            app.launch()
            let settings = app.buttons["portal.settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 8), region)
            settings.tap()

            // The fixture was born on 1 January 1988, on every phone.
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            func age(born year: Int, _ month: Int, _ day: Int) throws -> String {
                let birth = try XCTUnwrap(gregorian.date(from: DateComponents(year: year, month: month, day: day)))
                let years = try XCTUnwrap(gregorian.dateComponents([.year], from: birth, to: .now).year)
                return "Age \(years), computed from your birthdate. Never hardcoded."
            }
            let birthdate = app.buttons["settings-birthdate"]
            XCTAssertTrue(scrollUntilVisible(birthdate, in: app), region)
            XCTAssertTrue(try app.staticTexts[age(born: 1988, 1, 1)].exists, region)
            if let wheels {
                chooseDate("settings-birthdate", wheels, in: app)
                XCTAssertTrue(try app.staticTexts[age(born: 1990, 3, 14)].waitForExistence(timeout: 4), region)
            }
            if let shown { XCTAssertTrue(birthdate.label.contains(shown), birthdate.label) }

            chooseDate("settings-training-time", ["07", "30"], in: app)
            let time = app.buttons["settings-training-time"]
            XCTAssertTrue(time.label.contains("07:30"), "\(region) \(time.label)")
            capture("settings-dates-\(region.prefix(5))")
            app.terminate()
        }
    }

    func testTheLogOutButtonAndEveryControlOfSettingsAreClearOfEachOther() throws {
        func controls(_ element: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
            ([.button, .switch].contains(element.elementType) && !element.frame.isEmpty ? [element] : [])
                + element.children.flatMap(controls)
        }
        let app = configuredApp()
        app.launch()
        let settings = app.buttons["portal.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        XCTAssertTrue(app.staticTexts["settings-active-identity-name"].waitForExistence(timeout: 4))
        var last: [CGRect] = []
        for _ in 0..<40 {
            let page = controls(try app.snapshot())
            if page.map(\.frame) == last { break }
            last = page.map(\.frame)
            if let logOut = page.first(where: { $0.identifier == "portal-logout" }) {
                for control in page where control.identifier != "portal-logout" && control.frame.intersects(logOut.frame) {
                    XCTFail("log out lies over \(control.identifier) \(control.label)")
                }
            }
            app.swipeUp()
        }
        XCTAssertTrue(becomes(app.buttons["portal-logout"], "hittable == true"), "log out stays at the end of the page")
        // The tests are built with the version of the app.
        let build = try XCTUnwrap(Bundle(for: Self.self).infoDictionary)
        let number = try XCTUnwrap(build["CFBundleVersion"] as? String)
        let version = app.staticTexts["settings-version"]
        XCTAssertEqual(version.label, "FITR MAX \(try XCTUnwrap(build["CFBundleShortVersionString"] as? String)) (\(number))")
        XCTAssertTrue(version.isHittable, "the version is the last line of the page")
        XCTAssertGreaterThan(version.frame.minY, app.buttons["Delete account"].frame.maxY)
        XCTAssertFalse(version.frame.intersects(app.buttons["portal-logout"].frame), "log out lies over the version")
        capture("settings-end")
    }

    func testSettingsShowsTheTargetsOfNutritionAndKeepsAName() {
        let app = configuredApp()
        app.launch()
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 8))
        app.buttons["portal.settings"].tap()
        let energy = app.staticTexts["settings-target-kcal"]
        XCTAssertTrue(energy.waitForExistence(timeout: 5))
        let shown = energy.label.filter(\.isNumber)
        XCTAssertGreaterThan(Int(shown) ?? 0, 1_000, energy.label)

        let name = app.textFields["settings-name"]
        XCTAssertTrue(scrollUntilVisible(name, in: app))
        func type(_ text: String) {
            name.tap()
            name.press(forDuration: 1.2)
            if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
            name.typeText(text + "\n")
        }
        let long = "Maximiliane Alexandra von Hohenstein-Bly"
        XCTAssertEqual(long.count, 40)
        type(long)
        XCTAssertEqual(app.staticTexts["settings-active-identity-name"].label, long)
        capture("settings-long-name")
        type(long + " and more")
        XCTAssertTrue(app.staticTexts["Use 1 to 40 characters for your name."].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["settings-active-identity-name"].label, long)
        capture("settings-refused-name")
        tapBack(in: app)

        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", long)).firstMatch.waitForExistence(timeout: 5))
        capture("portal-long-name")
        let nutrition = app.buttons["portal.nutrition"]
        XCTAssertTrue(scrollUntilVisible(nutrition, in: app))
        tapClearOfDock(nutrition)
        let grouped = (Int(shown) ?? 0).formatted(.number.locale(Locale(identifier: "en_US")))
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", grouped)
        ).firstMatch.waitForExistence(timeout: 5), "Nutrition shows \(grouped) kcal too")
    }

    func testSettingsShowsAndStepsTheWeightInTheChosenUnit() {
        let app = configuredApp()
        app.launch()
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 8))
        app.buttons["portal.settings"].tap()
        let pounds = app.buttons["Pounds (lb)"]
        XCTAssertTrue(scrollUntilVisible(pounds, in: app))
        tapClearOfDock(pounds)
        let weight = app.staticTexts["settings-value-Weight"]
        XCTAssertTrue(scrollUntilVisible(weight, in: app))
        XCTAssertTrue(weight.label.hasSuffix(" lb"), weight.label)
        func value() -> Int { Int(weight.label.prefix { $0.isNumber }) ?? 0 }
        let before = value()
        XCTAssertGreaterThan(before, 66, weight.label)
        app.buttons["Weight, increase"].tap()
        let stepped = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "\(before + 1) lb"), object: weight
        )
        XCTAssertEqual(XCTWaiter().wait(for: [stepped], timeout: 5), .completed, weight.label)
        capture("settings-pounds")
    }

    /// A symbol without a name of its own is spoken in the phone's language, here English, or not at all.
    func testEveryControlOfTheFirstScreensHasANameInTheChosenLanguage() throws {
        let unnamed: Set = [
            "", "Add", "Remove", "Close", "Delete", "Edit", "Back", "Forward", "Up", "Down", "Go Up", "Go Down",
            "More Info", "Selected", "Switch",
        ]
        func controls(_ element: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
            [.button, .switch, .slider, .stepper].contains(element.elementType)
                ? [element] : element.children.flatMap(controls)
        }
        for screen in ["portal.settings", "portal.nutrition", "portal.transition", "simple"] {
            let app = configuredApp()
            app.launchArguments += ["-apex.ui-test-language", "de"]
            app.launch()
            if screen == "portal.transition" {
                let phases = app.buttons["portal.fitness-plan"]
                XCTAssertTrue(scrollUntilVisible(phases, in: app))
                tapClearOfDock(phases)
            }
            let opens = screen == "simple" ? app.buttons["EINFACH"] : app.buttons[screen]
            XCTAssertTrue(opens.waitForExistence(timeout: 8), screen)
            XCTAssertTrue(scrollUntilVisible(opens, in: app), screen)
            tapClearOfDock(opens)
            let alert = app.alerts["FITR MAX"]
            if alert.waitForExistence(timeout: 2) { alert.buttons.firstMatch.tap() }
            var last: [CGRect] = [], count = 0
            for _ in 0..<40 {
                let page = controls(try app.snapshot())
                // iOS itself names its back button, in the language of the phone.
                for control in page where control.identifier != "BackButton"
                    && (unnamed.contains(control.label.trimmingCharacters(in: .whitespaces)) || control.label.contains(".fill")) {
                    XCTFail("\(screen): \(control.identifier) at \(control.frame) is called \"\(control.label)\"")
                }
                count = max(count, page.count)
                if page.map(\.frame) == last { break }
                last = page.map(\.frame)
                app.swipeUp()
            }
            XCTAssertGreaterThan(count, 5, screen)
            app.terminate()
        }
    }

    /// Skipping the name at the setup is normal. The stored stand-in "APEX Athlete" was shown as if it were a name.
    func testAPersonWithoutANameNeverReadsTheStoredOne() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-no-name")
        app.launch()
        let greeting = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Good morning.", "Good afternoon.", "Good evening."])).firstMatch
        XCTAssertTrue(greeting.waitForExistence(timeout: 8))
        let old = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'APEX'")).firstMatch
        XCTAssertFalse(old.exists, old.exists ? old.label : "")
        XCTAssertTrue(app.buttons["portal.avatar"].label.localizedCaseInsensitiveContains("FITR MAX athlete"))
        capture("home-without-a-name")

        app.buttons["portal.avatar"].tap()
        XCTAssertTrue(app.navigationBars["Avatar"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["FITR MAX athlete"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(old.exists, old.exists ? old.label : "")
        capture("avatar-without-a-name")
        tapBack(in: app)

        app.buttons["portal.settings"].tap()
        let name = app.staticTexts["settings-active-identity-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.label, "FITR MAX athlete")
        let field = app.textFields["settings-name"]
        XCTAssertTrue(scrollUntilVisible(field, in: app))
        XCTAssertEqual(field.placeholderValue, "FITR MAX athlete")
        XCTAssertFalse(old.exists, old.exists ? old.label : "")
        capture("settings-without-a-name")
        app.terminate()

        let guest = openPlayer(["-fitr-ui-test-posture", "-fitr-ui-test-no-name"], role: "guest")
        XCTAssertTrue(guest.staticTexts["Following along"].exists)
        // A guest follows the host's rounds, but goes through the movements of each at their own pace.
        let next = guest.buttons["workout-next-movement"]
        tapOnceSettled(next)
        for _ in 0..<3 { next.tap() }
        XCTAssertTrue(becomes(guest.descendants(matching: .any)["workout-movement-artwork"], "value BEGINSWITH '5/5'"))
        XCTAssertFalse(next.exists || guest.buttons["workout-end-set"].exists || guest.buttons["workout-pause-set"].exists)
        XCTAssertTrue(guest.buttons["workout-previous-movement"].isEnabled)
        capture("guest-of-a-host-without-a-name")
    }

    func testDeveloperPreviewReturnsToBespokeAccountFromSetupAndCoachSheet() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-developer-mode")
        app.launch()
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 8))
        app.buttons["portal.settings"].tap()
        let selector = app.buttons["developer-mode-selector"]
        XCTAssertTrue(scrollUntilVisible(selector, in: app, attempts: 18))
        selector.tap()
        app.buttons["developer-mode-individual"].tap()
        let back = app.buttons["developer-sandbox-return"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["I don't accept"].waitForExistence(timeout: 4))
        back.tap()
        XCTAssertTrue(selector.waitForExistence(timeout: 4))
        selector.tap()
        app.buttons["developer-mode-coach"].tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        let workspace = app.buttons["portal.coach-workspace"].firstMatch
        XCTAssertTrue(scrollUntilVisible(workspace, in: app, attempts: 12))
        workspace.tap()
        let invite = app.buttons["Invite a client"].firstMatch
        XCTAssertTrue(invite.waitForExistence(timeout: 4))
        invite.tap()
        let email = app.textFields["Client email"]
        XCTAssertTrue(email.waitForExistence(timeout: 3))
        email.tap()
        email.typeText("invitation-check@example.invalid\n")
        let create = app.buttons["Create private invite"]
        XCTAssertTrue(scrollUntilVisible(create, in: app, attempts: 8))
        create.tap()
        XCTAssertTrue(app.staticTexts["Invitation ready"].waitForExistence(timeout: 4))
        XCTAssertTrue(becomes(app.buttons["Share private invite"], "hittable == true"))
        XCTAssertFalse(app.buttons["Create private invite"].exists, "success must not leave a second create action that revokes the first token")
        let reachable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: back)
        XCTAssertEqual(XCTWaiter.wait(for: [reachable], timeout: 5), .completed, "return must remain reachable above the invitation sheet")
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(becomes(close, "hittable == true"))
        XCTAssertGreaterThanOrEqual(close.frame.minY, back.frame.maxY)
        capture("developer-preview-coach-sheet-return")
        back.tap()
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUpUntilVisible(app.staticTexts["settings-active-identity-name"], in: app, attempts: 8))
        XCTAssertEqual(app.staticTexts["settings-active-identity-name"].label, "Constantine")
    }

    func testDeveloperClientAndTrialAccessJourneys() throws {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-developer-mode")
        app.launch()
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 8))
        app.buttons["portal.settings"].tap()
        let selector = app.buttons["developer-mode-selector"]
        let back = app.buttons["developer-sandbox-return"]
        XCTAssertTrue(scrollUntilVisible(selector, in: app, attempts: 12))
        selector.tap()
        app.buttons["developer-mode-invitedClient"].tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        // The preview slides up over the account. Its own button for the coach plan says it has arrived.
        let plan = app.buttons["portal.coach-plan"].firstMatch
        let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: plan)
        XCTAssertEqual(XCTWaiter.wait(for: [arrived], timeout: 10), .completed)
        let visibleSettings = try XCTUnwrap(app.buttons.matching(identifier: "portal.settings")
            .allElementsBoundByIndex.first { $0.isHittable })
        visibleSettings.tap()
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["Access provided by your coach."], in: app, attempts: 15))
        XCTAssertTrue(app.staticTexts.matching(identifier: "Founding account. Full access, permanently, with nothing to pay.")
            .allElementsBoundByIndex.allSatisfy { !$0.isHittable })
        capture("ui-mode-client-membership")
        try XCTUnwrap(app.navigationBars.buttons.allElementsBoundByIndex.first { $0.isHittable }).tap()
        XCTAssertTrue(scrollUntilVisible(plan, in: app, attempts: 12))
        plan.tap()
        let acknowledge = app.buttons["Acknowledge plan"]
        XCTAssertTrue(scrollUntilVisible(acknowledge, in: app, attempts: 12))
        acknowledge.tap()
        let activate = app.buttons["Activate plan"]
        XCTAssertTrue(activate.waitForExistence(timeout: 4))
        activate.tap()
        let workouts = app.buttons["Open coach workouts"]
        XCTAssertTrue(scrollUntilVisible(workouts, in: app, attempts: 8))
        capture("ui-mode-client-activated-plan")
        workouts.tap()
        let publishedWorkout = app.buttons["training-day-2"].firstMatch
        XCTAssertTrue(scrollUntilVisible(publishedWorkout, in: app, attempts: 20))
        XCTAssertTrue(publishedWorkout.label.contains("Full body foundation"))
        publishedWorkout.tap()
        XCTAssertTrue(scrollUntilVisible(app.buttons["workout-start-session"], in: app, attempts: 12))
        capture("ui-mode-client-workouts")
        back.tap()
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        selector.tap()
        app.buttons["developer-mode-trial"].tap()
        XCTAssertTrue(app.buttons["I don't accept"].waitForExistence(timeout: 5))
        capture("ui-mode-trial-onboarding")
        back.tap()
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        selector.tap()
        app.buttons["developer-mode-unsubscribed"].tap()
        XCTAssertTrue(app.staticTexts["Access needs attention"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "portal.settings").allElementsBoundByIndex.allSatisfy { !$0.isHittable })
        app.buttons["Check access again"].tap()
        XCTAssertTrue(app.staticTexts["Preview only. Access stays unchanged; no server request was sent."].waitForExistence(timeout: 4))
        capture("ui-mode-unsubscribed-retry")
        back.tap()
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUpUntilVisible(app.staticTexts["settings-active-identity-name"], in: app, attempts: 8))
        XCTAssertEqual(app.staticTexts["settings-active-identity-name"].label, "Constantine")
    }

    func testAvatarPDFUsesProfileAndLocalDateInSaveToFiles() {
        let app = configuredApp()
        app.launch()
        let avatar = app.buttons["portal.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        avatar.tap()
        app.buttons["avatar.share-report"].tap()
        let period = app.buttons["avatar.report-period"]
        XCTAssertTrue(period.waitForExistence(timeout: 5))
        period.tap()
        app.buttons["1 month"].tap()
        let awards = app.switches["avatar.report-awards"]
        XCTAssertTrue(awards.waitForExistence(timeout: 3))
        XCTAssertEqual(awards.value as? String, "1")
        awards.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(awards.value as? String, "0")
        app.buttons["avatar.share-selected-report"].tap()
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@ OR identifier == %@", "Save to Files", "com.apple.DocumentManagerUICore.SaveToFiles")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 6), app.debugDescription)
        save.tap()
        let expected = "Constantine - " + calendarKey(offset: 0) + " - FITR MAX"
        let filename = app.textFields.matching(NSPredicate(format: "value == %@ OR value == %@", expected, expected + ".pdf")).firstMatch
        XCTAssertTrue(filename.waitForExistence(timeout: 8), app.debugDescription)
    }

    func testAvatarOffersExportAndSelectsPerformedExerciseInsteadOfPlan() {
        let app = configuredApp()
        app.launch()
        let avatar = app.buttons["portal.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        avatar.tap()
        XCTAssertTrue(app.buttons["avatar.share-report"].waitForExistence(timeout: 4))
        let picker = app.buttons["avatar.load-picker"]
        XCTAssertTrue(scrollUntilVisible(picker, in: app, attempts: 24))
        XCTAssertTrue([picker.label, picker.value as? String ?? ""].joined().localizedCaseInsensitiveContains("Squat · Goblet"))
        // VoiceOver reads the points of the chart below: "8 Nov 2026", not "2026-11-08".
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["Best working load"].firstMatch, in: app))
        func points(_ pattern: String) -> XCUIElementQuery {
            app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", pattern))
        }
        // iOS 27 reports the points of a chart once the chart is on the screen.
        XCTAssertTrue(scrollUntilVisible(points("[0-9]{1,2} [A-Z][a-z]{2,3} [0-9]{4}").firstMatch, in: app, attempts: 6))
        XCTAssertEqual(points("[0-9]{4}-[0-9]{2}-[0-9]{2}").count, 0)
        XCTAssertTrue(scrollUpUntilVisible(picker, in: app))
        picker.tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS[c] %@", "Squat · Goblet")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Chest-supported")).firstMatch.exists)
    }

    /// A checkpoint on the timeline opens large with what it took to get there. The round control beside it
    /// still picks it for comparison, without opening it.
    func testTappingACheckpointOpensItsPhotoAndTheRoundControlStillPicksItToCompare() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-progress-photos")
        app.launch()
        let avatar = app.buttons["portal.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        avatar.tap()
        let link = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Private Visual Progress")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 4))
        link.tap()

        let latest = "F0F0F0F0-0000-4000-8000-00000000F002", first = "F0F0F0F0-0000-4000-8000-00000000F001"
        let open = app.buttons["progress-open-" + latest]
        XCTAssertTrue(scrollUntilVisible(open, in: app), app.debugDescription)
        capture("Visual progress timeline")
        open.tap()
        let viewer = app.descendants(matching: .any)["progress-photo-viewer"]
        XCTAssertTrue(viewer.waitForExistence(timeout: 4), "tapping a checkpoint did not open its photo")
        let totals = viewer.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "lifted")).firstMatch
        XCTAssertTrue(totals.waitForExistence(timeout: 4), "the opened photo shows no totals")
        capture("Opened checkpoint with its totals")
        app.buttons["progress-photo-close"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 3))

        let pickLatest = app.buttons["progress-select-" + latest]
        XCTAssertTrue(pickLatest.exists)
        XCTAssertGreaterThanOrEqual(pickLatest.frame.width, 43.9)
        XCTAssertGreaterThanOrEqual(pickLatest.frame.height, 43.9)
        XCTAssertTrue(pickLatest.label.hasPrefix("Compare "), pickLatest.label)
        pickLatest.tap()
        XCTAssertFalse(viewer.waitForExistence(timeout: 1), "the round control opened the photo instead of picking it")
        XCTAssertTrue(pickLatest.isSelected)
        let pickFirst = app.buttons["progress-select-" + first]
        XCTAssertTrue(scrollUntilVisible(pickFirst, in: app))
        pickFirst.tap()

        let compare = app.buttons["progress-compare"]
        XCTAssertTrue(compare.waitForExistence(timeout: 3))
        let between = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "74 days")).firstMatch
        XCTAssertTrue(scrollUntilVisible(between, in: app), "the pair does not show what happened between")
        capture("Pair with what happened between")
        compare.tap()
        XCTAssertTrue(app.descendants(matching: .any)["comparison-export"].waitForExistence(timeout: 4))
        /* The totals under the photos start after the first photo's day, so the count above them does too: of the
           fixture's 19 workouts from that day on, the one on it is left out, and today's workout is in. */
        let count = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "completed workouts between")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 3))
        // The count is held to its words by a no-break space, so it never sits on a line of its own.
        XCTAssertEqual(count.label.replacingOccurrences(of: "\u{00A0}", with: " "), "19 completed workouts between")
        capture("Comparison with what happened between")
    }

    func testAvatarCalibrationControlSitsAboveStatsAndResumesProgress() {
        let app = configuredApp()
        app.launch()

        let avatar = app.buttons["portal.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 4))
        avatar.tap()
        XCTAssertTrue(app.staticTexts["Avatar"].waitForExistence(timeout: 3))

        let calibrate = app.descendants(matching: .any)["avatar.calibrate-baseline"]
        XCTAssertTrue(scrollUntilVisible(calibrate, in: app))
        let baseline = app.staticTexts["Building your baseline"].firstMatch
        XCTAssertTrue(baseline.waitForExistence(timeout: 2))
        XCTAssertLessThan(calibrate.frame.maxY, baseline.frame.minY)
        XCTAssertEqual(calibrate.label, "Calibrate my baseline")
        calibrate.tap()

        XCTAssertTrue(app.navigationBars["Calibrate my baseline"].waitForExistence(timeout: 3))
        app.buttons["calibration.route.questions"].tap()
        XCTAssertTrue(app.staticTexts["How long can you keep up a brisk walk or easy cycle without needing to stop?"].waitForExistence(timeout: 3))
        let next = app.buttons["calibration.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 2))
        XCTAssertFalse(next.isEnabled, "Continue must not skip an unanswered calibration question")
        app.buttons["calibration.answer.developing"].tap()
        XCTAssertTrue(next.isEnabled)
        next.tap()
        XCTAssertTrue(app.staticTexts["What happens when you climb two flights of stairs at your usual pace?"].waitForExistence(timeout: 3))

        app.buttons["Close"].tap()
        XCTAssertTrue(calibrate.waitForExistence(timeout: 3))
        calibrate.tap()
        app.buttons["calibration.route.questions"].tap()
        XCTAssertTrue(
            app.staticTexts["What happens when you climb two flights of stairs at your usual pace?"].waitForExistence(timeout: 3),
            "The owner-scoped draft must resume at the next question"
        )
        capture("avatar-baseline-calibration")
    }

    func testAvatarShowsCoreStrengthBetweenUpperAndLower() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-avatar-history")
        app.launch()

        let avatar = app.buttons["portal.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 4))
        avatar.tap()
        XCTAssertTrue(app.staticTexts["Avatar"].waitForExistence(timeout: 3))

        XCTAssertTrue(scrollUntilVisible(app.staticTexts["CORE"], in: app), "the radar has a Core spoke")
        capture("avatar-core-radar")

        let lower = app.staticTexts["Lower Body Strength"].firstMatch
        XCTAssertTrue(scrollUntilVisible(lower, in: app))
        let upper = app.staticTexts["Upper Body Strength"].firstMatch
        let core = app.staticTexts["Core Strength"].firstMatch
        XCTAssertTrue(core.exists)
        XCTAssertLessThan(upper.frame.minY, core.frame.minY)
        XCTAssertLessThan(core.frame.minY, lower.frame.minY)
        capture("avatar-core-stats")
    }

    func testAvatarHealthNeedNamesTheHabitThatWouldLiftItMost() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-health-week")
        app.launch()

        let avatar = app.buttons["portal.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 4))
        avatar.tap()
        XCTAssertTrue(app.staticTexts["Avatar"].waitForExistence(timeout: 3))

        let habit = app.staticTexts["avatar.health-week"]
        XCTAssertTrue(scrollUntilVisible(habit, in: app), "the needs card names this week's habit")
        XCTAssertTrue(habit.label.hasSuffix("would lift Health the most."), habit.label)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@",
            "Hydration, calories near target, protein and sleep feed this signal. So does your week.")).firstMatch.exists)
        capture("avatar-health-week")
    }

    func testAvatarLeadsWithVisualProgressAndPlanItOpensARealRecoveryPlan() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-avatar-history")
        app.launch()

        let avatar = app.buttons["portal.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 4))
        avatar.tap()
        XCTAssertTrue(app.staticTexts["Avatar"].waitForExistence(timeout: 3))

        let visualProgress = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Private Visual Progress")).firstMatch
        XCTAssertTrue(scrollUntilVisible(visualProgress, in: app))
        let bodyIndex = app.staticTexts["FITR MAX BODY INDEX"]
        XCTAssertTrue(scrollUntilVisible(bodyIndex, in: app))
        XCTAssertLessThan(visualProgress.frame.maxY, bodyIndex.frame.minY)
        capture("avatar-visual-progress-first")

        XCTAssertTrue(scrollUntilVisible(app.staticTexts["What your body needs"], in: app))
        let planIt = app.buttons["Plan it"].firstMatch
        XCTAssertTrue(scrollUntilVisible(planIt, in: app))
        planIt.tap()

        XCTAssertTrue(app.navigationBars["Recovery rhythm"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["recovery-planner-source-guided"].exists)
        XCTAssertTrue(app.buttons["recovery-planner-source-external"].exists)
        XCTAssertTrue(app.staticTexts["Your proposed dates"].exists)
        XCTAssertTrue(app.buttons["recovery-planner-add"].exists)
        capture("avatar-recovery-planner")
    }

    func testCalibrationDEXAExposesBodyFatAndReportBMRWithoutHiddenPicker() {
        let app = configuredApp()
        app.launch()

        let avatar = app.buttons["portal.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 4))
        avatar.tap()
        let calibrate = app.descendants(matching: .any)["avatar.calibrate-baseline"]
        XCTAssertTrue(scrollUntilVisible(calibrate, in: app))
        calibrate.tap()
        XCTAssertTrue(app.buttons["calibration.route.result"].waitForExistence(timeout: 3))
        app.buttons["calibration.route.result"].tap()
        XCTAssertTrue(app.buttons["calibration.result.dexa"].waitForExistence(timeout: 3))
        app.buttons["calibration.result.dexa"].tap()

        XCTAssertTrue(app.textFields["calibration.result.dexa-body-fat"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.textFields["calibration.result.dexa-resting-energy"].exists)
        let save = app.buttons["calibration.result.save-dexa"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled)

        app.textFields["calibration.result.dexa-body-fat"].tap()
        app.textFields["calibration.result.dexa-body-fat"].typeText("١٨٫٤")
        let keyboardDone = app.buttons["Hide keyboard"].firstMatch
        // On a small phone the keyboard covers the next field.
        keyboardDone.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        // With the sheet pulled down to half height, a touch on the page above it keeps the typed number.
        func screen(_ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)) }
        let title = app.navigationBars["Calibrate my baseline"]
        func pull(to y: CGFloat) {
            title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: screen(y))
        }
        pull(to: 0.55)
        XCTAssertGreaterThan(title.frame.minY, app.frame.height * 0.3, "the sheet stands at half height")
        screen(0.15).tap()
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        pull(to: 0.1)
        app.textFields["calibration.result.dexa-resting-energy"].tap()
        app.textFields["calibration.result.dexa-resting-energy"].typeText("1683")
        XCTAssertTrue(keyboardDone.waitForExistence(timeout: 2))
        keyboardDone.tap()
        let source = app.textFields["calibration.result.source"]
        XCTAssertTrue(scrollUntilVisible(source, in: app))
        source.tap()
        source.typeText("DEXA clinic report\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertTrue(app.descendants(matching: .any)["calibration.result.saved"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Saved to your evidence"].exists)
        XCTAssertTrue(app.staticTexts["calibration.result.saved-item-0"].label.contains("18.4%"))
        XCTAssertTrue(app.staticTexts["calibration.result.saved-item-1"].label.filter(\.isNumber).contains("1683"))
        capture("avatar-baseline-dexa")

        // A number that was typed and left behind with Back does not hold the sheet.
        app.buttons["Add another"].tap()
        app.buttons["calibration.result.dexa"].tap()
        app.textFields["calibration.result.dexa-body-fat"].tap()
        app.textFields["calibration.result.dexa-body-fat"].typeText("20")
        keyboardDone.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        for _ in 0..<2 { title.buttons["Back"].tap() }
        XCTAssertTrue(app.buttons["calibration.route.result"].waitForExistence(timeout: 3))
        pull(to: 0.98)
        XCTAssertTrue(title.waitForNonExistence(timeout: 3))
    }

    func testFivePortalNavigationAndCoreScreens() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        let fitnessPlan = app.buttons["portal.fitness-plan"]
        XCTAssertTrue(scrollUntilVisible(fitnessPlan, in: app))
        XCTAssertEqual(fitnessPlan.value as? String, "Collapsed")
        XCTAssertFalse(app.buttons["portal.transition"].exists)
        XCTAssertFalse(app.buttons["portal.main"].exists)
        tapClearOfDock(fitnessPlan)

        let transition = app.buttons["portal.transition"]
        let main = app.buttons["portal.main"]
        XCTAssertTrue(transition.waitForExistence(timeout: 4))
        XCTAssertTrue(main.waitForExistence(timeout: 4))
        XCTAssertEqual(
            XCTWaiter().wait(
                for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label CONTAINS %@", "If you haven't trained in a long time."),
                    object: transition
                )],
                timeout: 4
            ),
            .completed
        )
        XCTAssertEqual(
            XCTWaiter().wait(
                for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label CONTAINS %@", "Fit enough to start the main journey."),
                    object: main
                )],
                timeout: 4
            ),
            .completed
        )
        XCTAssertTrue(scrollUntilVisible(app.buttons["portal.orbit"], in: app))
        XCTAssertTrue(scrollUntilVisible(app.buttons["portal.avatar"], in: app))

        scrollToTop(in: app)

        app.buttons["portal.nutrition"].tap()
        XCTAssertTrue(app.otherElements["nutrition-glance-card"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Nutrition at a glance"].exists)

        let targetButton = app.buttons["Nutrition at a glance"]
        XCTAssertTrue(targetButton.exists)
        targetButton.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["GOAL"].exists)
        XCTAssertTrue(app.staticTexts["ACTIVITY LEVEL"].exists)
        capture("nutrition-target-sheet")
        app.buttons["Close"].tap()

        /* Asserted in the order the screen lays them out, because the helper
           only ever scrolls downward. The detail lives inside collapsed
           sections now, so each one is opened before it is inspected. */
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["Meals and training"], in: app))
        capture("nutrition-dayline")
        XCTAssertTrue(expandSection("activities", in: app))
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["Today's Activities"], in: app))
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["Daily targets"], in: app))
        XCTAssertTrue(scrollUpUntilVisible(app.buttons["section-toggle-activities"], in: app))
        XCTAssertTrue(collapseSection("activities", in: app))
        XCTAssertTrue(scrollUntilVisible(app.buttons["supplement-edit-defaults"], in: app))
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["Daily log"], in: app))
        tapBack(in: app)

        XCTAssertTrue(scrollUntilVisible(fitnessPlan, in: app))
        if fitnessPlan.value as? String == "Expanded" {
            tapClearOfDock(fitnessPlan)
            let collapsed = NSPredicate(format: "value == %@", "Collapsed")
            XCTAssertEqual(
                XCTWaiter().wait(
                    for: [XCTNSPredicateExpectation(predicate: collapsed, object: fitnessPlan)],
                    timeout: 4
                ),
                .completed
            )
        }
        XCTAssertEqual(fitnessPlan.value as? String, "Collapsed")
        tapClearOfDock(fitnessPlan)
        XCTAssertTrue(app.buttons["fitness-plan.info.transition"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["fitness-plan.info.main"].exists)

        XCTAssertTrue(scrollUntilVisible(app.buttons["portal.orbit"], in: app))
        app.buttons["portal.orbit"].tap()
        XCTAssertTrue(app.staticTexts["FITR MAX ORBIT · RUN INTELLIGENCE"].waitForExistence(timeout: 3))
        scrollPastMap(to: app.staticTexts["Recent runs"], in: app)
        tapBack(in: app)

        XCTAssertTrue(scrollUntilVisible(app.buttons["portal.avatar"], in: app))
        app.buttons["portal.avatar"].tap()
        XCTAssertTrue(app.staticTexts["Avatar"].waitForExistence(timeout: 3))
        // The uncalibrated fixture has no evidence for every domain.
        let baseline = app.staticTexts["Building your baseline"].firstMatch
        XCTAssertTrue(scrollUntilVisible(baseline, in: app))
        XCTAssertFalse(app.staticTexts["FITR MAX BODY INDEX"].exists)
        capture("avatar-building-baseline")
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["How are your joints this week?"], in: app))
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["How regularly you eat"], in: app))
    }

    /// A refused location used to start an empty run. The person now reads it before the start, at every text size.
    func testOrbitSaysThatLocationIsRefusedBeforeARunCanStart() {
        let fresh = XCUIApplication()
        fresh.resetAuthorizationStatus(for: .location)
        // The largest text beside each other, and the largest one below the other.
        for (index, size) in ["L", "XXXL", "AccessibilityXXXL"].enumerated() {
            let app = openFreeRun(size: size) { alert in
                if index == 0 { alert.buttons["Don’t Allow"].tap() }
            }
            let notice = app.staticTexts["Location permission was denied. You can still plan manually or import GPX."]
            XCTAssertTrue(notice.waitForExistence(timeout: 5), size)
            let settings = app.descendants(matching: .any)["Open Settings"].firstMatch
            XCTAssertTrue(becomes(settings, "hittable == true"), size)
            XCTAssertGreaterThanOrEqual(settings.frame.height, 43.9, size)
            XCTAssertTrue(app.frame.contains(notice.frame), "\(size) \(notice.frame)")
            XCTAssertTrue(app.frame.contains(settings.frame), "\(size) \(settings.frame)")
            XCTAssertFalse(app.buttons["Start run"].exists, size)
            capture("orbit-location-refused-\(size)")
            app.terminate()
        }
    }

    /// The link leads to iOS Settings, and the answer given there counts as soon as the person comes back.
    func testOrbitSaysThatAnApproximateLocationCannotRecordARun() {
        XCUIApplication().resetAuthorizationStatus(for: .location)
        let app = openFreeRun(size: "L") { $0.buttons["Don’t Allow"].tap() }
        app.descendants(matching: .any)["Open Settings"].firstMatch.tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 8))
        func choose(_ text: String) {
            let row = settings.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
            for _ in 0..<12 where !(row.waitForExistence(timeout: 1) && row.isHittable) { settings.swipeUp(velocity: .slow) }
            XCTAssertTrue(becomes(row, "hittable == true"), settings.debugDescription)
            row.tap()
        }
        // A simulator stops at the first page of Settings, a phone goes straight to the page of the app.
        if settings.buttons["General"].waitForExistence(timeout: 4) {
            choose("Apps")
            choose("FITR MAX")
        }
        choose("Location")
        choose("While Using")
        app.activate()
        XCTAssertTrue(app.buttons["Start run"].waitForExistence(timeout: 8), "with a precise location the run can start")
        settings.activate()
        let precise = settings.switches["Precise Location"].firstMatch
        XCTAssertTrue(precise.waitForExistence(timeout: 6), settings.debugDescription)
        capture("orbit-location-settings")
        precise.switches.firstMatch.exists ? precise.switches.firstMatch.tap() : precise.tap()
        app.activate()
        XCTAssertTrue(app.staticTexts["Turn on Precise Location for FITR MAX in Settings. An approximate location cannot record distance or pace."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Start run"].exists)
        capture("orbit-location-approximate")
        XCUIApplication().resetAuthorizationStatus(for: .location)
    }

    func testThePosterIsMadeAgainWhenTheHeartRateSwitchChanges() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-orbit-track")
        app.launch()
        openOrbit(in: app)
        let run = app.buttons.matching(NSPredicate(format: "label CONTAINS '5.12'")).firstMatch
        scrollPastMap(to: run, in: app)
        tapClearOfDock(run)
        let poster = app.buttons["Create route poster"]
        XCTAssertTrue(poster.waitForExistence(timeout: 4))
        sleep(3)
        // The run has a pause in the middle: two lines, and nothing between them.
        capture("orbit-debrief-map-with-a-pause")
        scrollPastMap(to: poster, in: app)
        tapClearOfDock(poster)
        let heartRate = app.switches["Include recorded heart rate"]
        XCTAssertTrue(heartRate.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(app.buttons["Prepare share"], in: app, attempts: 8))
        func flip() { heartRate.switches.firstMatch.exists ? heartRate.switches.firstMatch.tap() : heartRate.tap() }
        flip()
        app.buttons["Prepare share"].tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 6))
        capture("orbit-poster-with-heart-rate")
        flip()
        XCTAssertTrue(app.buttons["Prepare share"].waitForExistence(timeout: 3), "the picture with the heart rate must not stay shareable")
        XCTAssertFalse(app.buttons["Share"].exists)
        capture("orbit-poster-without-heart-rate")
    }

    private func openOrbit(in app: XCUIApplication) {
        let orbit = app.buttons["portal.orbit"]
        XCTAssertTrue(scrollUntilVisible(orbit, in: app))
        tapClearOfDock(orbit)
        XCTAssertTrue(app.staticTexts["FITR MAX ORBIT · RUN INTELLIGENCE"].waitForExistence(timeout: 5))
    }

    /// A map keeps a drag that starts on it. Two starting heights further apart than the map is high get past it.
    private func scrollPastMap(to element: XCUIElement, in app: XCUIApplication) {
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

    /// Orbit asks for the location when it opens. `answer` gets that question while the choice is still open.
    private func openFreeRun(size: String, answer: (XCUIElement) -> Void) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
        app.launch()
        openOrbit(in: app)
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 3) {
            // Build 476 asked with "NSLocationWhenInUseUsageDescription" instead of a sentence.
            XCTAssertTrue(alert.staticTexts["FITR MAX Orbit uses your location to record runs and plan routes while the app is open."].exists, alert.debugDescription)
            answer(alert)
        }
        let run = app.buttons["Free run"]
        scrollPastMap(to: run, in: app)
        tapClearOfDock(run)
        return app
    }

    func testSimpleModeTrainingWidgetProjectsBespokeMainPhase() {
        let app = configuredApp()
        app.launch()

        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 4))
        simpleMode.tap()
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) {
            syncAlert.buttons["OK"].tap()
        }
        XCTAssertTrue(app.staticTexts["Nutrition at a glance"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["BURNED"].exists)
        XCTAssertFalse(app.staticTexts["Today’s checklist"].exists)
        XCTAssertFalse(app.staticTexts["Today, Constantine."].exists)
        capture("simple-after-mode-switch")

        for _ in 0..<4 { app.swipeUp() }
        let trainingMetric = app.buttons["simple-training-metric"]
        XCTAssertTrue(trainingMetric.waitForExistence(timeout: 4))
        XCTAssertEqual(trainingMetric.value as? String, "Upper strength")
        capture("simple-bespoke-main-workout")
    }

    func testSimpleTrainingShowsExercisesInlineAndInChooserBeforeStarting() {
        let app = configuredApp()
        defer { app.terminate() }
        app.launchArguments += ["-apex-ui-test-bespoke-v85", "-apex-ui-test-open-water"]
        app.launch()
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() }

        let lineup = app.descendants(matching: .any)["training-lineup-list"].firstMatch
        let exercises = lineup.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "simple-training-exercise-"))
        XCTAssertTrue(scrollUntilVisible(exercises.firstMatch, in: app, attempts: 35))
        // Monday and Friday sessions in the v85 schedule list 2 exercises; the rest list 3–5.
        XCTAssertGreaterThanOrEqual(exercises.count, 2)
        let first = exercises.element(boundBy: 0)
        let second = exercises.element(boundBy: 1)
        XCTAssertGreaterThan(second.frame.minY, first.frame.maxY)
        XCTAssertEqual(first.frame.minX, second.frame.minX, accuracy: 2)
        XCTAssertFalse(app.descendants(matching: .any)["workout-phase-warmup"].exists)
        capture("simple-training-full-exercise-preview")

        let tile = app.buttons["simple-training-metric"]
        for _ in 0..<15 {
            if tile.exists && tile.isHittable && tile.frame.minY > 90 { break }
            app.swipeDown()
        }
        XCTAssertTrue(becomes(tile, "hittable == true"))
        tapClearOfDock(tile)
        let chooser = app.descendants(matching: .any)["simple-training-chooser"].firstMatch
        XCTAssertTrue(chooser.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(chooser.staticTexts.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "simple-training-exercise-"
        )).count, 0)
        XCTAssertTrue(chooser.buttons["Full session"].firstMatch.exists)
        capture("simple-training-chooser-exercise-preview")
        let start = chooser.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "simple-training-start-")).firstMatch
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        start.tap()
        // A previous run may have an interrupted draft. Continue must restore
        // that phase instead of incorrectly restarting its warm-up.
        let playerPhase = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "workout-phase-"
        )).firstMatch
        XCTAssertTrue(playerPhase.waitForExistence(timeout: 5))
    }

    func testSimpleModeFitsAtLargestTextSize() {
        let app = configuredApp()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let simple = app.buttons["SIMPLE"]
        XCTAssertTrue(simple.waitForExistence(timeout: 6))
        tapClearOfDock(simple)
        let alert = app.alerts["FITR MAX"]
        if alert.waitForExistence(timeout: 2) { alert.buttons.firstMatch.tap() }
        let window = app.windows.firstMatch.frame
        for button in ["Previous day", "Open calendar", "Next day", "Nutrition at a glance"] {
            let control = app.buttons[button].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 4), button)
            XCTAssertGreaterThanOrEqual(control.frame.minX, window.minX - 1, button)
            XCTAssertLessThanOrEqual(control.frame.maxX, window.maxX + 1, button)
        }
        capture("simple-largest-text")
    }

    func testSimpleWorkoutInsightsStartsCollapsedBelowWearableActivity() {
        let app = configuredApp()
        app.launch()

        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 4))
        tapClearOfDock(simpleMode)
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) { syncAlert.buttons["OK"].tap() }

        let insights = app.buttons["Workout insights"]
        XCTAssertTrue(scrollUntilVisible(insights, in: app, attempts: 40))
        let wearable = app.descendants(matching: .any)["wearable-activity-toggle"]
        XCTAssertTrue(wearable.exists)
        XCTAssertLessThan(wearable.frame.minY, insights.frame.minY)
        XCTAssertEqual(insights.value as? String, "Collapsed")
        let export = app.buttons["Export PNG"]
        XCTAssertFalse(export.exists)

        tapClearOfDock(insights)
        XCTAssertTrue(export.waitForExistence(timeout: 3))
        XCTAssertEqual(insights.value as? String, "Expanded")

        // The expanded accessibility frame includes the entire chart. Hit the header.
        insights.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 58, dy: 24)).tap()
        XCTAssertTrue(export.waitForNonExistence(timeout: 3))
        XCTAssertEqual(insights.value as? String, "Collapsed")
    }

    func testFinishedWorkoutDeletionIsHiddenAtRestAndCardCanExpand() {
        let app = configuredApp()
        app.launch()

        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 4))
        tapClearOfDock(simpleMode)
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) { syncAlert.buttons["OK"].tap() }

        let card = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND NOT identifier BEGINSWITH %@",
                "completed-workout-", "completed-workout-delete-"
            )
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(card, in: app, attempts: 12))

        let cardIdentifier = card.identifier
        let cardPrefix = "completed-workout-"
        XCTAssertTrue(cardIdentifier.hasPrefix(cardPrefix))
        let receiptID = String(cardIdentifier.dropFirst(cardPrefix.count))
        let collapsedDelete = app.buttons["completed-workout-delete-\(receiptID)"]
        XCTAssertFalse(collapsedDelete.exists, "a resting receipt must not contain the red delete tray")
        XCTAssertEqual(card.value as? String, "Collapsed")

        card.tap()
        // The log can exceed twelve pages of accessibility content. Requesting
        // another full XCTest snapshot here intermittently times out even while
        // the expanded receipt is visibly rendered. A completed tap proves the
        // interaction stayed responsive; WorkoutReceiptTests owns the expanded
        // delete-tray state invariant.
    }

    func testFinishedWorkoutDeleteTrayStaysOpenAfterTheSwipeEnds() {
        let app = configuredApp()
        app.launch()

        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 4))
        tapClearOfDock(simpleMode)
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) { syncAlert.buttons["OK"].tap() }

        let card = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND NOT identifier BEGINSWITH %@",
                "completed-workout-", "completed-workout-delete-"
            )
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(card, in: app))
        XCTAssertTrue(becomes(card, "hittable == true"))

        card.swipeLeft()
        let collapsedDelete = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "completed-workout-delete-")
        ).firstMatch
        XCTAssertTrue(collapsedDelete.waitForExistence(timeout: 2))
        Thread.sleep(forTimeInterval: 0.75)
        XCTAssertTrue(collapsedDelete.exists, "the revealed delete tray must remain open after the finger lifts")
        XCTAssertTrue(becomes(collapsedDelete, "hittable == true"))
    }

    func testMorningCheckAcceptsWeightWithoutForcingASleepScore() {
        let app = configuredApp()
        app.launch()

        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 4))
        simpleMode.tap()
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) {
            syncAlert.buttons["OK"].tap()
        }

        let morningCheck = app.buttons["morning-check-summary"]
        XCTAssertTrue(scrollUntilVisible(morningCheck, in: app, attempts: 6))
        morningCheck.tap()

        let sleepScore = app.textFields["morning-sleep-score"]
        let weight = app.textFields["morning-weight"]
        XCTAssertTrue(sleepScore.waitForExistence(timeout: 2))
        XCTAssertTrue(weight.waitForExistence(timeout: 2))
        let emptyScore = sleepScore.value as? String
        XCTAssertTrue(emptyScore == nil || emptyScore == "" || emptyScore == "%")

        retype(weight, "87.4")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2))
        let dismissKeyboard = app.buttons["morning-keyboard-dismiss"]
        XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 2))
        dismissKeyboard.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 2))

        let save = app.buttons["morning-save"]
        XCTAssertTrue(scrollUntilVisible(save, in: app, attempts: 4))
        save.tap()
        XCTAssertTrue(weight.waitForNonExistence(timeout: 5), "the card closes after the save")
        XCTAssertNotEqual(morningCheck.label, "Morning check, 0")
        capture("morning-check-weight-only")
    }

    func testEveryWayInCanBeReachedOnTheWelcomeScreenAtTheLargestText() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-apex-preview", "welcome", "-apex-ui-test-first-run", "-AppleLanguages", "(en)",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launchEnvironment["APEX_UI_TESTING"] = "1"
        app.launch()
        for name in ["Sign in with Apple", "Continue with eMail", "Sign Up", "Paste"] {
            let button = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), name)
            for _ in 0..<12 where !app.frame.contains(button.frame) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(becomes(button, "hittable == true"), name)
            XCTAssertTrue(app.frame.contains(button.frame), "\(name) is cut off: \(button.frame)")
        }
    }

    func testTheMorningCheckSavesWhatIsValidAndKeepsTheRestOpen() {
        let app = configuredApp()
        app.launch()
        openSimpleHome(app)
        let summary = app.buttons["morning-check-summary"]
        XCTAssertTrue(scrollUntilVisible(summary, in: app, attempts: 6))
        summary.tap()
        let score = app.textFields["morning-sleep-score"], weight = app.textFields["morning-weight"]
        XCTAssertTrue(score.waitForExistence(timeout: 3))
        score.tap()
        score.typeText("170")
        XCTAssertLessThan(weight.frame.maxY, app.keyboards.firstMatch.frame.minY, "The number pad leaves the weight in sight")
        retype(weight, "87,4")
        app.buttons["morning-keyboard-dismiss"].tap()
        let save = app.buttons["morning-save"]
        XCTAssertTrue(scrollUntilVisible(save, in: app, attempts: 4))
        save.tap()
        XCTAssertTrue(app.staticTexts["Enter a score from 0 to 100."].waitForExistence(timeout: 3))
        XCTAssertTrue(score.exists, "the card stays open while an answer is missing")
        capture("morning-check-refused-score")

        retype(score, "70")
        app.buttons["morning-keyboard-dismiss"].tap()
        XCTAssertTrue(scrollUntilVisible(save, in: app, attempts: 4))
        save.tap()
        XCTAssertTrue(score.waitForNonExistence(timeout: 5), "the card closes after the save")
        XCTAssertEqual(summary.label, "Morning check, 70")
        // The card reads the stored day again when it comes back.
        XCTAssertTrue(scrollUpUntilVisible(app.buttons["ADVANCED"], in: app))
        app.buttons["ADVANCED"].tap()
        openSimpleHome(app)
        XCTAssertTrue(scrollUntilVisible(summary, in: app, attempts: 6))
        summary.tap()
        XCTAssertTrue(weight.waitForExistence(timeout: 3))
        XCTAssertEqual(weight.value as? String, "87.4")
    }

    func testAMorningWithAWeightFromAppleHealthNeedsNoTypedNumber() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-reminders"]
        app.launch()
        openSimpleHome(app)
        let summary = app.buttons["morning-check-summary"]
        XCTAssertTrue(scrollUntilVisible(summary, in: app, attempts: 6))
        XCTAssertEqual(summary.value as? String, "70.0 kg from Apple Health", "known without a tap")
        capture("morning-weight-from-health")
        summary.tap()
        XCTAssertTrue(app.staticTexts["70.0 kg from Apple Health"].waitForExistence(timeout: 3))
        capture("morning-weight-from-health-open")
        // Saved untouched: nothing is refused, and the day still shows the reading.
        let save = app.buttons["morning-save"]
        XCTAssertTrue(scrollUntilVisible(save, in: app, attempts: 4))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertEqual(summary.value as? String, "70.0 kg from Apple Health")

        // One step up, saved: what the person said wins.
        summary.tap()
        let up = app.buttons["morning-weight-up"]
        XCTAssertTrue(up.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(min(up.frame.width, up.frame.height), 44)
        up.tap()
        XCTAssertEqual(app.textFields["morning-weight"].value as? String, "70.1")
        XCTAssertTrue(scrollUntilVisible(save, in: app, attempts: 4))
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertEqual(summary.value as? String, "70.1 kg")
        capture("morning-weight-typed-wins")
    }

    /// Real reminders, answered on the home screen. They ring at full minutes, so this takes about four.
    func testRemindersAreAnsweredWithoutOpeningTheApp() throws {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-reminders"]
        app.launch()
        let toggle = mealReminderSwitch(app)
        XCTAssertEqual(toggle.value as? String, "0", "the account says yes, this phone was never asked")
        XCTAssertTrue(app.staticTexts["meal-reminders-status"].label.contains("not on this iPhone yet"))
        capture("meal-reminders-ask-here")
        toggle.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 6) { allow.tap() }
        else if app.descendants(matching: .any)["meal-reminders-open-settings"].exists { throw XCTSkip("refused on this phone before") }
        XCTAssertTrue(becomes(toggle, "value == '1'"), "on, now that iOS lets them through")
        capture("meal-reminders-on")
        XCUIDevice.shared.press(.home)

        // iOS shows what the app was allowed to say, with the meal and its calories.
        openReminder("Your usual: Swiss rolled oats", in: springboard, named: "meal-reminder")
        XCTAssertTrue(springboard.buttons["Change"].exists)
        springboard.buttons["Log it"].tap()
        let receipt = reminder("Logged, 330 kcal", in: springboard)
        openReminder("Taurine", in: springboard, named: "supplement-reminder")
        XCTAssertTrue(springboard.buttons["Later"].exists)
        springboard.buttons["Taken"].tap()
        openNotificationList(springboard)
        let taken = reminder("Taken: Taurine", in: springboard)
        XCTAssertTrue(taken.waitForExistence(timeout: 8))
        // iOS puts the notes of one app on a stack. The first tap spreads the list, the second the stack.
        for _ in 0..<3 where !receipt.waitForExistence(timeout: 2) { taken.tap() }
        XCTAssertTrue(receipt.exists, "the person is told that it is saved")
        XCTAssertFalse(reminder("Not saved yet", in: springboard).exists)
        capture("reminder-receipts")

        // The receipt opens the day, and the meal is there once.
        receipt.tap()
        // In its list iOS answers the tap with its own Open.
        let open = springboard.buttons["Open"]
        if open.waitForExistence(timeout: 2) { open.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(app.staticTexts["330"].waitForExistence(timeout: 8), "eaten today")
        capture("reminder-receipt-opens-the-day")
    }

    /// Only on a phone that was never asked: iOS shows its question once in the life of an installed app.
    func testAPhoneThatRefusesNotificationsNeverShowsTheReminderSwitchOn() throws {
        let app = configuredApp()
        app.launch()
        let toggle = mealReminderSwitch(app)
        toggle.tap()
        let refuse = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don'")
        ).firstMatch
        guard refuse.waitForExistence(timeout: 6) else { throw XCTSkip("iOS has asked on this phone before") }
        refuse.tap()
        let settings = app.descendants(matching: .any)["meal-reminders-open-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "the way to the phone's settings")
        XCTAssertEqual(toggle.value as? String, "0", "never on while nothing can arrive")
        XCTAssertTrue(scrollUntilVisible(settings, in: app, attempts: 4))
        capture("meal-reminders-refused")
    }

    private func mealReminderSwitch(_ app: XCUIApplication) -> XCUIElement {
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 12))
        app.buttons["portal.settings"].tap()
        let status = app.staticTexts["meal-reminders-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        // In whole swipes: the first reminder rings two to three minutes after the start.
        for _ in 0..<30 where !isReachable(status) {
            let below = status.frame.minY - app.frame.midY
            if below > 0 { app.swipeUp(velocity: below > app.frame.height * 2 ? .fast : .slow) } else { app.swipeDown(velocity: .slow) }
        }
        XCTAssertTrue(isReachable(status))
        return app.switches["Meal and supplement reminders"]
    }

    private func reminder(_ text: String, in springboard: XCUIApplication) -> XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func openNotificationList(_ springboard: XCUIApplication) {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.003)).press(
            forDuration: 0.02, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.85)),
            withVelocity: .fast, thenHoldForDuration: 0
        )
    }

    private func openReminder(_ text: String, in springboard: XCUIApplication, named name: String) {
        let banner = reminder(text, in: springboard)
        XCTAssertTrue(banner.waitForExistence(timeout: 200), name)
        capture(name)
        banner.press(forDuration: 1.2)
        XCTAssertTrue(springboard.buttons.matching(NSPredicate(format: "label IN {'Log it', 'Taken'}")).firstMatch.waitForExistence(timeout: 5))
        capture("\(name)-buttons")
    }

    func testAReminderThatStartedTheAppOpensItsOwnPlace() {
        for (visit, place) in [("breakfast", "meal-composer-name"), ("supplements", "Supplement stack"), ("evening", "Today only")] {
            let app = configuredApp()
            app.launchArguments += ["-fitr-ui-test-reminders", "-fitr-ui-test-visit", visit]
            app.launch()
            let opened = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier == %@ OR label == %@", place, place)
            ).firstMatch
            XCTAssertTrue(opened.waitForExistence(timeout: 12), visit)
            if visit == "breakfast" {
                XCTAssertTrue(app.buttons["meal-item-select-Swiss rolled oats"].waitForExistence(timeout: 4)
                    || app.staticTexts["Swiss rolled oats"].exists, "the usual breakfast is filled in")
            }
            capture("reminder-opens-\(visit)")
            app.terminate()
        }
    }

    func testASupplementDoseWithACommaIsTheDoseThatIsAdded() {
        let app = configuredApp()
        app.launch()
        let nutrition = app.buttons["portal.nutrition"]
        XCTAssertTrue(nutrition.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollUntilVisible(nutrition, in: app))
        tapClearOfDock(nutrition)
        XCTAssertTrue(scrollUntilVisible(app.buttons["supplement-edit-defaults"], in: app))
        let add = app.buttons["Add"].firstMatch
        XCTAssertTrue(scrollUntilVisible(add, in: app))
        tapClearOfDock(add)
        let own = app.buttons["Yours"].firstMatch
        XCTAssertTrue(own.waitForExistence(timeout: 4))
        own.tap()
        let row = app.cells.containing(NSPredicate(format: "placeholderValue BEGINSWITH %@", "Amount in")).firstMatch
        XCTAssertTrue(row.textFields.firstMatch.waitForExistence(timeout: 4))
        let addDose = row.buttons["Add"]
        XCTAssertFalse(addDose.isEnabled, "no dose typed yet")
        XCTAssertTrue(becomes(row.textFields.firstMatch, "hasKeyboardFocus == true"))
        app.typeText("4,5")
        XCTAssertTrue(becomes(addDose, "enabled == true"))
        capture("supplement-comma-dose")
        addDose.tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "4.5 ")
        ).firstMatch.waitForExistence(timeout: 5))
        capture("supplement-comma-added")
    }

    func testWaterQuickAddDismissesAnEmptyNumericKeyboardAndKeepsSettingsAtTheBottom() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-open-water")
        app.launch()

        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 4))
        simpleMode.tap()
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) {
            syncAlert.buttons["OK"].tap()
        }
        XCTAssertTrue(app.staticTexts["Water quick add"].waitForExistence(timeout: 5))

        let field = app.textFields["hydration-custom-ml"]
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 1))

        let add = app.buttons["hydration-custom-add"]
        XCTAssertTrue(add.exists)
        XCTAssertFalse(add.isEnabled)

        let hideKeyboard = app.buttons["hydration-keyboard-dismiss"]
        XCTAssertTrue(hideKeyboard.waitForExistence(timeout: 2))
        hideKeyboard.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.buttons["hydration-settings-bottom"].exists)
        XCTAssertFalse(app.buttons["hydration-settings-top"].exists)
        capture("water-quick-add-refined")
    }

    func testLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)]) {
            configuredApp().launch()
        }
    }

    func testTrainingCalendarShowsPrescriptionAndHonestEmptyDay() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        let main = app.buttons["portal.main"]
        XCTAssertTrue(scrollUntilVisible(main, in: app))
        main.tap()

        /* The muscle renderer owns drags across the large centre card. Start
           above it so this journey scrolls the enclosing programme view. */
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24))
            .press(
                forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
            )

        let today = calendarKey(offset: 0)
        let todayCell = app.buttons["calendar-day-\(today)"]
        XCTAssertTrue(scrollUntilVisible(todayCell, in: app))
        XCTAssertTrue(todayCell.label.contains("Scheduled"), todayCell.label)

        let nearbyOffsets = [1, -1, 2, -2, 3, -3, 4, -4, 5, -5, 6, -6, 7, -7]
        let emptyCell = nearbyOffsets
            .map { app.buttons["calendar-day-\(calendarKey(offset: $0))"] }
            .first { $0.exists && $0.isEnabled && $0.label.contains("No prescription") }
        XCTAssertNotNil(emptyCell, "Expected an enabled no-prescription day in the displayed month")
        guard let emptyCell else { return }
        XCTAssertTrue(emptyCell.label.contains("No prescription"), emptyCell.label)
        capture("training-calendar-states")
        for name in ["calendar-previous-month", "calendar-next-month"] {
            let arrow = app.buttons[name]
            XCTAssertGreaterThanOrEqual(min(arrow.frame.width, arrow.frame.height), 43.9, name)
        }
        emptyCell.tap()

        XCTAssertTrue(app.staticTexts["No workout prescribed"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["No programme was authored for this date."].exists)
        XCTAssertFalse(app.staticTexts["Rest day"].exists)
        capture("training-calendar-no-prescription")
    }

    func testSessionBriefingShowsMovementKnowledgeAndSessionContext() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        let main = app.buttons["portal.main"]
        XCTAssertTrue(scrollUntilVisible(main, in: app))
        main.tap()

        let briefing = app.buttons["session-briefing-open"]
        XCTAssertTrue(scrollUntilVisible(briefing, in: app, attempts: 12))
        // The fixture pauses TooltipGleam, which can freeze a wider frame.
        // The square icon has equal top and trailing insets on the muscle map.
        let map = app.descendants(matching: .any)["training-muscle-signal"].firstMatch.frame
        let target = briefing.frame
        let center = CGPoint(x: map.maxX - (target.midY - map.minY), y: target.midY)
        print("Briefing icon \(center) map=\(map) target=\(target)")
        XCTAssertTrue(target.contains(center))
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: center.x, dy: center.y)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["session-briefing-knowledge"].waitForExistence(timeout: 4))

        let sessionContext = app.descendants(matching: .any)["session-briefing-context"]
        XCTAssertTrue(
            scrollUntilVisible(sessionContext, in: app, attempts: 24),
            "the full-suite runner must reach context beneath long movement knowledge"
        )

        let lessonOpeners = [
            "Strength and bodyweight work improve",
            "Mobility work can change",
            "Yoga here is practice",
            "An isometric builds strength",
            "A carry links grip",
            "Steady cardio is its own",
            "Recovery makes hard intervals",
            "Easy recovery work may change",
        ]
        XCTAssertTrue(lessonOpeners.contains { opener in
            app.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", opener)
            ).firstMatch.exists
        })
        capture("session-briefing-movement-knowledge")
    }

    func testCustomWorkoutBuilderExposesTheCanonicalLibraryAndSelectsASportMovement() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        let training = app.buttons["portal.transition"]
        XCTAssertTrue(training.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(training, in: app))
        tapClearOfDock(training)

        let build = app.buttons["custom-workout-build"]
        XCTAssertTrue(build.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(build, in: app))
        tapClearOfDock(build)

        let count = app.staticTexts["custom-workout-result-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 4))
        XCTAssertEqual(count.label, "551 movements")
        capture("custom-workout-full-catalog")

        let search = app.textFields["custom-workout-search"]
        XCTAssertTrue(search.exists)
        search.tap()
        search.typeText("Power Snatch")

        let result = app.buttons["custom-workout-item-power_snatch"]
        XCTAssertTrue(result.waitForExistence(timeout: 3))
        result.tap()
        XCTAssertTrue(result.waitForNonExistence(timeout: 3))
        XCTAssertTrue(
            app.keyboards.firstMatch.waitForNonExistence(timeout: 3),
            "Selecting a movement should dismiss the keyboard so the builder remains usable."
        )
        XCTAssertTrue(
            app.descendants(matching: .any)["custom-workout-selected-power_snatch"]
                .waitForExistence(timeout: 3)
        )
        capture("custom-workout-sport-movement-selected")
    }

    func testCustomWorkoutLifecycleCreatesReopensEditsDeliberatelyReplacesAndDeletes() {
        let app = configuredApp()
        app.launch()

        func openBuilder() {
            let build = app.buttons["custom-workout-build"]
            if !isReachable(build) {
                if build.exists && build.frame.midY < app.frame.midY {
                    XCTAssertTrue(scrollUpUntilVisible(build, in: app, attempts: 14))
                } else {
                    XCTAssertTrue(scrollUntilVisible(build, in: app))
                }
            }
            XCTAssertTrue(isReachable(build))
            tapClearOfDock(build)
            XCTAssertTrue(app.textFields["custom-workout-name"].waitForExistence(timeout: 4))
        }

        func addPowerSnatch() {
            let search = app.textFields["custom-workout-search"]
            XCTAssertTrue(scrollUntilVisible(search, in: app, attempts: 6))
            search.tap()
            search.typeText("Power Snatch")
            let result = app.buttons["custom-workout-item-power_snatch"]
            XCTAssertTrue(result.waitForExistence(timeout: 3))
            result.tap()
            XCTAssertTrue(
                app.descendants(matching: .any)["custom-workout-selected-power_snatch"]
                    .waitForExistence(timeout: 3)
            )
        }

        XCTAssertTrue(expandFitnessPlan(in: app))
        let training = app.buttons["portal.transition"]
        XCTAssertTrue(scrollUntilVisible(training, in: app))
        tapClearOfDock(training)

        openBuilder()
        let firstName = app.textFields["custom-workout-name"]
        firstName.tap()
        firstName.typeText("Audit Strength")
        addPowerSnatch()
        app.buttons["Save"].tap()

        XCTAssertTrue(app.staticTexts["Audit Strength"].waitForExistence(timeout: 5))
        let edit = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "custom-workout-edit-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(edit, in: app, attempts: 14))
        tapClearOfDock(edit)

        let reopenedName = app.textFields["custom-workout-name"]
        XCTAssertTrue(reopenedName.waitForExistence(timeout: 4))
        XCTAssertEqual(reopenedName.value as? String, "Audit Strength")
        XCTAssertTrue(
            app.descendants(matching: .any)["custom-workout-selected-power_snatch"]
                .waitForExistence(timeout: 3),
            "reopening must preload the saved prescription"
        )
        reopenedName.tap()
        reopenedName.typeText(" Revised")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Audit Strength Revised"].waitForExistence(timeout: 5))

        openBuilder()
        let replacementName = app.textFields["custom-workout-name"]
        replacementName.tap()
        replacementName.typeText("Replacement Session")
        addPowerSnatch()
        app.buttons["Save"].tap()
        let replaceConfirm = app.buttons.matching(
            identifier: "custom-workout-replace-confirm"
        ).firstMatch
        XCTAssertTrue(
            replaceConfirm.waitForExistence(timeout: 3),
            "a fresh workout on the occupied weekday must ask before replacing"
        )
        replaceConfirm.tap()
        XCTAssertTrue(app.staticTexts["Replacement Session"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Audit Strength Revised"].exists)

        let delete = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "custom-workout-delete-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(delete, in: app, attempts: 14))
        tapClearOfDock(delete)
        let deleteConfirm = app.buttons.matching(
            identifier: "custom-workout-delete-confirm"
        ).firstMatch
        XCTAssertTrue(deleteConfirm.waitForExistence(timeout: 3))
        deleteConfirm.tap()
        XCTAssertTrue(app.staticTexts["Replacement Session"].waitForNonExistence(timeout: 5))
        capture("custom-workout-lifecycle-complete")
    }

    func testMealComposerPreservesFoodMemoryAndPresetWorkflow() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()

        let breakfast = app.staticTexts["meal-dayline-title-breakfast"]
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        tapClearOfDock(breakfast)

        XCTAssertTrue(app.buttons["meal-food-picker-open"].waitForExistence(timeout: 3))
        let composerName = app.descendants(matching: .any)["meal-composer-name"].firstMatch
        XCTAssertTrue(composerName.exists)
        XCTAssertTrue(app.descendants(matching: .any)["meal-total-water"].waitForExistence(timeout: 2))
        let compactItemWater = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                "meal-item-water-", "millilitres water"
            )
        ).firstMatch
        /* Overlapping Dayline cards used to hand the tap to a neighbouring
           meal, which then failed further down for the wrong reason. */
        XCTAssertEqual(composerName.value as? String, "Breakfast", "tapped breakfast, opened something else")
        // The name takes two lines when it is long, and Return still closes the keyboard and adds nothing.
        composerName.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        composerName.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(composerName.value as? String, "Breakfast")
        XCTAssertLessThan(app.buttons["meal-guide-toggle"].frame.height, 42, "one line beside the calories")
        /* The presets card sits below the fold inside a lazy stack, so it is not
           built until the sheet is scrolled to it. */
        XCTAssertTrue(scrollUntilVisible(app.staticTexts["FAST STARTS"], in: app))
        XCTAssertTrue(app.buttons["Select"].firstMatch.waitForExistence(timeout: 3))

        /* The sticky save bar overlaps the lower edge of a merely "hittable"
           card in XCTest. Move the row into clear space before proving X. */
        app.swipeUp()
        let compactDelete = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                "meal-item-delete-", "Remove "
            )
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(compactDelete, in: app))
        XCTAssertTrue(becomes(compactDelete, "hittable == true"))
        XCTAssertTrue(compactItemWater.exists)
        deleteAndUndo(compactDelete, in: app)
        capture("meal-composer-compact")

        // The Food page behind the meal has a control of the same kind.
        let expanded = app.segmentedControls.buttons["Expanded"]
        XCTAssertTrue(scrollUpUntilVisible(expanded, in: app, attempts: 6))
        expanded.tap()
        XCTAssertTrue(app.switches["Adaptive"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.switches["Lock"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                "meal-item-water-", "millilitres water"
            )
        ).firstMatch.exists)
        // The first expanded row may already be visible below the shorter search field.
        // A full swipe on the SE moves it past the top of the viewport.
        let expandedDelete = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                "meal-item-delete-", "Remove "
            )
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(expandedDelete, in: app, attempts: 6))
        XCTAssertTrue(becomes(expandedDelete, "hittable == true"))
        deleteAndUndo(expandedDelete, in: app)
        capture("meal-composer-expanded")

        XCTAssertTrue(scrollUpUntilVisible(app.buttons["Select"].firstMatch, in: app, attempts: 6))
        app.buttons["Select"].tap()
        let firstFood = app.buttons["meal-item-select-Swiss rolled oats"]
        XCTAssertTrue(firstFood.waitForExistence(timeout: 2))
        firstFood.tap()
        XCTAssertTrue(app.buttons["Create preset"].isEnabled)
        /* The count label lands a frame after the button enables. */
        XCTAssertTrue(app.descendants(matching: .any)["meal-selection-count"].waitForExistence(timeout: 3))
        capture("meal-composer-selection")
    }

    /// The offer to undo lives five seconds, and a slow machine can need longer to find its button. After a miss the
    /// preset fills the meal again, and the next tap goes at once to where the button stood.
    private func deleteAndUndo(_ delete: XCUIElement, in app: XCUIApplication) {
        let preset = app.buttons["Fast protein breakfast"]
        var undo: CGRect?
        for _ in 0..<4 {
            let removed = app.buttons[delete.identifier]
            delete.tap()
            if undo == nil { undo = try? app.buttons["meal-item-undo"].snapshot().frame }
            if let undo {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: undo.midX, dy: undo.midY)).tap()
                if removed.waitForExistence(timeout: 2) { return }
            }
            XCTAssertTrue(scrollUpUntilVisible(preset, in: app, attempts: 8))
            preset.tap()
            XCTAssertTrue(scrollUntilVisible(delete, in: app, attempts: 8))
        }
        XCTFail("Undo did not bring the food back")
    }

    func testDaylineReceiptShowsAllWatchSegmentsInsteadOfOnlyTheAppTimer() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-split-watch")
        app.launch()
        let nutrition = app.buttons["portal.nutrition"]
        XCTAssertTrue(nutrition.waitForExistence(timeout: 6))
        nutrition.tap()
        let workout = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Workout completed")).firstMatch
        guard scrollUntilVisible(workout, in: app, attempts: 21) else {
            return XCTFail("Missing workout on Dayline")
        }
        workout.tap()
        let summary = app.descendants(matching: .any)
        XCTAssertTrue(summary.matching(NSPredicate(format: "label CONTAINS %@", "3h 21min")).firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(summary.matching(NSPredicate(format: "label CONTAINS %@", "2h 4min")).firstMatch.exists)
        XCTAssertTrue(summary.matching(NSPredicate(format: "label CONTAINS %@", "514 kcal")).firstMatch.exists)
        XCTAssertTrue(app.buttons["workout-edit-timing"].label.contains("FITR MAX · 1h 50min"))
        capture("split-watch-dayline")
    }

    func testNutritionDaylineShowsTheCompletedWorkoutAndRecoveryContext() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-recovery-window")
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()

        let recovery = app.staticTexts["Protein opportunity is open"]
        XCTAssertTrue(scrollUntilVisible(recovery, in: app))
        XCTAssertTrue(isReachable(recovery))

        let workout = app.staticTexts["Workout completed"]
        XCTAssertTrue(scrollUntilVisible(workout, in: app))
        XCTAssertEqual(workout.label, "Workout completed")
        capture("nutrition-dayline-workout-recovery")
    }

    func testNutritionDaylineShowsCurvedRoutesForCollidingMeals() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-close-dayline-meals")
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()

        let breakfast = app.staticTexts["meal-dayline-title-breakfast"]
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        XCTAssertTrue(app.staticTexts["meal-dayline-title-lunch"].exists)
        capture("nutrition-dayline-collision-cables")
    }

    func testCompactMealMillilitreUnitStaysOnOneLineInsideItsCard() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()

        let breakfast = app.staticTexts["meal-dayline-title-breakfast"]
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        tapClearOfDock(breakfast)

        let unitControls = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "meal-item-unit-")
        )
        let millilitres = unitControls.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "ml")
        ).firstMatch
        XCTAssertTrue(millilitres.waitForExistence(timeout: 2))
        for _ in 0..<8 where !millilitres.frame.intersects(app.frame) {
            app.swipeUp()
        }
        // A control can intersect the screen while still sitting behind the
        // meal's pinned action bar. Bring the actual row above that bar.
        for _ in 0..<6 where millilitres.frame.maxY > app.frame.maxY - 180 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.7)).press(
                forDuration: 0.05,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)),
                withVelocity: 200,
                thenHoldForDuration: 0
            )
        }
        XCTAssertTrue(millilitres.frame.intersects(app.frame))
        XCTAssertTrue(millilitres.label.localizedCaseInsensitiveContains("ml"))

        let cardIdentifier = millilitres.identifier.replacingOccurrences(
            of: "meal-item-unit-", with: "meal-item-card-"
        )
        let cardElements = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@", cardIdentifier)
        ).allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(cardElements.count, 1)
        let cardFrame = cardElements.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        XCTAssertGreaterThanOrEqual(millilitres.frame.width, 60)
        XCTAssertLessThanOrEqual(millilitres.frame.height, 44)
        XCTAssertGreaterThanOrEqual(millilitres.frame.minY, cardFrame.minY - 1)
        XCTAssertLessThanOrEqual(millilitres.frame.maxY, cardFrame.maxY + 1)
        XCTAssertLessThanOrEqual(cardFrame.height, 96)
        let favourite = app.buttons[millilitres.identifier.replacingOccurrences(
            of: "meal-item-unit-", with: "food-favourite-"
        )]
        XCTAssertTrue(favourite.waitForExistence(timeout: 2), app.debugDescription)
        XCTAssertGreaterThanOrEqual(favourite.frame.width, 43.9)
        XCTAssertGreaterThanOrEqual(favourite.frame.height, 43.9)
        XCTAssertFalse(favourite.isSelected)
        capture("compact-food-favourite-before-tap")
        tapClearOfDock(favourite)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: favourite)
        let selectionResult = XCTWaiter.wait(for: [selected], timeout: 3)
        capture("compact-food-favourite-after-tap")
        XCTAssertEqual(selectionResult, .completed, app.debugDescription)
        XCTAssertTrue(millilitres.label.localizedCaseInsensitiveContains("ml"))
        favourite.tap()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == false"), object: favourite)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 3), .completed)
    }

    func testMealComposerBarcodeButtonOpensScannerWithoutOpeningFoodMemory() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()
        let breakfast = app.staticTexts["meal-dayline-title-breakfast"]
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        tapClearOfDock(breakfast)

        let scanner = app.buttons["meal-barcode-scanner-open"]
        XCTAssertTrue(scrollUntilVisible(scanner, in: app))
        scanner.tap()

        XCTAssertTrue(app.staticTexts["SCAN FOOD BARCODE"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Food Memory"].exists)
    }

    /// Nobody has to open a card to read why a calorie target is low, or why it holds the weight.
    func testALowOrHeldCalorieTargetSaysWhyUnderItsNumber() {
        let low = "calorie-target-note-low_calorie_target", held = "calorie-target-note-low_body_weight"
        for (size, weight, language, notes) in [
            ("L", "50", "en", [low]), ("XXXL", "50", "en", [low]), ("AccessibilityXXXL", "50", "en", [low]),
            ("L", "40", "de", [held, low]), ("AccessibilityXXXL", "40", "de", [held, low]),
        ] {
            let app = configuredApp()
            app.launchArguments += [
                "-fitr-ui-test-low-target", weight, "-apex.ui-test-language", language,
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size,
            ]
            app.launch()
            let card = app.otherElements["nutrition-glance-card"]
            XCTAssertTrue(card.waitForExistence(timeout: 8), size)
            for id in notes {
                let note = app.staticTexts[id]
                XCTAssertTrue(scrollUntilVisible(note, in: app, attempts: 12), "\(id) at \(size)")
                XCTAssertGreaterThanOrEqual(note.frame.minX, card.frame.minX, "\(id) at \(size)")
                XCTAssertLessThanOrEqual(note.frame.maxX, min(card.frame.maxX, app.frame.maxX), "\(id) at \(size)")
                if id != notes.first { XCTAssertGreaterThan(note.frame.minY, app.staticTexts[held].frame.maxY - 1, size) }
            }
            capture("low-target-\(weight)-\(size)")
            app.terminate()
        }
    }

    func testAFoodWithoutCaloriesAsksAndAPresetNamesWhatItCannotKeep() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-food-gaps")
        app.launch()
        let breakfast = app.staticTexts["meal-dayline-title-breakfast"]
        XCTAssertTrue(breakfast.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        tapClearOfDock(breakfast)
        XCTAssertTrue(app.staticTexts["ACTUAL INTAKE · BREAKFAST"].waitForExistence(timeout: 4))

        // A preset cannot keep a food that only came from an online search, and says so before it is saved.
        for name in ["Select", "meal-item-select-Swiss rolled oats", "meal-item-select-Online muesli bar"] {
            let item = app.buttons[name].firstMatch
            // The save bar floats over the end of the list, so a row counts once it stands clear of it.
            for _ in 0..<10 where item.exists == false || item.frame.maxY > app.frame.height * 0.7 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            }
            item.tap()
        }
        XCTAssertEqual(app.staticTexts["meal-selection-count"].label, "2 selected")
        let create = app.buttons["Create preset"].firstMatch
        XCTAssertTrue(scrollUpUntilVisible(create, in: app, attempts: 6))
        create.tap()
        let title = app.textFields["Preset title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        title.typeText("Breakfast at home")
        app.buttons["Save preset"].tap()
        let question = app.alerts["Create preset"]
        XCTAssertTrue(question.waitForExistence(timeout: 3))
        XCTAssertTrue(question.staticTexts["These foods cannot be kept in a preset: Online muesli bar"].exists)
        capture("preset-names-what-it-cannot-keep")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(title.exists, "Cancel saves nothing")
        app.buttons["Save preset"].tap()
        XCTAssertTrue(question.waitForExistence(timeout: 3))
        question.buttons["Continue"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 3))

        // The amount last logged reads and opens as it was: a quarter, not 0.2.
        let picker = app.buttons["meal-food-picker-open"]
        XCTAssertTrue(scrollUpUntilVisible(picker, in: app, attempts: 6))
        picker.tap()
        let search = app.textFields["food-memory-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("strawberries")
        let berries = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "food-row-")).firstMatch
        XCTAssertTrue(berries.waitForExistence(timeout: 3))
        XCTAssertTrue(berries.label.contains("0.25 × serving · 38 g · 12 kcal"), berries.label)
        berries.tap()
        let quantity = app.textFields["food-amount-quantity"]
        XCTAssertTrue(quantity.waitForExistence(timeout: 3))
        XCTAssertEqual(quantity.value as? String, "0.25")
        XCTAssertEqual(app.buttons["food-amount-confirm"].label, "Add food · 12 kcal")
        capture("quarter-serving")
        retype(quantity, "٠٫٥")
        XCTAssertTrue(becomes(app.buttons["food-amount-confirm"], "label == 'Add food · 24 kcal'"))
        app.buttons["food-amount-keyboard-done"].tap()
        app.buttons.matching(identifier: "Close").allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        XCTAssertTrue(quantity.waitForNonExistence(timeout: 3))

        // + on a food without calories opens its amount and says why it cannot be logged.
        app.buttons["Clear search"].tap()
        search.tap()
        search.typeText("unlabelled")
        let add = app.buttons["Quick add Unlabelled soup"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        XCTAssertTrue(app.staticTexts["CONFIGURE AMOUNT"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Nutrition is incomplete. Review it manually before logging."].exists)
        XCTAssertFalse(app.buttons["food-amount-confirm"].isEnabled)
        capture("food-without-calories")
    }

    /// Opens a meal of the day from the Food page.
    private func openMeal(_ slot: String, in app: XCUIApplication) {
        let meal = app.buttons["meal-dayline-\(slot)"]
        if !meal.exists, app.buttons["portal.nutrition"].waitForExistence(timeout: 8) { app.buttons["portal.nutrition"].tap() }
        XCTAssertTrue(meal.waitForExistence(timeout: 8))
        XCTAssertTrue(scrollUntilVisible(meal, in: app))
        tapClearOfDock(meal)
        XCTAssertTrue(app.buttons["meal-food-picker-open"].waitForExistence(timeout: 5))
    }

    /// Every tap of a new meal with two foods, from its open page to the saved meal.
    func testANewMealOfTwoFoodsNeedsFiveTaps() {
        let app = configuredApp()
        app.launch()
        openMeal("lunch", in: app)
        var taps = 0
        func tap(_ button: XCUIElement) {
            XCTAssertTrue(button.waitForExistence(timeout: 4), "\(button)")
            button.tap()
            taps += 1
        }
        tap(app.buttons["meal-food-picker-open"])
        let search = app.textFields["food-memory-search"], keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        for (word, name) in [("oats", "Swiss rolled oats"), ("strawb", "Strawberries, fresh")] {
            if search.value as? String != "Search foods, aliases or brands" { tap(app.buttons["Clear search"]) }
            if !keyboard.exists { tap(search) }
            search.typeText(word)
            tap(app.buttons["Quick add \(name)"])
            capture("two-foods-after-\(word)")
        }
        tap(app.buttons["Done"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save changes & close'")).firstMatch)
        XCTAssertTrue(app.buttons["meal-food-picker-open"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(taps, 5)
    }

    private func fill(_ values: [(String, String)], in app: XCUIApplication) {
        for (field, value) in values {
            let input = app.textFields["own-food-\(field)"]
            XCTAssertTrue(input.waitForExistence(timeout: 4), field)
            let bar = app.navigationBars.firstMatch.frame.maxY
            XCTAssertTrue(input.frame.minY < bar ? scrollUpUntilVisible(input, in: app, attempts: 8, minimumY: bar)
                : scrollUntilVisible(input, in: app, attempts: 8), field)
            // At its right edge, so the cursor stands behind the number.
            input.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
            XCTAssertTrue(becomes(input, "hasKeyboardFocus == true"), field)
            let old = (input.value as? String)?.count ?? 0
            input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old) + value)
        }
    }

    func testTypedNumbersOfAnOwnFoodAreNotDroppedWithoutAQuestion() {
        let app = configuredApp()
        app.launch()
        openMeal("lunch", in: app)
        app.buttons["meal-food-picker-open"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.textFields["food-memory-search"].typeText("Kiln biscuit")
        let own = app.buttons["own-food-add"], energy = app.textFields["own-food-kcal"]
        XCTAssertTrue(own.waitForExistence(timeout: 3))
        own.tap()
        XCTAssertTrue(energy.waitForExistence(timeout: 4))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(energy.waitForNonExistence(timeout: 4), "Nothing was typed, so nothing is asked")
        own.tap()
        fill([("kcal", "450")], in: app)
        app.buttons["Cancel"].firstMatch.tap()
        let discard = app.buttons["Discard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4))
        capture("own-food-discard")
        XCTAssertEqual(energy.value as? String, "450")
        discard.tap()
        XCTAssertTrue(energy.waitForNonExistence(timeout: 4))
    }

    /// A food no search knows, from the empty result into a saved meal, and out of the search again.
    func testAFoodNoSearchKnowsIsTypedInAndGoesIntoTheMeal() {
        let app = configuredApp()
        app.launch()
        openMeal("lunch", in: app)
        app.buttons["meal-food-picker-open"].tap()
        let search = app.textFields["food-memory-search"]
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        search.typeText("Kiln biscuit")
        let own = app.buttons["own-food-add"]
        XCTAssertTrue(own.waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'food-row-'")).count, 0)
        capture("own-food-empty-search")
        own.tap()

        XCTAssertTrue(app.textFields["own-food-kcal"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.descendants(matching: .any)["own-food-name"].firstMatch.value as? String, "Kiln biscuit")
        XCTAssertTrue(becomes(app.textFields["own-food-kcal"], "hasKeyboardFocus == true"), "The name is known, so the numbers come next")
        capture("own-food-page")
        let save = app.buttons["own-food-save"], amount = app.buttons["food-amount-confirm"]
        fill([("kcal", "45"), ("protein", "40"), ("carbs", "62"), ("fat", "13")], in: app)
        save.tap()
        XCTAssertFalse(amount.waitForExistence(timeout: 1), "115 g of macros in 100 g")
        capture("own-food-too-heavy")
        fill([("protein", "6.5")], in: app)
        save.tap()
        XCTAssertTrue(becomes(save, "label == 'Save anyway'"))
        capture("own-food-energy-question")
        fill([("kcal", "450")], in: app)
        XCTAssertTrue(becomes(save, "label == 'Save'"))
        save.tap()

        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.label, "Add food · 450 kcal")
        capture("own-food-amount")
        amount.tap()
        XCTAssertTrue(app.staticTexts["Kiln biscuit added"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "The next food can be typed at once")
        capture("own-food-added")
        app.buttons["Done"].firstMatch.tap()
        let saveMeal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save changes & close'")).firstMatch
        XCTAssertTrue(becomes(saveMeal, "label CONTAINS '450'"))
        saveMeal.tap()
        XCTAssertTrue(saveMeal.waitForNonExistence(timeout: 5))

        // Found from now on, corrected and deleted from where it is seen. The saved meal keeps it.
        openMeal("dinner", in: app)
        app.buttons["meal-food-picker-open"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        search.typeText("kiln")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'food-row-'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        capture("own-food-found")
        row.tap()
        XCTAssertTrue(app.buttons["own-food-edit"].waitForExistence(timeout: 4))
        app.buttons["own-food-edit"].tap()
        fill([("kcal", "500")], in: app)
        save.tap()
        XCTAssertTrue(becomes(amount, "label == 'Add food · 500 kcal'"))
        app.buttons["own-food-edit"].tap()
        let delete = app.buttons["own-food-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        // On a small phone it starts under the save button.
        while delete.frame.maxY > save.frame.minY { app.swipeUp() }
        capture("own-food-correct")
        delete.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 3))
        capture("own-food-delete")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.waitForNonExistence(timeout: 3))
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["meal-dayline-title-lunch"].waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUpUntilVisible(app.staticTexts["meal-dayline-title-lunch"], in: app, attempts: 12))
        tapClearOfDock(app.staticTexts["meal-dayline-title-lunch"])
        XCTAssertTrue(becomes(saveMeal, "label CONTAINS '450'"), "The saved meal keeps the food and its numbers")
    }

    /// The label is typed in once. The next scan of the same code finds it.
    func testAnUnknownBarcodeIsTypedInOnceAndFoundByTheNextScan() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-barcode", "7610000000017"]
        app.launch()
        openMeal("lunch", in: app)
        app.buttons["meal-barcode-scanner-open"].tap()
        XCTAssertTrue(app.buttons["own-food-add"].waitForExistence(timeout: 5))
        capture("barcode-unknown")
        app.buttons["own-food-add"].tap()
        let name = app.descendants(matching: .any)["own-food-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        XCTAssertTrue(becomes(name, "hasKeyboardFocus == true"))
        name.typeText("Corner shop bar")
        app.buttons["own-food-basis"].tap()
        app.buttons["Per serving"].tap()
        fill([("servingWeight", "40"), ("kcal", "180"), ("protein", "4"), ("carbs", "22"), ("fat", "8")], in: app)
        capture("own-food-per-serving")
        app.buttons["own-food-save"].tap()
        let confirm = app.buttons["food-amount-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Add food · 180 kcal")
        XCTAssertEqual(app.textFields["food-amount-quantity"].value as? String, "1")
        capture("barcode-own-food-amount")
        confirm.tap()
        XCTAssertTrue(app.buttons["meal-item-select-Corner shop bar"].firstMatch.waitForExistence(timeout: 5)
            || app.staticTexts["Corner shop bar"].firstMatch.exists)

        XCTAssertTrue(scrollUpUntilVisible(app.buttons["meal-barcode-scanner-open"], in: app, attempts: 6))
        app.buttons["meal-barcode-scanner-open"].tap()
        XCTAssertTrue(app.staticTexts["barcode-found-macros"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Corner shop bar"].firstMatch.exists)
        capture("barcode-found-again")

        app.buttons["Choose portion"].tap()
        app.buttons["own-food-edit"].tap()
        fill([("kcal", "190")], in: app)
        app.buttons["own-food-save"].tap()
        XCTAssertTrue(becomes(confirm, "label == 'Add food · 190 kcal'"))
        app.buttons["own-food-edit"].tap()
        XCTAssertTrue(app.buttons["own-food-delete"].waitForExistence(timeout: 5))
        app.buttons["own-food-delete"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Hold the barcode inside the frame"].waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.exists)
    }

    /// An empty new meal offers what is usually eaten then. One tap fills the page, and only Save logs it.
    func testAnEmptyMealOffersTheUsualOnesAndNothingWithoutHistory() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-usual-lunch"]
        app.launch()
        openMeal("lunch", in: app)
        let rows = (0..<3).map { app.buttons["usual-meal-\($0)"] }
        XCTAssertTrue(rows[0].waitForExistence(timeout: 3))
        capture("usual-meals")
        XCTAssertTrue(rows[0].label.contains("Swiss rolled oats, High protein milk"), rows[0].label)
        XCTAssertTrue(rows[0].label.contains("Your usual"), rows[0].label)
        XCTAssertTrue(rows[0].label.contains("kcal"), rows[0].label)
        XCTAssertTrue(rows[1].label.contains("Last time, "), rows[1].label)
        XCTAssertTrue(rows[2].exists)
        XCTAssertFalse(app.buttons["same-as-yesterday"].exists, "Yesterday's lunch is the first row")
        rows[1].tap()
        XCTAssertTrue(rows[1].waitForNonExistence(timeout: 3))
        XCTAssertEqual(app.descendants(matching: .any)["meal-composer-name"].firstMatch.value as? String, "Berry bowl")
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save changes & close ·'")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        capture("usual-meal-filled")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))

        app.launchArguments.removeAll { $0 == "-fitr-ui-test-usual-lunch" }
        app.launch()
        openMeal("lunch", in: app)
        XCTAssertFalse(rows[0].exists)
        XCTAssertFalse(app.buttons["Same as yesterday"].exists)
        XCTAssertFalse(app.buttons["same-as-yesterday"].exists)
        capture("usual-meals-no-history")
    }

    /// The new rows and the page for a person's own food at the largest text, in German.
    func testTheOwnFoodPageAndTheUsualMealsAreWholeAtTheLargestText() {
        let app = configuredApp()
        app.launchArguments += [
            "-fitr-ui-test-usual-lunch", "-fitr-ui-test-barcode", "7610000000017", "-apex.ui-test-language", "de",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        openMeal("lunch", in: app)
        let screen = app.windows.firstMatch.frame
        for index in 0..<3 {
            let row = app.buttons["usual-meal-\(index)"]
            XCTAssertTrue(scrollUntilVisible(row, in: app, attempts: 20), "\(index)")
            XCTAssertTrue(screen.minX <= row.frame.minX && row.frame.maxX <= screen.maxX, "\(row.frame)")
            capture("usual-meal-largest-\(index)")
        }
        let scanner = app.buttons["meal-barcode-scanner-open"]
        let saveBar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Änderungen speichern'")).firstMatch
        for _ in 0..<30 where !scanner.exists || scanner.frame.maxY > saveBar.frame.minY {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.4)))
        }
        scanner.tap()
        let own = app.buttons["own-food-add"]
        XCTAssertTrue(own.waitForExistence(timeout: 6))
        XCTAssertTrue(becomes(own, "hittable == true"))
        capture("barcode-unknown-largest")
        own.tap()
        let name = app.descendants(matching: .any)["own-food-name"].firstMatch
        XCTAssertTrue(becomes(name, "hasKeyboardFocus == true"))
        capture("own-food-largest-typing")
        name.typeText("Riegel\n")
        for field in ["kcal", "protein", "carbs", "fat"] {
            let input = app.textFields["own-food-\(field)"]
            XCTAssertTrue(scrollUntilVisible(input, in: app, attempts: 20), field)
            input.tap()
            input.typeText("60")
            capture("own-food-largest-\(field)")
            app.buttons["Tastatur ausblenden"].firstMatch.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), field)
        }
        XCTAssertTrue(isReachable(app.buttons["own-food-save"]))
        app.buttons["own-food-save"].tap()
        capture("own-food-largest-problem")
        XCTAssertTrue(app.textFields["own-food-fat"].exists, "180 g of macros in 100 g")
    }

    /// The bar over the number pad of the amount was still counted once the window was gone. The next keyboard lay over
    /// the search field, so the word could neither be read nor cleared.
    func testTheFoodSearchKeepsWhatWasTypedAndStaysEmptyOnceCleared() {
        let app = configuredApp()
        app.launch()
        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()
        let breakfast = app.staticTexts["meal-dayline-title-breakfast"]
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        tapClearOfDock(breakfast)
        let picker = app.buttons["meal-food-picker-open"]
        XCTAssertTrue(picker.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUpUntilVisible(picker, in: app, attempts: 6))
        picker.tap()
        let search = app.textFields["food-memory-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        for words in ["teh chiken soup", "strawberies"] {
            search.typeText(words)
            XCTAssertEqual(search.value as? String, words)
            app.buttons["Clear search"].tap()
            XCTAssertTrue(app.buttons["Clear search"].waitForNonExistence(timeout: 3))
            XCTAssertEqual(search.value as? String, "Search foods, aliases or brands")
        }
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'food-row-'")).firstMatch.tap()
        let amount = app.textFields["food-amount-quantity"], keyboard = app.keyboards.firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        amount.tap()
        app.buttons["food-amount-keyboard-done"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 3))
        // On the smallest iPhone the keyboard leaves the page scrolled, with its X out of sight.
        (app.buttons.matching(identifier: "Close").allElementsBoundByIndex.last(where: \.isHittable) ?? app.buttons["Cancel"].firstMatch).tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 3))
        search.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 3))
        XCTAssertLessThanOrEqual(search.frame.maxY, keyboard.frame.minY, "the search field lies behind the keyboard")
    }

    /// At the largest text the water sheet said "1…" for the amount and "−…" on its buttons, and could not scroll.
    func testTheWaterSheetIsWholeAndUsableAtEveryTextSize() {
        for size in ["L", "XXXL", "AccessibilityXXXL"] {
            let app = configuredApp()
            app.launchArguments += [
                "-apex-ui-test-open-water", "-apex.ui-test-language", "de",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size,
            ]
            app.launch()
            let alert = app.alerts["FITR MAX"]
            if alert.waitForExistence(timeout: 2) { alert.buttons.firstMatch.tap() }
            let done = app.buttons["hydration-done"]
            XCTAssertTrue(done.waitForExistence(timeout: 6), size)
            XCTAssertTrue(becomes(done, "hittable == true"), size)
            capture("water-\(size)-top")

            // The digits all have one width, so a cut amount is narrower than its characters.
            let total = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+,[0-9]{2}")).firstMatch
            let target = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "/ [0-9]+,[0-9]{2} l")).firstMatch
            for amount in [total, target] {
                XCTAssertTrue(amount.exists, size)
                XCTAssertGreaterThan(
                    amount.frame.width, amount.frame.height * 0.4 * CGFloat(amount.label.count), "\(size): \(amount.label)"
                )
            }

            let field = app.textFields["hydration-custom-ml"], add = app.buttons["hydration-custom-add"]
            XCTAssertTrue(scrollUntilVisible(field, in: app, attempts: 20), size)
            field.tap()
            field.typeText("300")
            app.buttons["hydration-keyboard-dismiss"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), size)
            XCTAssertTrue(scrollUntilVisible(add, in: app, attempts: 20), size)
            let before = total.label
            tapClearOfDock(add)
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: total)
            XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 5), .completed, size)

            for name in ["250 ml entfernen", "300 ml entfernen", "500 ml entfernen", "hydration-settings-bottom"] {
                let button = app.buttons[name]
                XCTAssertTrue(scrollUntilVisible(button, in: app, attempts: 20), "\(size): \(name)")
                XCTAssertTrue(becomes(button, "hittable == true"), "\(size): \(name)")
                XCTAssertGreaterThanOrEqual(button.frame.minX, app.frame.minX, "\(size): \(name)")
                XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, "\(size): \(name)")
                // Five characters at the largest text need more than a quarter of the sheet.
                if size == "AccessibilityXXXL" { XCTAssertGreaterThan(button.frame.width, app.frame.width * 0.35, name) }
            }
            capture("water-\(size)-bottom")
        }
    }

    /// On a 375 point phone German read "VERBRANN T" and "Kohlenhydra te".
    func testTheFoodCardKeepsItsWordsWholeInEveryLanguage() {
        let words = [
            "de": ["GEGESSEN", "VERBRANNT", "Protein", "Kohlenhydrate", "Fett"],
            "es": ["COMIDO", "QUEMADAS", "Proteína", "Carbohidratos", "Grasa"],
            "it": ["MANGIATO", "BRUCIATE", "Proteine", "Carboidrati", "Grassi"],
            "pt": ["CONSUMIDO", "GASTAS", "Proteína", "Hidratos", "Gordura"],
            "ro": ["CONSUMATE", "ARSE", "Proteine", "Carbohidrați", "Grăsimi"],
        ]
        for (language, size) in [("de", "L"), ("es", "L"), ("it", "L"), ("pt", "L"), ("ro", "L"), ("de", "XXXL"), ("ro", "XXXL")] {
            let app = configuredApp()
            app.launchArguments += [
                "-apex.ui-test-language", language,
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size,
            ]
            app.launch()
            let nutrition = app.buttons["portal.nutrition"]
            XCTAssertTrue(nutrition.waitForExistence(timeout: 8), language)
            // The tiles are one element each for this test; testAHomeTileKeepsEveryWordOfItsTitleWhole measures their words.
            XCTAssertTrue(scrollUntilVisible(app.buttons["portal.custom"], in: app), "\(language) \(size)")
            capture("home-tiles-\(language)-\(size)")
            XCTAssertTrue(scrollUpUntilVisible(nutrition, in: app), language)
            tapClearOfDock(nutrition)
            let card = app.otherElements["nutrition-glance-card"]
            XCTAssertTrue(card.waitForExistence(timeout: 5), language)
            for word in words[language]! {
                let text = card.staticTexts[word].firstMatch
                XCTAssertTrue(text.exists, "\(language) \(size): \(word)")
                // One line of these fonts is far wider than high; a word on two lines is not.
                XCTAssertGreaterThan(
                    text.frame.width, text.frame.height * 0.3 * CGFloat(word.count), "\(language) \(size): \(word) is broken"
                )
                XCTAssertGreaterThanOrEqual(text.frame.minX, card.frame.minX, "\(language) \(size): \(word)")
                XCTAssertLessThanOrEqual(text.frame.maxX, card.frame.maxX, "\(language) \(size): \(word)")
            }
            capture("food-card-\(language)-\(size)")
        }
    }

    func testTheFirstSheetsKeepTheirWordsAndButtonsAtTheLargestText() {
        let app = configuredApp()
        app.launchArguments += [
            "-apex.ui-test-language", "de",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        func check(_ element: XCUIElement, _ name: String) {
            XCTAssertTrue(scrollUntilVisible(element, in: app), name)
            XCTAssertTrue(becomes(element, "hittable == true"), name)
            XCTAssertGreaterThanOrEqual(element.frame.minX, app.frame.minX, name)
            XCTAssertLessThanOrEqual(element.frame.maxX, app.frame.maxX, name)
        }
        app.launch()
        let nutrition = app.buttons["portal.nutrition"]
        // The tile starts below the first page and is only there once it is scrolled to.
        XCTAssertTrue(app.buttons["portal.settings"].waitForExistence(timeout: 8))
        check(nutrition, "Food")
        tapClearOfDock(nutrition)
        let breakfast = app.buttons["meal-dayline-breakfast"]
        check(breakfast, "Breakfast")
        let lunch = app.buttons["meal-dayline-lunch"]
        XCTAssertTrue(lunch.exists)
        // Breakfast is logged at the moment of the test, so after 13:00 it stands below lunch.
        XCTAssertFalse(lunch.frame.intersects(breakfast.frame), "meals of the day cover each other")
        capture("largest-day")
        tapClearOfDock(breakfast)
        let picker = app.buttons["meal-food-picker-open"]
        XCTAssertTrue(picker.waitForExistence(timeout: 4))
        capture("largest-composer")
        check(picker, "food picker")
        // The page shows through in the strip below the save bar, and a tap there opens nothing.
        scrollAboveKeyboard(picker, in: app)
        tapClearOfDock(picker)
        let search = app.textFields["food-memory-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("strawberries")
        let food = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "food-row-")).firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 4))
        food.tap()

        let quantity = app.textFields["food-amount-quantity"]
        XCTAssertTrue(quantity.waitForExistence(timeout: 4))
        capture("largest-food-amount")
        // The longest word of the tiles, "Kohlenhydrate", needs more than half of a narrow phone.
        let carbs = app.descendants(matching: .any)["food-amount-macro-carbs-value"].firstMatch
        XCTAssertTrue(scrollUntilVisible(carbs, in: app, attempts: 8))
        XCTAssertGreaterThan(carbs.frame.width, 231)
        for name in ["food-amount-unit", "food-amount-confirm"] { check(app.buttons[name], name) }
        XCTAssertGreaterThan(app.buttons["food-amount-unit"].frame.width, app.frame.width * 0.6)
        app.buttons["food-amount-confirm"].tap()
        // The search stays open for the next food.
        XCTAssertTrue(quantity.waitForNonExistence(timeout: 4))
        app.navigationBars.buttons["Fertig"].firstMatch.tap()

        let remove = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "meal-item-delete-")).firstMatch
        let unit = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "meal-item-unit-")
        ).firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        check(remove, "remove a food")
        check(unit, "unit of a food")
        capture("largest-composer-food")
        app.terminate()

        app.launch()
        let simple = app.buttons["EINFACH"]
        XCTAssertTrue(simple.waitForExistence(timeout: 8))
        tapClearOfDock(simple)
        let alert = app.alerts["FITR MAX"]
        if alert.waitForExistence(timeout: 2) { alert.buttons.firstMatch.tap() }
        let summary = app.buttons["morning-check-summary"]
        check(summary, "morning check")
        summary.tap()
        for name in ["morning-sleep-score", "morning-weight"] { check(app.textFields[name], name) }
        capture("largest-morning-check")
        check(app.buttons["morning-save"], "save the morning check")
        let quickLog = app.buttons["simple-quick-log"]
        check(quickLog, "quick log")
        tapClearOfDock(quickLog)
        XCTAssertTrue(app.descendants(matching: .any)["manual-workout-date"].firstMatch.waitForExistence(timeout: 5))
        capture("largest-quick-log")
    }

    /// The plan builder of Training with its cards in one column and Continue above Back.
    func testThePlanBuilderKeepsItsWordsAndButtonsAtTheLargestText() {
        let app = configuredApp()
        app.launchArguments += [
            "-apex-ui-test-incomplete-plan", "-apex.ui-test-language", "de",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        let phases = app.buttons["portal.fitness-plan"]
        XCTAssertTrue(scrollUntilVisible(phases, in: app))
        tapClearOfDock(phases)
        let transition = app.buttons["portal.transition"]
        XCTAssertTrue(transition.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(transition, in: app))
        tapClearOfDock(transition)
        let open = app.buttons["induction-open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(open, in: app))
        tapClearOfDock(open)

        let next = app.buttons["induction-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 4))
        // One card of every step. In two or three columns each of them is narrower than half the phone.
        for (step, card) in [
            "induction-return-goal-muscle", "induction-return-sessions-3", "induction-return-equipment-resistance_bands",
            "induction-return-duration-12", "induction-return-pain-ankle",
        ].enumerated() {
            let choice = app.buttons[card]
            // A card below the visible part is not there before it is scrolled to.
            XCTAssertTrue(app.staticTexts["Schritt \(step + 1) von 5"].waitForExistence(timeout: 4), card)
            capture("largest-builder-\(card)")
            XCTAssertTrue(scrollUntilVisible(choice, in: app), card)
            XCTAssertGreaterThan(choice.frame.width, app.frame.width * 0.7, card)
            guard next.exists else { continue }
            XCTAssertTrue(becomes(next, "hittable == true"), card)
            let back = app.buttons["Zurück"]
            if back.exists { XCTAssertGreaterThanOrEqual(back.frame.minY, next.frame.maxY, card) }
            next.tap()
        }
        let install = app.buttons["induction-install"]
        XCTAssertTrue(becomes(install, "hittable == true"))
        XCTAssertLessThanOrEqual(install.frame.maxY, app.frame.maxY)
        capture("largest-builder-install")
    }

    /// The keyboard follows the phone and the field follows the app: the half was lost when their decimal signs differ.
    func testAMealAmountKeepsItsHalfInAnyDigitsAndWithAnyDecimalSign() {
        let app = configuredApp()
        app.launch()
        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()
        let breakfast = app.staticTexts["meal-dayline-title-breakfast"]
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        tapClearOfDock(breakfast)
        XCTAssertTrue(app.staticTexts["Build this meal"].waitForExistence(timeout: 3))

        let amounts = app.textFields.matching(NSPredicate(format: "label == 'Amount' OR placeholderValue == 'Amount'"))
        XCTAssertTrue(scrollUntilVisible(amounts.element(boundBy: 1), in: app))
        let oats = amounts.element(boundBy: 0), milk = amounts.element(boundBy: 1)
        XCTAssertEqual(oats.value as? String, "60")
        for (typed, shown) in [("٤٢٫٥", "42.5"), ("7,5", "7.5")] {
            scrollAboveKeyboard(oats, in: app)
            retype(oats, typed)
            scrollAboveKeyboard(milk, in: app)
            milk.tap()
            XCTAssertEqual(oats.value as? String, shown, typed)
        }
        capture("meal-amount-keeps-its-half")
    }

    /// Replaces a short number: the caret goes behind it first.
    private func retype(_ field: XCUIElement, _ text: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        XCTAssertTrue(becomes(field, "hasKeyboardFocus == true"))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + text)
    }

    func testFoodAmountDecimalPadHasDoneAndCanAddFood() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()
        let breakfast = app.staticTexts["meal-dayline-title-breakfast"]
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        /* Target the actual breakfast row title. The timeline container also
           exposes a combined button label, but its frame spans the full card
           and can land on another row after the scroll settles. */
        tapClearOfDock(breakfast)
        XCTAssertTrue(app.staticTexts["Build this meal"].waitForExistence(timeout: 3))

        let picker = app.buttons["meal-food-picker-open"]
        XCTAssertTrue(scrollUntilVisible(picker, in: app))
        capture("meal-search-field")
        picker.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5)).tap()
        let search = app.textFields["food-memory-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Food Memory"].buttons["Search"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        search.typeText("strawberries")
        capture("meal-search-typing")
        let food = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "food-row-")
        ).firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 3))
        food.tap()

        let amountHeading = app.staticTexts["CONFIGURE AMOUNT"]
        XCTAssertTrue(amountHeading.waitForExistence(timeout: 2))
        XCTAssertGreaterThanOrEqual(amountHeading.frame.minX, app.frame.minX + 16)
        XCTAssertLessThanOrEqual(amountHeading.frame.maxX, app.frame.maxX - 16)

        let nutrientInfo = app.buttons["food-nutrient-info"]
        XCTAssertTrue(nutrientInfo.waitForExistence(timeout: 2))
        XCTAssertGreaterThanOrEqual(nutrientInfo.frame.width, 43.9)
        XCTAssertGreaterThanOrEqual(nutrientInfo.frame.height, 43.9)
        nutrientInfo.tap()
        let nutrientDetail = app.navigationBars["Detailed nutrition"]
        XCTAssertTrue(nutrientDetail.waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Nutrition facts"].waitForExistence(timeout: 2))
        let totalFat = app.staticTexts["Total fat"]
        let saturatedFat = app.staticTexts["Saturated fat"]
        let totalCarbs = app.staticTexts["Total carbs"]
        let fibre = app.staticTexts["Dietary fibre"]
        let vitamins = app.staticTexts["Vitamins"]
        let vitaminC = app.staticTexts["Vitamin C"]
        let minerals = app.staticTexts["Minerals"]
        let iron = app.staticTexts["Iron"]
        XCTAssertTrue(scrollUntilVisible(totalFat, in: app, attempts: 6))
        XCTAssertTrue(scrollUntilVisible(saturatedFat, in: app, attempts: 6))
        XCTAssertGreaterThan(saturatedFat.frame.minX, totalFat.frame.minX + 12)
        XCTAssertTrue(scrollUntilVisible(totalCarbs, in: app, attempts: 6))
        XCTAssertTrue(scrollUntilVisible(fibre, in: app, attempts: 6))
        XCTAssertGreaterThan(fibre.frame.minX, totalCarbs.frame.minX + 12)
        /* The detailed table is intentionally long. Full settled swipes prove
           the lower sections without turning this one regression into a
           five-minute crawl of tiny accessibility drags. */
        XCTAssertTrue(scrollUntilReachableSettled(vitamins, in: app, attempts: 6))
        XCTAssertTrue(scrollUntilReachableSettled(vitaminC, in: app, attempts: 4))
        XCTAssertTrue(scrollUntilReachableSettled(minerals, in: app, attempts: 4))
        XCTAssertTrue(scrollUntilReachableSettled(iron, in: app, attempts: 4))
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Original source value")
        ).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Reference:")
        ).firstMatch.exists)
        capture("food-nutrient-detail")
        nutrientDetail.buttons["Done"].tap()
        XCTAssertTrue(nutrientDetail.waitForNonExistence(timeout: 3))

        let quantity = app.textFields["food-amount-quantity"]
        XCTAssertTrue(quantity.waitForExistence(timeout: 2))
        quantity.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2))
        quantity.typeText("7")
        XCTAssertEqual(search.value as? String, "strawberries", "typing an amount must not remain bound to Food Memory search")
        XCTAssertTrue(
            String(describing: quantity.value).contains("7"),
            "the amount field must own keyboard input after the configurator opens"
        )
        XCTAssertTrue(app.buttons["food-amount-keyboard-done"].waitForExistence(timeout: 2))
        capture("food-amount-keyboard-done")
        app.buttons["food-amount-keyboard-done"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))

        let confirm = app.buttons["food-amount-confirm"]
        XCTAssertTrue(becomes(confirm, "hittable == true"))
        XCTAssertGreaterThanOrEqual(confirm.frame.minX, app.frame.minX + 16)
        XCTAssertLessThanOrEqual(confirm.frame.maxX, app.frame.maxX - 16)
        confirm.tap()
        XCTAssertTrue(app.descendants(matching: .any)["food-amount-quantity"].waitForNonExistence(timeout: 3))
    }

    func testNutrientPatternsBoardDisclosesCoverageWithoutDiagnosing() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 4))
        app.buttons["portal.nutrition"].tap()

        let title = app.staticTexts["Nutrient patterns"]
        XCTAssertTrue(scrollUntilVisible(title, in: app, attempts: 48))
        XCTAssertTrue(isReachable(title))

        let period = app.segmentedControls.firstMatch
        XCTAssertTrue(period.exists)
        XCTAssertTrue(period.buttons["Day"].exists)
        XCTAssertTrue(period.buttons["7 days"].exists)
        XCTAssertTrue(period.buttons["Month"].exists)
        XCTAssertTrue(scrollUntilVisible(period, in: app, attempts: 8))
        tapClearOfDock(period.buttons["Month"])
        // The month runs from its first day to today.
        let days = Calendar(identifier: .gregorian).component(.day, from: .now)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label ENDSWITH %@", "/\(days)")
        ).firstMatch.waitForExistence(timeout: 4), "Month counts the days of this month")

        let observedDays = app.staticTexts.matching(
            NSPredicate(format: "label ==[c] %@", "Observed days")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(observedDays, in: app, attempts: 16))
        XCTAssertTrue(isReachable(observedDays))
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label ==[c] %@", "Evidence coverage")
        ).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label ==[c] %@", "Detailed foods")
        ).firstMatch.exists)
        XCTAssertTrue(
            app.staticTexts["No detailed pattern yet"].exists
                || app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "average")).count > 0
        )
        capture("nutrient-patterns-month")
    }

    func testV85MorningCardOpensItsOwnGuidedFiveSetWorkout() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-bespoke-v85")
        app.launch()
        XCTAssertTrue(expandFitnessPlan(in: app))
        let main = app.buttons["portal.main"]
        XCTAssertTrue(scrollUntilVisible(main, in: app, attempts: 5))
        tapClearOfDock(main)
        let today = app.buttons["training-today-open"]
        XCTAssertTrue(scrollUntilVisible(today, in: app, attempts: 8))
        XCTAssertTrue(app.staticTexts["AM · Morning circle"].firstMatch.exists)
        capture("v85-morning-and-official-cards")
        tapClearOfDock(today)
        // Open today presents the calendar preview, whose guided action starts
        // this selected morning session directly (not the programme-day page).
        XCTAssertTrue(app.navigationBars["Calendar"].waitForExistence(timeout: 5))
        app.swipeUp()
        let start = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "day-sheet-start", "Follow along"
        )).firstMatch
        XCTAssertTrue(scrollUntilVisible(start, in: app, attempts: 24))
        capture("v85-morning-prescription")
        tapClearOfDock(start)
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-warmup"].waitForExistence(timeout: 6))
        app.buttons["workout-skip-warmup"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["workout-pause-set"].exists)
        capture("v85-morning-live-follow-along")
    }

    func testWorkoutPlayerGuidesAndRecordsActualSet() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        XCTAssertTrue(app.buttons["portal.transition"].waitForExistence(timeout: 4))
        app.buttons["portal.transition"].tap()

        /* The day card, not the today hero, which repeats the same title. */
        let trainingDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(trainingDay, in: app))
        /* A card in the middle of the list is nowhere near the dock, so let
           XCUITest scroll it in and hit its centre. */
        trainingDay.tap()

        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), "the day view should have pushed")
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-warmup"].waitForExistence(timeout: 10))
        capture("workout-warmup")
        app.buttons["workout-skip-warmup"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Push-ups"].exists)
        capture("guided-push-up-artwork")
        /* Reps count themselves now (tempo cadence). The athlete only
           pauses, finishes, or skips. */
        XCTAssertTrue(app.buttons["workout-pause-set"].exists)
        XCTAssertFalse(app.buttons["workout-count-rep"].exists)
        app.buttons["workout-end-set"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-rest"].waitForExistence(timeout: 2))
        capture("guided-water-break-artwork")
        let next = app.buttons["workout-skip-rest"]
        let finished = app.buttons["workout-already-finished"]
        let reps = app.textFields["exercise-fact-reps"]
        // On a slow Mac the app has counted a rep before Done. Without it the set is open, as after a quick Done.
        if next.isEnabled {
            XCTAssertTrue(scrollUntilVisible(reps, in: app))
            retype(reps, "")
            dragKeyboardAway(in: app)
        }
        XCTAssertTrue(next.exists && finished.isHittable)
        XCTAssertTrue(app.frame.contains(next.frame))
        XCTAssertFalse(next.frame.intersects(finished.frame))
        let hint = app.staticTexts["Complete the required facts or mark this set skipped."]
        XCTAssertFalse(hint.exists)
        let help = app.buttons["workout-set-help"]
        XCTAssertTrue(scrollUntilVisible(help, in: app))
        XCTAssertFalse(next.isEnabled)
        capture("rest-controls-with-help-icon")
        help.tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 3))
        capture("rest-controls-help-open")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
        XCTAssertTrue(hint.waitForNonExistence(timeout: 3))
        XCTAssertFalse(next.isEnabled)
        let rir = app.textFields["exercise-fact-rir"]
        let zero = app.buttons["exercise-fact-rir-option-0"]
        XCTAssertFalse(zero.exists)
        XCTAssertTrue(scrollUntilVisible(rir, in: app))
        let load = app.textFields["exercise-fact-signed-load"]
        let loadTip = app.descendants(matching: .any)["exercise-load-tip"].firstMatch
        XCTAssertFalse(loadTip.exists)
        load.tap()
        XCTAssertTrue(loadTip.waitForExistence(timeout: 3))
        capture("guided-weight-tip")
        rir.tap()
        XCTAssertTrue(loadTip.waitForNonExistence(timeout: 3))
        load.tap()
        XCTAssertFalse(loadTip.waitForExistence(timeout: 1))
        rir.tap()
        XCTAssertTrue(zero.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        XCTAssertNotEqual(rir.value as? String, "0")
        capture("guided-rir-popup")
        rir.typeText("8")
        XCTAssertEqual(rir.value as? String, "8")
        rir.typeText(XCUIKeyboardKey.delete.rawValue + "10")
        XCTAssertEqual(rir.value as? String, "10")
        capture("guided-rir-ten")
        app.buttons["exercise-fact-rir-option-5"].tap()
        XCTAssertTrue(zero.waitForNonExistence(timeout: 3))
        XCTAssertEqual(rir.value as? String, "5")
        rir.tap()
        XCTAssertTrue(zero.waitForExistence(timeout: 3))
        zero.tap()
        XCTAssertTrue(zero.waitForNonExistence(timeout: 3))
        XCTAssertEqual(rir.value as? String, "0")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        capture("guided-rir-closed")
        XCTAssertTrue(reps.waitForExistence(timeout: 2))
        reps.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        reps.typeText("8")
        let extend = app.buttons["workout-extend-rest"]
        XCTAssertTrue(extend.isHittable)
        XCTAssertLessThan(next.frame.minY - reps.frame.maxY, 145)
        XCTAssertTrue(next.isHittable)
        capture("workout-rest")
        XCTAssertTrue(app.buttons["workout-skip-rest"].isEnabled)
        app.buttons["workout-skip-rest"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 2))
    }

    func testUnilateralPlayerRestBeginsAfterBothSides() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-unilateral", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        XCTAssertTrue(app.buttons["portal.transition"].waitForExistence(timeout: 4))
        app.buttons["portal.transition"].tap()
        let trainingDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(trainingDay, in: app))
        trainingDay.tap()
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-warmup"].waitForExistence(timeout: 10))
        app.buttons["workout-skip-warmup"].tap()
        // Two reps last seven seconds. Paused, the side does not end by itself while a slow Mac reads it.
        // Only the active set has this button, and it is found faster than the card.
        let pause = app.buttons["workout-pause-set"]
        XCTAssertTrue(pause.waitForExistence(timeout: 2))
        pause.tap()
        XCTAssertEqual(app.staticTexts["workout-current-side"].label, "Left side")
        app.buttons["workout-end-set"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-side-switch"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.descendants(matching: .any)["workout-phase-rest"].exists)
        tapOnceSettled(app.buttons["workout-continue-right-side"])
        XCTAssertTrue(pause.waitForExistence(timeout: 2))
        pause.tap()
        XCTAssertEqual(app.staticTexts["workout-current-side"].label, "Right side")
        app.buttons["workout-end-set"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-rest"].waitForExistence(timeout: 2))
        let countdown = app.staticTexts["workout-rest-countdown"]
        XCTAssertTrue(countdown.waitForExistence(timeout: 2))
        XCTAssertTrue(
            (91...120).contains(Int(countdown.label) ?? 0),
            "Both sides must be followed by the prescribed 120-second rest, allowing the seconds a slow Mac needs to read it."
        )
        capture("unilateral-full-rest-after-both-sides")
        let next = app.buttons["workout-skip-rest"]
        let label = app.staticTexts["workout-rest-next"]
        let extend = app.buttons["workout-extend-rest"]
        let finished = app.buttons["workout-already-finished"]
        XCTAssertTrue(next.exists && finished.isHittable)
        XCTAssertTrue(label.exists)
        XCTAssertGreaterThan(next.frame.minY, label.frame.maxY)
        XCTAssertLessThan(next.frame.minY - label.frame.maxY, 52)
        XCTAssertEqual(extend.frame.midY, next.frame.midY, accuracy: 2)
        XCTAssertGreaterThan(finished.frame.midX, app.frame.midX)
        XCTAssertFalse(next.frame.intersects(finished.frame))
        let loadTip = app.descendants(matching: .any)["exercise-load-tip"].firstMatch
        XCTAssertFalse(loadTip.exists)
        app.textFields["exercise-fact-signed-load"].tap()
        XCTAssertTrue(loadTip.waitForExistence(timeout: 3))
        capture("paired-dumbbell-tip")
        XCTAssertTrue(loadTip.label.contains("one dumbbell"), loadTip.label)
        app.textFields["exercise-fact-reps"].tap()
        XCTAssertTrue(loadTip.waitForNonExistence(timeout: 3))
        app.textFields["exercise-fact-signed-load"].tap()
        XCTAssertFalse(loadTip.waitForExistence(timeout: 1))
        // Leave the isolated session unfinished; this check must not save a workout.
    }

    func testLungeSwapsLegsEveryRepUntilSwitchedBackToOneLegAtATime() throws {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-unilateral", "-fitr-ui-test-lunge"]
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        XCTAssertTrue(app.buttons["portal.transition"].waitForExistence(timeout: 4))
        app.buttons["portal.transition"].tap()
        let trainingDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(trainingDay, in: app))
        trainingDay.tap()
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-warmup"].waitForExistence(timeout: 10))
        app.buttons["workout-skip-warmup"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 2))

        // Two reps a side: left 1, right 1, left 2, right 2 in one run, then the full rest.
        // Paused while it is read: the legs swap every 3.4 seconds, so a slow Mac may stop on either one.
        let pause = app.buttons["workout-pause-set"]
        pause.tap()
        let order = app.switches["workout-leg-order"]
        XCTAssertTrue(order.waitForExistence(timeout: 2))
        XCTAssertEqual(order.value as? String, "1", "Lunges alternate unless the trainee says otherwise.")
        let side = app.staticTexts["workout-current-side"]
        let other = try XCTUnwrap(["Left side": "Right side", "Right side": "Left side"][side.label])
        pause.tap()
        let otherLeg = expectation(for: NSPredicate(format: "label == %@", other), evaluatedWith: side)
        wait(for: [otherLeg], timeout: 8)
        capture("lunge-alternating-right-leg")
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-rest"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.descendants(matching: .any)["workout-phase-side-switch"].exists)

        // Switched off, the next set is one leg, the switch pause, then the other leg.
        tapOnceSettled(app.buttons["workout-skip-rest"])
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 2))
        order.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        pause.tap()
        XCTAssertEqual(order.value as? String, "0")
        XCTAssertEqual(side.label, "Left side")
        capture("lunge-one-leg-at-a-time")
        app.buttons["workout-end-set"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-side-switch"].waitForExistence(timeout: 2))
        // Leave the isolated session unfinished; this check must not save a workout.
    }

    private func openGuidedSet(_ app: XCUIApplication) {
        XCTAssertTrue(expandFitnessPlan(in: app))
        XCTAssertTrue(app.buttons["portal.transition"].waitForExistence(timeout: 4))
        app.buttons["portal.transition"].tap()
        let trainingDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(trainingDay, in: app))
        trainingDay.tap()
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-warmup"].waitForExistence(timeout: 10))
        app.buttons["workout-skip-warmup"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 2))
    }

    func testAHoldEndedEarlyKeepsTheSecondsItLasted() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-hold")
        app.launch()
        openGuidedSet(app)

        // The ring counts down from 60. A starved app counts slower than the wall clock.
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "5[0-6]|[1-4][0-9]")
        ).firstMatch.waitForExistence(timeout: 20))
        app.buttons["workout-end-set"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-rest"].waitForExistence(timeout: 3))
        let held = app.textFields["exercise-fact-duration-seconds"]
        XCTAssertTrue(held.waitForExistence(timeout: 2))
        XCTAssertGreaterThanOrEqual(Int(held.value as? String ?? "") ?? 0, 3, "A plank stopped early still lasted its seconds.")
        XCTAssertTrue(app.buttons["workout-skip-rest"].isEnabled)
        capture("hold-ended-early")
    }

    func testRedoingASetWhileTypingItsNumbersKeepsTheAppRunning() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-hold")
        app.launch()
        openGuidedSet(app)

        tapOnceSettled(app.buttons["workout-end-set"])
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-rest"].waitForExistence(timeout: 3))
        let held = app.textFields["exercise-fact-duration-seconds"]
        XCTAssertTrue(held.waitForExistence(timeout: 2))
        held.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2), "A single tap after ending a hold opens the keyboard")
        held.typeText("9")
        XCTAssertTrue((held.value as? String ?? "").contains("9"))
        // With the keyboard still up, go back to the set just recorded.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Plank,")).firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Puts the number pad away the way a thumb does: drags the page down into it.
    private func dragKeyboardAway(in app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
    }

    func testNumbersTypedForAMissedSetSaveWithTheWorkoutAndTheClockStops() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-completion-repair")
        app.launch()
        XCTAssertTrue(expandFitnessPlan(in: app))
        app.buttons["portal.transition"].tap()
        let trainingDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(trainingDay, in: app))
        trainingDay.tap()
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-complete"].waitForExistence(timeout: 8))

        // The workout is over, so its clock shows the duration that will be saved.
        let clock = app.staticTexts["guided-elapsed-time"]
        XCTAssertTrue(clock.waitForExistence(timeout: 2))
        let shown = clock.label
        sleep(3)
        XCTAssertEqual(clock.label, shown, "The clock keeps running after the last set.")

        let save = app.buttons["workout-save"]
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        tapClearOfDock(save)
        let reps = app.textFields["exercise-fact-reps"].firstMatch
        XCTAssertTrue(reps.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(reps, in: app))
        reps.tap()
        reps.typeText("9")
        dragKeyboardAway(in: app)
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        capture("missed-set-typed")
        tapClearOfDock(save)
        XCTAssertTrue(
            app.buttons["workout-receipt-done"].waitForExistence(timeout: 8),
            "Numbers typed for the missed set must save with the big Save button."
        )
    }

    func testSundayRecoveryAgreesAcrossSimpleAndAlternatePhasePreview() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-june-sunday")
        app.launch()
        XCTAssertTrue(app.buttons["SIMPLE"].waitForExistence(timeout: 8))
        app.buttons["SIMPLE"].tap()
        let training = app.buttons["simple-training-metric"]
        XCTAssertTrue(scrollUntilVisible(training, in: app))
        training.tap()
        XCTAssertTrue(app.staticTexts["Rest · Full recovery"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Walking"].exists)
        XCTAssertFalse(app.buttons["start-full"].exists)
        XCTAssertFalse(app.buttons["start-light"].exists)
        capture("sunday-simple-optional-walk")
        app.buttons["Close"].firstMatch.tap()
        for _ in 0..<8 where !app.buttons["ADVANCED"].isHittable { app.swipeDown() }
        app.buttons["ADVANCED"].tap()
        XCTAssertTrue(expandFitnessPlan(in: app))
        let alternate = app.buttons["portal.transition"]
        XCTAssertTrue(scrollUntilVisible(alternate, in: app))
        tapClearOfDock(alternate)
        let current = app.staticTexts["training-today-title"]
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        XCTAssertEqual(current.label, "Rest · Full recovery")
        XCTAssertFalse(app.descendants(matching: .any)["training-session-mode"].exists)
        capture("sunday-advanced-active-day")
        let sunday = app.buttons["training-day-7"]
        XCTAssertTrue(scrollUntilVisible(sunday, in: app))
        XCTAssertTrue(sunday.label.contains("Pull B · Heavy Pull 2"))
        XCTAssertFalse(sunday.label.contains("TODAY"))
    }

    func testRecoveredWarmupWalkSavesObservedMinutesWithoutSets() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-warmup-walk")
        app.launch()
        XCTAssertTrue(expandFitnessPlan(in: app))
        app.buttons["portal.transition"].tap()
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")).firstMatch
        XCTAssertTrue(scrollUntilVisible(day, in: app))
        day.tap()
        let walk = app.buttons["workout-start-walk"]
        XCTAssertTrue(scrollUntilVisible(walk, in: app))
        tapClearOfDock(walk)
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-complete"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Walking · 02:00"].exists)
        let save = app.buttons["workout-save"]
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        tapClearOfDock(save)
        XCTAssertTrue(app.buttons["workout-receipt-done"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["workout-warmup-duration"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    private func openGuidedExample(_ example: String) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-" + example)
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
        capture(example + "-preview")
        tapClearOfDock(start)
        XCTAssertTrue(app.buttons["workout-skip-warmup"].waitForExistence(timeout: 8))
        app.buttons["workout-skip-warmup"].tap()
        return app
    }

    /// The second of the two ways to train, on the day's page and in the calendar alike.
    private func trackedButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["workout-start-session", "day-sheet-start"]))
            .element(boundBy: 1)
    }

    private func openTrackedForm(_ app: XCUIApplication) {
        let start = trackedButton(in: app)
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        if start.frame.maxY > app.frame.height * 0.8 { app.swipeUp() }
        tapClearOfDock(start)
        XCTAssertTrue(app.textFields["exercise-fact-reps"].firstMatch.waitForExistence(timeout: 6))
    }

    private func openTrackedDay(_ app: XCUIApplication) {
        openFirstTrainingDay(app)
        openTrackedForm(app)
    }

    private func openFirstTrainingDay(_ app: XCUIApplication) {
        openPlan("portal.transition", in: app)
        let day = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")).firstMatch
        XCTAssertTrue(scrollUntilVisible(day, in: app))
        tapClearOfDock(day)
    }

    /// Not `expandFitnessPlan`, which reads the toggle's English value.
    private func openPlan(_ identifier: String, in app: XCUIApplication) {
        let toggle = app.buttons["portal.fitness-plan"], plan = app.buttons[identifier]
        XCTAssertTrue(scrollUntilVisible(toggle, in: app))
        if !plan.exists { tapClearOfDock(toggle) }
        XCTAssertTrue(plan.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(plan, in: app))
        tapClearOfDock(plan)
    }

    /// Scrolls in the part of the form the keyboard leaves free.
    private func scrollAboveKeyboard(_ field: XCUIElement, in app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<40 {
            let bottom = keyboard.exists ? keyboard.frame.minY : app.frame.height * 0.85
            if field.exists, field.isHittable, field.frame.minY > 130, field.frame.maxY < bottom - 10 { return }
            // In the margin of the page: a drag that starts on the cursor of a field moves the cursor.
            func edge(_ y: CGFloat) -> XCUICoordinate {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: y * bottom / app.frame.height))
            }
            // The lowest part belongs to the bar with the save button, which does not scroll.
            edge(0.7).press(forDuration: 0.05, thenDragTo: edge(0.45), withVelocity: 300, thenHoldForDuration: 0.2)
        }
        XCTFail("\(field) stays out of reach")
    }

    /// The line of a set that is not the open one, "1-2" for the second set of the first exercise.
    private func setLine(_ position: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["tracked-set-\(position)"]
    }

    /// Confirms the open set with the numbers on the screen, and waits until the next one is open.
    private func tapDone(in app: XCUIApplication) {
        let done = app.buttons["tracked-set-done"], before = done.label
        XCTAssertTrue(done.isEnabled, before)
        done.tap()
        _ = done.waitForNonExistence(timeout: 0.1) || becomes(done, "label != %@", before)
    }

    /// One number for each of the next sets, typed over the suggestion and confirmed.
    private func typeReps(_ values: [String], in app: XCUIApplication) {
        for value in values {
            let field = app.textFields["exercise-fact-reps"]
            XCTAssertTrue(field.waitForExistence(timeout: 3))
            field.tap()
            XCTAssertTrue(becomes(field, "hasKeyboardFocus == true"))
            app.typeText(value)
            XCTAssertEqual(field.value as? String, value, "What is typed replaces the suggestion.")
            tapDone(in: app)
        }
    }

    func testTrackedWorkoutAsksBeforeLeavingAndKeepsTheSetsUntilTheyAreDeleted() {
        let app = configuredApp()
        app.launch()
        openTrackedDay(app)
        let exit = app.navigationBars["Tracked"].buttons["Exit"]
        let leave = app.buttons["Leave workout"]
        // Nothing typed: Exit closes at once.
        exit.tap()
        XCTAssertTrue(exit.waitForNonExistence(timeout: 4))
        XCTAssertFalse(leave.exists)

        openTrackedForm(app)
        typeReps(["13", "11", "10"], in: app)
        exit.tap()
        XCTAssertTrue(leave.waitForExistence(timeout: 4), "Three typed sets must not vanish with one tap.")
        XCTAssertTrue(app.staticTexts["Your progress is saved on this device."].exists)
        capture("tracked-exit-question")
        leave.tap()

        openTrackedForm(app)
        capture("tracked-restored")
        for (index, value) in ["13", "11", "10"].enumerated() {
            let line = setLine("1-\(index + 1)", in: app)
            XCTAssertTrue(line.label.contains("\(value) reps"), "Leaving and coming back brings \(value): \(line.label)")
            XCTAssertEqual(line.value as? String, "Done")
        }
        exit.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 4))
        app.buttons["Delete"].tap()

        openTrackedForm(app)
        XCTAssertFalse(setLine("1-1", in: app).exists, "Delete starts again at the first set.")
        XCTAssertEqual(setLine("1-2", in: app).value as? String, "Not completed")
    }

    private func openLastTimeWorkout(_ arguments: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-last-time"] + arguments
        app.launch()
        openTrackedDay(app)
        return app
    }

    /// Five exercises of three sets, exactly as last time: 15 times Done and one Finish, no keyboard.
    func testATrackedWorkoutLikeLastTimeTakesOneTapASet() {
        let app = openLastTimeWorkout()
        let done = app.buttons["tracked-set-done"], finish = app.buttons["tracked-workout-finish"]
        XCTAssertEqual(app.staticTexts["tracked-set-last-time"].label, "Last time 60 kg × 10")
        XCTAssertEqual(app.textFields["exercise-fact-signed-load"].value as? String, "60")
        XCTAssertEqual(app.textFields["exercise-fact-reps"].value as? String, "10")
        XCTAssertEqual(done.label, "Done, Barbell Bench Press, set 1, 60 kg × 10")
        XCTAssertEqual(setLine("1-2", in: app).value as? String, "Not completed", "A suggestion is not a done set.")
        capture("tracked-first-set")
        var taps = 0
        while done.exists, taps < 20 {
            if taps == 4 { capture("tracked-second-exercise") }
            if taps == 13 {
                capture("tracked-plank")
                XCTAssertEqual(app.textFields["exercise-fact-duration-seconds"].value as? String, "45")
            }
            tapDone(in: app)
            taps += 1
            XCTAssertFalse(app.keyboards.firstMatch.exists)
        }
        XCTAssertEqual(taps, 15)
        capture("tracked-all-done")
        XCTAssertTrue(becomes(finish, "hittable == true"))
        finish.tap()
        XCTAssertTrue(app.buttons["workout-receipt-done"].waitForExistence(timeout: 8))
        capture("tracked-receipt")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testAChangedWeightGoesOnAndOpenSetsAreAskedAboutOnce() {
        let app = openLastTimeWorkout()
        let load = app.textFields["exercise-fact-signed-load"]
        app.buttons["exercise-fact-signed-load-plus"].tap()
        XCTAssertEqual(load.value as? String, "62.5")
        XCTAssertTrue(setLine("1-3", in: app).label.contains("62.5 kg × 8"), setLine("1-3", in: app).label)
        app.buttons["exercise-fact-reps-minus"].tap()
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        tapDone(in: app)
        XCTAssertTrue(setLine("1-1", in: app).label.contains("62.5 kg × 9"), setLine("1-1", in: app).label)
        XCTAssertEqual(load.value as? String, "62.5")

        // Typed, and confirmed before the keyboard is gone.
        load.tap()
        app.typeText("65")
        app.buttons["tracked-set-done"].tap()
        XCTAssertTrue(becomes(setLine("1-2", in: app), "label CONTAINS %@", "65 kg × 9"), setLine("1-2", in: app).label)
        XCTAssertTrue(becomes(load, "value == %@", "65"))
        XCTAssertTrue(setLine("1-1", in: app).label.contains("62.5 kg × 9"), "A confirmed set never changes by itself.")
        capture("tracked-changed-weight")
        app.buttons["tracked-set-skip"].tap()
        XCTAssertTrue(becomes(setLine("1-3", in: app), "value == %@", "Skipped"))

        let finish = app.buttons["tracked-workout-finish"]
        // Above the bar with Done, which stays where it is.
        for _ in 0..<8 where finish.frame.maxY > app.buttons["tracked-set-done"].frame.minY - 30 { app.swipeUp() }
        tapClearOfDock(finish)
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 4))
        XCTAssertEqual(question.label, "12 sets are still open. Save them as skipped?")
        capture("tracked-open-sets-question")
        question.buttons["Keep training"].tap()
        XCTAssertTrue(app.buttons["tracked-set-done"].waitForExistence(timeout: 4))
        tapClearOfDock(finish)
        XCTAssertTrue(question.waitForExistence(timeout: 4))
        question.buttons["Save as skipped"].tap()
        XCTAssertTrue(app.buttons["workout-receipt-done"].waitForExistence(timeout: 8))
        capture("tracked-receipt-with-skipped-sets")
    }

    /// The open set and its buttons at the largest text: every part reachable, nothing beside the screen.
    func testTheTrackedFormWorksAtTheLargestText() {
        continueAfterFailure = true
        for language in ["de", "ro"] {
            let app = openLastTimeWorkout([
                "-apex.ui-test-language", language,
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ])
            let done = app.buttons["tracked-set-done"], skip = app.buttons["tracked-set-skip"]
            capture("tracked-largest-\(language)-open")
            for name in ["exercise-fact-reps", "exercise-fact-signed-load"] {
                let plus = app.buttons[name + "-plus"], field = app.textFields[name]
                for _ in 0..<8 where !(field.isHittable && plus.frame.maxY < skip.frame.minY) { app.swipeUp(velocity: .slow) }
                capture("tracked-largest-\(language)-\(name)")
                for part in [plus, app.buttons[name + "-minus"], field, done, skip] {
                    XCTAssertTrue(app.frame.contains(part.frame), "\(language) \(part) \(part.frame)")
                    XCTAssertGreaterThanOrEqual(part.frame.height, 44, "\(language) \(part)")
                }
            }
            tapDone(in: app)
            capture("tracked-largest-\(language)-next")
            XCTAssertTrue(setLine("1-1", in: app).exists)
            app.terminate()
        }
    }

    private func openQuickLog(_ arguments: [String] = []) -> XCUIApplication {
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

    func testQuickLogWorksAtTheLargestText() {
        continueAfterFailure = true
        let app = openQuickLog([
            "-fitr-ui-test-last-time", "-apex.ui-test-language", "de",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let walk = app.buttons["manual-workout-recent-walk"]
        XCTAssertTrue(scrollUntilVisible(walk, in: app))
        XCTAssertTrue(app.frame.contains(walk.frame))
        capture("quick-log-largest-recent")
        tapClearOfDock(walk)
        for name in ["minutes", "seconds", "plus", "minus"] {
            let part = app.descendants(matching: .any)["exercise-fact-duration-\(name)"].firstMatch
            XCTAssertTrue(part.waitForExistence(timeout: 4), name)
            XCTAssertTrue(scrollUntilVisible(part, in: app), name)
            XCTAssertTrue(part.frame.minX >= 0 && part.frame.maxX <= app.frame.maxX, "\(name) \(part.frame)")
        }
        // Narrower, the number is drawn as three dots.
        XCTAssertGreaterThan(app.textFields["exercise-fact-duration-minutes"].frame.width, 100)
        capture("quick-log-largest-walk")
    }

    /// The player suggests last time's weight. Heavier and one rep more is two taps, no number typed.
    func testAChangedSetInThePlayerTakesPlusAndMinusOnly() {
        let app = configuredApp()
        app.launchArguments.append("-fitr-ui-test-last-time")
        app.launch()
        openGuidedSet(app)
        let load = app.textFields["exercise-fact-signed-load"], reps = app.textFields["exercise-fact-reps"]
        func endSet() {
            tapOnceSettled(app.buttons["workout-end-set"])
            XCTAssertTrue(app.descendants(matching: .any)["workout-phase-rest"].waitForExistence(timeout: 4))
            XCTAssertTrue(load.waitForExistence(timeout: 4))
        }
        endSet()
        XCTAssertEqual(load.value as? String, "60")
        XCTAssertTrue(app.descendants(matching: .any)["workout-rest-logged-set"].label.contains("Last time 60 kg"))
        let plus = app.buttons["exercise-fact-signed-load-plus"], more = app.buttons["exercise-fact-reps-plus"]
        XCTAssertTrue(plus.isHittable && more.isHittable, "The buttons are on screen without scrolling.")
        capture("guided-before-change")
        plus.tap()
        let counted = Int(reps.value as? String ?? "") ?? 0
        more.tap()
        XCTAssertEqual(load.value as? String, "62.5")
        XCTAssertEqual(reps.value as? String, String(counted + 1))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        capture("guided-changed-set")
        app.buttons["workout-skip-rest"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 4))
        endSet()
        XCTAssertEqual(load.value as? String, "62.5", "The next set starts with the changed weight.")
    }

    func testAWalkOfThirtyMinutesLikeLastTimeTakesARowAndSave() {
        let app = openQuickLog(["-fitr-ui-test-last-time"])
        let walk = app.buttons["manual-workout-recent-walk"]
        XCTAssertTrue(walk.waitForExistence(timeout: 4))
        XCTAssertEqual(walk.label, "Walking, Last time 30 min")
        capture("quick-log-recent")
        walk.tap()
        let minutes = app.textFields["exercise-fact-duration-minutes"]
        XCTAssertTrue(minutes.waitForExistence(timeout: 4))
        XCTAssertEqual(minutes.value as? String, "30")
        capture("quick-log-walk")
        app.buttons["Save"].tap()
        XCTAssertTrue(minutes.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    func testAFirstWalkIsTypedInMinutes() {
        let app = openQuickLog()
        app.buttons["manual-workout-add"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("Walking")
        let walk = app.buttons["movement-picker-item-walk"]
        XCTAssertTrue(walk.waitForExistence(timeout: 4))
        walk.tap()
        let minutes = app.textFields["exercise-fact-duration-minutes"], seconds = app.textFields["exercise-fact-duration-seconds"]
        XCTAssertTrue(minutes.waitForExistence(timeout: 4))
        XCTAssertEqual(minutes.value as? String, "25")
        app.buttons["exercise-fact-duration-plus"].tap()
        XCTAssertEqual(minutes.value as? String, "30")
        minutes.tap()
        app.typeText("45")
        seconds.tap()
        app.typeText("90")
        minutes.tap()
        XCTAssertEqual(minutes.value as? String, "46", "45 min and 90 s is 46 min and 30 s.")
        XCTAssertEqual(seconds.value as? String, "30")
        capture("quick-log-time-typed")
        app.buttons["Save"].tap()
        XCTAssertTrue(minutes.waitForNonExistence(timeout: 8))
    }

    func testTrackedWorkoutSurvivesTheAppBeingClosed() {
        // This fixture keeps the same account, day and exercises from one launch to the next.
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-bespoke-v85")
        func openForm() {
            app.launch()
            XCTAssertTrue(expandFitnessPlan(in: app))
            let main = app.buttons["portal.main"]
            XCTAssertTrue(scrollUntilVisible(main, in: app, attempts: 5))
            tapClearOfDock(main)
            let today = app.buttons["training-today-open"]
            XCTAssertTrue(scrollUntilVisible(today, in: app, attempts: 8))
            tapClearOfDock(today)
            XCTAssertTrue(app.navigationBars["Calendar"].waitForExistence(timeout: 5))
            app.swipeUp()
            openTrackedForm(app)
        }
        func delete() {
            app.navigationBars["Tracked"].buttons["Exit"].tap()
            if app.buttons["Delete"].waitForExistence(timeout: 2) { app.buttons["Delete"].tap() }
        }
        openForm()
        delete()
        openForm()
        // Typed, and not confirmed: it comes back as it was left.
        let reps = app.textFields["exercise-fact-reps"]
        reps.tap()
        app.typeText("19")
        sleep(2)
        app.terminate()
        openForm()
        XCTAssertEqual(reps.value as? String, "19", "A closed app must not lose a typed number.")
        tapDone(in: app)
        XCTAssertEqual(setLine("1-1", in: app).value as? String, "Done")
        sleep(1)
        app.terminate()
        openForm()
        XCTAssertEqual(setLine("1-1", in: app).value as? String, "Done", "A closed app must not lose a confirmed set.")
        capture("tracked-after-relaunch")
        delete()
        openForm()
        XCTAssertFalse(setLine("1-1", in: app).exists)
        XCTAssertNotEqual(reps.value as? String, "19")
    }

    func testANumberTypedIntoAFieldThatShowsZeroIsThatNumberWhereverItIsTapped() {
        continueAfterFailure = true
        for (language, number) in [("en", "10"), ("en", "22.5"), ("de", "22,5")] {
            let app = configuredApp()
            app.launchArguments += ["-apex.ui-test-language", language]
            app.launch()
            openTrackedDay(app)
            // A push-up set starts with a stored 0 kg.
            let field = app.textFields["exercise-fact-signed-load"].firstMatch
            let elsewhere = app.textFields["exercise-fact-reps"].firstMatch
            for place in [0.08, 0.5, 0.92] {
                XCTAssertEqual(field.value as? String, "0")
                let spot = field.coordinate(withNormalizedOffset: CGVector(dx: place, dy: 0.5))
                spot.tap()
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
                elsewhere.tap()
                XCTAssertEqual(field.value as? String, "0", "Leaving without typing keeps the stored 0.")
                spot.tap()
                app.typeText(number)
                elsewhere.tap()
                XCTAssertEqual(field.value as? String, number, "\(language) tapped at \(place)")
                // A field that holds a number still shows it when it is tapped. Two taps select it, for a new 0.
                spot.tap()
                XCTAssertEqual(field.value as? String, number)
                field.doubleTap()
                app.typeText("0")
                elsewhere.tap()
            }
            capture("zero-fields-\(language)-\(number)")
            app.terminate()
        }
    }

    func testASkipOnASetReopenedOnTheWayForwardKeepsItsResult() {
        let app = configuredApp()
        app.launch()
        openGuidedSet(app)
        let rest = app.descendants(matching: .any)["workout-phase-rest"]
        let field = app.textFields["exercise-fact-reps"]
        let next = app.buttons["workout-skip-rest"]
        func record(_ reps: String) {
            tapOnceSettled(app.buttons["workout-end-set"])
            XCTAssertTrue(rest.waitForExistence(timeout: 4))
            XCTAssertTrue(scrollUntilVisible(field, in: app))
            retype(field, reps)
            XCTAssertEqual(field.value as? String, reps)
        }
        func circle(_ set: Int) {
            app.buttons.matching(NSPredicate(format: "label == %@", "Push-ups, set \(set)")).firstMatch.tap()
            XCTAssertTrue(app.buttons["workout-skip-active-set"].waitForExistence(timeout: 4))
        }
        func skip() {
            tapOnceSettled(app.buttons["workout-skip-active-set"])
            XCTAssertTrue(rest.waitForExistence(timeout: 4))
        }
        record("12")
        next.tap()
        XCTAssertTrue(app.buttons["workout-end-set"].waitForExistence(timeout: 4))
        record("11")
        circle(1)
        record("13")
        next.tap()
        // Set 2 is open again, with its 11 still recorded.
        XCTAssertTrue(app.buttons["workout-skip-active-set"].waitForExistence(timeout: 4))
        skip()
        XCTAssertTrue(field.waitForExistence(timeout: 3), "The recorded set 2 must not turn into a skipped one.")
        XCTAssertEqual(field.value as? String, "11")
        capture("skip-keeps-recorded-set")

        // Its own circle clears it, so a skip that is meant still skips.
        circle(2)
        skip()
        XCTAssertFalse(field.exists)
    }

    /// The digits themselves, read from the picture: the accessibility label is right even when dots are drawn.
    func testHoldSecondsAreDrawnWholeAtEveryTextSize() throws {
        continueAfterFailure = true
        for size in ["L", "XXXL", "AccessibilityM", "AccessibilityL", "AccessibilityXL", "AccessibilityXXL", "AccessibilityXXXL"] {
            let app = openPlayer(["-fitr-ui-test-hold"], size: size)
            app.buttons["workout-pause-set"].tap()
            let card = app.descendants(matching: .any)["workout-phase-active"]
            let left = card.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+$")).firstMatch
            XCTAssertTrue(left.waitForExistence(timeout: 4))
            print("HOLD \(app.frame.width) \(size) \(left.label) \(left.frame) card=\(card.frame)")
            for _ in 0..<4 where left.frame.maxY > app.buttons["workout-end-set"].frame.minY {
                app.scrollViews.firstMatch.swipeUp(velocity: .slow)
            }
            capture("hold-\(size)")
            let request = VNRecognizeTextRequest()
            request.usesLanguageCorrection = false
            let screen = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
            let scale = CGFloat(screen.width) / app.frame.width
            let area = left.frame.insetBy(dx: -8, dy: 0).applying(CGAffineTransform(scaleX: scale, y: scale))
            try VNImageRequestHandler(cgImage: try XCTUnwrap(screen.cropping(to: area))).perform([request])
            let drawn = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined()
            XCTAssertEqual(drawn, left.label, size)
            app.terminate()
        }
    }

    func testSoloSoundButtonsSayTheirNameAndWhetherTheyAreOn() {
        let app = openPlayer(["-fitr-ui-test-hold"])
        let voice = app.switches["Voice announcements"], ticks = app.switches["Cadence ticks"]
        XCTAssertTrue(voice.waitForExistence(timeout: 4))
        XCTAssertEqual(voice.value as? String, "0")
        let before = ticks.value as? String
        voice.tap()
        ticks.tap()
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: voice)
        XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 4), .completed)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before ?? ""), object: ticks)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
    }

    func testPostureAndWristCircuitInGuidedWorkout() {
        let app = openGuidedExample("posture")
        let image = app.descendants(matching: .any)["workout-movement-artwork"]
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertTrue(image.label.contains("Posture and Wrist Circuit"))
        XCTAssertFalse(app.staticTexts["Left side"].exists)
        let next = app.buttons["workout-next-movement"], back = app.buttons["workout-previous-movement"]
        let done = app.buttons["workout-end-set"], card = app.descendants(matching: .any)["workout-phase-active"]
        let movements = [("Bird-Dog", "6", "reps · per side"), ("Wall Slide", "10", "reps"), ("Band Pull-Apart", "15", "reps"),
                         ("Side Plank", "20–30", "seconds · per side"), ("Wrist Extensor Isometric", "20", "seconds · per side")]
        XCTAssertFalse(back.isEnabled)
        XCTAssertGreaterThanOrEqual(min(back.frame.width, back.frame.height), 43.5, "\(back.frame)")
        for (index, movement) in movements.enumerated() {
            XCTAssertTrue(becomes(image, "value == %@", "\(index + 1)/5 · \(movement.0)"), "\(movement.0): \(image.value ?? "")")
            let dose = card.staticTexts[movement.2]
            XCTAssertTrue(card.staticTexts[movement.1].exists && dose.exists, movement.0)
            XCTAssertLessThan(dose.frame.maxY, (index < 4 ? next : done).frame.minY - 8, "\(movement.0): the amount must stay above the buttons")
            // June's report: the picture moved on every five seconds, long before the athlete was done.
            if index == 0 || index == 3 { sleep(7) }
            XCTAssertEqual(image.value as? String, "\(index + 1)/5 · \(movement.0)")
            capture("circuit-\(index + 1)")
            XCTAssertEqual(done.exists, index == 4)
            guard index < 4 else { break }
            if index == 2 {
                back.tap()
                XCTAssertTrue(becomes(image, "value == '2/5 · Wall Slide'"))
                next.tap()
                XCTAssertTrue(becomes(image, "value == '3/5 · Band Pull-Apart'"))
            }
            // Done takes the place of Next, so a double tap must not end the round.
            if index == 3 { next.doubleTap() } else { next.tap() }
        }
        XCTAssertFalse(next.exists)
        // Continue lies where Done was, and Next where Continue was. A double tap presses only the first.
        sleep(1)
        done.doubleTap()
        let rest = app.descendants(matching: .any)["workout-phase-rest"]
        XCTAssertTrue(rest.waitForExistence(timeout: 4))
        sleep(1)
        XCTAssertTrue(rest.exists, "A double tap on Done must not skip the rest")
        app.buttons["workout-skip-rest"].doubleTap()
        XCTAssertTrue(becomes(image, "value == '1/5 · Bird-Dog'"), "The second round begins with the first movement")
        sleep(1)
        XCTAssertEqual(image.value as? String, "1/5 · Bird-Dog", "A double tap on Continue must not skip a movement")
    }

    func testACircuitOpensAgainOnTheMovementItWasClosedOn() {
        for role in ["solo", "host"] {
            let app = openPlayer(["-fitr-ui-test-posture", "-fitr-ui-test-circuit-reopened"], role: role)
            let image = app.descendants(matching: .any)["workout-movement-artwork"]
            XCTAssertTrue(becomes(image, "value == '4/5 · Side Plank'"), "\(role): \(image.value ?? "")")
            sleep(2)
            XCTAssertEqual(image.value as? String, "4/5 · Side Plank", role)
            app.terminate()
        }
    }

    private func openPlayer(_ flags: [String] = ["-fitr-ui-test-posture"], role: String = "solo",
                            language: String = "en", size: String = "L") -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += flags + [
            "-fitr-ui-test-player", role, "-apex.ui-test-language", language,
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size
        ]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-active"].waitForExistence(timeout: 8))
        return app
    }

    func testPlayerSoundGlyphsFitInsideAccessibilityCircles() throws {
        continueAfterFailure = true
        for size in ["AccessibilityXL", "AccessibilityXXXL"] {
            for role in ["solo", "host", "guest"] {
                let app = openPlayer(role: role, size: size)
                defer { app.terminate() }
                let labels = role == "solo" ? ["Voice announcements", "Cadence ticks"]
                    : role == "host" ? ["Turn the voice on for everyone", "Turn sounds off for everyone"]
                    : ["Mute this phone"]
                func checkMargin(_ button: XCUIElement) throws {
                    XCTAssertTrue(button.isHittable)
                    let image = try XCTUnwrap(button.screenshot().image.cgImage)
                    let w = image.width, h = image.height
                    // Check the actual ink, including the diagonal stroke of the muted speaker.
                    let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                        bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
                    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                    let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
                    var radius = 0.0
                    for y in 0..<h {
                        for x in 0..<w where bytes[y * w + x] < 105 {
                            radius = max(radius, hypot(Double(x) + 0.5 - Double(w)/2, Double(y) + 0.5 - Double(h)/2))
                        }
                    }
                    XCTAssertGreaterThan(radius, 0)
                    let inset = (Double(min(w,h))/2 - radius) * button.frame.width / Double(w)
                    print("Glyph margin \(size) \(role) \(button.label) \(inset)")
                    XCTAssertGreaterThanOrEqual(inset, 3, "\(size) \(role) \(button.label)")
                }
                for label in labels { try checkMargin(role == "solo" ? app.switches[label] : app.buttons[label]) }
                if role == "host" {
                    app.terminate()
                    let voiced = openPlayer(["-fitr-ui-test-posture", "-fitr-ui-test-voice-on"], role: role, size: size)
                    defer { voiced.terminate() }
                    let speaking = voiced.buttons["Turn the voice off for everyone"]
                    XCTAssertTrue(speaking.waitForExistence(timeout: 3))
                    try checkMargin(speaking)
                }
            }
        }
    }

    func testGermanRoomHostAtAX5KeepsPlayerAndSoundButtonsOnScreen() throws {
        let app = openPlayer(role: "host", language: "de", size: "AccessibilityXXXL")
        let exit = app.buttons["Beenden"]
        let voice = app.buttons["Stimme für alle einschalten"]
        let sounds = app.buttons["Töne für alle ausschalten"]
        XCTAssertTrue(voice.waitForExistence(timeout: 5))
        XCTAssertTrue(sounds.exists)
        XCTAssertTrue(exit.exists)
        let screen = app.frame
        var outside: [String] = []
        func check(_ element: any XCUIElementSnapshot) {
            let frame = element.frame
            if !frame.isEmpty, frame.minX < screen.minX || frame.maxX > screen.maxX {
                outside.append("\(element.identifier) \(element.label) \(frame)")
            }
            for child in element.children { check(child) }
        }
        check(try app.snapshot())
        capture("room-de-ax5")
        print("Player \(screen) outside \(outside.count), Exit \(exit.frame) voice \(voice.frame) sounds \(sounds.frame)")
        XCTAssertTrue(outside.isEmpty, outside.joined(separator: "\n"))
        XCTAssertLessThanOrEqual(exit.frame.height, 70, "Beenden must stay on one line")
        XCTAssertLessThanOrEqual(exit.frame.maxY, voice.frame.minY)
        XCTAssertFalse(voice.frame.intersects(sounds.frame))
        XCTAssertTrue(app.buttons["workout-next-movement"].isHittable)
    }

    private let skipExamples = [
        [], ["-fitr-ui-test-posture"], ["-fitr-ui-test-unilateral", "-fitr-ui-test-lunge"],
        ["-fitr-ui-test-flying"], ["-fitr-ui-test-hold"], ["-fitr-ui-test-hold", "-fitr-ui-test-cat-cow"],
        ["-fitr-ui-test-cat-cow"]
    ]

    func testSkipAtAX1() throws { try checkAccessibleSkip(size: "AccessibilityM") }
    func testSkipAtAX2() throws { try checkAccessibleSkip(size: "AccessibilityL") }
    func testSkipAtAX3() throws { try checkAccessibleSkip(size: "AccessibilityXL") }
    func testSkipAtAX4() throws { try checkAccessibleSkip(size: "AccessibilityXXL") }
    func testSkipAtAX5() throws { try checkAccessibleSkip(size: "AccessibilityXXXL") }

    private func checkAccessibleSkip(size: String) throws {
        continueAfterFailure = true
        for language in ["en", "de", "ro"] {
            for (index, flags) in skipExamples.enumerated() {
                let width = try checkSkipLayout(flags, index, language, size)
                if width == 430, [1, 2].contains(index), ["AccessibilityXL", "AccessibilityXXXL"].contains(size) {
                    _ = try checkSkipLayout(flags + ["-fitr-ui-test-freeze-clock"], index, language, size, host: true)
                }
            }
        }
    }

    private func checkSkipLayout(_ flags: [String], _ index: Int, _ language: String, _ size: String,
                                 host: Bool = false) throws -> CGFloat {
        let role = host ? "host" : "solo"
        let fixture = "\(role) \(size) \(language) \(index)"
        let app = openPlayer(flags, role: role, language: language, size: size)
        defer { app.terminate() }
        // Every counted set can finish by itself while XCTest is checking the taps.
        if !host { app.buttons["workout-pause-set"].tap() }
        let scroll = app.scrollViews.firstMatch
        let viewport = scroll.frame
        let done = app.buttons[flags.contains("-fitr-ui-test-posture") ? "workout-next-movement" : "workout-end-set"]
        let skip = app.buttons["workout-skip-active-set"]
        let active = app.descendants(matching: .any)["workout-phase-active"]
        let recorded = app.buttons["workout-position-recorded"]
        let labels = try active.snapshot().children.filter { $0.elementType == .staticText }
        let first = try XCTUnwrap(labels.first)
        let title = try XCTUnwrap(index == 6 ? first : labels.dropFirst().first).frame
        let initial = skip.frame
        let width = app.frame.width
        let bottom = done.frame.minY
        func clear(_ frame: CGRect) -> Bool {
            viewport.contains(frame) && viewport.maxY - frame.maxY >= 24
        }
        let visible = viewport.maxY - title.minY >= 90
        print("SKIP475 \(fixture) scroll=\(!clear(initial)) line=\(visible) frame=\(initial) viewport=\(viewport) title=\(title)")
        XCTAssertTrue(done.isHittable, fixture)
        XCTAssertLessThanOrEqual(title.maxY, initial.minY, fixture)
        if index != 6 { XCTAssertLessThanOrEqual(first.frame.maxY, title.minY, fixture) }
        if width == 402, size == "AccessibilityM", index < 4, language != "ro" {
            XCTAssertTrue(clear(initial) && skip.isHittable, fixture)
        }
        if !host, index != 6, ["AccessibilityM", "AccessibilityXL"].contains(size) {
            XCTAssertTrue(viewport.contains(first.frame), "\(fixture) counter \(first.frame)")
        }
        if width >= 402, !host, size == "AccessibilityXXXL", index < 4, language != "ro" {
            XCTAssertTrue(viewport.contains(first.frame) && visible, fixture)
        }

        let origin = app.coordinate(withNormalizedOffset: .zero)
        for distance: CGFloat in [20, 10] {
            // Exercise each edge tap from the original scroll position.
            if distance == 10, abs(skip.frame.minY - initial.minY) > 1 {
                scroll.swipeDown(velocity: .fast)
                XCTAssertEqual(skip.frame.minY, initial.minY, accuracy: 1, fixture)
            }
            let point = CGPoint(x: initial.midX, y: bottom - distance)
            origin.withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            XCTAssertFalse(recorded.exists, "\(fixture) at \(distance)")
            guard active.exists else {
                XCTFail("\(fixture) ended at \(distance)")
                return width
            }
            XCTAssertEqual(try active.snapshot().children.first { $0.elementType == .staticText }?.label, first.label, fixture)
            if initial.contains(point) { XCTAssertTrue(clear(skip.frame), "Reveal \(fixture) at \(distance)") }
        }

        let allowed = width == 375 && size == "AccessibilityXXXL" ? 2 : 1
        for _ in 0..<allowed {
            let frame = skip.frame
            if clear(frame) { break }
            let start = origin.withOffset(CGVector(dx: viewport.midX, dy: viewport.maxY - 12))
            let distance = min(viewport.height - 68, frame.midY - viewport.midY + 10)
            // Let the scroll coast if a single finger drag cannot reach the label.
            let coast = allowed == 1 && frame.maxY + 24 - viewport.maxY > distance - 16
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                        withVelocity: coast ? 825 : 300, thenHoldForDuration: coast ? 0 : 0.3)
        }
        let revealed = skip.frame
        print("REVEAL475 \(fixture) \(revealed)")
        XCTAssertTrue(clear(revealed) && skip.isHittable, "\(fixture) after scroll \(revealed)")
        origin.withOffset(CGVector(dx: revealed.midX, dy: revealed.midY)).tap()
        if host {
            // A room skip records this person's set without advancing the room clock.
            XCTAssertTrue(recorded.waitForExistence(timeout: 2), fixture)
        } else {
            XCTAssertTrue(active.waitForNonExistence(timeout: 2), fixture)
            XCTAssertFalse(app.descendants(matching: .any)["workout-rest-logged-set"].exists, fixture)
        }
        print("END475 \(fixture)")
        return width
    }

    func testSkipSetStaysClearOfTheFormerPauseTarget() throws {
        let examples: [([String], CGFloat)] = [
            ([], 677),
            (["-fitr-ui-test-posture"], 701),
            (["-fitr-ui-test-unilateral", "-fitr-ui-test-lunge"], 722),
            (["-fitr-ui-test-flying"], 722),
            (["-fitr-ui-test-hold"], 746),
            (["-fitr-ui-test-hold", "-fitr-ui-test-cat-cow"], 746),
            (["-fitr-ui-test-cat-cow"], 746)
        ]
        for language in ["en", "de", "pt"] {
            for (flags, row) in examples {
                let app = openPlayer(flags, language: language)
                // The two-rep lunge ends by itself after 14 seconds, before a slow Mac has read every frame.
                app.buttons["workout-pause-set"].tap()
                let skip = app.buttons["workout-skip-active-set"]
                let image = app.descendants(matching: .any)["workout-movement-artwork"]
                XCTAssertTrue(skip.waitForExistence(timeout: 4))
                XCTAssertTrue(image.exists)
                if language == "en", flags == ["-fitr-ui-test-cat-cow"] {
                    XCTAssertEqual(image.label, "Cat-Cow")
                    XCTAssertEqual(skip.label, "Skip exercise")
                    XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "1 OF 1")).firstMatch.exists)
                }
                let frame = skip.frame
                // Build 470 on the 402 pt display. Both controls occupied the same row.
                let oldPause = CGRect(x: 40, y: row, width: 70, height: 34)
                let oldDone = CGRect(x: 122, y: row, width: 240, height: 34)
                let card = try app.descendants(matching: .any)["workout-phase-active"].snapshot()
                let labels = card.children.filter { $0.elementType == .staticText }
                let done = app.buttons[flags == ["-fitr-ui-test-posture"] ? "workout-next-movement" : "workout-end-set"]
                let counter = labels.first?.frame ?? .zero
                let title = labels.dropFirst().first?.frame ?? .zero
                print("PLAYER \(language) L \(flags) counter=\(counter) name=\(title) skip=\(frame) done=\(done.frame)")
                if app.frame.width == 402 {
                    // A hold moves the page up by 7 points, so that its ring is whole above the buttons.
                    XCTAssertEqual(frame.minY, flags.contains("-fitr-ui-test-hold") ? 242 : 249, accuracy: 0.5)
                    XCTAssertEqual(frame.height, 20.33, accuracy: 0.5)
                }
                XCTAssertTrue(done.isHittable)
                XCTAssertFalse(frame.intersects(oldPause), "\(flags) moved Skip into the old Pause target")
                XCTAssertFalse(frame.intersects(oldDone), "\(flags) moved Skip into the old Done target")
                XCTAssertGreaterThan(frame.midX, app.frame.midX, "\(flags) must put Skip on the trailing side")
                XCTAssertLessThan(frame.height, 24, "\(language) \(flags) must keep Skip on one line")
                XCTAssertLessThanOrEqual(frame.maxY, image.frame.minY)
                XCTAssertTrue(skip.isHittable)
                app.terminate()
            }
        }
    }

    func testSkipFromPlanStartsTheBreakWithoutLoggingASet() {
        let app = openGuidedExample("posture")
        let skip = app.buttons["workout-skip-active-set"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        XCTAssertTrue(skip.isHittable)
        XCTAssertLessThanOrEqual(skip.frame.maxY, app.descendants(matching: .any)["workout-movement-artwork"].frame.minY)
        tapOnceSettled(skip)
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-rest"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["workout-rest-logged-set"].exists)
    }

    /// Done, Next and Continue take no tap in the first moment after they appear, so a double tap presses only one.
    private func tapOnceSettled(_ button: XCUIElement) {
        sleep(1)
        button.tap()
    }

    private func finishCircuitRound(in app: XCUIApplication) {
        let next = app.buttons["workout-next-movement"], done = app.buttons["workout-end-set"]
        for step in 2...5 {
            if step == 2 { tapOnceSettled(next) } else { next.tap() }
            let image = app.descendants(matching: .any)["workout-movement-artwork"]
            XCTAssertTrue(becomes(image, "value BEGINSWITH %@", "\(step)/5"))
        }
        XCTAssertTrue(done.isHittable)
        tapOnceSettled(done)
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-rest"].waitForExistence(timeout: 4))
    }

    func testPostureCircuitKeepsCaptionAndDoneVisibleAtLargestTextSize() throws {
        let app = openPlayer(size: "AccessibilityXXXL")
        let image = app.descendants(matching: .any)["workout-movement-artwork"]
        let done = app.buttons["workout-next-movement"]
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable, "Next must be reachable without scrolling")
        XCTAssertTrue(app.frame.contains(done.frame))
        app.buttons["workout-pause-set"].tap()
        XCTAssertLessThanOrEqual(image.frame.height, 175, "108 pt clip plus a single-line AX5 caption")
        if image.frame.maxY > done.frame.minY { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertLessThanOrEqual(image.frame.maxY, done.frame.minY)
        XCTAssertGreaterThanOrEqual(image.frame.minY, app.frame.minY)
        XCTAssertTrue(done.isHittable)
        capture("circuit-ax-xxxl")
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        let screen = try XCTUnwrap(image.screenshot().image.cgImage)
        try VNImageRequestHandler(cgImage: screen).perform([request])
        let caption = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined()
        print("Circuit \(image.frame), Done \(done.frame), drawn caption \(caption)")
        XCTAssertTrue(caption.contains("1/5") && caption.contains("Bird-Dog"), caption)
        finishCircuitRound(in: app)
        app.terminate()
        // The longest words for Resume and for repetitions.
        for language in ["de", "it"] {
            let other = openPlayer(language: language, size: "AccessibilityXXXL")
            other.buttons["workout-next-movement"].tap()
            other.buttons["workout-pause-set"].tap()
            XCTAssertTrue(other.buttons["workout-previous-movement"].isHittable && other.buttons["workout-next-movement"].isHittable)
            other.scrollViews.firstMatch.swipeUp()
            capture("circuit-ax-xxxl-\(language)")
            other.terminate()
        }
    }

    func testCircuitBreakOnlyAnnouncesTheFinishedSet() {
        let app = openPlayer()
        let active = app.descendants(matching: .any)["workout-movement-artwork"]
        XCTAssertTrue(active.waitForExistence(timeout: 5))
        XCTAssertTrue(becomes(active, "value CONTAINS '/5 · '"))
        finishCircuitRound(in: app)
        let logged = app.descendants(matching: .any)["workout-rest-logged-set"]
        XCTAssertTrue(logged.waitForExistence(timeout: 5))
        let announcement = logged.label + " " + (logged.value as? String ?? "")
        print("Finished set: \(announcement)")
        XCTAssertTrue(announcement.contains("Posture and Wrist Circuit"))
        // The step on screen when the set ended.
        let steps = ["/5", "Bird-Dog", "Wall Slide", "Band Pull-Apart", "Side Plank", "Wrist Extensor"]
        XCTAssertFalse(steps.contains(where: announcement.contains), announcement)
    }

    func testWorkoutPlayerTitleAndRepCountGrowFromXXXLThroughAX5() throws {
        var previousTitle: CGFloat = 0
        var previousRep: CGFloat = 0
        for size in ["XXXL", "AccessibilityM", "AccessibilityXXXL"] {
            let app = openPlayer([], size: size)
            let set = app.descendants(matching: .any)["workout-phase-active"]
            let title = set.staticTexts["Push-ups"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            let count = set.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+$")).firstMatch
            XCTAssertTrue(count.exists)
            XCTAssertTrue(app.buttons["workout-end-set"].isHittable)
            print("\(size) title \(title.frame.height) rep \(count.frame.height)")
            XCTAssertGreaterThan(title.frame.height, previousTitle, size)
            XCTAssertGreaterThan(count.frame.height, previousRep, size)
            previousTitle = title.frame.height
            previousRep = count.frame.height
            app.terminate()
        }
    }

    func testElevatedPushUpInGuidedWorkout() {
        let app = openGuidedExample("elevated")
        let image = app.descendants(matching: .any)["workout-movement-artwork"]
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertTrue(image.label.contains("Feet-Elevated"))
        capture("elevated-player")
        sleep(1)
        capture("elevated-player-motion")
    }

    func testStandaloneRankChallenge() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "ranks"]
        app.launch()
        let open = app.buttons["ranks.push_up"]
        XCTAssertTrue(scrollUntilVisible(open, in: app, attempts: 14))
        tapClearOfDock(open)
        let feet = app.buttons["ranks.feet_elevated_push_up"]
        XCTAssertTrue(feet.waitForExistence(timeout: 5))
        feet.tap()
        let start = app.buttons["ranks.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let field = app.textFields["ranks.reps"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        let save = app.buttons["ranks.submit"]
        XCTAssertFalse(save.isEnabled)
        capture("rank-challenge")
        app.buttons["ranks.cancel"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        for (attempt, count) in ["32", "33", "33"].enumerated() {
            start.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(count)
            XCTAssertTrue(becomes(save, "enabled == true"))
            save.tap()
            let result = app.staticTexts["ranks.result"]
            let saved = result.waitForExistence(timeout: 8)
            if !saved { capture("rank-save-error") }
            XCTAssertTrue(saved)
            XCTAssertEqual(result.label, attempt < 2 ? "New personal record" : "Set saved")
            if count == "32" {
                XCTAssertTrue(app.staticTexts["ranks.promoted.2"].waitForExistence(timeout: 3))
                XCTAssertTrue(app.staticTexts["ranks.promoted.3"].waitForExistence(timeout: 3))
                XCTAssertFalse(app.staticTexts["ranks.promoted.1"].exists)
                capture("rank-celebration")
            } else {
                XCTAssertFalse(app.staticTexts["ranks.promoted.3"].exists)
            }
            app.buttons["ranks.done"].tap()
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Next rank · Expert"].waitForExistence(timeout: 4))
        }
    }

    func testExerciseRanks() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "ranks"]
        app.launch()
        let open = app.buttons["ranks.push_up"]
        XCTAssertTrue(scrollUntilVisible(open, in: app, attempts: 14))
        let mix = app.buttons["ranks.mix"]
        XCTAssertTrue(scrollUntilVisible(mix, in: app, attempts: 5))
        capture("rank-summary")
        tapClearOfDock(open)
        let feet = app.buttons["ranks.feet_elevated_push_up"]
        XCTAssertTrue(feet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Next rank · Apprentice"].exists)
        feet.tap()
        let play = app.buttons["medals.demo.toggle"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        capture("rank-elevated")
        app.swipeUp()
        capture("rank-ladder")
        app.buttons["ranks.close"].firstMatch.tap()
        XCTAssertTrue(mix.waitForExistence(timeout: 5))
        for id in ["pull_up", "band_pull_apart"] {
            let row = app.buttons["ranks." + id]
            XCTAssertTrue(becomes(row, "hittable == true"))
            tapClearOfDock(row)
            XCTAssertTrue(app.buttons["ranks.start"].waitForExistence(timeout: 5))
            app.buttons["ranks.close"].firstMatch.tap()
            XCTAssertTrue(becomes(row, "hittable == true"))
        }
        tapClearOfDock(mix)
        let core = app.buttons["mix.dead_bug"]
        XCTAssertTrue(core.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(core, in: app, attempts: 5))
        core.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        capture("rank-practice")
    }

    func testRankExercisesExplainWeeklyProgressWithoutMedals() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "weekly-pair"]
        app.launch()
        let all = app.descendants(matching: .any)
        let week = all["quest.week"].firstMatch
        XCTAssertTrue(scrollUntilVisible(week, in: app, attempts: 15))
        XCTAssertTrue(scrollUntilVisible(app.buttons["medals.collection"], in: app, attempts: 6))
        capture("quest-weekly-pair")
        for text in ["Weekly trophy", "2 / 3", "Push-Ups", "Band Pull-Aparts", "1 more"] {
            XCTAssertTrue(week.label.contains(text), week.label)
        }
        let medals = all["quest.medal-total"].firstMatch
        XCTAssertTrue(medals.label.contains("Medals") && medals.label.contains("0") && medals.label.contains("87"), medals.label)
    }

    func testStandaloneMedalQuest() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "none"]
        app.launch()
        let hero = app.buttons["medals.featured"]
        XCTAssertTrue(scrollUntilVisible(hero, in: app, attempts: 12))
        XCTAssertTrue(scrollUntilVisible(app.buttons["medals.collection"], in: app, attempts: 5))
        capture("quest-board")
        tapClearOfDock(hero)
        let start = app.buttons["quest.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let value = app.textFields["quest.value"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        let save = app.buttons["quest.submit"]
        XCTAssertFalse(save.isEnabled)
        capture("quest-ready")
        let timer = app.buttons["quest.timer"]
        timer.tap()
        XCTAssertTrue(timer.waitForExistence(timeout: 5))
        XCTAssertTrue(value.waitForNonExistence(timeout: 3))
        let held = app.staticTexts.matching(NSPredicate(format: "label MATCHES '([2-9]|[1-9][0-9]+) seconds'")).firstMatch
        XCTAssertTrue(held.waitForExistence(timeout: 8))
        timer.tap()
        XCTAssertTrue(value.waitForExistence(timeout: 4))
        XCTAssertTrue(save.isEnabled)
        app.buttons["quest.cancel"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap()
        value.typeText("32")
        XCTAssertTrue(becomes(save, "enabled == true"))
        save.tap()
        XCTAssertTrue(app.buttons["quest.done"].waitForExistence(timeout: 8))
        let all = app.descendants(matching: .any)
        XCTAssertTrue(all["quest.medal.1"].waitForExistence(timeout: 3))
        XCTAssertTrue(all["quest.medal.2"].waitForExistence(timeout: 3))
        XCTAssertFalse(all["quest.medal.3"].exists)
        XCTAssertTrue(all["quest.week"].firstMatch.label.contains("1 / 3"))
        capture("quest-victory")
        app.buttons["quest.done"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
    }

    func testWeeklyTrophyFromQuestBoard() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "few"]
        app.launch()
        let shelf = app.buttons["quest.trophies"]
        XCTAssertTrue(scrollUntilVisible(shelf, in: app, attempts: 12))
        tapClearOfDock(shelf)
        XCTAssertTrue(app.navigationBars["Weekly trophies"].waitForExistence(timeout: 4))
        capture("quest-trophies")
    }

    func testFirstMedalAndCompleteCollection() {
        for amount in ["none", "all"] {
            let app = configuredApp()
            app.launchArguments += ["-fitr-ui-test-medals", amount, "-apex.ui-test-language", "de"]
            app.launch()
            let open = app.buttons["medals.collection"]
            XCTAssertTrue(scrollUntilVisible(open, in: app, attempts: 12))
            let featured = app.buttons["medals.featured"]
            XCTAssertTrue(featured.exists)
            capture("medal-summary-" + amount)
            if amount == "none" {
                XCTAssertFalse(app.buttons["medals.chapter.2"].exists)
                tapClearOfDock(featured)
                XCTAssertTrue(app.descendants(matching: .any)["medals.tier.1"].waitForExistence(timeout: 5))
                capture("medal-first-detail")
            } else {
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '174'")).firstMatch.exists)
                let first = app.buttons["medals.chapter.1"]
                let second = app.buttons["medals.chapter.2"]
                XCTAssertTrue(second.isSelected)
                first.tap()
                XCTAssertTrue(becomes(first, "selected == true"))
                second.tap()
                XCTAssertTrue(becomes(second, "selected == true"))
                tapClearOfDock(open)
                XCTAssertTrue(app.buttons["medals.drill.plank"].waitForExistence(timeout: 5))
                capture("medal-chapter-two")
                app.buttons["medals.drill.l_sit"].tap()
                let tiers = app.descendants(matching: .any)
                XCTAssertTrue(tiers["medals.tier.1"].waitForExistence(timeout: 5))
                for (index, value) in ["35", "45", "60"].enumerated() {
                    XCTAssertTrue(tiers["medals.tier.\(index + 1)"].label.contains(value))
                }
                capture("medal-chapter-two-l-sit")
            }
            app.terminate()
        }
    }

    func testMedalCollectionExplainsEachMilestone() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "few"]
        app.launch()
        let open = app.buttons["medals.collection"]
        XCTAssertTrue(scrollUntilVisible(open, in: app))
        capture("medal-summary")
        tapClearOfDock(open)
        let drill = app.buttons["medals.drill.l_sit"]
        XCTAssertTrue(drill.waitForExistence(timeout: 5))
        capture("medal-collection")
        drill.tap()
        XCTAssertTrue(app.descendants(matching: .any)["medals.tier.3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["medals.tier.3"].label.contains("30"))
        XCTAssertTrue(app.descendants(matching: .any)["medals.tier.2"].label.contains("10"))
        capture("medal-detail")
        app.navigationBars["Chapter 1"].buttons.firstMatch.tap()
        let dynamic = app.buttons["medals.drill.turkish_get_up"]
        XCTAssertTrue(dynamic.waitForExistence(timeout: 5))
        dynamic.tap()
        let toggle = app.buttons["medals.demo.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let initial = toggle.label
        toggle.tap()
        XCTAssertTrue(becomes(toggle, "label != %@", initial))
        capture("medal-demonstration")
        toggle.tap()
        XCTAssertTrue(becomes(toggle, "label == %@", initial))
    }

    func testTheAvatarShowsMedalsAlreadyEarnedInHistoryAndTheClosestNextOne() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medals", "few"]
        app.launch()
        // Holds of 22 s L-Sit, 10 s Crow and 35 s single-leg stand, and three days of Turkish get-ups.
        let count = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "6\u{00A0}of\u{00A0}87")).firstMatch
        XCTAssertTrue(scrollUntilVisible(count, in: app), "Medals earned before the update show on the Avatar.")
        let next = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "on your L-Sit for Gold")).firstMatch
        XCTAssertTrue(scrollUntilVisible(next, in: app))
        XCTAssertTrue(next.label.contains("8\u{00A0}more\u{00A0}seconds"), next.label)
        for label in ["Bronze, 4", "Silver, 2", "Gold, 0"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch.exists)
        }
        capture("avatar-medals-few")
    }

    private func openFinishedLSitReceipt(_ flags: [String] = []) -> XCUIApplication {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-medal-receipt"] + flags
        app.launch()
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
        XCTAssertTrue(app.buttons["workout-receipt-done"].waitForExistence(timeout: 8))
        return app
    }

    private func openFlyingLungeResult() -> XCUIApplication {
        let app = openFinishedLSitReceipt()
        let addExercise = app.buttons["workout-add-exercise"]
        XCTAssertTrue(scrollUntilVisible(addExercise, in: app, attempts: 12))
        XCTAssertEqual(addExercise.label, "Add exercise")
        addExercise.tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        XCTAssertTrue(app.navigationBars["Add exercise"].exists)
        search.tap()
        search.typeText("Flying Lunge")
        let flyingLunge = app.buttons["movement-picker-item-flying_lunge"]
        XCTAssertTrue(flyingLunge.waitForExistence(timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["flying-lunge-video"].waitForExistence(timeout: 4))
        return app
    }

    func testGuidedReceiptAddsFromBlankSpaceInExerciseTitleRow() {
        let app = openFlyingLungeResult()
        let row = app.buttons["movement-picker-item-flying_lunge"]
        XCTAssertGreaterThan(row.frame.width, app.frame.width * 0.8)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.5)).tap()
        let addSet = app.buttons.matching(NSPredicate(format: "label == %@", "Add set: Flying Lunge")).firstMatch
        XCTAssertTrue(addSet.waitForExistence(timeout: 5))
    }

    func testGuidedReceiptAddsFlyingLungeAndAnotherSet() {
        let app = openFlyingLungeResult()
        let preview = app.descendants(matching: .any)["flying-lunge-video"]
        let play = app.buttons["medals.demo.toggle"]
        XCTAssertTrue(play.waitForExistence(timeout: 4))
        capture("guided-receipt-flying-lunge-preview")
        play.tap()
        XCTAssertTrue(play.exists)
        XCTAssertTrue(becomes(play, "label == 'Play demo'"))
        capture("guided-receipt-flying-lunge-paused")
        play.tap()
        XCTAssertTrue(becomes(play, "label == 'Pause'"))
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()

        let addSet = app.buttons.matching(NSPredicate(format: "label == %@", "Add set: Flying Lunge")).firstMatch
        XCTAssertTrue(addSet.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(addSet, in: app, attempts: 8))
        let removeSet = app.buttons["workout-remove-set"]
        XCTAssertEqual(removeSet.label, "Remove set: Flying Lunge, SET 1")
        addSet.tap()
        XCTAssertTrue(app.staticTexts["SET 2"].waitForExistence(timeout: 5))
        XCTAssertEqual(removeSet.label, "Remove set: Flying Lunge, SET 2")
        capture("guided-receipt-flying-lunge")
    }

    func testTheReceiptOfAWorkoutThatEarnedAMedalAnnouncesIt() {
        let app = openFinishedLSitReceipt()
        // A 32-second L-Sit passes the 30-second Gold time on the first try.
        let medal = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Gold medal")).firstMatch
        XCTAssertTrue(medal.waitForExistence(timeout: 3), "The receipt of a workout that earned a medal says so.")
        XCTAssertTrue(medal.label.contains("L-Sit"))
        XCTAssertTrue(medal.label.contains("32 seconds"))
        XCTAssertTrue(medal.label.contains("Bronze") && medal.label.contains("Silver"))
        XCTAssertEqual(app.switches["Completed"].firstMatch.value as? String, "1")
        sleep(2)
        capture("receipt-new-gold-medal")
    }

    func testCompletedDraftRepairsMissingSetSurvivesSaveFailureAndShowsReceipt() {
        let app = configuredApp()
        app.launchArguments += ["-fitr-ui-test-completion-repair", "-fitr-ui-test-save-failure"]
        app.launch()
        XCTAssertTrue(expandFitnessPlan(in: app))
        app.buttons["portal.transition"].tap()
        let trainingDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(trainingDay, in: app))
        trainingDay.tap()
        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)

        // The fixture is a pre-update completed draft, not a newly played set.
        let complete = app.descendants(matching: .any)["workout-phase-complete"]
        XCTAssertTrue(complete.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["1 recorded · 8 total reps"].exists)
        let save = app.buttons["workout-save"]
        XCTAssertTrue(save.isEnabled, "Missing facts must lead to repair instead of a dead Save button.")
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        tapClearOfDock(save)
        let skip = app.buttons["workout-completion-skip-0"]
        XCTAssertTrue(skip.waitForExistence(timeout: 4))
        XCTAssertTrue(scrollUntilVisible(skip, in: app))
        let hint = app.staticTexts["Complete the required facts or mark this set skipped."]
        XCTAssertFalse(hint.exists)
        let help = app.buttons["workout-set-help"].firstMatch
        XCTAssertTrue(scrollUntilVisible(help, in: app))
        help.tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 3))
        capture("guided-set-help")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
        XCTAssertTrue(hint.waitForNonExistence(timeout: 3))
        XCTAssertTrue(scrollUntilVisible(skip, in: app))
        skip.tap()
        XCTAssertTrue(app.staticTexts["1 recorded · 8 total reps"].exists, "Skipping must not invent reps.")
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        tapClearOfDock(save)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), "A local persistence failure must remain visible.")
        XCTAssertFalse(app.buttons["workout-receipt-done"].exists)
        app.alerts.buttons["OK"].tap()

        // Leaving and reopening must recover the completed, repaired draft.
        let exit = app.buttons["Exit"]
        XCTAssertTrue(scrollUpUntilVisible(exit, in: app))
        exit.tap()
        let leave = app.buttons["Leave workout"]
        XCTAssertTrue(leave.waitForExistence(timeout: 4))
        leave.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        tapClearOfDock(start)
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1 recorded · 8 total reps"].exists)
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        tapClearOfDock(save)
        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        let rank = app.descendants(matching: .any)["workout-rank.push_up"]
        // Eight push-ups fall below the men's ten-rep Rookie threshold.
        XCTAssertFalse(rank.exists)
        capture("completed-draft-repaired-and-saved")
        done.tap()
    }

    func testAlreadyFinishedPausesAndLabelsPlannedSetsOnTheReceipt() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        XCTAssertTrue(app.buttons["portal.transition"].waitForExistence(timeout: 4))
        app.buttons["portal.transition"].tap()

        let trainingDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(trainingDay, in: app))
        trainingDay.tap()

        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-warmup"].waitForExistence(timeout: 10))
        let recovery = app.buttons["workout-already-finished"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 2))
        recovery.tap()

        XCTAssertTrue(app.buttons["workout-already-finished-choose-wearable"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Did you finish this planned workout on your own?"].exists)
        app.buttons["workout-already-finished-cancel"].tap()
        XCTAssertTrue(app.buttons["workout-already-finished-cancel"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-warmup"].waitForExistence(timeout: 3))

        recovery.tap()
        let withoutWearable = app.buttons["workout-already-finished-without-wearable"]
        XCTAssertTrue(withoutWearable.waitForExistence(timeout: 3))
        withoutWearable.tap()

        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "external completion should open the normal receipt")
        XCTAssertTrue(app.staticTexts["WORKOUT RECEIPT"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["workout-planned-sets-added"].waitForExistence(timeout: 3))
        capture("workout-already-finished-receipt")
        done.tap()
    }

    /// A finished session used to save and vanish. The receipt is the only
    /// place the load reported during the workout is handed back.
    func testFinishingAWorkoutShowsTheReceipt() {
        let app = configuredApp()
        app.launch()

        XCTAssertTrue(expandFitnessPlan(in: app))
        XCTAssertTrue(app.buttons["portal.transition"].waitForExistence(timeout: 4))
        app.buttons["portal.transition"].tap()

        let trainingDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "training-day-")
        ).firstMatch
        XCTAssertTrue(scrollUntilVisible(trainingDay, in: app))
        trainingDay.tap()

        let start = app.buttons["workout-start-session"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(scrollUntilVisible(start, in: app))
        app.swipeUp()
        tapClearOfDock(start)

        XCTAssertTrue(app.descendants(matching: .any)["workout-phase-warmup"].waitForExistence(timeout: 10))
        app.buttons["workout-skip-warmup"].tap()

        /* Work through every set the plan holds, however many that is, rather
           than hard-coding a count that a plan change would silently break. */
        let next = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", [
            "workout-phase-complete", "workout-finish-set-review", "workout-skip-active-set", "workout-skip-rest"
        ])).firstMatch
        var guardRail = 0
        while guardRail < 40 {
            guardRail += 1
            if app.descendants(matching: .any)["workout-phase-complete"].exists { break }
            if app.buttons["workout-finish-set-review"].exists {
                app.buttons["workout-finish-set-review"].tap()
                continue
            }
            if app.buttons["workout-skip-active-set"].exists {
                tapOnceSettled(app.buttons["workout-skip-active-set"])
                continue
            }
            if app.buttons["workout-skip-rest"].exists {
                tapOnceSettled(app.buttons["workout-skip-rest"])
                continue
            }
            // Between two phases none of them is there, on a slow Mac for seconds.
            if !next.waitForExistence(timeout: 5) { break }
        }

        let complete = app.descendants(matching: .any)["workout-phase-complete"]
        XCTAssertTrue(complete.waitForExistence(timeout: 6), "the player should reach its complete phase")
        capture("workout-complete")

        let save = app.buttons["Save workout"]
        XCTAssertTrue(scrollUntilVisible(save, in: app))
        tapClearOfDock(save)

        let done = app.buttons["workout-receipt-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the receipt should appear after saving")
        XCTAssertTrue(app.staticTexts["WORKOUT RECEIPT"].exists)
        XCTAssertTrue(app.staticTexts["Full-body foundation"].firstMatch.exists, "the receipt should name the session")
        capture("workout-receipt")
        done.tap()
    }

    func testQuarantinedSyncWorkIsVisibleInsteadOfPretendingEverythingSynced() {
        let app = configuredApp()
        app.launchArguments.append("-apex-ui-test-failed-sync")
        app.launch()

        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 4))
        tapClearOfDock(simpleMode)
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) {
            syncAlert.buttons["OK"].tap()
        }

        let warning = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "needs attention")
        ).firstMatch
        XCTAssertTrue(
            scrollUntilVisible(warning, in: app, attempts: 20),
            "a quarantined write must remain visible on the daily surface"
        )
        XCTAssertFalse(app.staticTexts["Synced"].exists)
        warning.tap()

        XCTAssertTrue(app.navigationBars["Sync issues"].waitForExistence(timeout: 3))
        // The rows are read from the phone after the sheet has opened.
        XCTAssertTrue(app.staticTexts["Meal change"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["The server rejected this change."].exists)

        XCTAssertTrue(app.buttons["Try again"].exists)
        app.buttons["Discard"].tap()
        let prompt = app.staticTexts["Discard unsynced changes?"].firstMatch
        let presented = prompt.waitForExistence(timeout: 3)
        capture("confirm-discard")
        XCTAssertTrue(presented, app.debugDescription)
        if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        } else {
            // Compact popovers can be dismissed by tapping outside the action.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82)).tap()
        }
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Meal change"].exists)

        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "UI fixture", "Technical reason")
        ).firstMatch.exists, "the server's own words are not for a person")

        app.buttons["Done"].tap()
        let advancedMode = app.buttons["ADVANCED"]
        XCTAssertTrue(advancedMode.waitForExistence(timeout: 3))
        tapClearOfDock(advancedMode)
        let advancedWarning = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "needs attention")
        ).firstMatch
        XCTAssertTrue(
            scrollUntilVisible(advancedWarning, in: app, attempts: 20),
            "Advanced mode must expose the same quarantined-write details"
        )
        XCTAssertFalse(app.staticTexts["Synced"].exists)
    }

    private func openSimpleHome(_ app: XCUIApplication) {
        let simpleMode = app.buttons["SIMPLE"]
        XCTAssertTrue(simpleMode.waitForExistence(timeout: 8))
        tapClearOfDock(simpleMode)
        let syncAlert = app.alerts["FITR MAX"]
        if syncAlert.waitForExistence(timeout: 2) { syncAlert.buttons["OK"].tap() }
    }

    /// Opens a day or time and turns its wheels, in the order they stand.
    private func chooseDate(_ identifier: String, _ values: [String], in app: XCUIApplication) {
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

    private func configuredApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-apex-ui-test", "-AppleLanguages", "(en)"]
        app.launchEnvironment["APEX_UI_TESTING"] = "1"
        return app
    }

    private func calendarKey(offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Opens the Fitness Plan disclosure and leaves it open.
    @discardableResult
    private func expandFitnessPlan(in app: XCUIApplication) -> Bool {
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
    private func expandSection(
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
    private func collapseSection(_ id: String, in app: XCUIApplication) -> Bool {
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
    private func isReachable(_ element: XCUIElement) -> Bool {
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
    private func scrollUntilVisible(_ element: XCUIElement, in app: XCUIApplication, attempts: Int = 60) -> Bool {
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

    private func scrollUpUntilVisible(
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
    private func scrollUntilReachableSettled(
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
    private func tapClearOfDock(_ element: XCUIElement) {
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

    private func scrollToTop(in app: XCUIApplication) {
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
    private func becomes(_ element: XCUIElement, _ state: String, _ arguments: Any...) -> Bool {
        let predicate = NSPredicate(format: state, argumentArray: arguments)
        // A wait looks for the first time after a full second.
        if element.exists && predicate.evaluate(with: element) { return true }
        let reached = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [reached], timeout: 4) == .completed
    }

    /// A run that starts asks for the location in the background, and that question covers the screen.
    private func answerBackgroundLocation() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 8) { alert.buttons.element(boundBy: 0).tap() }
    }

    private func tapBack(in app: XCUIApplication) {
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 2))
        back.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The app in German on a phone set to English and the Islamic calendar: the supplement row said "13 Rajab",
    /// and the month grid held the days of that calendar under a German month name.
    func testNutritionDatesFollowTheAppOnAPhoneWithAnotherCalendar() throws {
        let app = configuredApp()
        app.launchArguments += ["-AppleLocale", "en_US@calendar=islamic-umalqura", "-apex.ui-test-language", "de"]
        app.launch()

        XCTAssertTrue(app.buttons["portal.nutrition"].waitForExistence(timeout: 5))
        app.buttons["portal.nutrition"].tap()
        let day = Date().formatted(Date.FormatStyle(locale: Locale(identifier: "de_DE"), calendar: Calendar(identifier: .gregorian)).day().month(.abbreviated))
        let summary = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", " · " + day)).firstMatch
        XCTAssertTrue(scrollUntilVisible(summary, in: app))

        let openCalendar = app.buttons["Kalender öffnen"]
        for _ in 0..<12 where !isReachable(openCalendar) { app.swipeDown() }
        // The day it shows is read out too, not only what a tap does.
        let spokenDay = Date().formatted(Date.FormatStyle(locale: Locale(identifier: "de_DE"), calendar: Calendar(identifier: .gregorian))
            .weekday(.wide).day().month(.wide))
        XCTAssertEqual(openCalendar.value as? String, spokenDay + ", Heute")
        openCalendar.tap()
        XCTAssertTrue(app.descendants(matching: .any)["nutrition-calendar-today"].firstMatch.waitForExistence(timeout: 4))
        let month = String(calendarKey(offset: 0).prefix(7))
        let keys = Set(app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "nutrition-calendar-day-")
        ).allElementsBoundByIndex.map(\.identifier))
        XCTAssertFalse(keys.isEmpty)
        XCTAssertEqual(keys.filter { !$0.hasPrefix("nutrition-calendar-day-" + month) }, [])
    }

    /// VoiceOver read the symbols: "Play", "Pause", "Flag", "Stop".
    func testTheRunningScreenNamesItsButtons() {
        XCUIApplication().resetAuthorizationStatus(for: .location)
        let app = openFreeRun(size: "L") { $0.buttons["Allow While Using App"].tap() }
        XCTAssertTrue(app.buttons["Start run"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Show my location"].exists)
        app.buttons["Start run"].tap()
        answerBackgroundLocation()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        // It is there but switched off in the three seconds before the run.
        XCTAssertTrue(becomes(app.buttons["Pause"], "enabled == true"))
        XCTAssertTrue(app.buttons["Mark lap"].exists)
        XCTAssertTrue(app.buttons["Finish"].exists)
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 4))
        app.buttons["Close"].tap()
        let discard = app.buttons["Discard run"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4))
        discard.tap()
        XCUIApplication().resetAuthorizationStatus(for: .location)
    }

    // MARK: - Pictures of the main screens

    func testPicturesOfTheMainScreensInGerman() { photographMainScreens("de") }
    func testPicturesOfTheMainScreensInThai() { photographMainScreens("th") }
    func testPicturesOfTheMainScreensInRomanian() { photographMainScreens("ro") }
    func testPicturesOfTheMainScreensInSpanish() { photographMainScreens("es") }
    func testPicturesOfTheMainScreensInPortuguese() { photographMainScreens("pt") }
    func testPicturesOfTheMainScreensInItalian() { photographMainScreens("it") }
    func testPicturesOfTheMainScreensInJapanese() { photographMainScreens("ja") }
    func testPicturesOfTheMainScreensInGermanAtTheLargestText() { photographMainScreens("de", size: "AccessibilityXXXL", limit: 14) }
    func testPicturesOfTheMainScreensInRomanianAtTheLargestText() { photographMainScreens("ro", size: "AccessibilityXXXL", limit: 14) }

    /// Keeps a picture and the texts of every main screen in one language and text size, for somebody to look at:
    /// no test sees a cut word or a control under another.
    private func photographMainScreens(_ language: String, size: String = "L", limit: Int = 7) {
        continueAfterFailure = true
        let words = [
            "de": (plan: "Plan", run: "Freier Lauf", start: "Lauf starten", close: "Schließen", discard: "Lauf verwerfen"),
            "th": (plan: "วางแผน", run: "วิ่งอิสระ", start: "เริ่มวิ่ง", close: "ปิด", discard: "ทิ้งการวิ่ง"),
            "ro": (plan: "Plan", run: "Alergare liberă", start: "Începe alergarea", close: "Închide", discard: "Șterge alergarea"),
            "es": (plan: "Plan", run: "Carrera libre", start: "Iniciar carrera", close: "Cerrar", discard: "Descartar la carrera"),
            "pt": (plan: "Plano", run: "Corrida livre", start: "Iniciar corrida", close: "Fechar", discard: "Descartar corrida"),
            "it": (plan: "Piano", run: "Corsa libera", start: "Avvia corsa", close: "Chiudi", discard: "Scarta la corsa"),
            "ja": (plan: "プラン", run: "フリーラン", start: "ランを開始", close: "閉じる", discard: "ランを破棄"),
        ][language]!
        // Phones that count and write otherwise than the app's language: numbers, dates and years must follow the app.
        let phone = ["-AppleLocale", language == "th" ? "th_TH@calendar=buddhist" : "en_US"]
        let flags = phone + ["-apex.ui-test-language", language, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
        let buddhistYear = String(Calendar(identifier: .gregorian).component(.year, from: .now) + 543)

        func open(_ more: [String] = []) -> XCUIApplication {
            let app = configuredApp()
            app.launchArguments += more + flags
            app.launch()
            return app
        }
        func texts(_ app: XCUIApplication) -> String { app.debugDescription.replacing(#/0x[0-9a-f]+/#, with: "") }
        func keep(_ name: String, _ app: XCUIApplication, _ page: String? = nil) {
            let name = "\(language)-\(size)-\(name)"
            capture(name)
            let read = page ?? texts(app)
            // A frame, the process number and a random identifier can hold these four digits by chance.
            let seen = read.replacing(#/\{\{.*?\}\}|pid: \d+|identifier: '[^']*'/#, with: "")
            XCTAssertFalse(seen.contains(buddhistYear), "\(name) shows the year \(buddhistYear)")
            let list = XCTAttachment(string: read)
            list.name = name + "-texts"
            list.lifetime = .keepAlways
            add(list)
        }
        func pages(_ name: String, _ app: XCUIApplication, _ count: Int) {
            var last = ""
            // Beside the cards first. A screen that does not move there is swiped further in before it counts as its end.
            var swipes: [CGFloat] = [0.03, 0.14]
            func swipe() {
                // Above the button that a sheet pins to its lower edge.
                app.coordinate(withNormalizedOffset: CGVector(dx: swipes[0], dy: 0.7)).press(
                    forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: swipes[0], dy: 0.2)),
                    withVelocity: 1_000, thenHoldForDuration: 0.15
                )
            }
            for page in 1...count {
                var now = texts(app)
                if now == last, swipes.count == 2 {
                    swipes.removeFirst()
                    swipe()
                    now = texts(app)
                    if now != last { print("PAGES \(name)-\(page) moved only when swiped further in") }
                }
                if now == last { return }
                last = now
                keep("\(name)-\(page)", app, now)
                swipe()
            }
        }
        func portal(_ identifier: String, _ app: XCUIApplication) {
            let tile = app.buttons[identifier].firstMatch
            // The home builds a tile only near the screen, so a tile far down exists after the scroll and not before.
            XCTAssertTrue(app.buttons["portal.nutrition"].firstMatch.waitForExistence(timeout: 8))
            XCTAssertTrue(scrollUntilVisible(tile, in: app), identifier)
            tapClearOfDock(tile)
        }
        func orbit() -> XCUIApplication {
            let app = open(["-fitr-ui-test-orbit-track"])
            portal("portal.orbit", app)
            let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            if alert.waitForExistence(timeout: 3) { alert.buttons["Allow While Using App"].tap() }
            return app
        }

        var app = open(["-apex-ui-test-open-water"])
        XCTAssertTrue(app.buttons["hydration-done"].firstMatch.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 8)  // the body figure is a web page that draws after the screen is there
        pages("water", app, 3)
        app.buttons["hydration-done"].firstMatch.tap()
        pages("today", app, limit)

        app = open()
        portal("portal.nutrition", app)
        XCTAssertTrue(app.otherElements["nutrition-glance-card"].waitForExistence(timeout: 5))
        keep("nutrition", app)
        // At the largest text the day is a list of buttons.
        let breakfast = size == "L" ? app.staticTexts["meal-dayline-title-breakfast"] : app.buttons["meal-dayline-breakfast"]
        XCTAssertTrue(scrollUntilVisible(breakfast, in: app))
        tapClearOfDock(breakfast)
        pages("nutrition-meal-and-stack", app, limit)

        app = open()
        openFirstTrainingDay(app)
        XCTAssertTrue(app.buttons["workout-start-session"].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 12)
        pages("day", app, 4)
        app = open()
        openTrackedDay(app)
        pages("tracked", app, 3)

        for (name, flag) in [("hold", "-fitr-ui-test-hold"), ("exercise", "-fitr-ui-test-posture")] {
            app = openPlayer([flag] + phone, language: language, size: size)
            keep("player-\(name)", app)
            if size == "L" {
                // One line each, side by side: two lines of the button's text are 41 points high.
                let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".+ 1 .+ 2")).firstMatch
                XCTAssertLessThan(counter.frame.height, 24, "\(language) \(counter.label)")
                XCTAssertLessThan(app.buttons["workout-skip-active-set"].frame.height, 30, language)
            }
        }
        finishCircuitRound(in: app)
        pages("player-rest", app, 2)

        app = openFinishedLSitReceipt(flags)
        pages("receipt", app, limit)

        app = open()
        openPlan("portal.main", in: app)
        XCTAssertTrue(scrollUntilVisible(app.buttons["calendar-previous-month"], in: app))
        pages("calendar", app, 2)

        app = open(["-fitr-ui-test-avatar-history"])
        portal("portal.avatar", app)
        pages("avatar", app, limit * 2)

        XCUIApplication().resetAuthorizationStatus(for: .location)
        app = orbit()
        pages("orbit", app, limit)
        app = orbit()
        let planner = app.buttons[words.plan].firstMatch
        scrollPastMap(to: planner, in: app)
        tapClearOfDock(planner)
        XCTAssertTrue(app.descendants(matching: .any)["orbit.route.map"].firstMatch.waitForExistence(timeout: 8))
        pages("planner", app, 3)
        app = orbit()
        let run = app.buttons[words.run].firstMatch
        scrollPastMap(to: run, in: app)
        tapClearOfDock(run)
        let start = app.buttons[words.start].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        keep("run-ready", app)
        start.tap()
        answerBackgroundLocation()
        keep("run-live", app)
        // An unfinished run would wait on Orbit for the next test.
        app.buttons[words.close].firstMatch.tap()
        let discard = app.buttons[words.discard].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4))
        discard.tap()
        XCUIApplication().resetAuthorizationStatus(for: .location)

        app = open()
        portal("portal.settings", app)
        pages("settings", app, limit)
    }
}
