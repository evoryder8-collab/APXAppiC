import XCTest
@testable import APEX

final class ExerciseLoggingTests: XCTestCase {
    func testNativeGeneratedCatalogueMatchesTheWebKindBreakdown() {
        var counts: [ExerciseLoggingKind: Int] = [:]
        for movement in MovementTiming.cataloguedMovements {
            let kind = ExerciseLogging.descriptor(for: movement).kind
            counts[kind, default: 0] += 1
        }

        XCTAssertEqual(MovementTiming.cataloguedMovements.count, 550)
        XCTAssertEqual(counts[.strength], 242)
        XCTAssertEqual(counts[.bodyweight], 133)
        XCTAssertEqual(counts[.isometric], 17)
        XCTAssertEqual(counts[.carry], 24)
        XCTAssertEqual(counts[.cardio], 15)
        XCTAssertEqual(counts[.mobility], 91)
        XCTAssertEqual(counts[.interval], 28)
        XCTAssertNil(counts[.circuit], "the one catalogued sequence is a mobility flow")
    }

    func testOwnRecoveryRoutineCanBeLoggedAsDone() throws {
        let owner = UUID()
        var data = DashboardData.empty
        data.programs = [Program(id: UUID(), userID: owner, slug: "main", name: "Main Phase", description: "")]
        let row = try XCTUnwrap(RecoveryPlanner.build(
            data: data, ownerID: owner, startDate: "2026-09-02", target: .flexibility, source: .external
        ).exercises.first)
        let draft = TrackedWorkout.setInputs(for: [row])[0]

        XCTAssertTrue(ExerciseLogging.descriptor(movementNamed: row.name, movementID: row.movementID).isSupported)
        XCTAssertTrue(TrackedWorkout.isReadyToFinish([draft]), "finishing your own routine needs no skip")
        // Finished with no time typed, the saved row is still mobility work the Avatar credits.
        var saved = FBWorkoutLog(
            id: "own", sessionID: "session", exerciseID: nil, exerciseName: draft.exerciseName,
            weightKG: draft.weightKG, skipped: draft.skipped, overrideFlag: false,
            movementID: draft.movementID, reps: draft.reps, durationSeconds: draft.durationSeconds)
        saved.performedTypes = MovementTiming.performedWorkoutTypes(for: saved)
        XCTAssertEqual(saved.performedTypes, [.mobility])
        XCTAssertTrue(saved.hasRecordedWork(current: false), "a session with no recorded work earns nothing")
        XCTAssertEqual(
            SessionBriefing.knowledgeContext(
                dayType: "mobility", exerciseNames: [row.name], date: nil,
                completedSessionDates: [], completedSessionCount: 0, addons: nil
            ).movementFamilies,
            [.mobility]
        )
    }

    func testResolverClassifiesCanonicalMovementMetadataWithoutStoredKind() {
        let cases: [(String, ExerciseLoggingKind)] = [
            ("Romanian Deadlift", .strength),
            ("Pull-Up", .bodyweight),
            ("Plank", .isometric),
            ("Farmer's Carry", .carry),
            ("Stationary Bike", .cardio),
            ("Treadmill Walk", .cardio),
            ("Assault Bike Sprint", .cardio),
            ("ASSAULT BIKE SPRINT", .cardio),
            ("Couch Stretch", .mobility),
            ("Burpee", .interval),
            ("Sun Salutation A", .mobility),
        ]

        for (name, expected) in cases {
            XCTAssertEqual(
                ExerciseLogging.descriptor(movementNamed: name).kind,
                expected,
                name
            )
        }
    }

    func testDescriptorsExposeOnlyFactsThatMovementCanProduce() {
        XCTAssertEqual(
            ExerciseLogging.descriptor(movementNamed: "Pull-Up").fields,
            [.reps, .signedLoad, .rir]
        )
        XCTAssertEqual(
            ExerciseLogging.descriptor(movementNamed: "Box Jump").fields,
            [.contacts]
        )
        XCTAssertEqual(
            ExerciseLogging.descriptor(movementNamed: "Plank").fields,
            [.duration, .signedLoad]
        )
        XCTAssertEqual(
            ExerciseLogging.descriptor(movementNamed: "Farmer's Carry").fields,
            [.duration, .distance, .signedLoad]
        )
        XCTAssertEqual(
            ExerciseLogging.descriptor(movementNamed: "Stationary Bike").fields,
            [.duration, .distance]
        )
        XCTAssertEqual(
            ExerciseLogging.descriptor(movementNamed: "Couch Stretch").fields,
            [.duration, .completion]
        )
        XCTAssertEqual(
            ExerciseLogging.descriptor(movementNamed: "Burpee").fields,
            [.rounds, .work, .recovery]
        )
        XCTAssertEqual(
            ExerciseLogging.descriptor(movementNamed: "Sun Salutation A").fields,
            [.duration, .completion]
        )
        XCTAssertFalse(groupedRounds.isSupported, "a sequence that is not a mobility flow still waits for grouped rounds")
    }

    func testOnlyAMovementThatNeedsDumbbellsAsksForTheWeightOfOneDumbbell() {
        for name in ["Hammer Curl", "Dumbbell Curl", "Goblet Squat", "Lateral Raise"] {
            XCTAssertTrue(ExerciseLogging.descriptor(movementNamed: name).loadIsPerDumbbell, name)
        }
        XCTAssertTrue(
            ExerciseLogging.descriptor(
                movementNamed: "Incline-Bench Overhead Press", movementID: "dumbbell_overhead_press"
            ).loadIsPerDumbbell,
            "a plan's own name for the exercise is recognised by its movement"
        )
        for name in ["Barbell Bench Press", "Pull-Up", "Band Face Pull", "Plank", "Jefferson Curl", "Suitcase Hold"] {
            XCTAssertFalse(ExerciseLogging.descriptor(movementNamed: name).loadIsPerDumbbell, name)
        }
    }

    func testWeightTipMatchesTheLoggedVariantOncePerAccountAndCategory() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = UUID()
        func tip(_ name: String, _ id: String? = nil) -> ExerciseLoadTip {
            ExerciseLogging.descriptor(movementNamed: name, movementID: id).loadTip
        }
        XCTAssertEqual(tip("Dumbbell Curl"), .pair)
        XCTAssertEqual(tip("Flying Lunge", "flying_lunge"), .single)
        XCTAssertEqual(tip("Single-Leg Romanian Deadlift · One Dumbbell", "single_leg_romanian_deadlift"), .single)
        XCTAssertEqual(tip("Single-Leg Romanian Deadlift · Two Dumbbells", "single_leg_romanian_deadlift"), .pair)
        XCTAssertEqual(tip("Barbell Shrug", "shrug"), .barbell)
        XCTAssertEqual(tip("Machine Chest Press"), .machine)
        XCTAssertEqual(tip("Push-Up", "push_up"), .bodyweight)
        XCTAssertTrue(tip("Dumbbell Curl").firstUse(owner: owner, defaults: defaults))
        XCTAssertFalse(tip("Hammer Curl").firstUse(owner: owner, defaults: defaults))
        XCTAssertTrue(tip("Flying Lunge", "flying_lunge").firstUse(owner: owner, defaults: defaults))
        XCTAssertFalse(tip("Goblet Squat").firstUse(owner: owner, defaults: defaults))
        XCTAssertTrue(tip("Dumbbell Curl").firstUse(owner: UUID(), defaults: defaults))
    }

    func testEveryMovementThatNeedsDumbbellsSaysHowManyOneRepMoves() {
        for id in Set(ExerciseCatalog.all.map(\.movementID)) {
            let count = ExerciseCatalog.dumbbellsPerRep(movementID: id)
            if ExerciseCatalog.usesDumbbells(movementID: id) {
                XCTAssertTrue(count == 1 || count == 2, "\(id) needs dumbbells, so one rep moves one or two")
            } else {
                XCTAssertNil(count, "\(id) needs no dumbbells")
            }
        }
        XCTAssertEqual(ExerciseCatalog.dumbbellsPerRep(movementID: "dumbbell_bench_press"), 2)
        XCTAssertEqual(ExerciseCatalog.dumbbellsPerRep(movementID: "goblet_squat"), 1)
        XCTAssertEqual(ExerciseCatalog.dumbbellsPerRep(movementID: "one_arm_dumbbell_row"), 1)
        XCTAssertEqual(ExerciseCatalog.dumbbellsPerRep(movementID: "bulgarian_split_squat"), 2)
    }

    func testPaceIsDerivedOnlyFromDistanceAndDuration() {
        XCTAssertEqual(
            ExerciseLogging.derivedPaceSecondsPerKilometre(
                distanceMeters: 5_000,
                durationSeconds: 1_500
            ),
            300
        )
        XCTAssertNil(
            ExerciseLogging.derivedPaceSecondsPerKilometre(
                distanceMeters: 0,
                durationSeconds: 1_500
            )
        )
        XCTAssertNil(
            ExerciseLogging.derivedPaceSecondsPerKilometre(
                distanceMeters: 5_000,
                durationSeconds: 0
            )
        )
        XCTAssertEqual(
            ExerciseLogging.factSummary(log(
                exerciseName: "Stationary Bike",
                durationSeconds: 1_500,
                distanceMeters: 5_000
            )).last,
            "5:00 /km"
        )
    }

    func testStrengthAndBodyweightProgressUseOneSignedLoadAxis() {
        let strength = ExerciseLogging.descriptor(movementNamed: "Romanian Deadlift")
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 50, reps: 8),
                current: log(weightKG: 50, reps: 9),
                descriptor: strength
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 50, reps: 8),
                current: log(weightKG: 52.5, reps: 8),
                descriptor: strength
            ),
            .improved
        )

        let bodyweight = ExerciseLogging.descriptor(movementNamed: "Pull-Up")
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: -20, reps: 5),
                current: log(weightKG: -15, reps: 5),
                descriptor: bodyweight
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 0, reps: 5),
                current: log(weightKG: 5, reps: 5),
                descriptor: bodyweight
            ),
            .improved
        )
    }

    func testIsometricAndCarryProgressRequireNoDoseRegression() {
        let isometric = ExerciseLogging.descriptor(movementNamed: "Plank")
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 10, durationSeconds: 30),
                current: log(weightKG: 10, durationSeconds: 35),
                descriptor: isometric
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 10, durationSeconds: 30),
                current: log(weightKG: 12, durationSeconds: 30),
                descriptor: isometric
            ),
            .improved
        )

        let carry = ExerciseLogging.descriptor(movementNamed: "Farmer's Carry")
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 24, distanceMeters: 20),
                current: log(weightKG: 24, distanceMeters: 25),
                descriptor: carry
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 24, durationSeconds: 30),
                current: log(weightKG: 28, durationSeconds: 30),
                descriptor: carry
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 24, distanceMeters: 20),
                current: log(weightKG: 24, durationSeconds: 30),
                descriptor: carry
            ),
            .incomparable
        )
    }

    func testCardioProgressDerivesPerformanceFromTwoMeasuredFacts() {
        let cardio = ExerciseLogging.descriptor(movementNamed: "Stationary Bike")
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(durationSeconds: 1_500, distanceMeters: 5_000),
                current: log(durationSeconds: 1_440, distanceMeters: 5_000),
                descriptor: cardio
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(durationSeconds: 1_500, distanceMeters: 5_000),
                current: log(durationSeconds: 1_500, distanceMeters: 5_200),
                descriptor: cardio
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(durationSeconds: 1_800, distanceMeters: 5_000),
                current: log(durationSeconds: 3_000, distanceMeters: 10_000),
                descriptor: cardio
            ),
            .improved
        )
    }

    func testStrengthProgressRequiresReportedEffortAndComparableLoad() {
        let strength = ExerciseLogging.descriptor(movementNamed: "Romanian Deadlift")
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: 80, reps: 8, rir: nil),
                current: log(weightKG: 80, reps: 9, rir: nil),
                descriptor: strength
            ),
            .incomparable
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(weightKG: nil, reps: 8, rir: 2),
                current: log(weightKG: 80, reps: 8, rir: 2),
                descriptor: strength
            ),
            .incomparable
        )
    }

    func testIntervalProgressRespectsRoundsWorkAndRecovery() {
        let interval = ExerciseLogging.descriptor(movementNamed: "Burpee")
        let baseline = log(rounds: 8, workSeconds: 30, recoverySeconds: 30)

        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: baseline,
                current: log(rounds: 9, workSeconds: 30, recoverySeconds: 30),
                descriptor: interval
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: baseline,
                current: log(rounds: 8, workSeconds: 35, recoverySeconds: 30),
                descriptor: interval
            ),
            .improved
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: baseline,
                current: log(rounds: 8, workSeconds: 30, recoverySeconds: 25),
                descriptor: interval
            ),
            .improved
        )
    }

    func testProductionHistoryPathReportsCardioProgressFromPreviousMatchingSet() {
        let userID = UUID()
        let oldSessionID = UUID()
        let newSessionID = UUID()
        let previous = log(
            userID: userID,
            sessionID: oldSessionID,
            exerciseName: "Stationary Bike",
            movementID: "cycle_stationary",
            durationSeconds: 1_500,
            distanceMeters: 5_000
        )
        let current = log(
            userID: userID,
            sessionID: newSessionID,
            exerciseName: "Stationary Bike",
            movementID: "cycle_stationary",
            durationSeconds: 1_440,
            distanceMeters: 5_000
        )
        var data = DashboardData.empty
        data.workoutSessions = [
            session(id: oldSessionID, userID: userID, date: "2026-08-20"),
            session(id: newSessionID, userID: userID, date: "2026-08-23")
        ]
        data.workoutLogs = [previous, current]

        XCTAssertEqual(ProgressionEngine.latestProgress(data, current: current), .improved)
    }

    func testProductionHistoryLazilyMatchesLegacyAliasToCanonicalMovementID() {
        let userID = UUID()
        let oldSessionID = UUID()
        let newSessionID = UUID()
        let previous = log(
            userID: userID,
            sessionID: oldSessionID,
            exerciseName: "Pull Ups (different grip)",
            weightKG: 0,
            reps: 8,
            rir: 2
        )
        let current = log(
            userID: userID,
            sessionID: newSessionID,
            exerciseName: "Pull-Up",
            movementID: "pull_up",
            weightKG: 0,
            reps: 9,
            rir: 2
        )
        var data = DashboardData.empty
        data.workoutSessions = [
            session(id: oldSessionID, userID: userID, date: "2026-08-20"),
            session(id: newSessionID, userID: userID, date: "2026-08-23")
        ]
        data.workoutLogs = [previous, current]

        XCTAssertEqual(ProgressionEngine.latestProgress(data, current: current), .improved)
    }

    func testMobilityAndContactWorkProduceAdherenceWithoutAutomaticOverload() {
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(durationSeconds: 30),
                current: log(durationSeconds: 45),
                descriptor: ExerciseLogging.descriptor(movementNamed: "Couch Stretch")
            ),
            .adherence
        )
        XCTAssertEqual(
            ProgressionEngine.compare(
                previous: log(reps: 5),
                current: log(reps: 8),
                descriptor: ExerciseLogging.descriptor(movementNamed: "Box Jump")
            ),
            .adherence
        )
    }

    func testSupplementaryLoadAndRIRCannotCompleteAnOtherwiseBlankSet() {
        let strength = ExerciseLogging.descriptor(movementNamed: "Romanian Deadlift")
        XCTAssertFalse(ExerciseLogging.hasPrimaryFacts(
            descriptor: strength, reps: nil, durationSeconds: nil, distanceMeters: nil,
            contacts: nil, rounds: nil, workSeconds: nil
        ))
        XCTAssertTrue(ExerciseLogging.hasPrimaryFacts(
            descriptor: strength, reps: 8, durationSeconds: nil, distanceMeters: nil,
            contacts: nil, rounds: nil, workSeconds: nil
        ))

        let carry = ExerciseLogging.descriptor(movementNamed: "Farmer's Carry")
        XCTAssertFalse(ExerciseLogging.hasPrimaryFacts(
            descriptor: carry, reps: nil, durationSeconds: nil, distanceMeters: nil,
            contacts: nil, rounds: nil, workSeconds: nil
        ))
        XCTAssertTrue(ExerciseLogging.hasPrimaryFacts(
            descriptor: carry, reps: nil, durationSeconds: nil, distanceMeters: 20,
            contacts: nil, rounds: nil, workSeconds: nil
        ))

        let interval = ExerciseLogging.descriptor(movementNamed: "Burpee")
        XCTAssertFalse(ExerciseLogging.hasPrimaryFacts(
            descriptor: interval, reps: nil, durationSeconds: nil, distanceMeters: nil,
            contacts: nil, rounds: nil, workSeconds: 30
        ))
        XCTAssertFalse(ExerciseLogging.hasPrimaryFacts(
            descriptor: interval, reps: nil, durationSeconds: nil, distanceMeters: nil,
            contacts: nil, rounds: 8, workSeconds: 30
        ))
        XCTAssertTrue(ExerciseLogging.hasPrimaryFacts(
            descriptor: interval, reps: nil, durationSeconds: nil, distanceMeters: nil,
            contacts: nil, rounds: 8, workSeconds: 30, recoverySeconds: 20
        ))
    }

    func testSharedSaveBoundaryRequiresCompleteFactsForEveryKind() {
        XCTAssertTrue(ExerciseLogging.isValid(input(
            name: "Stationary Bike", durationSeconds: 600
        )))
        XCTAssertFalse(ExerciseLogging.isValid(input(
            name: "Stationary Bike", distanceMeters: 3_000
        )))
        XCTAssertTrue(ExerciseLogging.isValid(input(
            name: "Stationary Bike", durationSeconds: 600, distanceMeters: 3_000
        )))
        XCTAssertTrue(ExerciseLogging.isValid(input(
            name: "Farmer's Carry", weightKG: 24, distanceMeters: 20
        )))
        XCTAssertFalse(ExerciseLogging.isValid(input(
            name: "Farmer's Carry", weightKG: 24, durationSeconds: 30, distanceMeters: 20
        )))
        XCTAssertFalse(ExerciseLogging.isValid(input(
            name: "Burpee", rounds: 8, workSeconds: 30
        )))
        XCTAssertTrue(ExerciseLogging.isValid(input(
            name: "Burpee", rounds: 8, workSeconds: 30, recoverySeconds: 20
        )))
        XCTAssertFalse(ExerciseLogging.isValid(input(name: "Grouped rounds"), descriptor: groupedRounds))
    }

    func testDeferredCircuitCanResolveOnlyThroughAnExplicitSkip() {
        var unsupported = input(
            name: "Grouped rounds", weightKG: 20, reps: 8,
            durationSeconds: 30, distanceMeters: 20, rounds: 2,
            workSeconds: 30, recoverySeconds: 15
        )
        XCTAssertFalse(ExerciseLogging.isValid(unsupported, descriptor: groupedRounds))

        unsupported.skipped = true
        let skipped = ExerciseLogging.normalized(unsupported, descriptor: groupedRounds)
        XCTAssertTrue(skipped.skipped)
        XCTAssertNil(skipped.weightKG)
        XCTAssertNil(skipped.reps)
        XCTAssertNil(skipped.durationSeconds)
        XCTAssertNil(skipped.distanceMeters)
        XCTAssertNil(skipped.rounds)
        XCTAssertNil(skipped.workSeconds)
        XCTAssertNil(skipped.recoverySeconds)
    }

    func testNormalizationMakesBodyweightExplicitAndSkippedFactsEmpty() {
        let bodyweight = ExerciseLogging.normalized(input(
            name: "Pull-Up", reps: 8
        ))
        XCTAssertEqual(bodyweight.weightKG, 0)
        XCTAssertNil(bodyweight.rir)

        let skipped = ExerciseLogging.normalized(input(
            name: "Pull-Up", weightKG: -20, reps: 8, durationSeconds: 30,
            distanceMeters: 20, rounds: 3, workSeconds: 30, recoverySeconds: 20,
            skipped: true
        ))
        XCTAssertNil(skipped.weightKG)
        XCTAssertNil(skipped.reps)
        XCTAssertNil(skipped.durationSeconds)
        XCTAssertNil(skipped.distanceMeters)
        XCTAssertNil(skipped.rounds)
        XCTAssertNil(skipped.workSeconds)
        XCTAssertNil(skipped.recoverySeconds)
    }

    func testSkippedSetClearsEveryTypedFact() {
        let input = WorkoutSetInput(
            exerciseID: nil,
            exerciseName: "Farmer's Carry",
            setNumber: 1,
            weightKG: 24,
            reps: 10,
            rir: 2,
            movementID: "farmers_carry",
            durationSeconds: 30,
            distanceMeters: 20,
            rounds: 4,
            workSeconds: 30,
            recoverySeconds: 20,
            skipped: true
        ).normalizedForPersistence()

        XCTAssertNil(input.weightKG)
        XCTAssertNil(input.reps)
        XCTAssertNil(input.rir)
        XCTAssertNil(input.durationSeconds)
        XCTAssertNil(input.distanceMeters)
        XCTAssertNil(input.rounds)
        XCTAssertNil(input.workSeconds)
        XCTAssertNil(input.recoverySeconds)
        XCTAssertEqual(input.movementID, "farmers_carry")
    }

    /// 22,5 typed in German came back as 22.5 the next time the set was opened.
    @MainActor
    func testANumberComesBackWithTheDecimalSignOfTheLanguage() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .german
        let shown = state.decimal(NumericFactDraft.display(22.5))
        XCTAssertEqual(shown, "22,5")
        XCTAssertEqual(NumericFactDraft.resolve(shown, integer: false, allowsNegative: false), .value(22.5))
        XCTAssertEqual(ExerciseLogging.localized("22.5 kg", language: state), "22,5 kg")
        state.language = .thai
        XCTAssertEqual(state.decimal(NumericFactDraft.display(22.5)), "22.5")
    }

    func testAnUnknownTimedMovementIsAHoldInTheCounterAndOnTheSkipButton() {
        XCTAssertEqual(MovementTiming.setNoun(of: "Couch balance I made up", repUnit: "seconds"), "hold")
        XCTAssertEqual(MovementTiming.setNoun(of: "Something with reps", repUnit: "reps"), "set")
        XCTAssertEqual(MovementTiming.setNoun(of: "Plank", repUnit: "reps"), "hold")
    }

    func testNumericFactDraftSeparatesCommittedValuesFromIncompleteTyping() {
        XCTAssertEqual(NumericFactDraft.resolve("12", integer: true, allowsNegative: false), .value(12))
        XCTAssertEqual(NumericFactDraft.resolve("12,5", integer: false, allowsNegative: false), .value(12.5))
        XCTAssertEqual(NumericFactDraft.resolve("٤٢٫٥", integer: false, allowsNegative: false), .value(42.5))
        XCTAssertEqual(NumericFactDraft.resolve("-۱۲", integer: true, allowsNegative: true), .value(-12))
        XCTAssertEqual(NumericFactDraft.resolve("", integer: false, allowsNegative: false), .clear)
        XCTAssertEqual(NumericFactDraft.resolve("-", integer: false, allowsNegative: true), .incomplete)
        XCTAssertEqual(NumericFactDraft.resolve("-5", integer: false, allowsNegative: false), .incomplete)
        XCTAssertEqual(NumericFactDraft.display(12.25), "12.25")
        XCTAssertEqual(NumericFactDraft.display(-1.125), "-1.125")
        XCTAssertEqual(NumericFactDraft.resolve("1e20", integer: true, allowsNegative: false), .incomplete)
        XCTAssertEqual(NumericFactDraft.resolve("inf", integer: false, allowsNegative: false), .incomplete)
    }

    // MARK: - Timed work

    /// Every timed exercise the plan builder can hand out, performed to the end of its timer, needs nothing typed.
    func testEveryTimedExerciseOfEveryGeneratedPlanSavesOnItsTimeAlone() {
        let gear = TrainingInduction.equipmentCatalog.map(\.id)
        var setups: [TrainingInduction.Input] = []
        func setup(_ change: (inout TrainingInduction.Input) -> Void) {
            var input = TrainingInduction.Input(startDate: "2026-07-15")
            input.sessionsPerWeek = 7
            change(&input)
            setups.append(input)
        }
        setup { $0.recentOperation = true }
        for venue in ["home", "gym", "outdoors"] {
            for sessions in 2...7 { setup { $0.venue = venue; $0.sessionsPerWeek = sessions } }
        }
        for goal in TrainingInduction.canonicalTrainingGoals { setup { $0.goal = goal } }
        for equipment in [gear] + gear.map({ [$0] }) {
            for sessions in [3, 7] { setup { $0.equipment = equipment; $0.sessionsPerWeek = sessions } }
        }
        var timed = Set<String>(), unsaved = Set<String>()
        for input in setups {
            for var exercise in TrainingInduction.generate(userID: UUID(), input: input).exercises {
                guard let seconds = PlayerTimeline.timedSeconds(exercise), timed.insert(exercise.name).inserted else { continue }
                // A plan made before movement IDs were saved carries only the name.
                for movementID in [exercise.movementID, nil] {
                    exercise.movementID = movementID
                    let set = GuidedWorkout.setInput(
                        for: exercise, setNumber: 1, measuredWork: seconds, signedLoadKG: 0, skipped: false)
                    if !ExerciseLogging.isResolved(set) { unsaved.insert(exercise.name) }
                }
            }
        }
        XCTAssertTrue(timed.isSuperset(of: [
            "March in Place", "Weighted Vest March", "Loaded Backpack Carry", "Walking", "Easy Walk",
        ]), "\(timed)")
        XCTAssertEqual(unsaved, [], "holds, carries, walks and mobility: none of them asks for reps")
    }

    func testATimedNameTheCatalogueDoesNotKnowLogsItsTimeAndAKnownRepMovementStillAsksForReps() {
        func fields(_ name: String, _ unit: String?) -> [ExerciseLoggingField] {
            ExerciseLogging.descriptor(movementNamed: name, repUnit: unit).fields
        }
        for unit in ["seconds", "minutes"] {
            XCTAssertEqual(fields("March in Place Unlisted", unit), [.duration, .signedLoad])
        }
        for unit in ["reps", "max", "check", nil] {
            XCTAssertEqual(fields("March in Place Unlisted", unit), [.reps, .signedLoad, .rir])
        }
        XCTAssertEqual(fields("Push-Up", "seconds"), [.reps, .signedLoad, .rir])
        XCTAssertEqual(fields("Focus T25 · Cardio", "minutes"), [.reps, .signedLoad, .rir])
    }

    func testATimedSetTheCatalogueDoesNotKnowIsShownAndCorrectedByItsTime() {
        let saved = log(exerciseName: "March in Place Unlisted", weightKG: 10, rir: nil, durationSeconds: 40)
        XCTAssertEqual(ExerciseLogging.factSummary(saved), ["10 kg", "40 sec"])
        var edit = WorkoutReceipt.editInput(saved)
        edit.durationSeconds = 45
        XCTAssertEqual(WorkoutReceipt.correctedLog(saved, with: edit).durationSeconds, 45)

        // The time was emptied to type a new one: the plan's unit keeps the field.
        let emptied = log(exerciseName: "March in Place Unlisted", rir: nil)
        XCTAssertEqual(ExerciseLogging.descriptor(for: emptied, plannedUnit: "seconds").fields, [.duration, .signedLoad])
        var retyped = WorkoutReceipt.editInput(emptied, plannedUnit: "seconds")
        retyped.durationSeconds = 50
        XCTAssertEqual(WorkoutReceipt.correctedLog(emptied, with: retyped).durationSeconds, 50)

        // A count saved before the time was asked for stays a count.
        let counted = log(exerciseName: "March in Place Unlisted", reps: 38, rir: nil)
        XCTAssertEqual(ExerciseLogging.factSummary(counted), ["38 reps"])
        XCTAssertEqual(ExerciseLogging.descriptor(for: counted, plannedUnit: "seconds").fields, [.reps, .signedLoad, .rir])
        var draft = input(name: "March in Place Unlisted", reps: 38)
        draft.repUnit = "seconds"
        XCTAssertEqual(draft.normalizedForPersistence().reps, 38)
        XCTAssertTrue(ExerciseLogging.isResolved(draft))
    }

    func testAWalkWithoutADistanceIsSavedAndShownAndEarnsNoCardioCredit() {
        let owner = UUID(), workout = UUID()
        let walk = log(userID: owner, sessionID: workout, exerciseName: "Walking", movementID: "walk", rir: nil, durationSeconds: 900)
        var measured = walk
        measured.distanceMeters = 1_200
        XCTAssertEqual(ExerciseLogging.factSummary(walk), ["900 sec"])
        XCTAssertNil(TrainingProfile90.activityType(walk, units: [:]))
        XCTAssertEqual(TrainingProfile90.activityType(measured, units: [:])?.mode, .cardio)
        let sessions = [session(id: workout, userID: owner, date: "2026-08-23")]
        func history(_ row: WorkoutLog) -> [String] {
            StrengthProgress.exerciseHistory(ownerID: owner, sessions: sessions, logs: [row]).map(\.name)
        }
        XCTAssertEqual(history(walk), [])
        XCTAssertEqual(history(measured), ["Walking"])
    }

    private func log(
        userID: UUID = UUID(),
        sessionID: UUID = UUID(),
        exerciseName: String = "Test",
        movementID: String? = nil,
        weightKG: Double? = nil,
        reps: Int? = nil,
        rir: Int? = 2,
        durationSeconds: Int? = nil,
        distanceMeters: Double? = nil,
        rounds: Int? = nil,
        workSeconds: Int? = nil,
        recoverySeconds: Int? = nil
    ) -> WorkoutLog {
        WorkoutLog(
            id: UUID(),
            userID: userID,
            sessionID: sessionID,
            exerciseID: nil,
            exerciseName: exerciseName,
            setNumber: 1,
            weightKG: weightKG,
            reps: reps,
            rir: rir,
            movementID: movementID,
            durationSeconds: durationSeconds,
            distanceMeters: distanceMeters,
            rounds: rounds,
            workSeconds: workSeconds,
            recoverySeconds: recoverySeconds,
            skipped: false,
            overrideFlag: false,
            createdAt: "2026-08-23T08:00:00Z"
        )
    }

    /// No catalogued movement is a grouped sequence any more, so the deferred kind is built here.
    private var groupedRounds: ExerciseLoggingDescriptor {
        ExerciseLogging.descriptor(for: MovementTiming.Movement(
            id: "grouped_rounds", name: "Grouped rounds", setupSeconds: 0, fatigueCost: 1,
            unilateral: false, repositioning: false, prescriptionMode: "rounds", loadable: true,
            entityType: "movement_sequence", disciplines: ["strength"], prescription: "rounds_duration",
            primaryMuscles: nil, coreCredit: .none
        ))
    }

    private func input(
        name: String,
        weightKG: Double? = nil,
        reps: Int? = nil,
        durationSeconds: Int? = nil,
        distanceMeters: Double? = nil,
        rounds: Int? = nil,
        workSeconds: Int? = nil,
        recoverySeconds: Int? = nil,
        skipped: Bool = false
    ) -> WorkoutSetInput {
        WorkoutSetInput(
            exerciseID: nil,
            exerciseName: name,
            setNumber: 1,
            weightKG: weightKG,
            reps: reps,
            rir: nil,
            durationSeconds: durationSeconds,
            distanceMeters: distanceMeters,
            rounds: rounds,
            workSeconds: workSeconds,
            recoverySeconds: recoverySeconds,
            skipped: skipped
        )
    }

    private func session(id: UUID, userID: UUID, date: String) -> WorkoutSession {
        WorkoutSession(
            id: id,
            userID: userID,
            date: date,
            programDayID: UUID(),
            isLite: false,
            isDeload: false,
            isEventRecovery: false,
            completed: true,
            qualityScore: 1,
            startedAt: nil,
            completedAt: nil,
            notes: ""
        )
    }
}
