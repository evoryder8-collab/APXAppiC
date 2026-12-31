import os
import Supabase
import XCTest
@testable import APEX

/// The live channel as a test drives it. It speaks the server's own words, so what the phone makes of them is tested too.
private final class FakeChannel: Sendable {
    private let listeners = OSAllocatedUnfairLock(initialState: [@Sendable (LiveSignal) -> Void]())
    var timesOpened: Int { listeners.withLock { $0.count } }
    func open(_ listener: @escaping @Sendable (LiveSignal) -> Void) { listeners.withLock { $0.append(listener) } }

    static func signal(_ event: String, _ payload: JSONObject) -> LiveSignal? {
        LiveSignal(RealtimeMessageV2(joinRef: nil, ref: nil, topic: "realtime:test", event: event, payload: payload))
    }

    static func change(_ type: String, _ table: String, _ row: JSONObject) -> LiveSignal? {
        let isRemoval = type == "DELETE"
        return signal("postgres_changes", ["ids": [1], "data": .object([
            "schema": "public", "table": .string(table), "type": .string(type), "commit_timestamp": "2026-12-31T09:00:00.000Z",
            "columns": [], "errors": nil, "record": isRemoval ? nil : .object(row), "old_record": isRemoval ? .object(row) : [:]
        ])])
    }

    private func say(_ signal: LiveSignal?) {
        guard let signal else { return }
        listeners.withLock { $0.last }?(signal)
    }

    func changed(_ table: String, _ row: some Codable, type: String = "UPDATE") throws { say(Self.change(type, table, try JSONObject(row))) }
    func refuses() {
        say(Self.signal("system", ["extension": "postgres_changes", "status": "error", "channel": "test",
                                   "message": "Unable to subscribe to changes with given parameters."]))
    }
    func listens() {
        say(Self.signal("system", ["extension": "postgres_changes", "status": "ok", "channel": "test", "message": "Subscribed to PostgreSQL"]))
    }
}

/// Which changes make the phone read again.
final class LiveChangeTests: XCTestCase {
    private let owner = UUID()

    private func isNews(_ type: String, _ table: String, _ row: JSONObject, in data: DashboardData = .empty, plan: PlanRow? = nil) throws -> Bool {
        guard case let .change(change) = try XCTUnwrap(FakeChannel.change(type, table, row)) else { return false }
        return change.isNews(for: owner, in: data, plan: plan)
    }

    func testEveryTableIsHeardForItsOwnerAndForNobodyElse() throws {
        for table in LiveTable.allCases.map(\.rawValue) {
            let id = AnyJSON.string(UUID().uuidString.lowercased())
            XCTAssertTrue(try isNews("INSERT", table, ["id": id, "user_id": .string(owner.uuidString.lowercased())]), table)
            // A coach may read a client's rows, so the server sends those as well.
            XCTAssertFalse(try isNews("INSERT", table, ["id": id, "user_id": .string(UUID().uuidString.lowercased())]), table)
            // Everybody hears of every removal, without a name on it.
            XCTAssertFalse(try isNews("DELETE", table, ["id": id]), table)
        }
        for table in ["activity_types", "foods", "rpg_snapshots", "coach_relationships"] {
            XCTAssertNil(FakeChannel.change("INSERT", table, ["user_id": .string(owner.uuidString)]), table)
        }
    }

    func testWhatThePhoneShowsAlreadyIsNoNews() throws {
        var data = APEXDebugFixture.dashboard(userID: owner)
        let supplement = try XCTUnwrap(data.supplements.first)
        var row = try JSONObject(supplement)
        row["created_at"] = "2026-12-31T09:00:00+00:00"
        XCTAssertFalse(try isNews("UPDATE", "supplements", row, in: data), "A column the phone does not know changes nothing.")
        row["name"] = "Magnesium at night"
        XCTAssertTrue(try isNews("UPDATE", "supplements", row, in: data))
        XCTAssertTrue(try isNews("DELETE", "supplements", ["id": .string(supplement.id.uuidString.lowercased())], in: data))

        // The phone writes a time as "Z", the server gives it back as "+00:00".
        let drink = HydrationEvent(id: UUID(), userID: owner, clientIdempotencyKey: "a", localDate: "2026-12-31",
                                   occurredAt: "2026-12-31T09:00:00Z", amountML: 250, kind: .water, paletteToken: "aqua", iconToken: "drop.fill",
                                   source: .iPhone, healthKitSampleID: nil, createdAt: "2026-12-31T09:00:00Z", updatedAt: "2026-12-31T09:00:00Z")
        data.hydrationEvents = [drink]
        var saved = try JSONObject(drink)
        for column in ["occurred_at", "created_at", "updated_at"] { saved[column] = "2026-12-31T09:00:00+00:00" }
        XCTAssertFalse(try isNews("INSERT", "hydration_events", saved, in: data))
        // A value that was empty here must not look the same.
        saved["healthkit_sample_id"] = .string(UUID().uuidString)
        XCTAssertTrue(try isNews("UPDATE", "hydration_events", saved, in: data))
    }

    func testItsOwnPlanIsNoNewsToThePhoneAndANewerOrEndedOneIs() throws {
        let held = PlanRow(id: UUID(), revision: 4, plan: .null), id = AnyJSON.string(held.id.uuidString.lowercased())
        let mine: JSONObject = ["id": id, "user_id": .string(owner.uuidString.lowercased()), "revision": 4, "ended_at": nil]
        XCTAssertFalse(try isNews("UPDATE", "meal_plans", mine, plan: held))
        XCTAssertTrue(try isNews("UPDATE", "meal_plans", mine.merging(["revision": 5]) { $1 }, plan: held))
        XCTAssertTrue(try isNews("UPDATE", "meal_plans", mine.merging(["ended_at": "2026-12-31T09:00:00+00:00"]) { $1 }, plan: held))
        XCTAssertTrue(try isNews("INSERT", "meal_plans", mine, plan: nil))
    }

    func testARefusalIsToldApartFromAnAnswer() {
        guard case let .refused(reason) = FakeChannel.signal("system", ["extension": "postgres_changes", "status": "error", "message": "Unable to subscribe"])
        else { return XCTFail("A refusal must not pass in silence.") }
        XCTAssertEqual(reason, "Unable to subscribe")
        guard case .listening = FakeChannel.signal("system", ["extension": "postgres_changes", "status": "ok", "message": "Subscribed to PostgreSQL"])
        else { return XCTFail() }
        XCTAssertNil(FakeChannel.signal("system", ["extension": "presence", "status": "ok"]))
    }

    func testASaveOnItsWayToTheDiskWhenTheReadBeganIsLaidOverIt() throws {
        let row = HydrationEvent(id: UUID(), userID: owner, clientIdempotencyKey: "a", localDate: "2026-12-31", occurredAt: "2026-12-31T09:00:00Z",
                                 amountML: 250, kind: .water, paletteToken: "aqua", iconToken: "drop.fill", source: .iPhone,
                                 healthKitSampleID: nil, createdAt: "2026-12-31T09:00:00Z", updatedAt: "2026-12-31T09:00:00Z")
        let drink = try OfflineOperation.upsert(row, table: "hydration_events", onConflict: "user_id,client_idempotency_key")
        let removal = OfflineOperation.delete(table: "hydration_events", id: row.id)
        let read = DashboardRefreshWrites(owner: owner)
        XCTAssertEqual(read.overlay(atStart: [], accepted: [drink], now: [], failed: []).map(\.id), [drink.id])
        XCTAssertEqual(read.overlay(atStart: [drink], accepted: [drink], now: [], failed: []).map(\.id), [drink.id], "Once is enough.")
        XCTAssertEqual(read.overlay(atStart: [], accepted: [drink], now: [removal], failed: []).map(\.id), [drink.id, removal.id],
                       "What was done later comes later.")
    }
}

/// An open app while another device of the same person saves. The phone reads five seconds apart at most, so these take their time.
@MainActor
final class LiveUpdateTests: XCTestCase {
    private let channel = FakeChannel()

    override func setUp() async throws { EntitlementStore.shared.resetAccount() }
    override func tearDown() async throws { EntitlementStore.shared.resetAccount() }

    private func eventually(within seconds: Double = 12, _ condition: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end, !condition() { try? await Task.sleep(for: .milliseconds(40)) }
        return condition()
    }

    private func reads(_ phone: StubPhone, _ table: String = "meals") -> Int { phone.server.seen.count { $0.hasPrefix("GET /rest/v1/\(table)?") } }

    /// The app, open, with everything read and the channel listening.
    private func open(_ phone: StubPhone, _ rows: DashboardData) async throws -> AppSession {
        try phone.serverAnswers(rows)
        let app = phone.app()
        await app.service.debugUseLiveChannel { [channel] in channel.open($0) }
        await app.bootstrap()
        let isOpen = await eventually { channel.timesOpened == 1 && !app.isRefreshing }
        XCTAssertTrue(isOpen)
        channel.listens()
        // The start may still send or ask something of its own.
        var seen = -1
        while seen != phone.server.seen.count {
            seen = phone.server.seen.count
            try await Task.sleep(for: .seconds(1))
        }
        return app
    }

    /// What another device makes of it: the first supplement has a new name.
    private func renamed(_ rows: DashboardData, _ name: String) -> DashboardData {
        var rows = rows
        rows.supplements[0].name = name
        return rows
    }

    func testManyChangesInOneMomentArriveWithOneReadAndNoneIsLost() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), before = reads(phone)
        let theirs = renamed(rows, "From the website")
        try phone.serverAnswers(theirs)
        for _ in 0..<40 { try channel.changed("supplements", theirs.supplements[0]) }
        let arrived = await eventually { app.data.supplements.first { $0.id == rows.supplements[0].id }?.name == "From the website" }
        XCTAssertTrue(arrived)
        XCTAssertEqual(reads(phone), before + 1)

        // The same row again, and a removal of somebody else's: the phone has nothing to read.
        try channel.changed("supplements", theirs.supplements[0])
        try channel.changed("supplements", ["id": UUID()], type: "DELETE")
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(reads(phone), before + 1)
        await app.signOut()
    }

    func testAChangeHeardDuringAReadMakesOneMoreAndDoesNotStopTheFirst() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), before = reads(phone), supplements = reads(phone, "supplements")
        let first = renamed(rows, "First"), second = renamed(rows, "Second")
        try phone.serverAnswers(first) { path, method in
            method == "GET" && path.hasSuffix("/meals") ? .late(2, .json(200, "[]")) : nil
        }
        try channel.changed("supplements", first.supplements[0])
        let began = await eventually { reads(phone) == before + 1 && reads(phone, "supplements") > supplements }
        XCTAssertTrue(began)
        try phone.serverAnswers(second)
        try channel.changed("supplements", second.supplements[0])
        let hasFirst = await eventually { app.data.supplements.contains { $0.name == "First" } }
        XCTAssertTrue(hasFirst, "The read that ran came to its end.")
        let hasSecond = await eventually { app.data.supplements.contains { $0.name == "Second" } }
        XCTAssertTrue(hasSecond)
        XCTAssertEqual(reads(phone), before + 2)
        await app.signOut()
    }

    func testADrinkThatIsNotSentYetStaysAndGoesOutOnce() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), theirs = renamed(rows, "From the website")
        let refusesDrinks: StubServer.Answer = { path, method in
            method == "POST" && path.hasSuffix("/hydration_events") ? .noNetwork : nil
        }
        try phone.serverAnswers(theirs, first: refusesDrinks)
        let drink = UUID()
        try await app.logHydration(amountML: 330, eventID: drink, operation: XCTUnwrap(app.accountOperationLease()))
        func isShownOnce() -> Bool { app.data.hydrationEvents?.count { $0.id == drink } == 1 }
        XCTAssertTrue(isShownOnce())
        try channel.changed("supplements", theirs.supplements[0])
        let arrived = await eventually { app.data.supplements.contains { $0.name == "From the website" } }
        XCTAssertTrue(arrived)
        XCTAssertTrue(isShownOnce(), "The server does not know the drink yet. The phone does.")
        let waits = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertEqual(waits.count { $0.table == "hydration_events" && $0.kind == .upsert }, 1)
        await app.signOut()
    }

    func testADrinkSavedWhileTheReadRunsStaysOnScreen() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), drinks = reads(phone, "hydration_events"), theirs = renamed(rows, "From the website")
        // The list of drinks is answered at once, without the drink. The rest takes two seconds.
        try phone.serverAnswers(theirs) { path, method in
            method == "GET" && path.hasSuffix("/meals") ? .late(2, .json(200, "[]")) : nil
        }
        try channel.changed("supplements", theirs.supplements[0])
        let began = await eventually { reads(phone, "hydration_events") > drinks }
        XCTAssertTrue(began)
        let drink = UUID()
        try await app.logHydration(amountML: 330, eventID: drink, operation: XCTUnwrap(app.accountOperationLease()))
        let arrived = await eventually { app.data.supplements.contains { $0.name == "From the website" } }
        XCTAssertTrue(arrived)
        XCTAssertEqual(app.data.hydrationEvents?.count { $0.id == drink }, 1)
        await app.signOut()
    }

    func testTheOlderOfTwoReadsDoesNotComeLast() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), supplements = reads(phone, "supplements")
        try phone.serverAnswers(renamed(rows, "Older")) { path, method in
            method == "GET" && path.hasSuffix("/meals") ? .late(3, .json(200, "[]")) : nil
        }
        let older = Task { try await app.refreshDashboard(expectedUserID: phone.owner) }
        let began = await eventually { reads(phone, "supplements") > supplements }
        XCTAssertTrue(began)
        try phone.serverAnswers(renamed(rows, "Newer"))
        try await app.refreshDashboard(expectedUserID: phone.owner)
        XCTAssertTrue(app.data.supplements.contains { $0.name == "Newer" })
        try await older.value
        XCTAssertTrue(app.data.supplements.contains { $0.name == "Newer" })
        await app.signOut()
    }

    func testAPhoneInThePocketReadsNothingUntilItIsBack() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), before = reads(phone), theirs = renamed(rows, "From the website")
        app.onAppEnteredBackground()
        try phone.serverAnswers(theirs)
        try channel.changed("supplements", theirs.supplements[0])
        try await Task.sleep(for: .seconds(7))
        XCTAssertEqual(reads(phone), before)
        await app.onAppBecameActive()
        XCTAssertTrue(app.data.supplements.contains { $0.name == "From the website" })
        await app.signOut()
    }

    func testNothingMovesUnderAnOpenWorkoutAndTheNewsComesAfterIt() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), before = reads(phone), theirs = renamed(rows, "From the website")
        app.openWorkoutScreens = 1
        try phone.serverAnswers(theirs)
        try channel.changed("supplements", theirs.supplements[0])
        try await Task.sleep(for: .seconds(8))
        XCTAssertEqual(reads(phone), before)
        app.openWorkoutScreens = 0
        let arrived = await eventually { app.data.supplements.contains { $0.name == "From the website" } }
        XCTAssertTrue(arrived)
        await app.signOut()
    }

    func testARefusedChannelIsAskedForAgainOnTheNextReturn() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows)
        app.onAppEnteredBackground()
        await app.onAppBecameActive()
        XCTAssertEqual(channel.timesOpened, 1, "A channel that listens is left alone.")
        channel.refuses()
        try await Task.sleep(for: .milliseconds(200))
        app.onAppEnteredBackground()
        await app.onAppBecameActive()
        XCTAssertEqual(channel.timesOpened, 2)
        await app.signOut()
    }

    func testAConnectionThatWasGoneBringsWhatNobodyRepeats() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), before = reads(phone)
        try await Task.sleep(for: .seconds(10.5))
        XCTAssertEqual(reads(phone), before, "The first answer comes right after the start has read everything.")
        try phone.serverAnswers(renamed(rows, "From the website"))
        channel.listens()
        let arrived = await eventually { app.data.supplements.contains { $0.name == "From the website" } }
        XCTAssertTrue(arrived)
        await app.signOut()
    }
}
