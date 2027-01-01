import XCTest
import os
@testable import APEX

/// Tables that keep what they are sent, as the real ones do, and can go silent before one of the writes.
final class StubTables: Sendable {
    private struct State {
        var rows: [String: [String: [String: Any]]] = [:]
        var defaults: [String: [String: Any]] = [:]
        var writes = 0
        var lastWrite: Int?
        var silent = false
        var refused: String?
        var sent: [(table: String, row: [String: Any])] = []
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// The columns a new row has when the app does not send them.
    init(defaults: [String: [String: Any]]) { state.withLockUnchecked { $0.defaults = defaults } }

    /// The connection is gone for good before write number `count`, counted from 0.
    func stops(before count: Int?) {
        state.withLockUnchecked { $0.writes = 0; $0.lastWrite = count; $0.silent = false }
    }
    /// Every write to this table fails, and the connection stays.
    func refuses(_ table: String?) { state.withLockUnchecked { $0.refused = table } }
    var wasStopped: Bool { state.withLockUnchecked { $0.silent } }

    func rows(_ table: String) -> [[String: Any]] {
        state.withLockUnchecked { $0.rows[table].map { Array($0.values) } ?? [] }
    }

    /// Every row the app sent to a table, in the order of arrival.
    func sent(_ table: String) -> [[String: Any]] {
        state.withLockUnchecked { $0.sent.filter { $0.table == table }.map(\.row) }
    }

    func reply(path: String, method: String, body: String) -> StubServer.Reply? {
        state.withLockUnchecked { state in
            // A read without a network is tried again for 7 seconds, so it fails here with an answer instead.
            guard !state.silent else { return method == "GET" ? .json(400, #"{"message":"gone"}"#) : .noNetwork }
            guard path.contains("/rest/v1/"), let table = path.split(separator: "/").last.map(String.init) else { return nil }
            if method == "GET" {
                guard state.defaults[table] != nil || state.rows[table] != nil else { return nil }
                return Self.json(state.rows[table].map { Array($0.values) } ?? [])
            }
            // Asking who may use the app is no write.
            if table == "get_my_app_access" { return nil }
            if state.writes == state.lastWrite { state.silent = true; return .noNetwork }
            state.writes += 1
            if table == state.refused { return .json(400, #"{"code":"23514","message":"refused"}"#) }
            guard !path.contains("/rpc/"), let sent = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else {
                return .json(200, "null")
            }
            // A change finds no row in an account that has none.
            if method == "PATCH", state.rows[table]?.isEmpty != false { return Self.json([]) }
            var written: [[String: Any]] = []
            for row in sent as? [[String: Any]] ?? [sent as? [String: Any] ?? [:]] {
                let key = String(describing: row[table == "settings" || table == "profile" ? "user_id" : "id"] ?? "only")
                let id = (method == "PATCH" ? state.rows[table]?.keys.first ?? key : key).lowercased()
                let before = state.rows[table]?[id] ?? state.defaults[table] ?? [:]
                let after = before.merging(row) { _, new in new }
                state.rows[table, default: [:]][id] = after
                state.sent.append((table, row))
                written.append(after)
            }
            return Self.json(written)
        }
    }

    private static func json(_ rows: [[String: Any]]) -> StubServer.Reply {
        .json(200, String(decoding: (try? JSONSerialization.data(withJSONObject: rows)) ?? Data("[]".utf8), as: UTF8.self))
    }
}

/// Setup ends in several writes. Whatever stops it in between, a person keeps the numbers they typed.
@MainActor
final class SignUpSaveTests: XCTestCase {
    override func setUp() async throws { EntitlementStore.shared.resetAccount() }
    override func tearDown() async throws { EntitlementStore.shared.resetAccount() }

    private var answers: TrainingInduction.Input {
        var input = TrainingInduction.Input(startDate: Date().apexDateKey)
        input.goal = "fat_loss"
        input.planWeeks = 8
        input.availableMinutes = 45
        input.baselineAnswers.activityPattern = "on_feet"
        input.bodyBaseline = .init(sex: "female", weightKG: 64.5, heightCM: 169, birthdate: "1994-03-18")
        input.dataConsent = .init(
            termsVersion: TrainingInduction.currentTermsVersion, privacyVersion: TrainingInduction.currentPrivacyVersion,
            acceptedAt: "2026-12-28T08:00:00Z"
        )
        input.avatarStartingPoints = AvatarStartingPoints.balanced
        return input
    }

    private func object(_ value: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    /// A phone signed in to an account that has no rows yet.
    private func newAccount() async throws -> (phone: StubPhone, tables: StubTables) {
        let phone = try await StubPhone(signInAge: 60, saved: false)
        let sample = APEXDebugFixture.dashboard(userID: phone.owner)
        var profile = try object(XCTUnwrap(sample.profile)), settings = try object(XCTUnwrap(sample.settings))
        profile.merge(["sex": "male", "weight_kg": 75, "height_cm": 175, "birthdate": "1990-01-01", "goal": "maintain",
                       "activity_level": "sedentary",
                       "avatar_starting_points": NSNull(), "avatar_starting_points_required": true,
                       "profile_kind": "standard", "founding_member": false]) { $1 }
        settings["addons"] = [String: Any]()
        let tables = StubTables(defaults: ["profile": profile, "settings": settings, "programs": [:], "program_days": [:],
                                           "exercises": [:], "daily_logs": [:]])
        try phone.serverAnswers()
        phone.server.keeps(tables)
        return (phone, tables)
    }

    private func started(_ phone: StubPhone) async throws -> (AppSession, AccountOperationLease) {
        let app = phone.app()
        await app.bootstrap()
        return (app, try XCTUnwrap(app.accountOperationLease()))
    }

    private func checkTyped(_ app: AppSession, _ input: TrainingInduction.Input, _ when: String) throws {
        let profile = try XCTUnwrap(app.data.profile, when), typed = try XCTUnwrap(input.bodyBaseline)
        XCTAssertEqual(profile.weightKG, typed.weightKG, when)
        XCTAssertEqual(profile.heightCM, typed.heightCM, when)
        XCTAssertEqual(profile.sex, typed.sex, when)
        XCTAssertEqual(profile.birthdate, typed.birthdate, when)
        XCTAssertEqual(profile.avatarStartingPoints, input.avatarStartingPoints, when)
        XCTAssertEqual(profile.activityLevel, .moderate, when)
        let addons = try XCTUnwrap(app.data.settings?.addons, when)
        XCTAssertEqual(PortalUIMode.current(from: app.data.settings), .simple, when)
        XCTAssertNotNil(addons[TrainingInduction.legalAcceptanceKey]?.objectValue, "\(when): the accepted terms")
        XCTAssertEqual(NutritionGoalPolicy.context(from: app.data.settings)?.planWeeks, 8, when)
    }

    /// Reproduces the half-saved account: the phone goes off between two writes and the app starts again.
    func testASetupStoppedAtAnyWriteNeverOpensWithNumbersThePersonDidNotType() async throws {
        let input = answers
        var stoppedInPortal = 0, writes = 0
        while writes < 60 {
            let (phone, tables) = try await newAccount()
            let (app, operation) = try await started(phone)
            XCTAssertEqual(app.route, .induction)
            tables.stops(before: writes)
            await app.completeInduction(input, operation: operation)
            let stopped = tables.wasStopped
            tables.stops(before: nil)
            guard stopped else { break }

            EntitlementStore.shared.resetAccount()
            let (restarted, _) = try await started(phone)
            let when = "stopped before write \(writes)"
            if restarted.route == .portal {
                stoppedInPortal += 1
                try checkTyped(restarted, input, when)
                let addons = restarted.data.settings?.addons ?? [:]
                let hasPlan = addons["training_induction"]?.objectValue != nil
                XCTAssertTrue(hasPlan || addons[TrainingInduction.skippedMarkerKey]?.boolValue == true,
                              "\(when): a plan, or the way to build one")
                XCTAssertEqual(TrainingInduction.activeProgramDays(in: restarted.data).isEmpty, !hasPlan, when)
            } else {
                XCTAssertEqual(restarted.route, .induction, "\(when): asked again, with the answers kept on the phone")
                XCTAssertNil(restarted.data.profile, when)
            }
            await app.signOut()
            await restarted.signOut()
            EntitlementStore.shared.resetAccount()
            writes += 1
        }
        XCTAssertGreaterThan(writes, 5, "Every write of the setup was cut off once")
        XCTAssertGreaterThan(stoppedInPortal, 0)
    }

    /// The app keeps the daily goals in the settings row as soon as it knows the body. An own copy sent for them while
    /// the plan is saved can arrive after the plan's row and take its marks away, now or from the queue at the next start.
    func testNoOlderCopyOfTheSettingsIsSentWhileThePlanIsSaved() async throws {
        let (phone, tables) = try await newAccount()
        let (app, operation) = try await started(phone)
        await app.completeInduction(answers, operation: operation)
        let rows = tables.sent("settings").compactMap { $0["addons"] as? [String: Any] }.filter { $0[ScoreGoalHistory.addonKey] != nil }
        XCTAssertFalse(rows.isEmpty, "The goals reach the server")
        for row in rows {
            XCTAssertTrue(row["training_induction"] != nil || row[TrainingInduction.pendingMarkerKey] != nil, "\(row.keys.sorted())")
        }
        let waiting = try await phone.store.pendingOperations(for: phone.owner).filter { $0.table == "settings" }
        XCTAssertTrue(waiting.isEmpty, "Nothing older waits for the next start")
        await app.signOut()
    }

    /// The plan could not be saved, the person corrects a number and taps "Build my plan" again.
    func testASecondTryKeepsTheCorrectedNumbersAndMakesNoSecondPlan() async throws {
        let (phone, tables) = try await newAccount()
        let (app, operation) = try await started(phone)
        var input = answers
        tables.refuses("exercises")
        await app.completeInduction(input, operation: operation)
        XCTAssertEqual(app.route, .induction)
        XCTAssertNotNil(app.alertMessage)
        let days = Set(tables.rows("program_days").compactMap { $0["id"] as? String })
        XCTAssertFalse(days.isEmpty)

        app.alertMessage = nil
        tables.refuses(nil)
        input.bodyBaseline = .init(sex: "female", weightKG: 63.2, heightCM: 168, birthdate: "1994-03-18")
        await app.completeInduction(input, operation: operation)
        XCTAssertNil(app.alertMessage)
        XCTAssertEqual(app.route, .consent)
        try checkTyped(app, input, "second try")
        XCTAssertEqual(tables.rows("profile").first?["weight_kg"] as? Double, 63.2)
        XCTAssertEqual(tables.rows("daily_logs").compactMap { $0["weight_kg"] as? Double }, [63.2])
        XCTAssertEqual(Set(tables.rows("program_days").compactMap { $0["id"] as? String }), days, "The same plan, not a second one")
        XCTAssertFalse(TrainingInduction.activeProgramDays(in: app.data).isEmpty)
        await app.signOut()
    }
}
