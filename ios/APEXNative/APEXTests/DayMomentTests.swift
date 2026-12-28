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

    func testADayWithAStepPutOffIsNotComplete() async throws {
        let (session, operation) = try evening { $0.loggedMeals.removeAll { $0.mealSlot == "lunch" } }
        NextStep.skip("meal:lunch", on: session.data.accountDay(), ownerID: owner)
        try await session.countingTheDay { try await take(session, operation) }
        XCTAssertNil(session.dayMoment)
    }
}
