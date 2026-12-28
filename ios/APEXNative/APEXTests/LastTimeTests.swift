import XCTest
@testable import APEX

final class LastTimeTests: XCTestCase {
    private let owner = UUID(), other = UUID(), day = UUID()

    private func exercise(
        _ name: String = "Goblet Squat", movementID: String? = "goblet_squat", sets: Int = 3,
        _ low: Int = 8, _ high: Int = 12, unit: String = "reps", increment: Double = 0
    ) -> Exercise {
        Exercise(
            id: UUID(), userID: owner, programDayID: day, name: name, movementID: movementID, sets: sets,
            repMin: low, repMax: high, repUnit: unit, perSide: false, restSeconds: 60,
            tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "", notes: "",
            incrementKG: increment, isLite: false, optional: false, sortOrder: 0
        )
    }

    private func workout(_ date: String, owner: UUID? = nil, completed: Bool = true, at time: String = "18:00:00") -> WorkoutSession {
        WorkoutSession(
            id: UUID(), userID: owner ?? self.owner, date: date, programDayID: UUID(), isLite: false, isDeload: false,
            isEventRecovery: false, completed: completed, qualityScore: 1, startedAt: nil,
            completedAt: "\(date)T\(time)Z", notes: ""
        )
    }

    private func log(
        _ session: WorkoutSession, _ exercise: Exercise, set: Int, kg: Double? = nil, reps: Int? = nil,
        seconds: Int? = nil, metres: Double? = nil, own: Bool = true, skipped: Bool = false
    ) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), userID: session.userID, sessionID: session.id, exerciseID: own ? exercise.id : UUID(),
            exerciseName: exercise.name, setNumber: set, weightKG: kg, reps: reps, rir: 2, movementID: exercise.movementID,
            durationSeconds: seconds, distanceMeters: metres, skipped: skipped, overrideFlag: false,
            createdAt: "\(session.date)T18:0\(set):00Z"
        )
    }

    private func last(
        _ exercise: Exercise, _ sessions: [WorkoutSession], _ logs: [WorkoutLog], through date: String = "2026-12-28"
    ) -> [Int: WorkoutLog] {
        LastTime.sets(for: exercise, ownerID: owner, through: date, sessions: sessions, logs: logs)
    }

    func testQuickLogOffersTheNewestQuickLogsWithTheirNumbers() throws {
        func quick(_ date: String, owner: UUID? = nil) -> WorkoutSession {
            var session = workout(date, owner: owner)
            session.notes = ManualWorkout.notes(title: "")
            return session
        }
        let walk = exercise("Walking", movementID: "walk", unit: "minutes"), squat = exercise()
        let bike = exercise("Stationary Bike", movementID: "stationary_bike", unit: "minutes")
        let older = quick("2026-12-20"), newer = quick("2026-12-24"), planned = workout("2026-12-26")
        let foreign = quick("2026-12-27", owner: other)
        let sessions = [older, planned, newer, foreign]
        let logs = [
            log(older, walk, set: 1, seconds: 1_200), log(older, squat, set: 1, kg: 20, reps: 12), log(older, squat, set: 2, kg: 22, reps: 10),
            log(newer, walk, set: 1, seconds: 1_800, metres: 2_500), log(planned, squat, set: 1, kg: 40, reps: 5),
            log(foreign, bike, set: 1, seconds: 600),
        ]
        let recent = ManualWorkout.recentMovements(ownerID: owner, sessions: sessions, logs: logs)
        XCTAssertEqual(recent.map(\.id), ["walk", "goblet_squat"], "the newest quick log first, nobody else's")

        func draft(_ item: ExerciseCatalogItem) -> ManualWorkout.ExerciseDraft {
            ManualWorkout.draft(picking: item, lastTime: ManualWorkout.lastTime(
                item, ownerID: owner, through: "2026-12-28", sessions: sessions, logs: logs
            ))
        }
        let again = draft(try XCTUnwrap(recent.first))
        XCTAssertEqual(again.sets.map(\.durationSeconds), [1_800])
        XCTAssertEqual(again.sets.map(\.distanceMeters), [2_500])
        let squats = draft(try XCTUnwrap(recent.last))
        XCTAssertEqual(squats.sets.map(\.weightKG), [40], "the newest time counts, planned or not")
        XCTAssertEqual(squats.sets.map(\.rir), [nil])
        XCTAssertTrue(Set(squats.sets.map(\.id)).isDisjoint(with: logs.map(\.id)), "a new set never overwrites the old one")
    }

    // MARK: - Which last time

    func testEachSetStartsWithTheSameSetOfTheNewestFinishedWorkout() {
        let squat = exercise()
        let old = workout("2026-12-14"), new = workout("2026-12-21"), running = workout("2026-12-27", completed: false)
        let logs = [
            log(old, squat, set: 1, kg: 30, reps: 12), log(old, squat, set: 3, kg: 30, reps: 9),
            log(new, squat, set: 1, kg: 40, reps: 10), log(new, squat, set: 2, kg: 42.5, reps: 8),
            log(running, squat, set: 1, kg: 99, reps: 1),
        ]
        let sets = LastTime.start(squat, last: last(squat, [new, running, old], logs))
        XCTAssertEqual(sets.map(\.weightKG), [40, 42.5, 42.5], "a set last time did not have takes the weight before it")
        XCTAssertEqual(sets.map(\.reps), [10, 8, 10], "and the plan's number, the middle of 8 to 12")
        XCTAssertEqual(sets.map(\.rir), [nil, nil, nil], "how hard it was is never filled in")
        XCTAssertTrue(sets.allSatisfy { !$0.skipped && $0.exerciseID == squat.id })
    }

    func testASkippedSetAndALongerWorkoutLeaveNothingBehind() {
        let squat = exercise(sets: 2)
        let before = workout("2026-12-14"), newest = workout("2026-12-21")
        let logs = [
            log(before, squat, set: 1, kg: 30, reps: 12),
            log(newest, squat, set: 1, skipped: true), log(newest, squat, set: 2, kg: 40, reps: 9),
            log(newest, squat, set: 4, kg: 60, reps: 3),
        ]
        let sets = LastTime.start(squat, last: last(squat, [before, newest], logs))
        XCTAssertEqual(sets.map(\.weightKG), [40, 40])
        XCTAssertEqual(sets.map(\.reps), [10, 9])

        // A workout in which the movement was only skipped is no last time.
        let skippedOnly = workout("2026-12-26")
        let earlier = last(squat, [before, newest, skippedOnly], logs + [log(skippedOnly, squat, set: 1, skipped: true)])
        XCTAssertEqual(earlier[2]?.weightKG, 40)
    }

    func testAnotherAccountAndAnotherVariantAreNeverLastTime() {
        let paired = exercise("Single-Leg Romanian Deadlift · Two Dumbbells", movementID: "single_leg_romanian_deadlift")
        let single = exercise("Single-Leg Romanian Deadlift · One Dumbbell", movementID: "single_leg_romanian_deadlift")
        let stranger = workout("2026-12-27", owner: other), mine = workout("2026-12-20")
        let logs = [log(stranger, paired, set: 1, kg: 80, reps: 5), log(mine, single, set: 1, kg: 24, reps: 8, own: false)]
        XCTAssertTrue(last(paired, [stranger, mine], logs).isEmpty)
        XCTAssertEqual(last(single, [stranger, mine], logs)[1]?.weightKG, 24)
        // 20 kg in a backpack must not become 20 kg in each hand.
        let pack = exercise("Bulgarian Split Squat (backpack)", movementID: "bulgarian_split_squat")
        let bells = exercise("Bulgarian Split Squat", movementID: "bulgarian_split_squat")
        XCTAssertTrue(ExerciseLogging.descriptor(for: bells).loadIsPerDumbbell)
        XCTAssertTrue(last(bells, [mine], [log(mine, pack, set: 1, kg: 20, reps: 8, own: false)]).isEmpty)
        let cable = exercise("Cable goblet squat"), bell = exercise("Kettlebell goblet squat")
        XCTAssertTrue(last(cable, [mine], [log(mine, bell, set: 1, kg: 24, reps: 8, own: false)]).isEmpty,
                      "the same movement id with other equipment is another exercise")
    }

    func testALiftWithoutItsWeightIsNotLastTimeButABodyweightSetIs() {
        let squat = exercise(), push = exercise("Push-ups", movementID: "push_up")
        let full = workout("2026-12-14"), short = workout("2026-12-21")
        let sets = last(squat, [full, short], [log(full, squat, set: 1, kg: 30, reps: 12), log(short, squat, set: 1, reps: 9)])
        XCTAssertEqual([sets[1]?.weightKG, sets[1]?.reps.map(Double.init)], [30, 12])
        XCTAssertEqual(last(squat, [short], [log(short, squat, set: 1, reps: 9)])[1]?.reps, 9, "nothing better is known")
        XCTAssertEqual(last(push, [full, short], [log(full, push, set: 1, kg: 5, reps: 8), log(short, push, set: 1, reps: 20)])[1]?.reps, 20)
    }

    func testTheExercisesOwnHistoryComesBeforeTheMovements() {
        let heavy = exercise(sets: 1, 5, 5), light = exercise(sets: 1, 15, 15)
        let monday = workout("2026-12-21"), thursday = workout("2026-12-24")
        let logs = [log(monday, heavy, set: 1, kg: 50, reps: 5), log(thursday, light, set: 1, kg: 20, reps: 15)]
        XCTAssertEqual(last(heavy, [monday, thursday], logs)[1]?.weightKG, 50)
        // A new plan gives the movement a new row: the newest workout with the movement counts.
        XCTAssertEqual(last(exercise(), [monday, thursday], logs)[1]?.weightKG, 20)
        // Logging yesterday's workout does not look at today's.
        XCTAssertEqual(last(exercise(), [monday, thursday], logs, through: "2026-12-22")[1]?.weightKG, 50)
    }

    func testBodyweightPerDumbbellTimeAndDistanceStartAsTheyWereDone() {
        let push = exercise("Push-ups", movementID: "push_up", sets: 1), plank = exercise("Plank", movementID: "plank", sets: 1, 60, 60, unit: "seconds")
        let walk = exercise("Walking", movementID: "walk", sets: 1, 25, 25, unit: "minutes")
        let carry = exercise("Farmer Carry", movementID: "farmers_carry", sets: 1, 30, 45, unit: "seconds")
        let done = workout("2026-12-21")
        let logs = [
            log(done, push, set: 1, kg: 0, reps: 20), log(done, plank, set: 1, seconds: 75),
            log(done, walk, set: 1, seconds: 1800, metres: 2500), log(done, carry, set: 1, kg: 24, metres: 40),
        ]
        func first(_ exercise: Exercise, _ logs: [WorkoutLog]) -> WorkoutSetInput {
            LastTime.start(exercise, last: last(exercise, [done], logs))[0]
        }
        XCTAssertEqual(first(push, logs).reps, 20)
        XCTAssertEqual(first(push, logs).weightKG, 0)
        XCTAssertEqual(first(plank, logs).durationSeconds, 75)
        XCTAssertEqual(first(walk, logs).durationSeconds, 1800)
        XCTAssertEqual(first(walk, logs).distanceMeters, 2500)
        XCTAssertEqual(first(carry, logs).distanceMeters, 40)
        XCTAssertNil(first(carry, logs).durationSeconds, "a carry holds a distance or a time, never both")
        // Never done: the plan's own number, in seconds, and no invented weight.
        XCTAssertEqual(first(push, []).reps, 10)
        XCTAssertEqual(first(plank, []).durationSeconds, 60)
        XCTAssertEqual(first(walk, []).durationSeconds, 1500)
        XCTAssertNil(first(walk, []).distanceMeters)
        XCTAssertNil(first(exercise(), []).weightKG)
        // As many as possible, a checkmark and an old Focus session have no number to propose.
        XCTAssertNil(first(exercise("Push-ups", movementID: "push_up", sets: 1, 1, 1, unit: "max"), []).reps)
        XCTAssertNil(first(exercise("Mobility flow", movementID: nil, sets: 1, 1, 1, unit: "check"), logs).reps)
        XCTAssertNil(first(exercise("Focus T25 · Cardio", movementID: nil, sets: 1, 25, 25, unit: "minutes"), []).reps)
    }

    // MARK: - What the person decided

    func testAChangedWeightGoesOnlyToLaterSetsNobodyTouched() {
        let squat = exercise(sets: 5), row = exercise("Row", movementID: nil, sets: 2)
        var inputs = LastTime.start(squat, last: [:]) + LastTime.start(row, last: [:])
        let key = inputs.map(TrackedWorkout.setKey(for:))
        inputs[1].weightKG = 45
        let marks: [String: LastTime.Mark] = [key[1]: .typed, key[2]: .done, key[3]: .typed]
        XCTAssertEqual(LastTime.carryingWeight(of: key[1], in: inputs, marks: marks).map(\.weightKG), [nil, 45, nil, nil, 45, nil, nil])
    }

    func testOnlyConfirmedSetsAreSavedAsDone() throws {
        let squat = exercise(sets: 4)
        var inputs = LastTime.start(squat, last: [:])
        let key = inputs.map(TrackedWorkout.setKey(for:))
        inputs[1].skipped = true
        inputs[3].reps = nil
        let marks: [String: LastTime.Mark] = [key[0]: .done, key[2]: .typed, key[3]: .done]
        XCTAssertEqual(inputs.map { LastTime.isOpen($0, marks) }, [false, false, true, true], "a confirmed set without its number is open again")
        let saved = LastTime.finished(inputs, marks: marks)
        XCTAssertEqual(saved.map(\.skipped), [false, true, true, true])
        XCTAssertEqual(saved.map(\.reps), [10, nil, nil, nil])
        XCTAssertTrue(saved.allSatisfy(ExerciseLogging.isResolved))
    }

    func testTheNextSetFollowsTheRoundsAndThenWhatWasLeftOpen() {
        let a = LastTime.start(exercise(sets: 2), last: [:]), b = LastTime.start(exercise(sets: 2), last: [:])
        let key = (a + b).map(TrackedWorkout.setKey(for:))
        let rounds = [key[0], key[2], key[1], key[3]]
        func next(_ after: String?, _ done: [String]) -> String? {
            LastTime.next(after: after, order: rounds, inputs: a + b, marks: Dictionary(uniqueKeysWithValues: done.map { ($0, .done) }))
        }
        XCTAssertEqual(next(nil, []), key[0])
        XCTAssertEqual(next(key[0], [key[0]]), key[2])
        XCTAssertEqual(next(key[3], [key[0], key[3]]), key[2], "past the end the open ones before it come back")
        XCTAssertNil(next(key[3], key))
    }

    func testADraftOfBuild478KeepsWhatWasTypedAndADraftOfThisBuildKeepsTheDifference() throws {
        let squat = exercise(sets: 4), check = exercise("Mobility flow", movementID: nil, sets: 1, 1, 1, unit: "check")
        let blank = TrackedWorkout.setInputs(for: [squat, check])
        let key = blank.map(TrackedWorkout.setKey(for:))
        var typed = blank
        typed[0].weightKG = 40; typed[0].reps = 9
        typed[1].weightKG = 45
        typed[2].skipped = true
        typed[4] = TrackedWorkout.applying(.completed, to: typed[4])
        // The JSON build 478 wrote: no marks.
        var draft = PlayerTimeline.TrackedDraft(
            userID: owner, dayID: day, date: "2026-12-28", lite: false, setInputs: typed,
            checkDecisions: [key[4]: .completed], startedAt: Date(timeIntervalSince1970: 0)
        )
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any])
        XCTAssertNil(json["marks"])
        json["marks"] = nil
        let old = try JSONDecoder().decode(PlayerTimeline.TrackedDraft.self, from: JSONSerialization.data(withJSONObject: json))
        let past = workout("2026-12-21")
        let sets = last(squat, [past], (1...4).map { log(past, squat, set: $0, kg: 30, reps: 12) })
        let start = LastTime.start(squat, last: sets) + LastTime.start(check, last: [:])
        let restored = LastTime.restored(old, start: start, blank: blank)
        XCTAssertEqual(restored.marks, [key[0]: .done, key[1]: .typed, key[4]: .done])
        XCTAssertEqual(restored.inputs[0], typed[0], "a typed set is not filled up")
        XCTAssertEqual(restored.inputs[1].weightKG, 45)
        XCTAssertEqual(restored.inputs[1].reps, 12, "a half-typed set gets the rest as a suggestion and stays open")
        XCTAssertTrue(restored.inputs[2].skipped)
        XCTAssertEqual(restored.inputs[3].weightKG, 30)
        XCTAssertEqual(restored.inputs.map { LastTime.isOpen($0, restored.marks) }, [false, true, false, true, false])

        draft.setInputs = start
        draft.marks = [key[0]: .done]
        let new = try JSONDecoder().decode(PlayerTimeline.TrackedDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(LastTime.restored(new, start: blank, blank: blank).inputs, start)
        XCTAssertEqual(LastTime.restored(new, start: blank, blank: blank).marks, [key[0]: .done])
    }

    // MARK: - Plus and minus

    func testAWeightMovesInTheStepsOfItsEquipment() {
        let bell = ExerciseLogging.descriptor(for: exercise("Dumbbell Bench Press", movementID: "dumbbell_bench_press"))
        XCTAssertTrue(bell.loadIsPerDumbbell)
        let bar = ExerciseLogging.descriptor(for: exercise("Barbell Romanian Deadlift", movementID: "barbell_romanian_deadlift"))
        let body = ExerciseLogging.descriptor(for: exercise("Push-ups", movementID: "push_up"))
        func step(_ from: Double?, _ up: Bool, _ descriptor: ExerciseLoggingDescriptor, planned: Double = 0) -> Double {
            LastTime.weight(from, up: up, planned: planned, descriptor: descriptor)
        }
        XCTAssertEqual([step(9, true, bell), step(10, true, bell), step(12.5, false, bell), step(11, false, bell), step(10, false, bell)],
                       [10, 12.5, 10, 10, 9])
        XCTAssertEqual([step(nil, true, bar), step(40, true, bar), step(1, false, bar), step(40, true, bar, planned: 5)], [2.5, 42.5, 0, 45])
        let unknown = ExerciseLogging.descriptor(movementNamed: "Something new", movementID: nil)
        XCTAssertEqual([step(0, false, body), step(0, false, unknown)], [-2.5, -2.5], "their field says plus and minus")
        let lunge = ExerciseLogging.descriptor(for: exercise("Flying Lunge", movementID: "flying_lunge"))
        XCTAssertEqual(step(0, false, lunge), 0, "its field says KG, so minus stops at nothing")
        XCTAssertEqual(step(22.3, true, bar), 24.8)
        XCTAssertEqual([LastTime.distance(nil, up: true, long: true), LastTime.distance(5_000, up: true, long: true),
                        LastTime.distance(40, up: false, long: false), LastTime.distance(5, up: false, long: false)], [1_000, 5_500, 35, 5])
    }

    // MARK: - Time

    func testMinusNeverJumpsUpFromHelpThatWasTyped() {
        let row = ExerciseLogging.descriptor(movementNamed: "Something new", movementID: nil)
        XCTAssertEqual(LastTime.weight(-10, up: false, planned: 0, descriptor: row), -12.5)
        XCTAssertEqual(LastTime.weight(-10, up: true, planned: 0, descriptor: row), -7.5)
    }

    func testTimeReadsAsAPersonSaysIt() {
        XCTAssertEqual([45, 60, 90, 1_800, 5_405, 0].map { EffortTime.text($0) }, ["45 s", "1 min", "1:30 min", "30 min", "90:05 min", "0 s"])
        XCTAssertEqual(EffortTime.read("1:30 min recovery")?.seconds, 90)
        XCTAssertEqual(EffortTime.read("1:30 min recovery")?.kind, "recovery")
        XCTAssertNil(EffortTime.read("12 reps"))
        XCTAssertNil(EffortTime.read("5:00 /km"))
    }

    func testMinutesAndSecondsAreTypedWithoutArithmetic() {
        XCTAssertEqual(EffortTime.typed(minutes: "30", seconds: ""), .value(1_800))
        XCTAssertEqual(EffortTime.typed(minutes: "", seconds: "45"), .value(45))
        XCTAssertEqual(EffortTime.typed(minutes: "1", seconds: "30"), .value(90))
        XCTAssertEqual(EffortTime.typed(minutes: "", seconds: "90"), .value(90))
        XCTAssertEqual(EffortTime.typed(minutes: "٣٠", seconds: ""), .value(1_800))
        XCTAssertEqual(EffortTime.typed(minutes: "", seconds: ""), .clear)
        XCTAssertEqual(EffortTime.typed(minutes: "x", seconds: "5"), .incomplete)
        XCTAssertEqual(EffortTime.typed(minutes: "99999999999", seconds: ""), .incomplete)
    }

    func testPlusAndMinusMoveAHoldBySecondsAndAWalkByMinutes() {
        func up(_ seconds: Int?, long: Bool = false) -> Int { EffortTime.stepped(seconds, up: true, long: long) }
        func down(_ seconds: Int) -> Int { EffortTime.stepped(seconds, up: false, long: false) }
        XCTAssertEqual([up(45), up(47), up(120), up(600), up(1_500), up(nil), up(nil, long: true)], [50, 50, 150, 900, 1_800, 30, 600])
        XCTAssertEqual([down(50), down(120), down(150), down(600), down(1_800), down(5)], [45, 115, 120, 570, 1_500, 5])
    }

    @MainActor
    func testTimeAndSetsReadInEveryLanguage() {
        let state = LanguageState.shared, before = state.language
        defer { state.language = before }
        let done = workout("2026-12-21")
        let set = log(done, exercise(), set: 1, kg: 42.5, reps: 10), push = log(done, exercise("Push-ups", movementID: "push_up"), set: 1, kg: 0, reps: 12)
        let walk = log(done, exercise("Walking", movementID: "walk"), set: 1, seconds: 1_800, metres: 2_500)
        func short(_ log: WorkoutLog) -> String {
            ExerciseLogging.short(WorkoutReceipt.editInput(log), descriptor: ExerciseLogging.descriptor(for: log), language: state)
        }
        state.language = .german
        XCTAssertEqual(short(set), "42,5 kg × 10")
        XCTAssertEqual(short(push), "12 Wdh")
        XCTAssertEqual(short(walk), "30 min · 2500 m")
        for language in AppLanguage.allCases {
            state.language = language
            for seconds in [45, 90, 1_800] {
                let shown = ExerciseLogging.localized(EffortTime.text(seconds) + " recovery", language: state)
                XCTAssertTrue(shown.contains(EffortTime.text(seconds, language: state)), "\(language): \(shown)")
                XCTAssertFalse(shown.contains("%"))
            }
        }
        state.language = .japanese
        XCTAssertEqual(EffortTime.text(90, language: state), "1分30秒")
        XCTAssertEqual(EffortTime.text(45, language: state), "45秒")
        state.language = .romanian
        XCTAssertEqual(EffortTime.text(90, language: state), "1:30 min")
        let hold = exercise("Legs Up Wall", movementID: "legs_up_wall", sets: 1, 180, 180, unit: "seconds")
        XCTAssertEqual(EffortTime.planned(hold, language: state), "3 min")
        XCTAssertNil(EffortTime.planned(exercise("Couch Stretch", movementID: nil, sets: 1, 60, 90, unit: "seconds"), language: state))
        XCTAssertNil(EffortTime.planned(exercise("Plank", movementID: "plank", sets: 1, 45, 45, unit: "seconds"), language: state))
    }
}
