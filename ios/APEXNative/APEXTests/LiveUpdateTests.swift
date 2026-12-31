import os
import Supabase
import XCTest
@testable import APEX

/// The live channel as a test drives it. It speaks the server's own words, so what the phone makes of them is tested too.
private final class FakeChannel: Sendable {
    private let listeners = OSAllocatedUnfairLock(initialState: [@Sendable (LiveSignal) -> Void]())
    /// The library is at work on the connection itself.
    let isJoining = OSAllocatedUnfairLock(initialState: false)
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
    func ends() { say(.ended) }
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

    private func hasName(_ name: String, _ app: AppSession) -> Bool { app.data.supplements.contains { $0.name == name } }

    /// The app of this phone with the fake channel, before its start.
    private func app(on phone: StubPhone) async -> AppSession {
        let app = phone.app()
        await app.service.debugUseLiveChannel(isJoining: { [channel] in channel.isJoining.withLock { $0 } }) { [channel] in channel.open($0) }
        return app
    }

    /// The app, open, with everything read and the channel listening.
    private func open(_ phone: StubPhone, _ rows: DashboardData) async throws -> AppSession {
        try phone.serverAnswers(rows)
        let app = await app(on: phone)
        await app.bootstrap()
        let isOpen = await eventually { channel.timesOpened == 1 && !app.isRefreshing }
        XCTAssertTrue(isOpen)
        let start = reads(phone)
        channel.listens()
        let isRead = await eventually { reads(phone) > start && !app.isRefreshing }
        XCTAssertTrue(isRead, "Once the channel stands everything is read once more.")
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
        XCTAssertTrue(app.isRefreshing && app.isReadingLive, "The home page shows no spinner for this.")
        let drink = UUID()
        try await app.logHydration(amountML: 330, eventID: drink, operation: XCTUnwrap(app.accountOperationLease()))
        let arrived = await eventually { app.data.supplements.contains { $0.name == "From the website" } }
        XCTAssertTrue(arrived)
        XCTAssertEqual(app.data.hydrationEvents?.count { $0.id == drink }, 1)
        let ended = await eventually { !app.isReadingLive }
        XCTAssertTrue(ended)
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
        let app = try await open(phone, rows)
        try phone.serverAnswers(renamed(rows, "From the website"))
        channel.listens()
        let arrived = await eventually { app.data.supplements.contains { $0.name == "From the website" } }
        XCTAssertTrue(arrived)
        await app.signOut()
    }

    func testAStartWithoutNetworkListensAsSoonAsItCanWhileTheAppStaysOpen() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = await app(on: phone)
        app.liveRetryWaits = [.seconds(3)]
        await app.bootstrap()
        XCTAssertEqual(app.route, .portal)
        XCTAssertEqual(channel.timesOpened, 0)
        try phone.serverAnswers(renamed(rows, "From the website"))
        let opened = await eventually { channel.timesOpened == 1 }
        XCTAssertTrue(opened)
        channel.listens()
        let arrived = await eventually { hasName("From the website", app) }
        XCTAssertTrue(arrived)
        await app.signOut()
    }

    func testARefusedOrEndedChannelIsAskedForAgainWithLongerWaitsAndNeverInThePocket() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows)
        app.liveRetryWaits = [.milliseconds(500), .seconds(4)]
        channel.refuses()
        let second = await eventually { channel.timesOpened == 2 }
        XCTAssertTrue(second)
        channel.refuses()
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(channel.timesOpened, 2, "The second wait is longer.")
        let third = await eventually { channel.timesOpened == 3 }
        XCTAssertTrue(third)

        // It worked in between, so the waits begin anew.
        channel.listens()
        try await Task.sleep(for: .milliseconds(100))
        channel.ends()
        let fourth = await eventually(within: 3) { channel.timesOpened == 4 }
        XCTAssertTrue(fourth)

        channel.ends()
        try await Task.sleep(for: .milliseconds(100))
        app.onAppEnteredBackground()
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(channel.timesOpened, 4)
        await app.onAppBecameActive()
        XCTAssertEqual(channel.timesOpened, 5)
        await app.signOut()
    }

    func testAChannelTheLibraryJoinsAgainByItselfIsLeftAlone() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows)
        app.liveRetryWaits = [.milliseconds(500)]
        channel.isJoining.withLock { $0 = true }
        channel.ends()
        try await Task.sleep(for: .seconds(2))
        app.onAppEnteredBackground()
        await app.onAppBecameActive()
        XCTAssertEqual(channel.timesOpened, 1)
        // It gave up.
        channel.isJoining.withLock { $0 = false }
        let opened = await eventually { channel.timesOpened == 2 }
        XCTAssertTrue(opened)
        await app.signOut()
    }

    func testNewsOnAWeakLineStaysNotedUntilAReadSucceeds() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), theirs = renamed(rows, "From the website"), before = reads(phone)
        app.liveRetryWaits = [.seconds(8)]
        // The library repeats a request without an answer by itself, but not this one.
        let oneFails: StubServer.Answer = { path, method in
            method == "GET" && path.hasSuffix("/meals") ? .json(500, #"{"message":"busy"}"#) : nil
        }
        try phone.serverAnswers(theirs, first: oneFails)
        try channel.changed("supplements", theirs.supplements[0])
        let failed = await eventually { reads(phone) == before + 1 && !app.isRefreshing }
        XCTAssertTrue(failed)
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(reads(phone), before + 1, "A failed read waits longer than the usual five seconds.")
        XCTAssertFalse(hasName("From the website", app))
        try phone.serverAnswers(theirs)
        let arrived = await eventually { hasName("From the website", app) && !app.isRefreshing }
        XCTAssertTrue(arrived)

        // Heard in the pocket, and the read of the return fails.
        let later = renamed(rows, "Later")
        try phone.serverAnswers(later, first: oneFails)
        app.onAppEnteredBackground()
        try channel.changed("supplements", later.supplements[0])
        try await Task.sleep(for: .milliseconds(200))
        await app.onAppBecameActive()
        XCTAssertFalse(hasName("Later", app))
        try phone.serverAnswers(later)
        let came = await eventually(within: 20) { hasName("Later", app) }
        XCTAssertTrue(came)
        await app.signOut()
    }

    private var plan: TrainingInduction.Input {
        var input = TrainingInduction.Input(startDate: Date().apexDateKey)
        input.bodyBaseline = .init(sex: "female", weightKG: 65, heightCM: 168, birthdate: "1990-01-01")
        input.dataConsent = .init(termsVersion: TrainingInduction.currentTermsVersion, privacyVersion: TrainingInduction.currentPrivacyVersion,
                                  acceptedAt: Date().ISO8601Format())
        return input
    }

    func testNothingIsReadWhileANewTrainingPlanIsSaved() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), theirs = renamed(rows, "From the website"), before = reads(phone)
        try phone.serverAnswers(theirs) { path, method in
            method == "POST" && path.hasSuffix("/exercises") ? .late(8, .json(200, "null")) : nil
        }
        let operation = try XCTUnwrap(app.accountOperationLease()), input = plan
        let saving = Task { await app.installInductionPlan(input, operation: operation) }
        let isSaving = await eventually { phone.server.seen.contains { $0.hasPrefix("POST /rest/v1/exercises") } }
        XCTAssertTrue(isSaving)
        try channel.changed("supplements", theirs.supplements[0])
        try await Task.sleep(for: .seconds(6.5))
        XCTAssertEqual(reads(phone), before)
        await saving.value
        let arrived = await eventually { hasName("From the website", app) }
        XCTAssertTrue(arrived)
        await app.signOut()
    }

    func testAReadThatBeganBeforeThePlanWasSavedDoesNotTakeItAway() async throws {
        let phone = try await StubPhone(signInAge: 600), rows = APEXDebugFixture.dashboard(userID: phone.owner)
        let app = try await open(phone, rows), theirs = renamed(rows, "From the website"), before = reads(phone)
        let programs = reads(phone, "programs"), old = Set(app.data.programs.map(\.id))
        // The list of programmes is answered at once, without the new one. The rest takes four seconds.
        try phone.serverAnswers(theirs) { path, method in
            method == "GET" && path.hasSuffix("/meals") ? .late(4, .json(200, "[]")) : nil
        }
        try channel.changed("supplements", theirs.supplements[0])
        let began = await eventually { reads(phone) == before + 1 && reads(phone, "programs") > programs }
        XCTAssertTrue(began)
        try await app.installInductionPlan(plan, operation: XCTUnwrap(app.accountOperationLease()))
        let new = Set(app.data.programs.map(\.id)).subtracting(old)
        XCTAssertFalse(new.isEmpty)
        XCTAssertTrue(app.isRefreshing, "Without a read under way this test proves nothing.")
        try phone.serverAnswers(renamed(app.data, "From the website"))
        var wasGone = false
        let arrived = await eventually(within: 20) {
            wasGone = wasGone || !new.isSubset(of: app.data.programs.map(\.id))
            return hasName("From the website", app)
        }
        XCTAssertTrue(arrived, "What the other device saved comes with the next read.")
        XCTAssertFalse(wasGone)
        await app.signOut()
    }
}
