import SwiftUI
import XCTest
@testable import APEX

@MainActor
final class DayMomentTests: XCTestCase {
    private let owner = UUID()
    private struct Refused: Error, Equatable {}

    override func invokeTest() {
        continueAfterFailure = false
        super.invokeTest()
    }

    /// Everything of today is logged but two supplements of one time.
    private func evening(_ change: (inout DashboardData) -> Void = { _ in }) throws -> (AppSession, AccountOperationLease) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { @MainActor [owner] in
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
            UserDefaults.standard.removeObject(forKey: "apex.celebrations.shown.v1.\(owner.uuidString.lowercased())")
            UserDefaults.standard.removeObject(forKey: "apex.simple.next-card-skipped.\(owner.uuidString.lowercased())")
        }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        var data = APEXDebugFixture.dashboard(userID: owner)
        APEXDebugFixture.nextCard("evening", in: &data)
        change(&data)
        session.data = data
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in }
        return (session, try XCTUnwrap(session.accountOperationLease()))
    }

    private func take(_ session: AppSession, _ operation: AccountOperationLease) async throws {
        try await session.setSupplements(session.data.supplements.map(\.id), taken: true, on: session.data.accountDay(), operation: operation)
    }

    func testTheSaveThatCompletesTheDayCarriesItsNumberOfSteps() async throws {
        let (session, operation) = try evening()
        let first = session.data.supplements[0]
        try await session.countingTheDay {
            try await session.setSupplements([first.id], taken: true, on: session.data.accountDay(), operation: operation)
        }
        XCTAssertNil(session.dayMoment, "One supplement is still open")
        let answer = try await session.countingTheDay { try await take(session, operation); return "saved" }
        XCTAssertEqual(answer, "saved")
        XCTAssertEqual(session.dayMoment?.events, [.day(session.data.accountDay(), steps: 5)])
    }

    func testASaveOnADayThatWasCompleteAlreadyIsNoMoment() async throws {
        let (session, operation) = try evening()
        try await take(session, operation)
        await session.countingTheDay {}
        XCTAssertNil(session.dayMoment, "The Watch or a sync completed it, not this save")
    }

    func testADayThatWasShownStaysQuietAfterUndoAndSavingAgain() async throws {
        let (session, operation) = try evening()
        try await session.countingTheDay { try await take(session, operation) }
        let moment = try XCTUnwrap(session.dayMoment)
        Celebration.remember(moment, today: session.data.accountDay(), ownerID: owner)
        session.dayMoment = nil
        try await session.setSupplements(session.data.supplements.map(\.id), taken: false, on: session.data.accountDay(), operation: operation)
        try await session.countingTheDay { try await take(session, operation) }
        XCTAssertNil(session.dayMoment)
    }

    func testAnErrorOfTheSavePassesThroughAndIsNoMoment() async throws {
        let (session, operation) = try evening()
        do {
            try await session.countingTheDay { try await take(session, operation); throw Refused() }
            XCTFail("The error was swallowed")
        } catch { XCTAssertEqual(error as? Refused, Refused()) }
        XCTAssertNil(session.dayMoment)
    }

    func testAnotherAccountNeverGetsTheMoment() async throws {
        let (session, operation) = try evening()
        try await session.countingTheDay {
            try await take(session, operation)
            session.debugConfigureSignedInOwner(UUID())
        }
        XCTAssertNil(session.dayMoment)
    }

    func testThereIsNoMomentWithoutTheCardThatWouldPlayIt() async throws {
        for (addon, value) in [("uiMode", JSONValue.string("advanced")), ("simple_show_next_card", .bool(false))] {
            let (session, operation) = try evening { $0.settings?.addons[addon] = value }
            try await session.countingTheDay { try await take(session, operation) }
            XCTAssertNil(session.dayMoment, addon)
        }
    }

    private func ownWorkout(on day: String) -> WorkoutSession {
        WorkoutSession(id: UUID(), userID: owner, date: day, programDayID: UUID(), isLite: false, isDeload: false, isEventRecovery: false,
                       completed: true, qualityScore: 1, startedAt: day + "T09:00:00Z", completedAt: day + "T09:40:00Z",
                       notes: ManualWorkout.notes(title: "Legs"))
    }

    /// Someone who only logs their own workouts: no food, no supplements, and water is switched off in the card.
    func testADayThatAskedForNothingHasNoCount() async throws {
        let (session, _) = try evening { data in
            data.settings?.addons["simple_next_card_water"] = .bool(false)
            data.supplements = []; data.supplementLogs = []
            data.loggedMeals = []; data.loggedFoodEntries = []; data.mealLogs = []; data.meals = []
            data.workoutSessions = [self.ownWorkout(on: APEXDateMath.adding(days: -20, to: data.accountDay()))]
            data.workoutLogs = []
        }
        XCTAssertNil(NextStep.current(try XCTUnwrap(session.nextStepInput())), "The card offers nothing")
        await session.countingTheDay { session.data.workoutSessions.append(ownWorkout(on: session.data.accountDay())) }
        XCTAssertEqual(NextStep.current(try XCTUnwrap(session.nextStepInput())), .allDone)
        XCTAssertNil(session.dayMoment, "0 of 0 is no number")
    }

    func testAWorkoutWithEverySetSkippedIsNoPartOfACompletedDay() async throws {
        for skipped in [true, false] {
            let (session, operation) = try evening { data in
                let workout = self.ownWorkout(on: data.accountDay())
                data.workoutSessions = [workout]
                data.workoutLogs = [WorkoutLog(id: UUID(), userID: self.owner, sessionID: workout.id, exerciseID: nil, exerciseName: "Push-up",
                                               setNumber: 1, weightKG: nil, reps: 5, rir: nil, movementID: "push_up", skipped: skipped,
                                               overrideFlag: false, createdAt: workout.date + "T09:30:00Z")]
            }
            try await session.countingTheDay { try await take(session, operation) }
            XCTAssertEqual(session.dayMoment == nil, skipped)
        }
    }

    /// Completed on the Simple page and never played, because the person went on in Advanced overnight.
    func testAWorkoutNeverShowsTheCompletedDayOfYesterday() async throws {
        for (ago, meets) in [(1, false), (0, true)] {
            let (session, operation) = try evening()
            let today = session.data.accountDay(), workout = ownWorkout(on: today)
            let completed = Celebration.Event.day(APEXDateMath.adding(days: -ago, to: today), steps: 5)
            session.dayMoment = Celebration.moment([completed], shown: [])
            session.data.workoutSessions.append(workout)
            let moment = await session.moment(after: workout.id, operation: operation).value
            XCTAssertEqual(moment?.events.contains(completed), meets)
        }
    }

    func testADayWithAStepPutOffIsNotComplete() async throws {
        let (session, operation) = try evening { $0.loggedMeals.removeAll { $0.mealSlot == "lunch" } }
        NextStep.skip("meal:lunch", on: session.data.accountDay(), ownerID: owner)
        try await session.countingTheDay { try await take(session, operation) }
        XCTAssertNil(session.dayMoment)
    }

    /// The whole way from the plan to the big page, for a plan with Monday and Thursday.
    func testTheLastPlannedWorkoutOfAWeekIsBigAndOneBeforeItIsNot() async throws {
        let (session, operation) = try evening { data in
            for program in data.programs where program.slug != "custom" {
                for weekday in [1, 4] {
                    let id = UUID()
                    data.programDays.append(ProgramDay(id: id, userID: self.owner, programID: program.id, weekday: weekday, name: "Full body",
                                                       dayType: "upper", estimatedMinutes: 30, warmupNote: "", sortOrder: 1))
                    data.exercises.append(Exercise(
                        id: UUID(), userID: self.owner, programDayID: id, name: "Push-ups", sets: 3, repMin: 8, repMax: 15, repUnit: "reps",
                        perSide: false, restSeconds: 75, tempoUp: 2, tempoDown: 3, tempoPause: 0.5, tempoNote: "", notes: "",
                        incrementKG: 2, isLite: false, optional: false, sortOrder: 1
                    ))
                }
            }
        }
        let week = Celebration.week(of: APEXDateMath.adding(days: -7, to: session.data.accountDay()))
        let trained = [true, false, false, true, false, false, false]
        XCTAssertEqual(week.map(session.trains), trained)
        // An older one, so the week does not hold the very first workout.
        for (day, isFull) in [(APEXDateMath.adding(days: -14, to: week[0]), false), (week[0], false), (week[3], true)] {
            let workout = ownWorkout(on: day)
            session.data.workoutSessions.append(workout)
            session.data.workoutLogs.append(WorkoutLog(id: UUID(), userID: owner, sessionID: workout.id, exerciseID: nil, exerciseName: "Curl",
                                                       setNumber: 1, weightKG: nil, reps: 5, rir: nil, movementID: nil, skipped: false,
                                                       overrideFlag: false, createdAt: day + "T09:30:00Z"))
            let moment = await session.moment(after: workout.id, operation: operation).value
            XCTAssertEqual(moment?.trophy == .week(trained), isFull, day)
            if isFull { XCTAssertEqual(moment?.isBig, true) }
        }
    }

    @MainActor private final class Page {
        var receipt: FinishedSession?
        var binding: Binding<FinishedSession?> { Binding { self.receipt } set: { self.receipt = $0 } }
    }

    func testAReceiptOpensWithItsResultAndNeverForAnotherAccount() async throws {
        let (session, operation) = try evening()
        let page = Page(), workout = UUID(), moment = Celebration.Moment(events: [.chapter(1)])
        let earned = Task<Celebration.Moment?, Never> { moment }
        _ = await earned.value
        let told = await session.openReceipt(of: workout, with: earned, operation: operation, in: page.binding)
        XCTAssertEqual(told, moment)
        XCTAssertEqual(page.receipt, FinishedSession(id: workout, moment: moment))

        page.receipt = nil
        session.debugConfigureSignedInOwner(UUID())
        let nothing = await session.openReceipt(of: workout, with: earned, operation: operation, in: page.binding)
        XCTAssertNil(nothing)
        XCTAssertNil(page.receipt, "Another person signed in while the save ran.")
    }

    func testALateResultArrivesOnTheOpenReceiptAndNeverOpensAClosedOne() async throws {
        let (session, operation) = try evening()
        let moment = Celebration.Moment(events: [.chapter(1)])
        for isClosed in [false, true] {
            let page = Page(), workout = UUID()
            let (gate, open) = AsyncStream<Void>.makeStream()
            let earned = Task<Celebration.Moment?, Never> { for await _ in gate { break }; return moment }
            let opening = Task { await session.openReceipt(of: workout, with: earned, operation: operation, in: page.binding) }
            for _ in 0..<200 where page.receipt == nil { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(page.receipt, FinishedSession(id: workout), "It does not wait for a slow result.")
            if isClosed { page.receipt = nil }
            open.yield()
            let told = await opening.value
            XCTAssertEqual(told, moment)
            XCTAssertEqual(page.receipt, isClosed ? nil : FinishedSession(id: workout, moment: moment))
        }
    }

    func testABigMomentTakesTheDayWhenItIsOnTheScreenAndLeavesWithItsAccount() async throws {
        let (session, _) = try evening()
        let today = session.data.accountDay()
        let moment = try XCTUnwrap(Celebration.take([.chapter(1)], today: today, ownerID: owner, defaults: session.defaults))
        var closed = 0
        XCTAssertTrue(moment.isBig && Celebration.isBigFree(today: today, ownerID: owner, defaults: session.defaults))
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: Color.white.bigMoment(moment, on: today) { closed += 1 }.environment(session))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(Celebration.isBigFree(today: today, ownerID: owner, defaults: session.defaults))
        XCTAssertEqual(closed, 0)
        session.data = APEXDebugFixture.dashboard(userID: UUID())
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(closed, 1, "Another person must not see it.")
    }
}
