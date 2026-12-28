import SwiftUI
import XCTest
import Testing
@testable import APEX

@MainActor
struct SponsoredSimpleWorkoutTests {
    @Test(arguments: [false, true], [false, true])
    func retainedPersonalInductionCannotOverrideSponsoredSelection(transition: Bool, main: Bool) {
        let policy = CoachClientPolicy.resolve(relationshipStatus: .active, seatState: .active,
                                               consentedScopes: [.workouts], individualAccess: false)
        let capabilities = CoachAccountCapabilities(coachWorkspace: false, sponsoredClient: true)
        let slug = SimpleHomeLogic.guidedProgramSlug(
            persona: .constantine, mainIsUsable: true, transitionIsUsable: true,
            coachManaged: true, coachIsUsable: false,
            transitionInductionIsUsable: transition, mainInductionIsUsable: main
        )
        #expect(slug == "coach")
        for personalSlug in ["main", "transition", "custom"] {
            #expect(SimpleHomeLogic.canPresentGuidedWorkout(slug: personalSlug, policy: policy,
                                                          capabilities: capabilities) == false)
        }
        #expect(SimpleHomeLogic.canPresentGuidedWorkout(slug: "coach", policy: policy,
                                                      capabilities: capabilities))
    }

    @Test
    func personalSubscriberKeepsInductionAndCoachGraceCannotLaunchPlayer() {
        let personal = CoachClientPolicy.resolve(relationshipStatus: .active, seatState: .active,
                                                 consentedScopes: [.workouts], individualAccess: true)
        let grace = CoachClientPolicy.resolve(relationshipStatus: .grace, seatState: .grace,
                                              consentedScopes: [.workouts], individualAccess: false)
        let capabilities = CoachAccountCapabilities(coachWorkspace: false, sponsoredClient: true)
        let slug = SimpleHomeLogic.guidedProgramSlug(
            persona: .constantine, mainIsUsable: true, transitionIsUsable: true,
            coachManaged: false, transitionInductionIsUsable: true, mainInductionIsUsable: true
        )
        #expect(slug == "transition")
        #expect(SimpleHomeLogic.canPresentGuidedWorkout(slug: slug, policy: personal, capabilities: capabilities))
        #expect(SimpleHomeLogic.canPresentGuidedWorkout(slug: "coach", policy: grace, capabilities: capabilities) == false)
    }

    private func simpleHomeSource() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("APEX/Features/Portal/SimpleHomeView.swift"), encoding: .utf8)
    }

    @Test
    func anOpenWorkoutWhosePlanWentAwayClosesInsteadOfShowingABlankScreen() throws {
        let source = try simpleHomeSource()
        let cover = try #require(source.range(of: ".fullScreenCover(isPresented: $showWorkout)"))
        let end = try #require(source.range(of: ".onChange(of: showWorkout)", range: cover.upperBound..<source.endIndex))
        #expect(source[cover.upperBound..<end.lowerBound].contains("showWorkout = false"))
    }

    @Test
    func theLowerStartCardContinuesAHalfDoneWorkoutInItsOwnMode() throws {
        let source = try simpleHomeSource()
        let card = try #require(source.range(of: "private func workoutShortcut(day: ProgramDay)"))
        let end = try #require(source.range(of: "\n    private ", range: card.upperBound..<source.endIndex))
        let body = source[card.upperBound..<end.lowerBound]
        #expect(!body.contains("workoutIsLite = true") && !body.contains("workoutIsLite = false"))
        #expect(source.contains("?.resumeLite ?? lite"))
    }

    @Test
    func theDashboardLooksADraftUpUnderTheDayItIsPerformedOn() throws {
        // The player saves under today even when tomorrow's page is open; the lookup must use the same day.
        #expect(try !simpleHomeSource().contains("DraftStore.load(userID: ownerID, dayID: day.id, date: today,"))
    }

    @Test
    func simpleViewUsesCompleteSelectionAndChecksDirectPresentation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("APEX/Features/Portal/SimpleHomeView.swift"))
        #expect(source.contains("session.trainingSchedule(on: today)"))
        let cover = try #require(source.range(of: ".fullScreenCover(isPresented: $showWorkout)"))
        let player = try #require(source.range(of: "WorkoutPlayerView(", range: cover.upperBound..<source.endIndex))
        #expect(source[cover.upperBound..<player.lowerBound].contains("SimpleHomeLogic.canPresentGuidedWorkout("))
    }
}

final class SimpleHomeLogicTests: XCTestCase {
    func testJuneSundayResolvesTheMainRestDayWithOptionalWalkAcrossPhasePreviews() throws {
        let data = APEXDebugFixture.juneSunday(), date = "2026-11-08"
        let schedule = SimpleHomeLogic.trainingSchedule(in: data, on: date, coachManaged: false, followsCoach: false, includeCustom: true)
        XCTAssertEqual(schedule.primary, "main")
        for lite in [false, true] {
            let active = try XCTUnwrap(schedule.plans(in: data, on: date, lite: lite).first)
            XCTAssertEqual(active.programDay?.name, "Rest · Full recovery")
            XCTAssertTrue(active.exercises.isEmpty)
            XCTAssertTrue(active.hasWalkOnly)
        }
        let preview = try XCTUnwrap(TrainingPlanEngine.programDays(data, slug: "transition", date: date, lite: false).first)
        XCTAssertEqual(preview.programDay?.name, "Pull B · Heavy Pull 2")
        XCTAssertFalse(preview.exercises.isEmpty)
        let monday = try XCTUnwrap(schedule.plans(in: data, on: "2026-11-09", lite: false).first)
        XCTAssertFalse(monday.exercises.isEmpty)
        XCTAssertFalse(monday.hasWalkOnly)
    }

    @MainActor
    func testScheduleCombinesCustomPrescriptionsWithoutIncludingOneOffReceipts() throws {
        let owner = UUID(), date = Date().apexDateKey
        var data = APEXDebugFixture.dashboard(userID: owner)
        let custom = try XCTUnwrap(data.programs.first { $0.userID == owner && $0.slug == "custom" })
        func day(_ name: String) -> ProgramDay {
            ProgramDay(id: UUID(), userID: owner, programID: custom.id,
                       weekday: APEXDateMath.isoWeekday(date), name: name, dayType: "custom",
                       estimatedMinutes: 45, warmupNote: "", sortOrder: 1)
        }
        let scheduled = day("My circuit"), legacy = day("Manual workout")
        data.programDays += [scheduled, legacy]
        data.exercises.append(Exercise(id: UUID(), userID: owner, programDayID: scheduled.id,
            name: "Squat", sets: 3, repMin: 8, repMax: 12, repUnit: "reps", perSide: false,
            restSeconds: 60, tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "", notes: "",
            incrementKG: 0, isLite: false, optional: false, sortOrder: 1))
        let manual = WorkoutSession(id: UUID(), userID: owner, date: date, programDayID: legacy.id,
            isLite: false, isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
            startedAt: nil, completedAt: nil, notes: ManualWorkout.notes(title: "Unscheduled"))
        data.workoutSessions.append(manual)
        let primary = try XCTUnwrap(data.programDays.first { $0.name == "Upper strength" })
        func ids(primary: String?, includeCustom: Bool) -> [UUID] {
            SimpleHomeLogic.workoutPlans(in: data, primarySlug: primary, includeCustom: includeCustom,
                date: date, lite: false).compactMap { $0.programDay?.id }
        }
        XCTAssertEqual(ids(primary: "main", includeCustom: true), [primary.id, scheduled.id])
        XCTAssertEqual(ids(primary: "main", includeCustom: false), [primary.id])
        XCTAssertEqual(ids(primary: nil, includeCustom: true), [scheduled.id])
        XCTAssertEqual(TrainingInduction.visibleProgramDays(in: data, slug: "custom").map(\.id), [scheduled.id])
        XCTAssertEqual(WorkoutReceipt.history(sessions: [manual], days: data.programDays, date: date, ownerID: owner).first?.session.id, manual.id)
    }

    func testPreviewAndPlayerUseAdjustedPrescriptionForAnyAccountAndRejectAnotherDay() {
        let owner = UUID(), dayID = UUID()
        let day = ProgramDay(id: dayID, userID: owner, programID: UUID(), weekday: 2,
                             name: "My plan", dayType: "strength", estimatedMinutes: 30,
                             warmupNote: "", sortOrder: 0, isActive: true)
        let exercise = Exercise(id: UUID(), userID: owner, programDayID: dayID, name: "Split squat",
                                sets: 5, repMin: 8, repMax: 12, repUnit: "reps", perSide: true,
                                restSeconds: 90, tempoUp: 1, tempoDown: 2, tempoPause: 0,
                                tempoNote: "", notes: "", incrementKG: 1, isLite: false,
                                optional: false, sortOrder: 0)
        let plan = PlannedDay(programDay: day, exercises: [
            PlannedExercise(exercise: exercise, plannedSets: 2, swapped: false)
        ])
        let resolved = SimpleHomeLogic.sessionExercises(plan: plan, ownerID: owner, programDayID: dayID)
        XCTAssertEqual(resolved.count, 1)
        XCTAssertEqual(resolved[0].id, exercise.id)
        XCTAssertEqual(resolved[0].sets, 2, "Use planned sets, not the original five or a doubled per-side count")
        XCTAssertEqual(resolved[0].restSeconds, 90)
        XCTAssertTrue(resolved[0].perSide)
        XCTAssertTrue(SimpleHomeLogic.sessionExercises(plan: plan, ownerID: UUID(), programDayID: dayID).isEmpty)
        XCTAssertTrue(SimpleHomeLogic.sessionExercises(plan: plan, ownerID: owner, programDayID: UUID()).isEmpty)
    }

    func testDailySessionsKeepMorningOfficialAndCardioCompletionIndependent() {
        let owner = UUID(), foreignOwner = UUID(), programID = UUID()
        let date = "2026-11-04"
        func plan(_ name: String, ownerID: UUID? = nil, active: Bool = true) -> PlannedDay {
            let ownerID = ownerID ?? owner
            let day = ProgramDay(id: UUID(), userID: ownerID, programID: programID,
                                 weekday: 3, name: name, dayType: "push", estimatedMinutes: 20,
                                 warmupNote: "", sortOrder: 0, isActive: active)
            let exercise = Exercise(id: UUID(), userID: ownerID, programDayID: day.id, name: "Push-up",
                                    sets: 3, repMin: 8, repMax: 12, repUnit: "reps", perSide: false,
                                    restSeconds: 90, tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "", notes: "",
                                    incrementKG: 0, isLite: false, optional: false, sortOrder: 0)
            return PlannedDay(programDay: day, exercises: [PlannedExercise(exercise: exercise, plannedSets: 3, swapped: false)])
        }
        let plans = [plan("AM · Morning circle"), plan("Pull A · Strength"), plan("Focus T25")]
        let ids = plans.map { $0.programDay!.id }
        func receipt(_ dayID: UUID, ownerID: UUID? = nil, on date: String = "2026-11-04", completed: Bool = true) -> WorkoutSession {
            WorkoutSession(id: UUID(), userID: ownerID ?? owner, date: date, programDayID: dayID,
                           isLite: false, isDeload: false, isEventRecovery: false, completed: completed,
                           qualityScore: 1, startedAt: nil, completedAt: nil, notes: "")
        }
        let morningReceipt = receipt(ids[0])
        let receipts = [morningReceipt, receipt(ids[1], on: "2026-11-03"),
                        receipt(ids[1], ownerID: foreignOwner), receipt(ids[2], completed: false), receipt(UUID())]
        let rows = SimpleHomeLogic.dailyGuidedSessions(plans: plans, sessions: receipts, ownerID: owner, date: date,
                                                      resumableModes: [ids[2]: true])
        XCTAssertEqual(rows.map(\.id), ids)
        XCTAssertEqual(rows.map(\.statusLabel), ["Completed", "Start", "Continue"])
        XCTAssertEqual(rows[0].completedSessionID, morningReceipt.id)
        XCTAssertEqual(rows[2].resumeLite, true)
        XCTAssertEqual(SimpleHomeLogic.nextSession(rows, selected: ids[0])?.id, ids[1], "A finished session is not offered again.")
        XCTAssertEqual(SimpleHomeLogic.nextSession(rows, selected: ids[2])?.id, ids[2])
        XCTAssertNil(SimpleHomeLogic.nextSession(Array(rows.prefix(1)), selected: nil))
        XCTAssertFalse(rows.allSatisfy { $0.completedSessionID != nil })
        XCTAssertTrue(SimpleHomeLogic.dailyGuidedSessions(plans: plans, sessions: ids.map { receipt($0) }, ownerID: owner, date: date)
            .allSatisfy { $0.completedSessionID != nil })
        XCTAssertTrue(SimpleHomeLogic.dailyGuidedSessions(plans: plans, sessions: receipts, ownerID: owner, date: "2026-11-05")
            .allSatisfy { $0.statusLabel == "Start" })
        let extraPlans = [plans[0], plans[0], plan("Foreign", ownerID: foreignOwner), plan("Old", active: false),
                          PlannedDay(programDay: plans[1].programDay)]
        XCTAssertEqual(SimpleHomeLogic.dailyGuidedSessions(plans: extraPlans, sessions: [], ownerID: owner, date: date).count, 1)
        XCTAssertTrue(SimpleHomeLogic.dailyGuidedSessions(plans: plans, sessions: [], ownerID: nil, date: date).isEmpty)
    }

    func testFitnessPlanIntroductionPersistsOnlyAfterBothPhaseSubtitlesAppear() {
        var state = FitnessPlanDisclosureState()

        state.toggle(introductionSeen: false)

        XCTAssertTrue(state.expanded)
        XCTAssertTrue(state.showsIntroduction)
        XCTAssertEqual(state.presentedIntroductionPhases, [])
        XCTAssertNil(state.activeInfo)
        XCTAssertFalse(state.recordIntroductionPresented(for: .transition))
        XCTAssertEqual(state.presentedIntroductionPhases, [.transition])
        XCTAssertTrue(state.recordIntroductionPresented(for: .main))
        XCTAssertEqual(state.presentedIntroductionPhases, [.transition, .main])
        XCTAssertFalse(state.recordIntroductionPresented(for: .main))
    }

    func testFitnessPlanRecurringDisclosureShowsOneInfoTooltipAndCollapsesCleanly() {
        var state = FitnessPlanDisclosureState()

        state.toggle(introductionSeen: true)

        XCTAssertTrue(state.expanded)
        XCTAssertFalse(state.showsIntroduction)
        XCTAssertEqual(state.presentedIntroductionPhases, [])
        state.selectInfo(.transition)
        XCTAssertEqual(state.activeInfo, .transition)
        state.selectInfo(.main)
        XCTAssertEqual(state.activeInfo, .main)
        state.selectInfo(.main)
        XCTAssertNil(state.activeInfo)

        state.toggle(introductionSeen: true)
        XCTAssertEqual(state, FitnessPlanDisclosureState())
    }

    func testFitnessPlanIntroductionNeverShowsInfoControlsAtTheSameTime() {
        var state = FitnessPlanDisclosureState()

        state.toggle(introductionSeen: false)
        state.selectInfo(.transition)

        XCTAssertTrue(state.showsIntroduction)
        XCTAssertNil(state.activeInfo)
    }

    func testInterfaceModeReadsSharedWebSettingsContract() {
        let userID = UUID()
        var settings = UserSettings(
            userID: userID,
            voiceOn: true,
            ticksOn: true,
            notificationsOn: false,
            guardianFactor: 1.4,
            addons: [:]
        )

        XCTAssertEqual(PortalUIMode.current(from: settings), .advanced)
        settings.addons["uiMode"] = .string("simple")
        XCTAssertEqual(PortalUIMode.current(from: settings), .simple)
    }

    func testCompletionIsRoundedAndClamped() {
        XCTAssertEqual(SimpleHomeLogic.completion(completed: 0, total: 0), 100)
        XCTAssertEqual(SimpleHomeLogic.completion(completed: 2, total: 3), 67)
        XCTAssertEqual(SimpleHomeLogic.completion(completed: 12, total: 10), 100)
        XCTAssertEqual(SimpleHomeLogic.completion(completed: -1, total: 10), 0)
    }

    func testDailyProgressCombinesUsefulPillarsAndWeightsLeanRecompActivity() {
        XCTAssertEqual(
            SimpleHomeLogic.dailyProgress(
                completedMeals: 1,
                totalMeals: 2,
                consumedKcal: 1_000,
                targetKcal: 2_000,
                consumedProteinG: 75,
                targetProteinG: 150,
                consumedCarbsG: 100,
                targetCarbsG: 200,
                consumedFatG: 30,
                targetFatG: 60,
                waterL: 1.35,
                waterTargetL: 3,
                workoutScheduled: true,
                workoutCompleted: true,
                activityProgress: 0.5,
                supplements: [
                    ("Creatine monohydrate", true),
                    ("Whey isolate", false),
                    ("Magnesium glycinate", false),
                ],
                goal: .recomp
            ),
            57
        )
    }

    func testSecondarySupplementsNeverLowerDailyProgress() {
        XCTAssertEqual(
            SimpleHomeLogic.dailyProgress(
                completedMeals: 1,
                totalMeals: 1,
                consumedKcal: 2_000,
                targetKcal: 2_000,
                consumedProteinG: 150,
                targetProteinG: 150,
                consumedCarbsG: 200,
                targetCarbsG: 200,
                consumedFatG: 60,
                targetFatG: 60,
                waterL: 2.7,
                waterTargetL: 3,
                workoutScheduled: false,
                workoutCompleted: false,
                activityProgress: 1,
                supplements: [("Magnesium glycinate", false)],
                goal: .maintain
            ),
            100
        )
        XCTAssertTrue(SimpleHomeLogic.isPrimaryDailySupplement("Creatine monohydrate"))
        XCTAssertTrue(SimpleHomeLogic.isPrimaryDailySupplement("Micellar casein"))
        XCTAssertFalse(SimpleHomeLogic.isPrimaryDailySupplement("Magnesium glycinate"))
    }

    func testActivityProgressUsesPersonaAndGoalThresholds() {
        XCTAssertEqual(
            SimpleHomeLogic.activityProgress(
                persona: .constantine, goal: .recomp,
                steps: 0, activeCalories: 250, exerciseMinutes: 0
            ),
            0.5,
            accuracy: 0.001
        )
        XCTAssertEqual(
            SimpleHomeLogic.activityProgress(
                persona: .constantine, goal: .recomp,
                steps: 0, activeCalories: 0, exerciseMinutes: 25
            ),
            1,
            accuracy: 0.001
        )
        XCTAssertEqual(
            SimpleHomeLogic.activityProgress(
                persona: .june, goal: .recomp,
                steps: 0, activeCalories: 175, exerciseMinutes: 0
            ),
            0.5,
            accuracy: 0.001
        )
    }

    func testACutInAnySlotGetsTheDeficitsActivityGoal() throws {
        let ownerID = UUID()
        var person = try XCTUnwrap(APEXDebugFixture.dashboard(userID: ownerID).profile)
        let fatLoss = UserSettings(
            userID: ownerID, voiceOn: false, ticksOn: false, notificationsOn: false, guardianFactor: 1,
            addons: ["training_induction": .object(["goal": .string("fat_loss"), "plan_weeks": .number(12)])]
        )
        for slot in Goal.allCases {
            (person.goal, person.weightKG) = (slot, 70)
            XCTAssertEqual(NutritionGoalPolicy.energyGoal(for: person, settings: fatLoss), .recomp)
            XCTAssertEqual(
                SimpleHomeLogic.activityProgress(
                    persona: .iulian, goal: NutritionGoalPolicy.energyGoal(for: person, settings: fatLoss),
                    steps: 0, activeCalories: 250, exerciseMinutes: 0
                ),
                0.5, accuracy: 0.001,
                "\(slot) on a fat-loss plan: 250 kcal is half of the 500 kcal a deficit asks for"
            )
            person.weightKG = 55
            XCTAssertEqual(NutritionGoalPolicy.energyGoal(for: person, settings: fatLoss), .maintain, "\(slot), underweight")
        }
        (person.goal, person.weightKG) = (.maintain, 70)
        XCTAssertEqual(NutritionGoalPolicy.energyGoal(for: person, settings: nil), .maintain)
    }

    func testResolvedDailyActivityUsesWearableBurnAndExerciseForItsLevel() {
        let wearable = WearableActivityRecord(
            date: "2026-08-28",
            steps: 0,
            activeCalories: 90,
            exerciseMinutes: 25,
            source: "apple_health",
            updatedAt: "2026-08-28T08:00:00Z"
        )

        let resolved = WearableActivityEngine.resolve(
            persona: .constantine,
            wearable: wearable,
            logs: []
        )

        XCTAssertEqual(resolved.activeCalories, 90)
        XCTAssertEqual(resolved.level, .moderate)
    }

    func testNextActionPrefersLatestDueThenEarliestUpcoming() {
        XCTAssertEqual(SimpleHomeLogic.nextCandidateIndex(times: [420, 720, 1_140], nowMinutes: 800), 1)
        XCTAssertEqual(SimpleHomeLogic.nextCandidateIndex(times: [420, 720, 1_140], nowMinutes: 300), 0)
        XCTAssertNil(SimpleHomeLogic.nextCandidateIndex(times: [], nowMinutes: 800))
    }

    func testBespokeAccountsProjectMainPhaseWithoutChangingOrdinaryAccounts() {
        XCTAssertEqual(
            SimpleHomeLogic.guidedProgramSlug(
                persona: .constantine,
                mainIsUsable: true,
                transitionIsUsable: true
            ),
            "main"
        )
        XCTAssertEqual(
            SimpleHomeLogic.guidedProgramSlug(
                persona: .june,
                mainIsUsable: true,
                transitionIsUsable: true
            ),
            "main"
        )
        XCTAssertEqual(
            SimpleHomeLogic.guidedProgramSlug(
                persona: .constantine,
                mainIsUsable: false,
                transitionIsUsable: true
            ),
            "transition"
        )
        XCTAssertEqual(
            SimpleHomeLogic.guidedProgramSlug(
                persona: .matthew,
                mainIsUsable: true,
                transitionIsUsable: true
            ),
            "transition"
        )
        XCTAssertEqual(
            SimpleHomeLogic.guidedProgramSlug(
                persona: .iulian,
                mainIsUsable: true,
                transitionIsUsable: false
            ),
            "main"
        )
    }

    func testSponsoredOnlyClientNeverFallsBackToAPersonalWorkoutPlan() {
        XCTAssertEqual(
            SimpleHomeLogic.guidedProgramSlug(
                persona: .constantine,
                mainIsUsable: true,
                transitionIsUsable: true,
                coachManaged: true
            ),
            "coach"
        )
        XCTAssertEqual(
            SimpleHomeLogic.guidedProgramSlug(
                persona: .matthew,
                mainIsUsable: false,
                transitionIsUsable: true,
                coachManaged: true
            ),
            "coach"
        )
    }

    func testSeededConstantineSimpleHomeResolvesTheMainWorkout() {
        let data = APEXDebugFixture.dashboard()
        let slug = SimpleHomeLogic.guidedProgramSlug(
            persona: data.profile?.persona,
            mainIsUsable: TrainingInduction.hasUsablePrescription(in: data, slug: "main"),
            transitionIsUsable: TrainingInduction.hasUsablePrescription(in: data, slug: "transition")
        )

        XCTAssertEqual(slug, "main")
        XCTAssertEqual(TrainingInduction.visibleProgramDays(in: data, slug: slug).map(\.name), ["Upper strength"])
    }

    func testCompletedTrainingOpensTheLatestReceiptForThatExactDayAndPrescription() {
        let userID = UUID()
        let dayID = UUID()
        let olderID = UUID()
        let latestID = UUID()
        let sessions = [
            WorkoutSession(
                id: olderID, userID: userID, date: "2026-08-21", programDayID: dayID,
                isLite: false, isDeload: false, isEventRecovery: false, completed: true,
                qualityScore: 1, startedAt: "2026-08-21T17:00:00Z",
                completedAt: "2026-08-21T18:00:00Z", notes: ""
            ),
            WorkoutSession(
                id: UUID(), userID: userID, date: "2026-08-21", programDayID: dayID,
                isLite: false, isDeload: false, isEventRecovery: false, completed: false,
                qualityScore: 1, startedAt: "2026-08-21T19:00:00Z",
                completedAt: nil, notes: ""
            ),
            WorkoutSession(
                id: latestID, userID: userID, date: "2026-08-21", programDayID: dayID,
                isLite: true, isDeload: false, isEventRecovery: false, completed: true,
                qualityScore: 1, startedAt: "2026-08-21T19:30:00Z",
                completedAt: "2026-08-21T20:00:00Z", notes: ""
            ),
            WorkoutSession(
                id: UUID(), userID: userID, date: "2026-08-22", programDayID: dayID,
                isLite: false, isDeload: false, isEventRecovery: false, completed: true,
                qualityScore: 1, startedAt: nil, completedAt: nil, notes: ""
            ),
        ]

        XCTAssertEqual(
            SimpleHomeLogic.completedSessionID(
                sessions: sessions,
                ownerID: userID,
                date: "2026-08-21",
                programDayID: dayID
            ),
            latestID
        )
        XCTAssertNil(
            SimpleHomeLogic.completedSessionID(
                sessions: sessions,
                ownerID: userID,
                date: "2026-08-21",
                programDayID: UUID()
            )
        )
    }

    func testMorningCheckAcceptsWeightWithoutFabricatingAnAppleSleepScore() {
        let metric = MorningCheckLogic.entry(
            sleep: "",
            recovery: "",
            weight: "87,4",
            source: "apple",
            weightUnit: .kilograms
        )

        XCTAssertEqual(metric.weightKG, 87.4)
        XCTAssertNil(metric.sleepScore)
        XCTAssertNil(metric.recoveryScore)
        XCTAssertEqual(metric.refused, [])

        let imperial = MorningCheckLogic.entry(
            sleep: "57",
            recovery: "",
            weight: "192.7",
            source: "apple",
            weightUnit: .pounds
        )
        XCTAssertEqual(imperial.sleepScore, 57)
        XCTAssertEqual(imperial.weightKG ?? 0, 87.41, accuracy: 0.02)
    }

    func testMorningCheckKeepsWhatIsValidAndNamesTheRest() {
        func entry(_ sleep: String, _ recovery: String, _ weight: String, source: String = "other") -> MorningCheckLogic.Entry {
            MorningCheckLogic.entry(sleep: sleep, recovery: recovery, weight: weight, source: source, weightUnit: .kilograms)
        }
        XCTAssertEqual(entry("70", "", "87,4"), .init(weightKG: 87.4, refused: [.recovery]))
        XCTAssertEqual(entry("", "64", "87,4"), .init(weightKG: 87.4, refused: [.sleep]))
        XCTAssertEqual(entry("70", "64", "900"), .init(sleepScore: 70, recoveryScore: 64, refused: [.weight]))
        XCTAssertEqual(entry("170", "", "87.4", source: "apple"), .init(weightKG: 87.4, refused: [.sleep]))
        XCTAssertEqual(entry("70", "", "", source: "apple"), .init(sleepScore: 70))
        XCTAssertEqual(entry("", "", ""), .init(refused: [.sleep, .recovery, .weight]))
    }

    func testTheDaysWeightIsTypedOrMeasuredOrTheLastOneKnown() {
        let owner = UUID(), day = "2026-12-28"
        func measured(_ kg: Double, _ date: String, of user: UUID) -> HealthMetric {
            HealthMetric(id: UUID(), userID: user, date: date, weightKG: kg, vo2Max: nil, restingHeartRate: nil)
        }
        var data = APEXDebugFixture.dashboard(userID: owner)
        (data.dailyLogs, data.healthMetrics) = ([], [])
        data.profile?.weightKG = 80
        XCTAssertEqual(MorningCheckLogic.weight(on: day, data: data), .last(80), "from the first setup")
        data.healthMetrics = [measured(72.4, "2026-12-27", of: owner), measured(99, day, of: UUID())]
        XCTAssertEqual(MorningCheckLogic.weight(on: day, data: data), .last(72.4), "yesterday's reading is not today's weight")
        data.healthMetrics.append(measured(72.4, day, of: owner))
        XCTAssertEqual(MorningCheckLogic.weight(on: day, data: data), .measured(72.4), "the same weight on two mornings is still a reading")
        data.dailyLogs = [MorningCheckLogic.applyingWeight(73, to: nil, userID: owner, date: day, activityMode: "quick")]
        XCTAssertEqual(MorningCheckLogic.weight(on: day, data: data), .typed(73), "what the person typed wins")
        XCTAssertEqual(MorningCheckLogic.weight(on: "2026-12-27", data: data), .measured(72.4))
    }

    func testAWeightFromAppleHealthLeavesNothingToEnterAndNothingToStore() {
        func entry(_ sleep: String, _ weight: String) -> MorningCheckLogic.Entry {
            MorningCheckLogic.entry(
                sleep: sleep, recovery: "", weight: weight, source: "apple", weightUnit: .kilograms, weightIsMeasured: true
            )
        }
        XCTAssertEqual(entry("", ""), .init())
        XCTAssertEqual(entry("70", ""), .init(sleepScore: 70))
        XCTAssertEqual(entry("", "72.9"), .init(weightKG: 72.9))
    }

    func testMinusAndPlusStartFromTheFieldOrTheLastWeightKnown() {
        func step(_ typed: String, _ up: Bool, _ unit: WeightUnit = .kilograms, from: Double? = 72.4, _ locale: String = "en_US") -> String? {
            MorningCheckLogic.steppedWeight(typed, up: up, from: from, unit: unit, locale: Locale(identifier: locale))
        }
        XCTAssertEqual(step("", true), "72.5")
        XCTAssertEqual(step("", false), "72.3")
        XCTAssertEqual(step("80", true), "80.1", "what stands in the field counts")
        XCTAssertEqual(step("72,5", true, .kilograms, from: nil, "de_DE"), "72,6")
        XCTAssertEqual(step("", true, .pounds), "159.8")
        XCTAssertEqual(step("300", true), "300.0")
        XCTAssertEqual(step("30", false), "30.0")
        XCTAssertNil(step("", true, from: nil))
        var weight = "72.4"
        for _ in 0..<30 { weight = step(weight, true) ?? "" }
        XCTAssertEqual(weight, "75.4", "thirty taps are three kilograms")
    }

    @MainActor
    func testEveryWeightFieldTakesTheWeightsTheTargetsAccept() async throws {
        func weight(_ typed: String, _ unit: WeightUnit) -> Double? {
            MorningCheckLogic.entry(sleep: "", recovery: "", weight: typed, source: "apple", weightUnit: unit).weightKG
        }
        for typed in ["30", "300", "300,0"] { XCTAssertNotNil(weight(typed, .kilograms), typed) }
        for typed in ["29.9", "300.1", "340"] { XCTAssertNil(weight(typed, .kilograms), typed) }
        for typed in ["67", "661"] { XCTAssertNotNil(weight(typed, .pounds), typed) }
        for typed in ["66", "662"] { XCTAssertNil(weight(typed, .pounds), typed) }

        var briefing = ProgressCaptureIntent()
        briefing.typedWeight = "340"
        XCTAssertNil(briefing.resolvedWeightKG)
        briefing.weightUnit = .pounds
        XCTAssertEqual(try XCTUnwrap(briefing.resolvedWeightKG), 154.22, accuracy: 0.01, "340 lb is a weight the targets accept")

        let session = AppSession(developerSandboxRole: .coach)
        defer { session.invalidateDeveloperSandbox() }
        let operation = try XCTUnwrap(session.accountOperationLease())
        session.data = APEXDebugFixture.dashboard(userID: operation.ownerID)
        let before = session.data.dailyLogs
        try await session.saveMorningWeight(340, on: .now, operation: operation)
        XCTAssertEqual(session.data.dailyLogs, before)
    }

    func testATypedNumberIsReadWithACommaAPointOrTheDigitsOfThePhone() {
        for typed in ["4,5", "4.5", " 4,5 ", "٤٫٥", "๔.๕"] {
            XCTAssertEqual(Double(typed: typed), 4.5, typed)
        }
        for typed in ["", ",", "4,5,6", "four", "inf", "NaN"] {
            XCTAssertNil(Double(typed: typed), typed)
        }
        for typed in ["45", " 45 ", "٤٥", "۴۵", "४५", "๔๕"] { XCTAssertEqual(Int(typed: typed), 45, typed) }
        for typed in ["", "4.5", "٤٫٥", "8.000", "four"] { XCTAssertNil(Int(typed: typed), typed) }
    }

    /// The keyboard follows the phone and the field follows the app, so "4,5" in English was stored as 4.
    func testANumberFieldKeepsTheFractionOfAnyKeyboardAndReadsBackWhatItShows() throws {
        for id in ["en_GB", "de_DE", "de_CH", "th_TH", "ar_SA"] {
            let style = TypedNumberStyle(fraction: 0...2).locale(Locale(identifier: id))
            for typed in ["4,5", "4.5", "٤٫٥", "۴٫۵", "४.५"] { XCTAssertEqual(try style.parseStrategy.parse(typed), 4.5, "\(id) \(typed)") }
            for value in [0, 0.25, 42.5, 1_250, 12_345.75] {
                XCTAssertEqual(try style.parseStrategy.parse(style.format(value)), value, "\(id) \(style.format(value))")
            }
            XCTAssertThrowsError(try style.parseStrategy.parse(""))
        }
        XCTAssertEqual(TypedNumberStyle(fraction: 1...1).locale(Locale(identifier: "de_DE")).format(5), "5,0")
    }

    /// The system's number field put the last readable number back when the page was drawn again: "60" cleared and typed
    /// over with "42.5" was stored as 62.5 or 642.5.
    @MainActor
    func testANumberFieldStaysClearedWhileThePageIsDrawnAgain() async throws {
        func field(in view: UIView) -> UITextField? { view as? UITextField ?? view.subviews.lazy.compactMap(field).first }
        func pause() async throws { try await Task.sleep(for: .milliseconds(80)) }
        let page = NumberPage()
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        let host = UIHostingController(rootView: NumberPageView(page: page))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await pause()
        let amount = try XCTUnwrap(field(in: host.view))
        XCTAssertEqual(amount.text, "60")

        amount.becomeFirstResponder()
        amount.selectedTextRange = amount.textRange(from: amount.endOfDocument, to: amount.endOfDocument)
        for _ in 0..<2 { amount.deleteBackward(); try await pause() }
        for _ in 0..<5 { page.drawn += 1; try await pause() }
        XCTAssertEqual(amount.text, "")
        XCTAssertEqual(page.amount, 60, "the 6 was only on the way to the empty field")
        for key in ["4", "2", ",", "5"] { amount.insertText(key); page.drawn += 1; try await pause() }
        XCTAssertEqual(amount.text, "42,5")
        XCTAssertEqual(page.amount, 42.5)

        page.amount = 7
        try await pause()
        XCTAssertEqual(amount.text, "7", "a stepper beside the field")
        amount.deleteBackward()
        try await pause()
        amount.resignFirstResponder()
        try await pause()
        XCTAssertEqual(amount.text, "7", "left empty, it shows the stored number")
        XCTAssertEqual(page.amount, 7)

        page.amount = 0
        try await pause()
        XCTAssertEqual(amount.text, "0")
        amount.becomeFirstResponder()
        try await pause()
        XCTAssertEqual(amount.text, "", "a stored 0 does not stay behind the caret")
        for key in ["3", "5", "0"] { amount.insertText(key); try await pause() }
        XCTAssertEqual(page.amount, 350)

        amount.resignFirstResponder()
        page.emptied = 0
        try await pause()
        amount.becomeFirstResponder()
        amount.selectedTextRange = amount.textRange(from: amount.endOfDocument, to: amount.endOfDocument)
        for _ in 0..<3 { amount.deleteBackward(); try await pause() }
        XCTAssertEqual(page.amount, 0, "a deleted watch reading is no reading")
    }

    func testMorningWeightPreservesExistingDailyNutritionFacts() {
        let userID = UUID()
        let existing = DailyLog(
            id: UUID(), userID: userID, date: "2026-08-25",
            kcal: 1_900, proteinG: 160, fatG: 65, carbsG: 210,
            waterL: 2.4, estimatedTDEE: 2_600, computedPAL: 1.55,
            activityMode: "precise", weightKG: 88
        )

        let updated = MorningCheckLogic.applyingWeight(
            87.4,
            to: existing,
            userID: userID,
            date: "2026-08-25",
            activityMode: "quick"
        )

        XCTAssertEqual(updated.id, existing.id)
        XCTAssertEqual(updated.kcal, 1_900)
        XCTAssertEqual(updated.proteinG, 160)
        XCTAssertEqual(updated.waterL, 2.4)
        XCTAssertEqual(updated.activityMode, "precise")
        XCTAssertEqual(updated.weightKG, 87.4)
    }

    func testIdentityHidesOnlyAPersonaThatDuplicatesTheDisplayName() {
        XCTAssertFalse(ProfileIdentityPresentation.showsPersona(
            displayName: "Constantine", personaName: "CONSTANTINE"
        ))
        XCTAssertFalse(ProfileIdentityPresentation.showsPersona(
            displayName: "Iulian", personaName: "IULIÁN"
        ))
        XCTAssertTrue(ProfileIdentityPresentation.showsPersona(
            displayName: "Iulian-Andrei", personaName: "Iulian"
        ))
    }
}

@MainActor @Observable
private final class NumberPage {
    var amount = 60.0
    var drawn = 0
    var emptied: Double?
}

/// A number field on a page that is drawn again and again.
private struct NumberPageView: View {
    @Bindable var page: NumberPage

    var body: some View {
        VStack {
            Text(verbatim: "\(page.drawn)")
            TypedNumberField(title: "Amount", value: Binding(get: { _ = page.drawn; return page.amount }, set: { page.amount = $0 }), fraction: 0...2, emptied: page.emptied)
        }
        .environment(\.locale, Locale(identifier: "en_GB"))
    }
}
