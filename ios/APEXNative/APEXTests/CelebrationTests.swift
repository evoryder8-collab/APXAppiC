import XCTest
@testable import APEX

final class CelebrationTests: XCTestCase {
    private let owner = UUID(), other = UUID(), workout = UUID()
    private var defaults = UserDefaults.standard

    override func setUp() {
        let name = "CelebrationTests-\(UUID())"
        defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
    }

    func testOneSaveGivesOneMomentLedByTheRarestThing() {
        let moment = Celebration.moment([
            .workout(workout, .sets(3)), .medal(movementID: "l_sit", level: .bronze),
            .rank(track: "push_up", tier: 1), .firstWorkout(workout),
        ], shown: [])
        XCTAssertEqual(moment?.events.map(\.id), [
            "first-workout", "rank:push_up:1", "medal:l_sit:1", "workout:\(workout.uuidString.lowercased())",
        ])
    }

    func testWhatWasShownNeverComesTwiceAndStaysWithItsAccount() throws {
        let day = Celebration.Event.day("2026-12-28", steps: 9)
        let first = try XCTUnwrap(Celebration.moment([day], shown: Celebration.shown(ownerID: owner, defaults: defaults)))
        Celebration.remember(first, today: "2026-12-28", ownerID: owner, defaults: defaults)
        // Undo and save again.
        XCTAssertNil(Celebration.moment([day], shown: Celebration.shown(ownerID: owner, defaults: defaults)))
        XCTAssertNotNil(Celebration.moment([day], shown: Celebration.shown(ownerID: other, defaults: defaults)))
        XCTAssertNotNil(Celebration.moment([.day("2026-12-29", steps: 9)], shown: Celebration.shown(ownerID: owner, defaults: defaults)))
    }

    func testAnEarnedRankIsRememberedWhileTheWorkoutItselfIsNot() throws {
        let moment = try XCTUnwrap(Celebration.moment([.rank(track: "push_up", tier: 2), .workout(workout, .none)], shown: []))
        Celebration.remember(moment, today: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertEqual(Celebration.shown(ownerID: owner, defaults: defaults), ["rank:push_up:2"])
    }

    func testOneHintADayAndNeverTheSameAgain() {
        func may(_ tip: Tip, _ day: String) -> Bool { Tip.mayShow(tip, on: day, ownerID: owner, defaults: defaults) }
        XCTAssertTrue(may(.waterButton, "2026-12-28"))
        Tip.show(.waterButton, on: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertTrue(may(.waterButton, "2026-12-28"), "It stays until it is closed.")
        XCTAssertFalse(may(.mealTime, "2026-12-28"))
        Tip.show(.mealTime, on: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertTrue(may(.waterButton, "2026-12-28"), "A second hint cannot take the day.")
        Tip.close(.waterButton, on: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertFalse(may(.waterButton, "2026-12-28"))
        XCTAssertFalse(may(.mealTime, "2026-12-28"), "The day is used up.")
        XCTAssertFalse(may(.waterButton, "2026-12-29"))
        XCTAssertTrue(may(.mealTime, "2026-12-29"))
        XCTAssertTrue(Tip.mayShow(.waterButton, on: "2026-12-28", ownerID: other, defaults: defaults))
    }

    func testAClosedHintStaysAwayAlsoWhenAnotherOneHadTheDay() {
        func may(_ tip: Tip, _ day: String) -> Bool { Tip.mayShow(tip, on: day, ownerID: owner, defaults: defaults) }
        Tip.show(.usualMeal, on: "2026-12-28", ownerID: owner, defaults: defaults)
        Tip.close(.favourite, on: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertTrue(may(.usualMeal, "2026-12-28"), "The hint of the day is still open.")
        XCTAssertFalse(may(.favourite, "2026-12-29"))
        Tip.close(.mealTime, on: "2026-12-29", ownerID: owner, defaults: defaults)
        XCTAssertFalse(may(.mealTime, "2026-12-30"), "Closed within its first second")
        XCTAssertFalse(may(.waterButton, "2026-12-29"), "Its day is used up.")
        XCTAssertTrue(may(.waterButton, "2026-12-30"))
    }

    // MARK: - Big or small

    private func take(_ events: [Celebration.Event], on day: String = "2026-12-28", by person: UUID? = nil) -> Celebration.Moment? {
        Celebration.take(events, today: day, ownerID: person ?? owner, defaults: defaults)
    }

    func testOnlyTheFourRareThingsAreBig() {
        let rare: [Celebration.Event] = [.firstWorkout(workout), .rank(track: "push_up", tier: 1), .chapter(1),
                                         .fullWeek(monday: "2026-12-28", done: 2, planned: 2, trained: [true, true, false, false, false, false, false])]
        for event in rare { XCTAssertEqual(take([.workout(workout, .sets(3)), event])?.isBig, true, event.id) }
        for event in [Celebration.Event.medal(movementID: "l_sit", level: .gold), .day("2026-12-28", steps: 9), .workout(workout, .sets(3)),
                      .newBest(exercise: "Goblet Squat", kg: 24, reps: 8, workout: workout)] {
            XCTAssertEqual(take([event])?.isBig, false, event.id)
        }
    }

    func testTheSecondRareThingOfADayIsTheCardAndTheNextDayIsFreeAgain() throws {
        XCTAssertTrue(try XCTUnwrap(take([.rank(track: "push_up", tier: 1)])).isBig)
        Celebration.rememberBig(today: "2026-12-28", ownerID: owner, defaults: defaults)
        XCTAssertFalse(try XCTUnwrap(take([.rank(track: "pull_up", tier: 1)])).isBig)
        XCTAssertTrue(try XCTUnwrap(take([.rank(track: "pull_up", tier: 1)], by: other)).isBig, "The day of one account is not the day of another.")
        XCTAssertTrue(try XCTUnwrap(take([.rank(track: "plank", tier: 1)], on: "2026-12-29")).isBig)
    }

    func testAMomentThatWasNeverShownBigLeavesTheDayFree() throws {
        XCTAssertTrue(try XCTUnwrap(take([.rank(track: "push_up", tier: 1)])).isBig)
        XCTAssertTrue(try XCTUnwrap(take([.rank(track: "pull_up", tier: 1)])).isBig, "The first came too late and stood as a card.")
    }

    func testWhatBuild480ShowedNeverComesBackAndDoesNotTakeTheDay() throws {
        defaults.set(["first-workout": "2026-12-28", "rank:push_up:2": "2026-12-28", "week:2026-12-28": "2026-12-28"],
                     forKey: "apex.celebrations.shown.v1.\(owner.uuidString.lowercased())")
        XCTAssertNil(take([.firstWorkout(workout), .rank(track: "push_up", tier: 2)]))
        XCTAssertTrue(try XCTUnwrap(take([.chapter(1)])).isBig)
        XCTAssertEqual(Celebration.shown(ownerID: owner, defaults: defaults), ["first-workout", "rank:push_up:2", "week:2026-12-28", "chapter:1"])
    }

    func testTheHighestRankStandsForThoseBelowAndNoneOfThemComesAfterAnUndo() {
        let passed = [1, 2, 3].map { Celebration.Event.rank(track: "push_up", tier: $0) }
        XCTAssertEqual(take(passed + [.rank(track: "pull_up", tier: 1)])?.events.map(\.id), ["rank:push_up:3", "rank:pull_up:1"])
        XCTAssertNil(take(passed), "Undone and earned again")
        XCTAssertNil(take(Array(passed.prefix(2))), "Undone and earned again, a little lower")
        XCTAssertEqual(take([.rank(track: "push_up", tier: 4)])?.events.map(\.id), ["rank:push_up:4"])
    }

    func testTheQuestThatWinsTheLastMedalOfChapterTwoCompletesIt() throws {
        func standing(_ drill: SkillMedals.Drill, _ level: SkillMedals.Level) -> SkillMedals.Standing {
            .init(drill: drill, level: level, bestHoldSeconds: nil, practiceDays: 1, earnedOn: [])
        }
        let one = SkillMedals.drills.map { standing($0, .gold) }, two = SkillMedals.chapterTwo.map { standing($0, .gold) }
        XCTAssertEqual(two.count, one.count)
        let nearlyOne = Array(one.dropLast()) + [standing(SkillMedals.drills[one.count - 1], .silver)]
        let nearlyTwo = Array(two.dropLast()) + [standing(SkillMedals.chapterTwo[two.count - 1], .silver)]
        XCTAssertEqual(Celebration.chapters(completedFrom: nearlyOne, to: one + nearlyTwo), [1])
        XCTAssertEqual(Celebration.chapters(completedFrom: one + nearlyTwo, to: one + two), [2])
        XCTAssertEqual(Celebration.chapters(completedFrom: one + two, to: one + two), [])
        XCTAssertEqual(Celebration.chapters(completedFrom: one + nearlyTwo, to: one + nearlyTwo), [])
    }

    // MARK: - What one finished workout earned

    private let planDay = UUID()

    private func session(_ date: String, at hour: Int = 9, notes: String = "") -> WorkoutSession {
        WorkoutSession(
            id: UUID(), userID: owner, date: date, programDayID: planDay, isLite: false, isDeload: false,
            isEventRecovery: false, completed: true, qualityScore: 1,
            startedAt: String(format: "%@T%02d:00:00Z", date, hour), completedAt: String(format: "%@T%02d:40:00Z", date, hour), notes: notes
        )
    }

    private func set(_ movementID: String, in session: WorkoutSession, kg: Double? = nil, reps: Int? = nil,
                     seconds: Int? = nil, number: Int = 1, skipped: Bool = false) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), userID: owner, sessionID: session.id, exerciseID: nil,
            exerciseName: MovementTiming.movement(named: movementID, movementID: movementID)?.name ?? movementID,
            setNumber: number, weightKG: kg, reps: reps, rir: nil, movementID: movementID, durationSeconds: seconds,
            skipped: skipped, overrideFlag: false, createdAt: session.date + "T09:30:00Z"
        )
    }

    private func data(_ sessions: [WorkoutSession], _ logs: [WorkoutLog]) -> DashboardData {
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.workoutSessions = sessions
        data.workoutLogs = logs
        data.exercises = []
        return data
    }

    private func events(_ workout: WorkoutSession, among sessions: [WorkoutSession], _ logs: [WorkoutLog],
                        planned: Set<String> = [], awards: Bool = true) -> [Celebration.Event] {
        Celebration.afterWorkout(workout.id, owner: owner, data: data(sessions, logs), awards: awards,
                                 trainsOn: { planned.contains($0) })
    }

    private func best(_ events: [Celebration.Event]) -> (exercise: String, kg: Double, reps: Int?)? {
        events.lazy.compactMap { if case .newBest(let exercise, let kg, let reps, _) = $0 { (exercise, kg, reps) } else { nil } }.first
    }

    private func ids(_ events: [Celebration.Event], _ kind: String) -> [String] {
        events.map(\.id).filter { $0.hasPrefix(kind) }
    }

    func testABestNeedsAnEarlierLoadedSessionAndMoreThanATie() throws {
        let first = session("2026-11-02"), second = session("2026-11-04")
        func after(_ kg: Double, _ reps: Int, before: (Double, Int) = (40, 8)) -> (exercise: String, kg: Double, reps: Int?)? {
            best(events(second, among: [first, second], [
                set("goblet_squat", in: first, kg: before.0, reps: before.1), set("goblet_squat", in: second, kg: kg, reps: reps),
            ]))
        }
        XCTAssertNil(best(events(first, among: [first], [set("goblet_squat", in: first, kg: 40, reps: 8)])), "A first time is a start")
        XCTAssertNil(after(40, 8), "A tie")
        XCTAssertNil(after(35, 20))
        XCTAssertEqual(after(42.5, 5)?.kg, 42.5)
        XCTAssertEqual(after(40, 9)?.reps, 9)
        XCTAssertNil(after(20, 8, before: (0, 12)), "Without a weight before, this is the first load")
    }

    func testATieIsNoBestEvenWhenTheTiedWorkoutIsEnteredForAnEarlierDay() {
        let late = session("2026-11-04"), entered = session("2026-11-02")
        let logs = [late, entered].map { set("goblet_squat", in: $0, kg: 40, reps: 8) }
        XCTAssertNil(best(events(entered, among: [late, entered], logs)))
    }

    func testOfSeveralBestsTheLargestStepUpIsNamed() {
        let first = session("2026-11-02"), second = session("2026-11-04")
        let found = events(second, among: [first, second], [
            set("barbell_bench_press", in: first, kg: 80, reps: 5), set("goblet_squat", in: first, kg: 20, reps: 10),
            set("barbell_bench_press", in: second, kg: 85, reps: 5), set("goblet_squat", in: second, kg: 24, reps: 10),
        ])
        XCTAssertEqual(ids(found, "best:").count, 1)
        XCTAssertEqual(best(found)?.kg, 24, "20 to 24 is a fifth more, 80 to 85 is not")
    }

    func testTheBestIsTheAvatarsBestWorkingLoad() throws {
        let sessions = ["2026-11-02", "2026-11-04", "2026-11-06"].map { session($0) }
        let logs = zip(sessions, [40.0, 37.5, 45]).flatMap { session, kg in
            [set("goblet_squat", in: session, kg: kg - 10, reps: 12), set("goblet_squat", in: session, kg: kg, reps: 6, number: 2)]
        }
        let history = try XCTUnwrap(StrengthProgress.exerciseHistory(ownerID: owner, sessions: sessions, logs: logs).first)
        let shown = try XCTUnwrap(StrengthProgress.recordIndex(history.workingLoads.map { ($0.kg, $0.reps) }))
        let found = try XCTUnwrap(best(events(sessions[2], among: sessions, logs)))
        XCTAssertEqual(found.kg, history.workingLoads[shown].kg)
        XCTAssertEqual(found.reps, history.workingLoads[shown].reps)
        XCTAssertEqual(found.exercise, history.name)
        XCTAssertNil(best(events(sessions[1], among: sessions, logs)))
    }

    func testTheNumberIsTheReceiptsVolumeOrElseItsSets() {
        let done = session("2026-11-02")
        func figure(_ logs: [WorkoutLog]) -> Celebration.Figure? {
            events(done, among: [done], logs).lazy.compactMap { if case .workout(_, let figure) = $0 { figure } else { nil } }.first
        }
        let loaded = [set("goblet_squat", in: done, kg: 20, reps: 10), set("goblet_squat", in: done, kg: 24, reps: 8, number: 2)]
        XCTAssertEqual(figure(loaded), .volume(kg: WorkoutReceipt.summarize(loaded).loadedVolumeKG))
        XCTAssertEqual(figure(loaded), .volume(kg: 392))
        let partial = loaded + [set("barbell_bench_press", in: done, reps: 8)]
        XCTAssertTrue(WorkoutReceipt.summarize(partial).partialVolume)
        XCTAssertEqual(figure(partial), .sets(3), "A number with a star is not shown as the achievement")
        XCTAssertEqual(figure([set("barbell_bench_press", in: done, reps: 8)]), .sets(1))
        XCTAssertEqual(figure([set("push_up", in: done, reps: 12)]), .sets(1), "Body weight is never the number")
        XCTAssertEqual(figure([]), Celebration.Figure.none)
        XCTAssertEqual(figure([set("goblet_squat", in: done, skipped: true)]), Celebration.Figure.none)
    }

    func testAWarmUpAloneEarnsNothingAndDoesNotUseUpTheFirstWorkout() throws {
        let warmup = try XCTUnwrap(PlayerTimeline.WarmupOnly(total: 300, remaining: 60, text: "Walk"))
        let walk = session("2026-11-02", notes: warmup.notes), real = session("2026-11-03")
        XCTAssertEqual(events(walk, among: [walk], []), [])
        XCTAssertEqual(ids(events(real, among: [walk, real], [set("push_up", in: real, reps: 5)]), "first"), ["first-workout"])
    }

    /// A quest and a rank test are saved as quick logs with one set. They earn medals, not days of training.
    func testAQuestOrARankTestIsNoDayOfTraining() throws {
        let plan: Set = ["2026-11-02", "2026-11-04", "2026-11-06"]
        let monday = session("2026-11-02"), wednesday = session("2026-11-04"), friday = session("2026-11-06")
        let test = session("2026-11-03", notes: ManualWorkout.notes(title: "Challenge test"))
        let sets = [monday, wednesday, friday].map { set("push_up", in: $0, reps: 5) }
        for tested in [set("single_leg_stand", in: test, seconds: 20), set("push_up", in: test, reps: 20)] {
            XCTAssertEqual(ids(events(wednesday, among: [monday, test, wednesday], sets + [tested], planned: plan), "week"), [])
            XCTAssertEqual(ids(events(friday, among: [monday, test, wednesday, friday], sets + [tested], planned: plan), "week"),
                           ["week:2026-11-02"])
            XCTAssertEqual(ids(events(test, among: [test], [tested]), "first"), [])
            XCTAssertEqual(ids(events(wednesday, among: [test, wednesday], sets + [tested]), "first"), ["first-workout"])
        }
        let run = set("run_outdoor", in: test, seconds: 1_800)
        XCTAssertEqual(ids(events(wednesday, among: [monday, test, wednesday], sets + [run], planned: plan), "week"), ["week:2026-11-02"],
                       "Any other quick log is training")
    }

    /// The sentence under the card never denies the record on it.
    func testMoreRepsOrTheOtherDumbbellCountAreNotHeldSteadyOrBelow() throws {
        func insight(_ name: String, _ sets: [(String, Double, Int)]) throws -> StrengthProgress.SessionInsight {
            let workouts = sets.indices.map { session("2026-11-0\($0 + 2)") }
            let logs = zip(workouts, sets).map { workout, done -> WorkoutLog in
                var log = set("single_leg_romanian_deadlift", in: workout, kg: done.1, reps: done.2)
                log.exerciseName = done.0
                return log
            }
            return try XCTUnwrap(StrengthProgress.sessionInsights(sessions: workouts, logs: logs, sessionID: workouts[workouts.count - 1].id).first)
        }
        let names = ExerciseCatalog.choices.filter { $0.movementID == "single_leg_romanian_deadlift" }.map(\.name)
        let one = try XCTUnwrap(names.first { StrengthProgress.oneDumbbellBase($0) != nil })
        let two = try XCTUnwrap(names.first { StrengthProgress.oneDumbbellBase($0) == nil })
        XCTAssertTrue(try insight(two, [(two, 10, 10), (two, 10, 12)]).gainedReps)
        XCTAssertFalse(try insight(two, [(two, 10, 10), (two, 10, 10)]).gainedReps)
        XCTAssertFalse(try insight(two, [(two, 10, 10), (two, 8, 12)]).gainedReps)
        XCTAssertEqual(try insight(two, [(one, 20, 10), (two, 10, 10), (two, 12.5, 10)]).loadDelta, 2.5)
        XCTAssertNil(try insight(two, [(one, 20, 10), (two, 10, 10)]).loadDelta)
    }

    func testTheFirstWorkoutIsFirstOnceEvenAfterItWasDeleted() throws {
        let first = session("2026-11-02"), other = session("2026-11-03")
        let earned = events(first, among: [first], [set("goblet_squat", in: first, kg: 20, reps: 10)])
        XCTAssertEqual(ids(earned, "first"), ["first-workout"])
        XCTAssertEqual(ids(events(other, among: [first, other], [set("goblet_squat", in: other, kg: 20, reps: 10)]), "first"), [])
        XCTAssertEqual(ids(events(first, among: [first], []), "first"), [], "Ticked as done without a set")
        let sets = [set("goblet_squat", in: other, kg: 20, reps: 10)]
        XCTAssertEqual(ids(events(other, among: [first, other], sets), "first"), [], "Its sets may not be on this phone")
        XCTAssertEqual(ids(events(other, among: [first, other], sets + [set("goblet_squat", in: first, skipped: true)]), "first"),
                       ["first-workout"], "Nothing was done in the one before")

        Celebration.remember(try XCTUnwrap(Celebration.moment(earned, shown: [])), today: "2026-11-02", ownerID: owner, defaults: defaults)
        let again = events(other, among: [other], [set("goblet_squat", in: other, kg: 20, reps: 10)])
        let moment = Celebration.moment(again, shown: Celebration.shown(ownerID: owner, defaults: defaults))
        XCTAssertEqual(moment?.events.map(\.id), ["workout:\(other.id.uuidString.lowercased())"])
    }

    func testFirstWorkoutRankAndMedalAreOneMoment() throws {
        let first = session("2026-11-02")
        let logs = [set("push_up", in: first, reps: 30), set("l_sit", in: first, seconds: 12)]
        let moment = try XCTUnwrap(Celebration.moment(events(first, among: [first], logs), shown: []))
        XCTAssertEqual(moment.events.first, .firstWorkout(first.id))
        let ranks = ids(moment.events, "rank:push_up:")
        XCTAssertEqual(ranks.count, 1, "Only the highest of several ranks")
        XCTAssertEqual(ranks.first, ExerciseRanks.raised(by: first.id, ownerID: owner, data: data([first], logs))
            .first { $0.id == "push_up" }.map { "rank:push_up:\($0.tier)" })
        XCTAssertEqual(ids(moment.events, "medal:"), ["medal:l_sit:2"], "Bronze and Silver at once are Silver")
        XCTAssertEqual(ids(events(first, among: [first], logs, awards: false), "rank:"), [])
        XCTAssertEqual(ids(events(first, among: [first], logs, awards: false), "medal:"), [])
    }

    func testAWeekIsFullWhenAsManyDaysWereTrainedAsThePlanAsksFor() {
        let plan: Set = ["2026-11-02", "2026-11-04", "2026-11-06"]  // Monday, Wednesday, Friday
        func full(_ trained: [Int]) -> [Celebration.Event] {
            [.fullWeek(monday: "2026-11-02", done: 3, planned: 3, trained: (1...7).map(trained.contains))]
        }
        func week(_ dates: [String], planned: Set<String>, empty: Bool = false) -> [Celebration.Event] {
            let sessions = dates.enumerated().map { session($1, at: 8 + $0) }
            let logs = sessions.enumerated().map { set("push_up", in: $1, reps: 5, skipped: empty && $0 == 0) }
            return events(sessions[sessions.count - 1], among: sessions, logs, planned: planned)
                .filter { if case .fullWeek = $0 { true } else { false } }
        }
        XCTAssertEqual(week(["2026-11-02", "2026-11-05", "2026-11-06"], planned: plan), full([1, 4, 5]), "Wednesday moved to Thursday")
        XCTAssertEqual(week(["2026-11-06", "2026-11-05", "2026-11-02"], planned: plan), full([1, 4, 5]), "Monday entered last")
        XCTAssertEqual(week(["2026-11-04", "2026-11-07", "2026-11-08"], planned: plan), full([3, 6, 7]), "The days trained, not the planned ones")
        XCTAssertEqual(week(["2026-11-02", "2026-11-04"], planned: plan), [])
        XCTAssertEqual(week(["2026-11-02", "2026-11-04", "2026-11-04"], planned: plan), [], "Two workouts on one day are one day")
        XCTAssertEqual(week(["2026-11-02", "2026-11-04", "2026-11-06", "2026-11-07"], planned: plan), [], "It was full before")
        XCTAssertEqual(week(["2026-11-01", "2026-11-04", "2026-11-06"], planned: plan), [], "Sunday belongs to the week before")
        XCTAssertEqual(week(["2026-11-02", "2026-11-04", "2026-11-06"], planned: plan, empty: true), [], "A day without a done set")
        XCTAssertEqual(week(["2026-11-02"], planned: ["2026-11-02"]), [])
        XCTAssertEqual(week(["2026-11-02", "2026-11-04", "2026-11-06"], planned: []), [])
    }

    func testTheWorkoutThatWinsTheLastMedalCompletesTheChapter() throws {
        let all = APEXDebugFixture.skillMedalHistory(userID: owner, planDay: planDay, amount: "all")
        let last = session(Date().apexDateKey)
        let logs = all.logs.filter { $0.movementID != "l_sit" }
        let gold = set("l_sit", in: last, seconds: 30), silver = set("l_sit", in: last, seconds: 29)
        XCTAssertEqual(ids(events(last, among: all.sessions + [last], logs + [silver]), "chapter:"), [])
        let won = events(last, among: all.sessions + [last], logs + [gold])
        XCTAssertEqual(ids(won, "chapter:"), ["chapter:1"])
        XCTAssertEqual(ids(won, "medal:"), ["medal:l_sit:3"])

        let next = session(APEXDateMath.adding(days: 1, to: last.date))
        let later = events(next, among: all.sessions + [last, next], logs + [gold, set("l_sit", in: next, seconds: 30)])
        XCTAssertEqual(ids(later, "chapter:"), [], "The chapter was complete before")
    }

    func testACopyThatCameBySyncEarnsNothingAgain() {
        let first = session("2026-11-02")
        let mine = session("2026-11-04")
        var copy = session("2026-11-04")
        copy.completedAt = "2026-11-04T10:30:00Z"
        let logs = [set("goblet_squat", in: first, kg: 20, reps: 10), set("l_sit", in: first, seconds: 4)]
            + [mine, copy].flatMap { [set("goblet_squat", in: $0, kg: 24, reps: 10), set("l_sit", in: $0, seconds: 12)] }
        let sessions = [first, mine, copy]
        let plan: Set = ["2026-11-02", "2026-11-04"]
        XCTAssertEqual(events(copy, among: sessions, logs, planned: plan).map(\.id), ["workout:\(copy.id.uuidString.lowercased())"])
        let kept = events(mine, among: sessions, logs, planned: plan)
        XCTAssertEqual(best(kept)?.kg, 24)
        XCTAssertEqual(ids(kept, "medal:") + ids(kept, "week:"), ["medal:l_sit:2", "week:2026-11-02"])
    }
}
