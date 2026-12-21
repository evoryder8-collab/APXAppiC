import XCTest
@testable import APEX

/*
 * The progression rule decides what load appears on the day sheet, and the
 * Guardian decides when a jump needs a second look. Both are arithmetic that a
 * person trusts without checking, so they are pinned here.
 */
final class ProgressionEngineTests: XCTestCase {
    private let user = UUID()
    private let dayID = UUID()

    private func exercise(repMax: Int = 12, increment: Double = 2.5) -> Exercise {
        Exercise(
            id: UUID(),
            userID: user,
            programDayID: dayID,
            name: "Bench",
            sets: 3,
            repMin: 8,
            repMax: repMax,
            repUnit: "reps",
            perSide: false,
            restSeconds: 120,
            tempoUp: 1,
            tempoDown: 2,
            tempoPause: 0,
            tempoNote: "",
            notes: "",
            incrementKG: increment,
            isLite: false,
            optional: false,
            sortOrder: 0
        )
    }

    private func data(
        _ exercise: Exercise,
        sets: [(date: String, weight: Double?, reps: Int, rir: Int?)]
    ) -> DashboardData {
        var data = DashboardData()
        var sessions: [WorkoutSession] = []
        var logs: [WorkoutLog] = []
        var sessionByDate: [String: UUID] = [:]
        for (index, entry) in sets.enumerated() {
            let sessionID = sessionByDate[entry.date] ?? UUID()
            if sessionByDate[entry.date] == nil {
                sessionByDate[entry.date] = sessionID
                sessions.append(
                    WorkoutSession(
                        id: sessionID,
                        userID: user,
                        date: entry.date,
                        programDayID: dayID,
                        isLite: false,
                        isDeload: false,
                        isEventRecovery: false,
                        completed: true,
                        qualityScore: 1,
                        startedAt: nil,
                        completedAt: nil,
                        notes: ""
                    )
                )
            }
            logs.append(
                WorkoutLog(
                    id: UUID(),
                    userID: user,
                    sessionID: sessionID,
                    exerciseID: exercise.id,
                    exerciseName: exercise.name,
                    setNumber: index + 1,
                    weightKG: entry.weight,
                    reps: entry.reps,
                    rir: entry.rir,
                    skipped: false,
                    overrideFlag: false,
                    createdAt: entry.date
                )
            )
        }
        data.workoutSessions = sessions
        data.workoutLogs = logs
        return data
    }

    func testDeloadUsesReducedSetCountOnlyForEligibleRows() {
        func next(_ planned: Int, _ count: Int, deload: Bool = true, unit: String = "reps") -> Double? {
            var move = exercise(increment: 2)
            move.sets = planned
            move.repUnit = unit
            move.name = "Goblet Squat"
            var history = data(move, sets: Array(repeating: ("2026-12-15", 16, 12, 3), count: count))
            history.exercises = [move]
            history.workoutSessions[0].isDeload = deload
            return ProgressionEngine.recommend(history, exercise: move).weight
        }
        XCTAssertEqual(next(3, 3, deload: false), 18)
        XCTAssertEqual(next(3, 2, deload: false), 16)
        XCTAssertEqual(next(3, 2), 18)
        XCTAssertEqual(next(4, 2), 18)
        XCTAssertEqual(next(4, 1), 16)
        XCTAssertEqual(next(2, 1), 18)
        XCTAssertEqual(next(3, 2, unit: "check"), 16)
    }

    func testIncrementRequiresEveryPrescribedSetInItsOwnSession() {
        let move = exercise()
        for (name, reps, expected) in [
            ("complete", [12, 12, 12], 22.5), ("skipped", [12, 12, 0], 20),
            ("missing one", [12, 12], 20), ("missing two", [12], 20), ("short", [12, 12, 9], 20),
            ("duplicate", [12, 12, 12], 20), ("extra", [12, 12, 0, 12], 20)
        ] {
            var history = data(move, sets: reps.map { ("2026-01-05", 20, $0, 2) })
            history.exercises = [move]
            for index in reps.indices where reps[index] == 0 { history.workoutLogs[index].skipped = true }
            if name == "duplicate" { history.workoutLogs[2].setNumber = 2 }
            let result = ProgressionEngine.recommend(history, exercise: move)
            XCTAssertEqual(result.weight, expected, name)
            XCTAssertEqual(result.reason.hasPrefix("Repeat last load"), expected == 20, name)
        }
    }

    func testLightSessionUsesItsOwnShorterPrescription() {
        let full = exercise()
        var light = exercise()
        light.isLite = true
        light.sets = 2
        for count in [1, 2] {
            var history = data(light, sets: Array(repeating: ("2026-01-05", 20, 12, 2), count: count))
            history.exercises = [full, light]
            history.workoutSessions[0].isLite = true
            XCTAssertEqual(ProgressionEngine.recommend(history, exercise: full).weight, count == 2 ? 22.5 : 20)
        }
    }

    func testFirstSessionHasNoNumberToRepeat() {
        let move = exercise()
        let recommendation = ProgressionEngine.recommend(DashboardData(), exercise: move)
        XCTAssertNil(recommendation.weight)
        XCTAssertTrue(recommendation.history.isEmpty)
        /* With no history at all the increment itself is the typical step. */
        XCTAssertEqual(recommendation.typicalIncrement, 2.5)
    }

    func testTopOfRangeOnEverySetEarnsTheIncrement() {
        var move = exercise()
        move.sets = 2
        let history = data(move, sets: [
            (date: "2026-01-05", weight: 60, reps: 12, rir: 2),
            (date: "2026-01-05", weight: 60, reps: 12, rir: 2),
        ])
        let recommendation = ProgressionEngine.recommend(history, exercise: move)
        XCTAssertEqual(recommendation.weight, 62.5)
        XCTAssertEqual(recommendation.previous?.weight, 60)
    }

    func testADumbbellPressSuggestsTheNextLoadOfOneDumbbell() {
        var move = exercise()
        move.sets = 2
        move.name = "Flat Dumbbell Press"
        move.movementID = "dumbbell_bench_press"
        let history = data(move, sets: [
            (date: "2026-01-05", weight: 20, reps: 12, rir: 2),
            (date: "2026-01-05", weight: 20, reps: 12, rir: 2),
        ])
        // The totals count both dumbbells; the suggestion stays with the 20 kg typed for one.
        let recommendation = ProgressionEngine.recommend(history, exercise: move)
        XCTAssertEqual(recommendation.weight, 22.5)
        XCTAssertEqual(recommendation.previous?.weight, 20)
    }

    func testMissingReserveDoesNotEarnTheIncrement() {
        var move = exercise()
        move.sets = 1
        let history = data(move, sets: [
            (date: "2026-01-05", weight: 60, reps: 12, rir: nil),
        ])

        XCTAssertEqual(ProgressionEngine.recommend(history, exercise: move).weight, 60)
    }

    func testZeroOrOneReserveDoesNotEarnTheIncrement() {
        for rir in [0, 1] {
            var move = exercise()
            move.sets = 1
            let history = data(move, sets: [
                (date: "2026-01-05", weight: 60, reps: 12, rir: rir),
            ])

            XCTAssertEqual(ProgressionEngine.recommend(history, exercise: move).weight, 60, "RIR \(rir)")
        }
    }

    func testReserveAtOrAboveTheTargetEarnsTheIncrement() {
        var move = exercise()
        move.sets = 1
        let history = data(move, sets: [
            (date: "2026-01-05", weight: 60, reps: 12, rir: 3),
        ])

        XCTAssertEqual(ProgressionEngine.recommend(history, exercise: move).weight, 62.5)
    }

    func testFallingShortOfTheRangeRepeatsTheLoad() {
        var move = exercise()
        move.sets = 2
        let history = data(move, sets: [
            (date: "2026-01-05", weight: 60, reps: 12, rir: 1),
            (date: "2026-01-05", weight: 60, reps: 10, rir: 1),
        ])
        XCTAssertEqual(ProgressionEngine.recommend(history, exercise: move).weight, 60)
    }

    func testReserveAboveTheTargetEarnsAJump() {
        var move = exercise()
        move.sets = 1
        let history = data(move, sets: [
            (date: "2026-01-05", weight: 60, reps: 12, rir: 3),
        ])
        XCTAssertEqual(ProgressionEngine.recommend(history, exercise: move).weight, 62.5)
    }

    func testBodyweightWorkNeverRecommendsALoad() {
        let move = exercise(increment: 0)
        let history = data(move, sets: [(date: "2026-01-05", weight: 0, reps: 12, rir: 1)])
        XCTAssertNil(ProgressionEngine.recommend(history, exercise: move).weight)
    }

    func testTypicalIncrementIsTheMedianOfRealJumps() {
        let points = [
            ExerciseHistoryPoint(date: "2026-01-01", topWeight: 60, allTopReps: true, atTargetRIR: true),
            ExerciseHistoryPoint(date: "2026-01-08", topWeight: 62.5, allTopReps: true, atTargetRIR: true),
            ExerciseHistoryPoint(date: "2026-01-15", topWeight: 72.5, allTopReps: true, atTargetRIR: true),
            ExerciseHistoryPoint(date: "2026-01-22", topWeight: 75, allTopReps: true, atTargetRIR: true),
        ]
        /* Jumps of 2.5, 10 and 2.5: the outlier must not set the expectation. */
        XCTAssertEqual(ProgressionEngine.typicalIncrement(points, fallback: 5), 2.5)
    }

    func testADayWithNoRecordedLoadIsNotAZeroKilogramDay() {
        let move = exercise()
        // The load of the middle day was cleared on its receipt, which stores it as empty.
        let cleared = data(move, sets: [
            (date: "2026-01-05", weight: 40, reps: 10, rir: 1),
            (date: "2026-01-12", weight: nil, reps: 10, rir: 1),
            (date: "2026-01-19", weight: 42.5, reps: 10, rir: 1),
        ])
        let history = ProgressionEngine.history(cleared, exercise: move)
        XCTAssertEqual(history.map(\.topWeight), [40, 42.5])
        XCTAssertEqual(ProgressionEngine.typicalIncrement(history, fallback: 5), 2.5, "The step was 2.5 kg, not 42.5 from nothing.")

        // Cleared on the latest day: the last load on record is the one to repeat, and the one "previous" names.
        let latest = data(move, sets: [
            (date: "2026-01-05", weight: 40, reps: 10, rir: 1),
            (date: "2026-01-12", weight: nil, reps: 12, rir: 2),
        ])
        let recommendation = ProgressionEngine.recommend(latest, exercise: move)
        XCTAssertEqual(recommendation.previous?.weight, 40)
        XCTAssertEqual(recommendation.weight, 40)

        // A load typed as 0 is a recorded load and stays a day of its own.
        let zero = data(move, sets: [(date: "2026-01-05", weight: 0, reps: 10, rir: 1)])
        XCTAssertEqual(ProgressionEngine.history(zero, exercise: move).map(\.topWeight), [0])
    }

    func testGuardianLetsAnOrdinaryStepThrough() {
        let move = exercise()
        let history = data(move, sets: [(date: "2026-01-05", weight: 60, reps: 12, rir: 1)])
        let recommendation = ProgressionEngine.recommend(history, exercise: move)
        let verdict = ProgressionEngine.guardianCheck(entered: 62.5, recommendation: recommendation, factor: 1.5)
        XCTAssertFalse(verdict.triggered)
        XCTAssertEqual(verdict.safeLoad, 62.5)
    }

    func testGuardianCatchesASpikeAndOffersASaferLoad() {
        let move = exercise()
        let history = data(move, sets: [(date: "2026-01-05", weight: 60, reps: 12, rir: 1)])
        let recommendation = ProgressionEngine.recommend(history, exercise: move)
        let verdict = ProgressionEngine.guardianCheck(entered: 80, recommendation: recommendation, factor: 1.5)
        XCTAssertTrue(verdict.triggered)
        XCTAssertEqual(verdict.jump, 20)
        XCTAssertEqual(verdict.safeLoad, 62.5)
    }

    func testGoingLighterIsNeverQuestioned() {
        let move = exercise()
        let history = data(move, sets: [(date: "2026-01-05", weight: 60, reps: 12, rir: 1)])
        let recommendation = ProgressionEngine.recommend(history, exercise: move)
        let verdict = ProgressionEngine.guardianCheck(entered: 50, recommendation: recommendation, factor: 1.5)
        XCTAssertFalse(verdict.triggered)
        XCTAssertEqual(verdict.safeLoad, 50)
    }
}
