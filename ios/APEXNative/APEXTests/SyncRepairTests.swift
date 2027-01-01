import XCTest
import SwiftUI
import Supabase
import os
@testable import APEX

private struct WorkoutSyncFixture: Codable, Sendable {
    let id: UUID
}

private struct WorkoutLogFailureFixture: Codable, Sendable {
    let id: UUID
    let sessionID: UUID

    enum CodingKeys: String, CodingKey {
        case id
        case sessionID = "session_id"
    }
}

final class SyncRepairTests: XCTestCase {
    @MainActor
    private func checkRefusal(_ target: String, action: (AppSession, AccountOperationLease) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        let owner = UUID()
        session.data = APEXDebugFixture.dashboard(userID: owner)
        session.debugConfigureSignedInOwner(owner)
        defer { EntitlementStore.shared.resetAccount() }
        session.debugOfflineDirectWrites = true
        session.debugReplayOverride = { op in
            if (op.rpcFunction ?? op.table) == target {
                throw PostgrestError(code: "23514", message: "check constraint")
            }
        }
        let lease = try XCTUnwrap(session.accountOperationLease())
        try await action(session, lease)
        await session.debugDrainQueue(for: owner)
        let failures = try await store.failedOperations(for: owner)
        XCTAssertEqual(failures.map { $0.operation.rpcFunction ?? $0.operation.table }, [target])
        XCTAssertTrue(session.alertMessage?.contains("could not sync") == true, "No refusal alert for \(target)")
    }

    @MainActor func testRefusedSupplementTickAlerts() async throws {
        try await checkRefusal("supplement_logs") { session, lease in
            session.data.supplementLogs = []
            try await session.toggleSupplement(session.data.supplements[0], on: .now, operation: lease)
        }
    }

    @MainActor func testRefusedSupplementUntickAlerts() async throws {
        try await checkRefusal("supplement_logs") { session, lease in
            let item = session.data.supplements[0], today = Date()
            session.data.supplementLogs = [SupplementLog(id: UUID(), userID: lease.ownerID, date: today.apexDateKey,
                                                         supplementID: item.id, checkedAt: today.ISO8601Format())]
            try await session.toggleSupplement(item, on: today, operation: lease)
        }
    }

    @MainActor func testRefusedOfflinePresetSaveAlerts() async throws {
        try await checkRefusal("save_meal_preset") { session, lease in
            let item = MealComposerItem(food: session.data.foods[0], quantity: 50, unit: "g")
            _ = try await session.saveMealPreset(name: "Oats", mealSlot: "breakfast", items: [item], operation: lease)
        }
    }

    /// The sheet names what a preset cannot keep and asks. Saving never leaves a food out by itself.
    @MainActor func testAPresetIsNeverSavedSmallerThanItsMealWithoutAsking() async throws {
        let session = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(session.profile?.userID)
        session.data = APEXDebugFixture.dashboard(userID: owner)
        session.data.mealPresets = []
        let lease = try XCTUnwrap(session.accountOperationLease())
        let stored = MealComposerItem(food: session.data.foods[0], quantity: 50, unit: "g")
        var online = stored
        (online.id, online.foodID) = (UUID(), nil)
        XCTAssertTrue(stored.fitsPreset)
        XCTAssertFalse(online.fitsPreset)

        do {
            _ = try await session.saveMealPreset(name: "Oats", mealSlot: "breakfast", items: [stored, online], operation: lease)
            XCTFail("A preset lost a food without a word")
        } catch APEXServiceError.incompleteFood {}
        XCTAssertEqual(session.data.mealPresets, [])

        let id = try await session.saveMealPreset(name: "Oats", mealSlot: "breakfast", items: [stored], operation: lease)
        XCTAssertEqual(session.data.mealPresetItems.filter { $0.presetID == id }.map(\.foodID), [try XCTUnwrap(stored.foodID)])
    }

    @MainActor func testRefusedOfflinePresetDeleteAlerts() async throws {
        try await checkRefusal("delete_meal_preset") { session, lease in
            try await session.deleteMealPreset(session.data.mealPresets[0], operation: lease)
        }
    }

    @MainActor func testRefusedSetRemovalAlerts() async throws {
        try await checkRefusal("workout_logs") { session, lease in
            let last = try XCTUnwrap(session.data.workoutLogs.last)
            let removed = try await session.removeWorkoutSet(id: last.id, operation: lease)
            XCTAssertTrue(removed)
        }
    }

    @MainActor func testRefusedCustomWorkoutArchiveAlerts() async throws {
        try await checkRefusal("program_days") { session, lease in
            let program = try XCTUnwrap(session.data.programs.first { $0.slug == "custom" })
            let day = ProgramDay(id: UUID(), userID: lease.ownerID, programID: program.id, weekday: 2,
                                 name: "Arms", dayType: "upper", estimatedMinutes: 20, warmupNote: "", sortOrder: 0)
            session.data.programDays.append(day)
            let archived = try await session.archiveCustomWorkout(dayID: day.id, operation: lease)
            XCTAssertTrue(archived)
        }
    }

    @MainActor func testRefusedOfflineEvidenceAlerts() async throws {
        try await checkRefusal("record_user_fitness_evidence") { session, lease in
            let stamp = Date().ISO8601Format()
            let evidence = NormalizedFitnessEvidence(userID: lease.ownerID.uuidString, metric: .upperBodyStrengthScore,
                value: 30, unit: "score_0_100", source: .structuredSelfReport, protocol: "apex_baseline_calibration_v1",
                device: nil, measuredAt: stamp, importedAt: stamp, confidence: .low, metadata: [:],
                supersedesID: nil, clientIdempotencyKey: UUID().uuidString)
            try await session.recordFitnessEvidence(evidence, operation: lease)
        }
    }

    func testRepeatedRefusedHealthAndWatchPassesKeepOneIssuePerRow() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let owner = UUID(), data = APEXDebugFixture.dashboard(userID: owner)
        let settings = try XCTUnwrap(data.settings)
        let avatar = try XCTUnwrap(data.snapshots.last)
        var daily = try XCTUnwrap(data.dailyLogs.first)
        let shadow = FitnessBrainShadowRPCParameters(observation: FitnessBrainShadowValidator.runtimeObservation(
            ownerID: owner, observedOn: daily.date, platform: .ios, profileKind: .standard, birthdate: nil,
            sex: nil, legacySnapshots: data.snapshots, evidence: []))
        let rpc = "record_fitness_brain_shadow_observation"
        // The three background passes each add two distinct drinks but update the same five other rows.
        for pass in 1...3 {
            let metric = HealthMetric(id: UUID(), userID: owner, date: daily.date, weightKG: 75 + Double(pass),
                                      vo2Max: nil, restingHeartRate: 54)
            var writes: [OfflineOperation] = [
                try .upsert(metric, table: "health_metrics", onConflict: "user_id,date", surfacePermanentFailure: false)
            ]
            for source in ["healthkit", "watch"] {
                let drink = ["id": UUID().uuidString, "user_id": owner.uuidString, "client_idempotency_key": "\(source):\(UUID())"]
                writes.append(try .upsert(drink, table: "hydration_events", onConflict: "user_id,client_idempotency_key",
                                          surfacePermanentFailure: false))
                daily.waterL = 0.5 * Double(pass) - (source == "watch" ? 0 : 0.2)
                writes.append(try .upsert(DailyLogWrite(daily, fields: .water), table: "daily_logs",
                                          onConflict: "user_id,date", surfacePermanentFailure: false))
            }
            for _ in 0..<4 {
                writes.append(try .upsert(settings, table: "settings", onConflict: "user_id", surfacePermanentFailure: false))
            }
            for _ in 0..<3 { writes.append(try .rpc(rpc, params: shadow, surfacePermanentFailure: false)) }
            for _ in 0..<(pass == 1 ? 2 : 1) {
                writes.append(try .upsert(avatar, table: "rpg_snapshots", onConflict: nil, surfacePermanentFailure: false))
            }
            for write in writes { try await store.enqueue(write, for: owner) }
            let queued = try await store.pendingOperations(for: owner)
            let report = await OfflineQueueDrainer.drain(queued, replay: { _ in
                throw PostgrestError(code: "23514", message: "check constraint")
            }, remove: { _ in XCTFail() }, quarantine: { try await store.quarantine($0, reason: $1, for: owner) },
               refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
            XCTAssertEqual(report.quarantined, writes.count)
            let refused = try await store.failedOperations(for: owner).map(\.operation)
            XCTAssertEqual(refused.count, 5 + 2 * pass, "Pass \(pass)")
            XCTAssertEqual(refused.filter { $0.table == "hydration_events" }.count, pass * 2)
            for name in ["health_metrics", "daily_logs", "settings", "rpg_snapshots", rpc] {
                let latest = try XCTUnwrap(writes.last { ($0.rpcFunction ?? $0.table) == name })
                XCTAssertEqual(refused.filter { ($0.rpcFunction ?? $0.table) == name }.map(\.id), [latest.id], name)
            }
        }
    }

    func testRejectedBackgroundRowsPreserveUserEditsDistinctDaysAndAccounts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let owner = UUID(), other = UUID()
        func write(_ user: UUID, day: String = "2026-12-01", background: Bool = true) throws -> OfflineOperation {
            let metric = HealthMetric(id: UUID(), userID: user, date: day, weightKG: 75, vo2Max: nil, restingHeartRate: nil)
            return try .upsert(metric, table: "health_metrics", onConflict: "user_id,date", surfacePermanentFailure: !background)
        }
        let first = try write(owner), latest = try write(owner), anotherDay = try write(owner, day: "2026-12-02")
        let userEdits = try [write(owner, background: false), write(owner, background: false)]
        let separate = try write(other)
        try await store.recordFailure(separate, reason: "refused", for: other)
        try await store.enqueue(first, for: owner)
        let pending = try await store.pendingOperations(for: owner)
        let olderRetry = try XCTUnwrap(pending.first)
        for operation in userEdits + [first, anotherDay, latest, olderRetry] {
            try await store.recordFailure(operation, reason: "refused", for: owner)
        }
        let ids = try await store.failedOperations(for: owner).map(\.id)
        let otherIDs = try await store.failedOperations(for: other).map(\.id)
        XCTAssertEqual(Set(ids), Set(userEdits.map(\.id) + [latest.id, anotherDay.id]))
        XCTAssertEqual(otherIDs, [separate.id])
    }

    func testOrbitRefusalSelectsOnlyNamedParent() throws {
        for (child, column, parent, otherColumn, otherTable, constraint) in [
            ("orbit_campaign_sessions", "completion_run_id", "orbit_runs", "campaign_id", "orbit_campaigns", "orbit_session_completion_run_fk"),
            ("orbit_runs", "campaign_session_id", "orbit_campaign_sessions", "shoe_id", "orbit_shoes", "orbit_run_session_owner_fk"),
            ("orbit_campaign_sessions", "completion_run_id", "orbit_runs", "campaign_id", "orbit_campaigns", "orbit_session_run_owner_fk"),
            ("orbit_campaign_sessions", "campaign_id", "orbit_campaigns", "completion_run_id", "orbit_runs", "orbit_session_campaign_owner_fk"),
            ("orbit_runs", "route_id", "orbit_routes", "shoe_id", "orbit_shoes", "orbit_run_route_owner_fk"),
            ("orbit_runs", "shoe_id", "orbit_shoes", "route_id", "orbit_routes", "orbit_run_shoe_owner_fk"),
            ("orbit_segments", "route_id", "orbit_routes", "shoe_id", "orbit_shoes", "orbit_segment_route_owner_fk"),
            ("orbit_campaigns", "induction_id", "orbit_inductions", "route_id", "orbit_routes", "orbit_campaign_induction_owner_fk"),
            ("orbit_posters", "run_id", "orbit_runs", "route_id", "orbit_routes", "orbit_poster_run_owner_fk")
        ] {
            let id = UUID(), unrelated = UUID()
            let target = try OfflineOperation.upsert(["id": id], table: parent, onConflict: nil)
            let other = try OfflineOperation.upsert(["id": unrelated], table: otherTable, onConflict: nil)
            let row = try OfflineOperation.upsert(["id": UUID(), column: id, otherColumn: unrelated], table: child, onConflict: nil)
            let failures = [FailedOfflineOperation(operation: target, reason: "check constraint"),
                            FailedOfflineOperation(operation: other, reason: "check constraint"),
                            FailedOfflineOperation(operation: row, reason: "violates foreign key constraint \"\(constraint)\"")]
            XCTAssertEqual(FailedOfflineOperation.relatedIDs(to: row.id, in: failures), [row.id, target.id], constraint)
        }
    }

    func testStandaloneRemovalWaitsOnlyForItsOwnWorkoutAndDoesNotSplitLaterDeletion() async throws {
        let monday = UUID(), tuesday = UUID(), wednesday = UUID(), owner = UUID()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let stuck = try OfflineOperation.upsert(["id": monday], table: "workout_sessions", onConflict: nil)
        try await store.enqueue(stuck, for: owner)
        for session in [monday, tuesday] {
            try await store.enqueue(.delete(table: "workout_logs", id: UUID(), links: ["session_id": session]), for: owner)
        }
        try await store.enqueue(parent: .delete(table: "workout_logs", id: UUID()),
            dependents: [.delete(table: "workout_sessions", id: wednesday)], for: owner)
        let queued = try await store.pendingOperations(for: owner)
        let report = await OfflineQueueDrainer.drain(queued, replay: {
            if $0.id == stuck.id { throw PostgrestError(code: "57014", message: "Timeout") }
            XCTAssertNotEqual($0.deleteLinks?["session_id"], monday)
        }, remove: { _ in }, quarantine: { _, _ in XCTFail() }, refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(report.succeeded, 3)
        XCTAssertTrue(report.paused)
    }

    func testParentEditCanResumeAfterTwoStuckSavesButParentRemovalCannot() async throws {
        let session = UUID()
        let child = try OfflineOperation.upsert(["id": UUID(), "session_id": session], table: "workout_logs", onConflict: nil)
        let drink = OfflineOperation.delete(table: "hydration_events", id: UUID())
        let rename = try OfflineOperation.upsert(["id": session], table: "workout_sessions", onConflict: nil)
        let deletion = OfflineOperation.delete(table: "workout_sessions", id: session)
        let report = await OfflineQueueDrainer.drain([child, drink, rename, deletion], resumeAfterID: drink.id, replay: {
            if $0.id == child.id || $0.id == drink.id { throw PostgrestError(code: "57014", message: "Timeout") }
            XCTAssertEqual($0.id, rename.id)
        }, remove: { _ in }, quarantine: { _, _ in XCTFail() }, refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(report.succeeded, 1)
        XCTAssertTrue(report.paused)
    }

    func testJSONOnlySizeErrorIsIsolatedWhileUnknownServiceFailuresStayRetryable() async throws {
        let oversized = try JSONDecoder().decode(PostgrestError.self, from: Data(#"{"message":"Payload too large"}"#.utf8))
        XCTAssertEqual(SyncFailurePolicy.classify(oversized), .permanent)
        XCTAssertEqual(SyncFailurePolicy.classify(PostgrestError(message: "Server temporarily unavailable")), .transient)
    }

    func testRetryingOrDiscardingOneRelatedFailureActsOnTheWholeEditOnly() async throws {
        let owner = UUID(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let edit = try OfflineOperation.upsert(["id": UUID()], table: "workout_sessions", onConflict: nil)
        let removal = OfflineOperation.delete(table: "workout_logs", id: UUID())
        let unrelated = OfflineOperation.delete(table: "hydration_events", id: UUID())
        try await store.recordFailure(unrelated, reason: "Invalid", for: owner)
        try await store.enqueue(parent: edit, dependents: [removal], for: owner)
        for retry in [true, false] {
            let queued = try await store.pendingOperations(for: owner)
            XCTAssertEqual(queued.map(\.id), [edit.id, removal.id])
            let last = try XCTUnwrap(queued.last)
            try await store.quarantine(last, reason: SyncFailurePolicy.relatedEdit, for: owner)
            try await store.quarantine(edit, reason: "Invalid", for: owner)
            if !retry { try await store.enqueue(edit, for: owner) } // interrupted move left a copy
            try await store.resolveFailure(retry ? removal.id : edit.id, retry: retry, for: owner)
            let remaining = try await store.failedOperations(for: owner)
            XCTAssertEqual(remaining.map(\.id), [unrelated.id])
        }
        let pending = try await store.pendingOperations(for: owner)
        XCTAssertTrue(pending.isEmpty)
    }

    func testAConfirmedNewerWorkoutEditPreventsRetryOfOlderGroup() async throws {
        let owner = UUID(), session = UUID(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let edit = try OfflineOperation.upsert(["id": session], table: "workout_sessions", onConflict: nil)
        let removal = OfflineOperation.delete(table: "workout_logs", id: UUID())
        try await store.enqueue(parent: edit, dependents: [removal], for: owner)
        let queued = try await store.pendingOperations(for: owner)
        let last = try XCTUnwrap(queued.last)
        try await store.quarantine(last, reason: SyncFailurePolicy.relatedEdit, for: owner)
        try await store.quarantine(edit, reason: "Invalid", for: owner)
        let newer = try OfflineOperation.upsert(["id": session], table: "workout_sessions", onConflict: nil)
        try await store.enqueue(newer, for: owner)
        try await store.acknowledge(newer, for: owner)
        // The superseded workout edit itself cannot replay, while the set removal stays retryable.
        try await store.resolveFailure(edit.id, retry: true, for: owner)
        var pending = try await store.pendingOperations(for: owner)
        var failed = try await store.failedOperations(for: owner)
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(failed.count, 2)
        XCTAssertEqual(failed.first { $0.id == edit.id }?.superseded, true)
        try await store.resolveFailure(removal.id, retry: true, for: owner)
        pending = try await store.pendingOperations(for: owner)
        failed = try await store.failedOperations(for: owner)
        XCTAssertEqual(pending.map(\.id), [removal.id])
        XCTAssertEqual(failed.map(\.id), [edit.id])
    }

    func testAnOldRefusedFoodCorrectionCannotUndoANewerOne() async throws {
        let owner = UUID(), food = UUID(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        for table in ["foods", "food_preferences"] {
            let old = try OfflineOperation.upsert(["id": food], table: table, onConflict: nil)
            try await store.enqueue(old, for: owner)
            try await store.quarantine(old, reason: "Invalid", for: owner)
            let newer = try OfflineOperation.upsert(["id": food], table: table, onConflict: nil)
            try await store.enqueue(newer, for: owner)
            try await store.acknowledge(newer, for: owner)
            try await store.resolveFailure(old.id, retry: true, for: owner)
            let pending = try await store.pendingOperations(for: owner)
            XCTAssertTrue(pending.isEmpty, table)
        }
    }

    func testRemovedSetsStayRetryableAfterNewerSessionEditSyncs() async throws {
        let owner = UUID(), session = UUID(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let edit = try OfflineOperation.upsert(["id": session], table: "workout_sessions", onConflict: nil)
        let r1 = OfflineOperation.delete(table: "workout_logs", id: UUID(), links: ["session_id": session])
        let r2 = OfflineOperation.delete(table: "workout_logs", id: UUID(), links: ["session_id": session])
        try await store.enqueue(parent: edit, dependents: [r1, r2], for: owner)
        let queued = try await store.pendingOperations(for: owner)
        for dep in queued.dropFirst() {
            try await store.quarantine(dep, reason: SyncFailurePolicy.relatedEdit, for: owner)
        }
        try await store.quarantine(edit, reason: "violates check constraint", for: owner)

        let newer = try OfflineOperation.upsert(["id": session], table: "workout_sessions", onConflict: nil)
        try await store.enqueue(newer, for: owner)
        try await store.acknowledge(newer, for: owner)

        let failedBefore = try await store.failedOperations(for: owner)
        XCTAssertEqual(FailedOfflineOperation.relatedIDs(to: edit.id, in: failedBefore), [edit.id])
        XCTAssertEqual(FailedOfflineOperation.relatedIDs(to: r1.id, in: failedBefore), [r1.id, r2.id])

        // Retrying the superseded parent still refuses to overwrite the newer edit.
        try await store.resolveFailure(edit.id, retry: true, for: owner)
        var pending = try await store.pendingOperations(for: owner)
        XCTAssertTrue(pending.isEmpty)

        // Discarding the superseded parent must NOT discard the pending set removals.
        try await store.resolveFailure(edit.id, retry: false, for: owner)
        var failedAfterDiscard = try await store.failedOperations(for: owner)
        XCTAssertEqual(Set(failedAfterDiscard.map(\.id)), [r1.id, r2.id])

        // Retrying either removal requeues both removals so they delete the sets on the server.
        try await store.resolveFailure(r1.id, retry: true, for: owner)
        pending = try await store.pendingOperations(for: owner)
        failedAfterDiscard = try await store.failedOperations(for: owner)
        XCTAssertEqual(Set(pending.map(\.id)), [r1.id, r2.id])
        XCTAssertTrue(failedAfterDiscard.isEmpty)
    }

    func testDiscardingRefusedNewWorkoutAlsoClearsItsForeignKeyFailedSets() async throws {
        let owner = UUID(), session = UUID(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let parent = try OfflineOperation.upsert(["id": session], table: "workout_sessions", onConflict: nil)
        let sets = try (0..<3).map { _ in
            try OfflineOperation.upsert(["id": UUID(), "session_id": session], table: "workout_logs", onConflict: nil)
        }
        try await store.enqueue(parent: parent, dependents: sets, for: owner)
        try await store.quarantine(parent, reason: "new row for relation \"workout_sessions\" violates check constraint", for: owner)
        for row in sets {
            try await store.quarantine(row, reason: "insert or update on table \"workout_logs\" violates foreign key constraint \"workout_logs_session_id_fkey\"", for: owner)
        }
        try await store.resolveFailure(parent.id, retry: false, for: owner)
        let remaining = try await store.failedOperations(for: owner)
        XCTAssertTrue(remaining.isEmpty, "Discarding a refused new workout clears its FK-blocked sets too")
    }

    func testMealPresetMatchUsesUnicodeScalarTruncationLikePostgres() throws {
        let owner = UUID()
        let item = MealPresetItemRequest(id: UUID(), foodID: UUID(), sortOrder: 0, quantity: 10, unit: "g", optional: false,
            locked: false, adjustable: true, minimumAmount: nil, maximumAmount: nil, stepAmount: nil, adjustmentRole: "none")
        // Explicit PostgreSQL left(name, 120) results (120 Unicode code points, not Swift grapheme clusters):
        // - "👨‍👩‍👧" starts with U+1F468 (man), so scalar 120 cuts to "a"*119 + "\u{1F468}".
        // - "🇨🇭" starts with U+1F1E8 (regional indicator C), so scalar 120 cuts to "a"*119 + "\u{1F1E8}".
        // - "e\u{301}" starts with "e" (U+0065) then combining acute (U+0301), so scalar 120 cuts to "a"*119 + "e".
        let prefix119 = String(repeating: "a", count: 119)
        let cases: [(sent: String, postgresLeft120: String)] = [
            (prefix119 + "👨‍👩‍👧" + "b", prefix119 + "\u{1F468}"),
            (prefix119 + "🇨🇭", prefix119 + "\u{1F1E8}"),
            (prefix119 + "e\u{301}" + "x", prefix119 + "e"),
        ]
        for (name, serverName) in cases {
            let id = UUID()
            let request = MealPresetRPCPayload(pPreset: MealPresetRequest(id: id, name: name, mealSlot: "breakfast",
                sourcePlannedMealID: nil, archived: false), pItems: [item], pExpectedVersion: 0)
            let saved = MealPreset(id: id, userID: owner, name: serverName, mealSlot: "breakfast",
                sourcePlannedMealID: nil, archived: false, version: 1)
            let food = MealPresetItem(id: item.id, presetID: id, userID: owner, foodID: item.foodID, sortOrder: 0, quantity: 10,
                unit: "g", optional: false, locked: false, adjustable: true, minimumAmount: nil, maximumAmount: nil,
                stepAmount: nil, adjustmentRole: "none")
            XCTAssertTrue(request.matches(saved, items: [food], owner: owner), "failed for \(name)")
        }
    }

    func testForeignKeyGroupingLinksOnlyTheNamedMissingParentWithoutJoiningUnrelatedWork() async throws {
        let owner = UUID()
        let exerciseX = UUID(), workoutP = UUID(), workoutQ = UUID(), workoutW = UUID(), deletedExercise = UUID()

        // Case C: two refused new workouts P & Q both have sets of exercise X, and an edit of X is also refused.
        let pRow = try OfflineOperation.upsert(makeWorkoutSession(id: workoutP, ownerID: owner), table: "workout_sessions", onConflict: "id")
        let qRow = try OfflineOperation.upsert(makeWorkoutSession(id: workoutQ, ownerID: owner), table: "workout_sessions", onConflict: "id")
        let xEdit = try OfflineOperation.upsert(["id": exerciseX.uuidString, "name": "Squat"], table: "exercises", onConflict: "id")
        let pSet1 = try OfflineOperation.upsert(["id": UUID().uuidString, "session_id": workoutP.uuidString, "exercise_id": exerciseX.uuidString], table: "workout_logs", onConflict: "id")
        let pSet2 = try OfflineOperation.upsert(["id": UUID().uuidString, "session_id": workoutP.uuidString, "exercise_id": exerciseX.uuidString], table: "workout_logs", onConflict: "id")
        let qSet1 = try OfflineOperation.upsert(["id": UUID().uuidString, "session_id": workoutQ.uuidString, "exercise_id": exerciseX.uuidString], table: "workout_logs", onConflict: "id")
        let qSet2 = try OfflineOperation.upsert(["id": UUID().uuidString, "session_id": workoutQ.uuidString, "exercise_id": exerciseX.uuidString], table: "workout_logs", onConflict: "id")
        let fkSessionReason = #"insert or update on table "workout_logs" violates foreign key constraint "workout_logs_session_id_fkey""#
        let failuresC = [
            FailedOfflineOperation(operation: pRow, reason: "check constraint"),
            FailedOfflineOperation(operation: qRow, reason: "check constraint"),
            FailedOfflineOperation(operation: xEdit, reason: "check constraint"),
            FailedOfflineOperation(operation: pSet1, reason: fkSessionReason),
            FailedOfflineOperation(operation: pSet2, reason: fkSessionReason),
            FailedOfflineOperation(operation: qSet1, reason: fkSessionReason),
            FailedOfflineOperation(operation: qSet2, reason: fkSessionReason),
        ]
        XCTAssertEqual(
            FailedOfflineOperation.relatedIDs(to: pSet1.id, in: failuresC),
            Set([pRow.id, pSet1.id, pSet2.id]),
            "Discarding a set of workout P must not drop unrelated workout Q or exercise X"
        )
        XCTAssertEqual(
            FailedOfflineOperation.relatedIDs(to: qRow.id, in: failuresC),
            Set([qRow.id, qSet1.id, qSet2.id])
        )
        XCTAssertEqual(FailedOfflineOperation.relatedIDs(to: xEdit.id, in: failuresC), Set([xEdit.id]))

        // Case D: workout W has a refused notes edit U; a new set S on W fails because its exercise was deleted.
        let notesEditU = try OfflineOperation.upsert(makeWorkoutSession(id: workoutW, ownerID: owner), table: "workout_sessions", onConflict: "id")
        let setS = try OfflineOperation.upsert(["id": UUID().uuidString, "session_id": workoutW.uuidString, "exercise_id": deletedExercise.uuidString], table: "workout_logs", onConflict: "id")
        let fkExerciseReason = #"insert or update on table "workout_logs" violates foreign key constraint "workout_logs_exercise_id_fkey""#
        let failuresD = [
            FailedOfflineOperation(operation: notesEditU, reason: "check constraint"),
            FailedOfflineOperation(operation: setS, reason: fkExerciseReason),
        ]
        XCTAssertEqual(
            FailedOfflineOperation.relatedIDs(to: setS.id, in: failuresD),
            Set([setS.id]),
            "A set failing on exercise_id FK must not group with an unrelated workout notes edit"
        )
        XCTAssertEqual(FailedOfflineOperation.relatedIDs(to: notesEditU.id, in: failuresD), Set([notesEditU.id]))
    }

    @MainActor
    func testEmptySyncStatusAddsNoVerticalGapAtAccessibilityTextSize() throws {
        func measure<V: View>(_ view: V) -> CGFloat {
            let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, .accessibility5))
            return host.sizeThatFits(in: CGSize(width: 360, height: 400)).height
        }
        let baseline = measure(SyncFooterLayout {
            Color.blue.frame(width: 100, height: 30)
        })
        let withEmptyIdle = measure(SyncFooterLayout {
            Color.blue.frame(width: 100, height: 30)
            SyncStatus(pending: false) {
                if false { Color.red.frame(width: 20, height: 20) }
            }
        })
        XCTAssertEqual(withEmptyIdle, baseline, accuracy: 0.5, "Idle empty SyncStatus must not add an 8 pt VStack gap at AX5")
    }

    func testSizeLimitErrorMessagesArePermanentWhileTransientMessagesStayRetryable() throws {
        for message in [
            "Payload too large", "Request Entity Too Large", "413 Request Entity Too Large", "Content Too Large",
            "Request size limit exceeded", "Request body too large", "request entity too large: limit is 1048576",
        ] {
            let error = PostgrestError(message: message)
            XCTAssertEqual(SyncFailurePolicy.classify(error), .permanent, message)
        }
        for message in [
            "upstream request timeout", "Service Unavailable", "API rate limit exceeded",
            "name resolution failed", "The upstream server is timing out",
        ] {
            let error = PostgrestError(message: message)
            XCTAssertEqual(SyncFailurePolicy.classify(error), .transient, message)
        }
    }

    @MainActor
    func testSyncStatusShowsPendingWhenIdleContentIsEmpty() async throws {
        let row = HStack(spacing: 8) {
            Color.blue.frame(width: 100, height: 20)
            SyncStatus(pending: true) {
                if false { Color.red.frame(width: 20, height: 20) }
            }
        }
        let host = UIHostingController(rootView: row)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 360, height: 120)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var showedPending = false
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(50))
            if host.sizeThatFits(in: CGSize(width: 360, height: 120)).width > 160 {
                showedPending = true
                break
            }
        }
        XCTAssertTrue(showedPending, "SyncStatus must display Sync pending after 3 s even when its idle content is empty")
    }

    @MainActor
    func testRefusedUserWatchAttachRaisesAlertWhileBackgroundHealthWritesStaySilent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("APEXAlertPolicy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID()
        let store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        var fixture = APEXDebugFixture.dashboard(userID: owner)
        fixture.settings?.addons["health_import_enabled"] = .bool(true)
        let workoutID = UUID()
        let start = Date(timeIntervalSince1970: 1_797_600_000)
        let end = start.addingTimeInterval(2_400)
        let workout = WorkoutSession(
            id: workoutID, userID: owner, date: start.apexDateKey, programDayID: UUID(),
            isLite: false, isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
            startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format(), notes: ""
        )
        let watchID = UUID()
        let watchStart = start.addingTimeInterval(3_600)
        let watchEnd = end.addingTimeInterval(3_600)
        let recording = ImportedActivity(
            id: watchID, userID: owner, date: start.apexDateKey, kind: "strength",
            activity: "Traditional Strength Training", durationMinutes: 40, source: "Apple Watch",
            healthKitWorkoutID: UUID(), startedAt: watchStart.ISO8601Format(), endedAt: watchEnd.ISO8601Format(),
            sourceBundleIdentifier: "com.apple.health", apexWorkoutSessionID: nil
        )
        fixture.workoutSessions = [workout]
        fixture.importedActivities = [recording]
        session.data = fixture
        session.debugConfigureSignedInOwner(owner, enableHealthImport: true)
        defer { EntitlementStore.shared.resetAccount() }
        session.debugReplayOverride = { _ in
            throw PostgrestError(code: "23503", message: "foreign key constraint")
        }
        let lease = try XCTUnwrap(session.accountOperationLease())

        // 1. Background Health snapshot writes (health_metrics, hydration_events, daily_logs, settings) stay silent.
        let snapshot = HealthSnapshot(
            date: start.apexDateKey,
            weightKG: 75.0,
            vo2Max: nil,
            restingHeartRate: 54,
            dietaryWaterL: 0.3,
            importableDietaryWaterL: 0.3,
            hydrationSamples: [
                HealthHydrationSample(
                    id: UUID(), liters: 0.3, occurredAt: start, source: .external,
                    kind: .water, paletteToken: "external", iconToken: "heart.fill", ownerID: nil
                ),
            ],
            deletedHydrationSampleIDs: [],
            hydrationDeletionAnchorData: nil,
            steps: 8_200,
            activeEnergyKcal: 420,
            exerciseMinutes: 35,
            sleepDurationHours: 7.5,
            heartRateVariabilityMS: 62,
            workouts: []
        )
        await session.applyHealthSnapshot(snapshot, operation: lease)
        let healthDeadline = Date.now.addingTimeInterval(5)
        while session.failedSyncCount == 0, Date.now < healthDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        // Let any remaining queued Health ops finish draining before asserting alert silence.
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertGreaterThan(session.failedSyncCount, 0, "Refused Health snapshot writes must still appear in Sync Issues")
        XCTAssertNil(session.alertMessage, "Silent background Health snapshot writes must not raise a user alert")

        // 2. User tap to attach a Watch recording (`imported_activities`) MUST raise a user alert when refused.
        let attached = try await session.attachWatchRecording(watchID, to: workoutID, operation: lease)
        XCTAssertTrue(attached)
        let deadline = Date.now.addingTimeInterval(5)
        while session.alertMessage == nil, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(session.alertMessage, "A refused user tap to attach a Watch recording must raise an alert")

        // 3. User tap to separate a Watch recording MUST also raise a user alert when refused.
        session.alertMessage = nil
        try await session.separateWatchRecordings([watchID], from: workoutID, operation: lease)
        let sepDeadline = Date.now.addingTimeInterval(5)
        while session.alertMessage == nil, Date.now < sepDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(session.alertMessage, "A refused user tap to separate a Watch recording must raise an alert")

        // 4. Localized "%d percent" key resolves in non-English tables (468 small 15).
        let previous = LanguageState.shared.language
        defer { LanguageState.shared.language = previous }
        LanguageState.shared.language = .german
        XCTAssertEqual(LanguageState.shared.format("%d percent", 11), "11 Prozent")
        LanguageState.shared.language = .japanese
        XCTAssertEqual(LanguageState.shared.format("%d percent", 11), "11パーセント")
    }

    func testPresetReplayNeedsExactItemAndAccountMatchAfterLostResponse() throws {
        let owner = UUID(), id = UUID()
        let item = MealPresetItemRequest(id: UUID(), foodID: UUID(), sortOrder: 0, quantity: 5, unit: "g", optional: false,
            locked: false, adjustable: true, minimumAmount: nil, maximumAmount: nil, stepAmount: nil, adjustmentRole: "none")
        let request = MealPresetRPCPayload(pPreset: MealPresetRequest(id: id, name: "Breakfast", mealSlot: "breakfast",
            sourcePlannedMealID: nil, archived: false), pItems: [item], pExpectedVersion: 0)
        let saved = MealPreset(id: id, userID: owner, name: "Breakfast", mealSlot: "breakfast",
            sourcePlannedMealID: nil, archived: false, version: 1)
        var food = MealPresetItem(id: item.id, presetID: id, userID: owner, foodID: item.foodID, sortOrder: 0, quantity: 5,
            unit: "g", optional: false, locked: false, adjustable: true, minimumAmount: nil, maximumAmount: nil,
            stepAmount: nil, adjustmentRole: "none")
        XCTAssertTrue(request.matches(saved, items: [food], owner: owner))
        XCTAssertFalse(request.matches(saved, items: [food], owner: UUID()))
        food.quantity = 6
        XCTAssertFalse(request.matches(saved, items: [food], owner: owner))
    }

    func testReplayDependenciesCoverEverySubscribedTable() async throws {
        let independent: Set<String> = [
            "profile", "meals", "supplements", "programs", "deload_marks", "activity_logs", "daily_logs", "hydration_events",
            "hydration_presets", "hydration_preferences", "events", "rpg_snapshots", "health_metrics", "fitness_evidence",
            "orbit_routes", "orbit_shoes", "orbit_inductions", "meal_plans"
        ]
        let links = [
            ("settings", "program_days", "main_day_ids"), ("meal_logs", "meals", "meal_id"),
            ("supplement_logs", "supplements", "supplement_id"), ("program_days", "programs", "program_id"),
            ("exercises", "program_days", "program_day_id"), ("workout_sessions", "program_days", "program_day_id"),
            ("workout_logs", "workout_sessions", "session_id"), ("workout_logs", "exercises", "exercise_id"),
            ("food_preferences", "foods", "food_id"), ("meal_presets", "meals", "source_planned_meal_id"),
            ("meal_preset_items", "meal_presets", "preset_id"), ("logged_meals", "meal_presets", "source_preset_id"),
            ("logged_food_entries", "logged_meals", "meal_id"), ("imported_activities", "workout_sessions", "apex_workout_session_id"),
            ("progress_photos", "progress_photos", "reference_photo_id"),
            ("orbit_runs", "orbit_routes", "route_id"), ("orbit_runs", "orbit_shoes", "shoe_id"),
            ("orbit_runs", "orbit_campaign_sessions", "campaign_session_id"), ("orbit_segments", "orbit_routes", "route_id"),
            ("orbit_posters", "orbit_runs", "run_id"), ("orbit_campaigns", "orbit_inductions", "induction_id"),
            ("orbit_campaign_sessions", "orbit_campaigns", "campaign_id"), ("orbit_campaign_sessions", "orbit_runs", "completion_run_id")
        ]
        // Saved, but not heard live.
        let tables = Set(LiveTable.allCases.map(\.rawValue)).union(["rpg_snapshots", "orbit_shoes", "orbit_segments", "orbit_posters", "orbit_inductions"])
        XCTAssertEqual(tables, independent.union(links.map { $0.0 }), "Review parent dependencies when adding a synced table")
        for (child, parent, column) in links {
            let id = UUID()
            let first = try OfflineOperation.upsert(["id": id], table: parent, onConflict: nil)
            let second = child == "settings"
                ? try OfflineOperation.upsert(["addons": ["training_induction": [column: [id]]]], table: child, onConflict: nil)
                : try OfflineOperation.upsert(["id": UUID(), column: id], table: child, onConflict: nil)
            _ = await OfflineQueueDrainer.drain([first, second], replay: {
                XCTAssertEqual($0.id, first.id, "\(child).\(column) must wait for \(parent)")
                throw PostgrestError(code: "57014", message: "Timeout")
            }, remove: { _ in XCTFail() }, quarantine: { _, _ in XCTFail() }, refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        }
    }


    func testRemovedRowsWaitForTheirEditEvenAfterReopeningTheQueue() async throws {
        for (parent, child) in [("workout_sessions", "workout_logs"), ("program_days", "exercises")] {
            let owner = UUID()
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = OfflineStore(rootURL: root)
            let edit = try OfflineOperation.upsert(["id": UUID()], table: parent, onConflict: nil)
            let removal = OfflineOperation.delete(table: child, id: UUID())
            let other = try OfflineOperation.upsert(["id": UUID()], table: parent, onConflict: nil)
            let otherRemoval = OfflineOperation.delete(table: child, id: UUID())
            try await store.enqueue(parent: edit, dependents: [removal], for: owner)
            try await store.enqueue(parent: other, dependents: [otherRemoval], for: owner)
            let queued = try await OfflineStore(rootURL: root).pendingOperations(for: owner)
            let report = await OfflineQueueDrainer.drain(queued, replay: {
                if $0.id == edit.id { throw PostgrestError(code: "57014", message: "Timeout") }
                XCTAssertTrue([other.id, otherRemoval.id].contains($0.id))
            }, remove: { _ in }, quarantine: { _, _ in XCTFail() }, refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
            XCTAssertEqual(report, OfflineQueueDrainReport(succeeded: 2, quarantined: 0, paused: true))
        }
    }

    func testRefusedEditRetainsItsRemovalForRetryWithoutBlockingALaterEdit() async throws {
        let owner = UUID(), session = UUID()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let edit = try OfflineOperation.upsert(["id": session], table: "workout_sessions", onConflict: nil)
        let removal = OfflineOperation.delete(table: "workout_logs", id: UUID())
        let next = try OfflineOperation.upsert(["id": session], table: "workout_sessions", onConflict: nil)
        let otherRemoval = OfflineOperation.delete(table: "workout_logs", id: UUID())
        try await store.enqueue(parent: edit, dependents: [removal], for: owner)
        try await store.enqueue(parent: next, dependents: [otherRemoval], for: owner)
        let queued = try await store.pendingOperations(for: owner)
        let report = await OfflineQueueDrainer.drain(queued, replay: {
            if $0.id == edit.id { throw PostgrestError(code: "23514", message: "Invalid edit") }
            XCTAssertTrue([next.id, otherRemoval.id].contains($0.id))
        }, remove: { try await store.removeOperation($0.id, for: owner) },
           quarantine: { try await store.quarantine($0, reason: $1, for: owner) },
           refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(report, OfflineQueueDrainReport(succeeded: 2, quarantined: 2, paused: false))
        let failures = try await store.failedOperations(for: owner)
        XCTAssertEqual(Set(failures.map(\.id)), [edit.id, removal.id])
    }

    func testUnscopedLegacyRemovalAndPlanSettingsWaitForBlockedParent() async throws {
        let day = UUID()
        let edit = try OfflineOperation.upsert(["id": day], table: "program_days", onConflict: nil)
        let plan = try OfflineOperation.upsert(["addons": ["training_induction": ["main_day_ids": [day]]]],
                                               table: "settings", onConflict: "user_id")
        let unrelated = try OfflineOperation.upsert(["id": UUID()], table: "hydration_events", onConflict: nil)
        let operations = [edit, .delete(table: "exercises", id: UUID()), plan, unrelated]
        let report = await OfflineQueueDrainer.drain(operations, replay: {
            if $0.id == edit.id { throw PostgrestError(code: "57014", message: "Timeout") }
            XCTAssertEqual($0.id, unrelated.id)
        }, remove: { _ in }, quarantine: { _, _ in XCTFail() }, refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(report, OfflineQueueDrainReport(succeeded: 1, quarantined: 0, paused: true))
    }

    func testLegacyRemovalHoldsLaterParentDeletion() async {
        let child = OfflineOperation.delete(table: "workout_logs", id: UUID())
        let parent = OfflineOperation.delete(table: "workout_sessions", id: UUID())
        let report = await OfflineQueueDrainer.drain([child, parent], replay: {
            XCTAssertEqual($0.id, child.id)
            throw PostgrestError(code: "57014", message: "Timeout")
        }, remove: { _ in XCTFail() }, quarantine: { _, _ in XCTFail() },
           refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(report, OfflineQueueDrainReport(succeeded: 0, quarantined: 0, paused: true))
    }

    func testRepeatedDatabaseTimeoutPausesPassWithoutDiscardingWrites() async {
        actor Attempts { var ids: [UUID] = []; func record(_ id: UUID) { ids.append(id) } }
        let attempts = Attempts()
        let writes = (0..<30).map { _ in OfflineOperation.delete(table: "hydration_events", id: UUID()) }
        let report = await OfflineQueueDrainer.drain(writes, replay: {
            await attempts.record($0.id)
            throw PostgrestError(code: "57014", message: "Statement timeout")
        }, remove: { _ in XCTFail() }, quarantine: { _, _ in XCTFail() },
           refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        let tried = await attempts.ids
        XCTAssertEqual(tried, writes.prefix(2).map(\.id))
        XCTAssertEqual(report, OfflineQueueDrainReport(succeeded: 0, quarantined: 0, paused: true, resumeAfterID: writes[1].id))
    }

    func testTwoStuckRowsGiveOtherWritesATurnWithoutLettingChildrenOvertake() async throws {
        let id = UUID()
        let first = try OfflineOperation.upsert(["id": id], table: "workout_sessions", onConflict: nil)
        let second = try OfflineOperation.upsert(["id": UUID()], table: "exercise_notes", onConflict: nil)
        let child = try OfflineOperation.upsert(["id": UUID(), "session_id": id], table: "workout_logs", onConflict: nil)
        let correction = try OfflineOperation.upsert(["id": id], table: "workout_sessions", onConflict: nil)
        let drink = try OfflineOperation.upsert(["id": UUID()], table: "hydration_events", onConflict: nil)
        let operations = [first, second, child, correction, drink]
        let replay: @Sendable (OfflineOperation) async throws -> Void = {
            if [first.id, second.id].contains($0.id) { throw PostgrestError(code: "P0001", message: "Retry") }
            XCTAssertEqual($0.id, drink.id)
        }
        let paused = await OfflineQueueDrainer.drain(operations, replay: replay, remove: { _ in XCTFail() },
            quarantine: { _, _ in XCTFail() }, refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(paused.resumeAfterID, second.id)
        let resumed = await OfflineQueueDrainer.drain(operations, resumeAfterID: paused.resumeAfterID,
            replay: replay, remove: { XCTAssertEqual($0.id, drink.id) },
            quarantine: { _, _ in XCTFail() }, refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(resumed.succeeded, 1)
        XCTAssertTrue(resumed.paused)
    }

    func testRefusedPresetIsRecoverableAndItsMealCanStillSync() async throws {
        let owner = UUID(), preset = UUID()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let save = try OfflineOperation.rpc("save_meal_preset", params: ["p_preset": ["id": preset]])
        let meal = try OfflineOperation.rpc("log_structured_meal", params: ["p_meal": ["id": UUID(), "source_preset_id": preset]])
        try await store.enqueue(save, for: owner)
        try await store.enqueue(meal, for: owner)
        let report = await OfflineQueueDrainer.drain([save, meal], replay: {
            if $0.id == save.id { throw PostgrestError(code: "P0001", message: "Preset changed on another device") }
        }, remove: { try await store.removeOperation($0.id, for: owner) },
           quarantine: { try await store.quarantine($0, reason: $1, for: owner) },
           refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(report, OfflineQueueDrainReport(succeeded: 1, quarantined: 1, paused: false))
        let failures = try await store.failedOperations(for: owner)
        XCTAssertEqual(failures.first?.operation.payload, save.payload)
        let pending = try await store.pendingOperations(for: owner)
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(SyncFailurePolicy.classify(PostgrestError(code: "P0001", message: "Temporary error")), .transient)
    }

    @MainActor
    func testDrinkFinishesLocallyDuringAnotherSyncAndRequestsASecondPass() async throws {
        let owner = UUID(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        session.data.settings = APEXDebugFixture.dashboard(userID: owner).settings
        let lease = try XCTUnwrap(session.accountOperationLease())
        XCTAssertTrue(session.syncDrainGate.begin(for: owner))
        var returned = false
        let save = Task { @MainActor in
            try await session.logHydration(amountML: 250, operation: lease)
            returned = true
        }
        let deadline = Date.now.addingTimeInterval(3)
        while !returned, Date.now < deadline { await Task.yield() }
        XCTAssertTrue(returned)
        XCTAssertTrue(session.syncDrainGate.nextPass(for: owner))
        XCTAssertFalse(session.syncDrainGate.nextPass(for: owner))
        try await save.value
        let queued = try await store.pendingOperations(for: owner)
        XCTAssertTrue(queued.contains { $0.table == "hydration_events" })
    }

    func testStalledSessionKeepsOnlyItsOwnEditsAndDependentsWaiting() async throws {
        let owner = UUID(), session = UUID(), set = UUID()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let workout = makeWorkoutSession(id: session, ownerID: owner)
        let parent = try OfflineOperation.upsert(workout, table: "workout_sessions", onConflict: nil)
        let child = try OfflineOperation.upsert(WorkoutLogFailureFixture(id: set, sessionID: session), table: "workout_logs", onConflict: nil)
        let activities = try ["", ":focus-t25"].map { suffix in
            let id = WorkoutReceipt.generatedActivityID(for: workout, suffix: suffix)
            return try OfflineOperation.upsert(WorkoutSyncFixture(id: id), table: "activity_logs", onConflict: nil)
        }
        let held = [parent, child] + activities + [.delete(table: "workout_logs", id: set), .delete(table: "workout_sessions", id: session)]
        let unrelated = try [
            OfflineOperation.upsert(WorkoutSyncFixture(id: UUID()), table: "workout_sessions", onConflict: nil),
            .upsert(["date": "2026-08-26", "weight_kg": "61.8"], table: "daily_logs", onConflict: "user_id,date"),
            .upsert(WorkoutSyncFixture(id: UUID()), table: "hydration_events", onConflict: nil)
        ]
        for code in ["57014", "P0001", "XX000"] {
            try await store.enqueue(parent: parent, dependents: Array(held.dropFirst()) + unrelated, for: owner)
            let queued = try await store.pendingOperations(for: owner)
            let report = await OfflineQueueDrainer.drain(queued, replay: {
                if $0.id == parent.id { throw PostgrestError(code: code, message: "Statement failed") }
                XCTAssertTrue(unrelated.map(\.id).contains($0.id))
            }, remove: { try await store.removeOperation($0.id, for: owner) },
               quarantine: { _, _ in XCTFail("Retryable") }, refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
            XCTAssertEqual(report.succeeded, unrelated.count)
            let remaining = try await store.pendingOperations(for: owner)
            XCTAssertEqual(remaining.map(\.id), held.map(\.id))
        }
    }

    func testTimedOutOrbitParentKeepsLinkedChildrenOutOfQuarantine() async throws {
        for (parent, child, column) in [
            ("orbit_inductions", "orbit_campaigns", "induction_id"),
            ("orbit_campaigns", "orbit_campaign_sessions", "campaign_id"),
            ("orbit_routes", "orbit_runs", "route_id"),
            ("orbit_routes", "orbit_segments", "route_id"),
            ("orbit_campaign_sessions", "orbit_runs", "campaign_session_id"),
            ("orbit_shoes", "orbit_runs", "shoe_id"),
            ("orbit_runs", "orbit_campaign_sessions", "completion_run_id"),
            ("orbit_runs", "orbit_posters", "run_id")
        ] {
            let id = UUID()
            let stalled = try OfflineOperation.upsert(["id": id], table: parent, onConflict: nil)
            let linked = try OfflineOperation.upsert(["id": UUID(), column: id], table: child, onConflict: nil)
            let independent = try OfflineOperation.upsert(["id": UUID(), column: UUID()], table: child, onConflict: nil)
            let report = await OfflineQueueDrainer.drain([stalled, linked, independent], replay: {
                if $0.id == stalled.id { throw PostgrestError(code: "57014", message: "Timeout") }
                if $0.id == linked.id { throw PostgrestError(code: "23503", message: "Missing parent") }
            }, remove: { XCTAssertEqual($0.id, independent.id) },
               quarantine: { _, _ in XCTFail("Unexpected rejection for \(child).\(column)") },
               refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
            XCTAssertEqual(report, OfflineQueueDrainReport(succeeded: 1, quarantined: 0, paused: true))
        }
    }

    func testConflictingDatesAndMealRPCsWaitButOtherDaysAndMealsPass() async throws {
        let owner = UUID(), meal = UUID()
        func weight(_ date: String) throws -> OfflineOperation {
            try .upsert(["id": UUID().uuidString, "user_id": owner.uuidString, "date": date],
                        table: "daily_logs", onConflict: "user_id,date")
        }
        let day = try weight("2026-08-26")
        let save = try OfflineOperation.rpc("log_structured_meal",
            params: makeStructuredMealPayload(mealID: meal, entryID: UUID(), loggedAs: "custom"))
        let held = try [weight("2026-08-26"), .rpc("delete_structured_meal_checked", params: ["p_meal_id": meal.uuidString.lowercased()])]
        let other = try [weight("2026-08-27"), .rpc("delete_structured_meal_checked", params: ["p_meal_id": UUID().uuidString])]
        let report = await OfflineQueueDrainer.drain([day, save] + held + other, replay: {
            if $0.id == day.id { throw PostgrestError(code: "57014", message: "Timeout") }
            if $0.id == save.id { throw PostgrestError(code: "XX000", message: "Separate failure") }
            XCTAssertTrue(other.map(\.id).contains($0.id))
        }, remove: { _ in }, quarantine: { _, _ in XCTFail("Retryable") },
           refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
        XCTAssertEqual(report.succeeded, 2)
    }

    func testOfflineAndUnavailableDatabaseStopTheEntireDrain() async {
        let first = OfflineOperation.delete(table: "daily_logs", id: UUID())
        let second = OfflineOperation.delete(table: "workout_logs", id: UUID())
        for error: Error in [URLError(.notConnectedToInternet), PostgrestError(code: "08006", message: "Disconnected"),
                             PostgrestError(code: "PGRST003", message: "Pool timeout")] {
            let report = await OfflineQueueDrainer.drain([first, second], replay: {
                XCTAssertEqual($0.id, first.id)
                throw error
            }, remove: { _ in XCTFail() }, quarantine: { _, _ in XCTFail() },
               refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
            XCTAssertEqual(report, OfflineQueueDrainReport(succeeded: 0, quarantined: 0, paused: true))
        }
    }

    func testTiedRetriesKeepCreationOrderAcrossReopeningAndOutOfOrderFailures() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID(), store = OfflineStore(rootURL: root)
        let instant = Date(timeIntervalSince1970: 1_800_000_000)
        func edit() -> OfflineOperation {
            OfflineOperation(id: UUID(), kind: .upsert, table: "daily_logs", payload: nil,
                             recordID: nil, onConflict: nil, rpcFunction: nil, createdAt: instant)
        }
        let first = edit(), waiting = edit(), last = edit()
        try await store.enqueue(waiting, for: owner)
        try await store.recordFailure(last, reason: "Failed", for: owner)
        try await store.recordFailure(first, reason: "Failed", for: owner)
        let reopened = OfflineStore(rootURL: root)
        try await reopened.requeueFailures(ids: [last.id, first.id], for: owner)
        let pending = try await reopened.pendingOperations(for: owner)
        XCTAssertEqual(pending.map(\.id), [first.id, waiting.id, last.id])
    }

    @MainActor
    func testCorrectedWeightReplaysLastWithoutRewritingWaterOrCalories() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID(), day = Date()
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        session.data.settings = APEXDebugFixture.dashboard(userID: owner).settings
        let original = DailyLog(id: UUID(), userID: owner, date: day.apexDateKey, kcal: 540,
                                waterL: 0.75, activityMode: "precise", weightKG: 62.4)
        session.data.dailyLogs = [original]
        let lease = try XCTUnwrap(session.accountOperationLease())
        try await session.saveMorningWeight(64.8, on: day, operation: lease)
        try await session.saveMorningWeight(61.8, on: day, operation: lease)

        let reopened = OfflineStore(rootURL: root)
        let pending = try await reopened.pendingOperations(for: owner)
        let cached = try await reopened.loadDashboard(for: owner)
        var expected = original
        expected.weightKG = 61.8
        XCTAssertEqual(cached?.dailyLogs, [expected])
        XCTAssertEqual(session.data.dailyLogs, [expected])
        XCTAssertEqual(session.pendingSyncCount, 2)
        let weights = try pending.map { write -> Double in
            XCTAssertEqual(write.table, "daily_logs")
            XCTAssertEqual(write.onConflict, "user_id,date")
            let row = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(write.payload)) as? [String: Any])
            XCTAssertEqual(Set(row.keys), ["id", "user_id", "date", "weight_kg"])
            XCTAssertEqual(row["id"] as? String, original.id.uuidString)
            XCTAssertEqual(row["user_id"] as? String, owner.uuidString)
            XCTAssertEqual(row["date"] as? String, day.apexDateKey)
            return try XCTUnwrap(row["weight_kg"] as? Double)
        }
        XCTAssertEqual(weights, [64.8, 61.8])
        var incoming = DashboardData.empty
        var web = original
        web.waterL = 1.9
        web.kcal = 840
        incoming.dailyLogs = [web]
        incoming.applyQueuedNutrition(pending, ownerID: owner, phone: session.data)
        web.weightKG = 61.8
        XCTAssertEqual(incoming.dailyLogs, [web])
    }

    @MainActor
    func testConcurrentSyncRefusingMealDeletionRestoresMealAndReportsTheError() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID(), store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        session.data.settings = APEXDebugFixture.dashboard(userID: owner).settings
        let lease = try XCTUnwrap(session.accountOperationLease())
        let meal = makeLoggedMeal(id: UUID(), ownerID: owner, key: "old-version")
        let entry = makeLoggedFoodEntry(id: UUID(), mealID: meal.id, ownerID: owner)
        session.data.loggedMeals = [meal]
        session.data.loggedFoodEntries = [entry]

        XCTAssertTrue(session.syncDrainGate.begin(for: owner))
        let deletion = Task { try await session.deleteLoggedMeal(meal, operation: lease) }
        let deadline = Date.now.addingTimeInterval(5)
        while !session.syncDrainGate.requested.contains(owner), Date.now < deadline { await Task.yield() }
        XCTAssertTrue(session.syncDrainGate.nextPass(for: owner))
        let queued = try await store.pendingOperations(for: owner)
        let write = try XCTUnwrap(queued.first { $0.rpcFunction == "delete_structured_meal_checked" })
        try await store.quarantine(write, reason: "This meal changed.", for: owner)
        XCTAssertFalse(session.syncDrainGate.nextPass(for: owner))
        do {
            try await deletion.value
            XCTFail("A refused deletion must reach the caller")
        } catch StructuredMealDeletionError.targetChanged {}
        XCTAssertEqual(session.data.loggedMeals, [meal])
        XCTAssertEqual(session.data.loggedFoodEntries, [entry])
        let cached = try await store.loadDashboard(for: owner)
        XCTAssertEqual(cached?.loggedMeals, [meal])
    }

    @MainActor
    func testStructuredMealDeletionFollowsThePendingSaveAndKeepsItsVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID(), id = UUID()
        let store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        session.data.settings = APEXDebugFixture.dashboard(userID: owner).settings
        let lease = try XCTUnwrap(session.accountOperationLease())
        let entryID = UUID()
        let payload = makeStructuredMealPayload(mealID: id, entryID: entryID, loggedAs: "custom")
        let meal = makeLoggedMeal(id: id, ownerID: owner, key: payload.pMeal.clientIdempotencyKey)
        session.data.loggedMeals = [meal]
        session.data.loggedFoodEntries = [makeLoggedFoodEntry(id: entryID, mealID: id, ownerID: owner)]
        var stale = session.data
        try await store.enqueue(.rpc("log_structured_meal", params: payload), for: owner)
        try await session.deleteLoggedMeal(meal, operation: lease)

        let reopened = OfflineStore(rootURL: root)
        let pending = try await reopened.pendingOperations(for: owner).filter { $0.kind == .rpc }
        XCTAssertEqual(pending.map(\.rpcFunction), ["log_structured_meal", "delete_structured_meal_checked"])
        let deletion = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(pending.last?.payload))
        XCTAssertEqual(deletion["p_meal_id"], id.uuidString)
        XCTAssertEqual(deletion["p_expected_meal_version"], meal.clientIdempotencyKey)
        stale.applyQueuedNutrition(pending, ownerID: owner, phone: session.data)
        XCTAssertTrue(stale.loggedMeals.isEmpty)
        XCTAssertTrue(stale.loggedFoodEntries.isEmpty)
        let cached = try await reopened.loadDashboard(for: owner)
        XCTAssertEqual(cached?.loggedMeals.count, 0)
        XCTAssertEqual(cached?.loggedFoodEntries.count, 0)
    }

    @MainActor
    func testDeleteDuringAnInFlightUpsertRemainsAfterAcknowledgement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID()
        let store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        session.data.settings = APEXDebugFixture.dashboard(userID: owner).settings
        let lease = try XCTUnwrap(session.accountOperationLease())
        let preset = HydrationPreset(id: UUID(), userID: owner, name: "Glass", amountML: 250, kind: .water,
            paletteToken: "blue", iconToken: "drop", sortOrder: 1, enabled: true, createdAt: "", updatedAt: "")
        try await session.saveHydrationPreset(preset, operation: lease)
        let firstPass = try await store.pendingOperations(for: owner)
        let report = await OfflineQueueDrainer.drain(firstPass,
            replay: { _ in try await session.deleteHydrationPreset(preset, operation: lease) },
            remove: { try await store.removeOperation($0.id, for: owner) },
            quarantine: { _, _ in XCTFail("Unexpected rejection") },
            refreshAuthentication: {}, classify: { SyncFailurePolicy.classify($0) })
        XCTAssertEqual(report.succeeded, 1)
        let nextPass = try await store.pendingOperations(for: owner)
        XCTAssertEqual(nextPass.map(\.recordID), [preset.id])
        XCTAssertEqual(nextPass.first?.kind, .delete)
    }

    func testOverlappingDrainsKeepOneOrderedWriterPerAccountWithoutReloadLoop() {
        var gate = OfflineQueueDrainGate()
        let owner = UUID(), other = UUID()
        XCTAssertTrue(gate.begin(for: owner))
        XCTAssertFalse(gate.begin(for: owner))
        XCTAssertFalse(gate.begin(for: owner))
        XCTAssertTrue(gate.begin(for: other))
        XCTAssertTrue(gate.nextPass(for: owner), "Pick up edits queued during the first pass.")
        XCTAssertFalse(gate.nextPass(for: owner), "Stop once no new work was requested.")
        XCTAssertFalse(gate.nextPass(for: other))
        XCTAssertTrue(gate.begin(for: owner))
        XCTAssertFalse(gate.nextPass(for: owner))
    }

    func testDashboardCacheRoundTripPreservesAndMigratesLegacyMeasuredBMR() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXLegacyBMRMigrationTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let store = OfflineStore(rootURL: rootURL)
        var dashboard = APEXDebugFixture.dashboard(userID: ownerID)
        dashboard.profile?.customBMR = 1_683
        dashboard.settings?.addons.removeValue(forKey: "custom_bmr")

        try await store.saveDashboard(dashboard, for: ownerID)
        let loaded = try await store.loadDashboard(for: ownerID)
        let restored = try XCTUnwrap(loaded)

        XCTAssertEqual(restored.profile?.customBMR, 1_683)
        XCTAssertEqual(restored.settings?.userID, ownerID)
        XCTAssertEqual(restored.settings?.addons["custom_bmr"]?.numberValue, 1_683)
    }

    func testUITestFixturesCannotUseRemotePersistence() {
        XCTAssertTrue(
            APEXRuntimeEnvironment.usesLocalUITestFixture(
                arguments: ["APEX", "-apex-ui-test"]
            )
        )
        XCTAssertTrue(
            APEXRuntimeEnvironment.usesLocalUITestFixture(
                arguments: ["APEX", "-apex-preview", "induction", "-apex-ui-test-first-run"]
            )
        )
        XCTAssertFalse(
            APEXRuntimeEnvironment.usesLocalUITestFixture(
                arguments: ["APEX", "-apex-preview", "induction"]
            )
        )
        XCTAssertFalse(APEXRuntimeEnvironment.usesLocalUITestFixture(arguments: ["APEX"]))
    }

    func testReplayRefreshPlanReloadsAfterDrainAndPreservesCacheWhilePaused() {
        let repairedID = UUID()
        XCTAssertEqual(
            OfflineFailureReplayRefreshPlan.make(
                requeuedOperationIDs: [repairedID],
                pendingOperationIDs: [],
                failedOperationIDs: [],
                hasCachedDashboard: true
            ),
            .reloadRemote
        )
        XCTAssertEqual(
            OfflineFailureReplayRefreshPlan.make(
                requeuedOperationIDs: [repairedID],
                pendingOperationIDs: [repairedID],
                failedOperationIDs: [],
                hasCachedDashboard: true
            ),
            .preserveCached
        )
        XCTAssertEqual(
            OfflineFailureReplayRefreshPlan.make(
                requeuedOperationIDs: [repairedID],
                pendingOperationIDs: [],
                failedOperationIDs: [repairedID],
                hasCachedDashboard: true
            ),
            .preserveCached
        )
        XCTAssertEqual(
            OfflineFailureReplayRefreshPlan.make(
                requeuedOperationIDs: [repairedID],
                pendingOperationIDs: nil,
                failedOperationIDs: nil,
                hasCachedDashboard: true
            ),
            .preserveCached
        )
        XCTAssertEqual(
            OfflineFailureReplayRefreshPlan.make(
                requeuedOperationIDs: [],
                pendingOperationIDs: [],
                failedOperationIDs: [],
                hasCachedDashboard: true
            ),
            .useRemote
        )
    }

    func testWorkoutBundleQueuesParentBeforeDependentLogs() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("apex-workout-sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let store = OfflineStore(rootURL: rootURL)
        let userID = UUID()
        let child = try OfflineOperation.upsert(
            WorkoutSyncFixture(id: UUID()),
            table: "workout_logs",
            onConflict: nil
        )
        try await Task.sleep(for: .seconds(1.1))
        let parent = try OfflineOperation.upsert(
            WorkoutSyncFixture(id: UUID()),
            table: "workout_sessions",
            onConflict: nil
        )

        try await store.enqueue(parent: parent, dependents: [child], for: userID)

        let queued = try await store.pendingOperations(for: userID)
        XCTAssertEqual(queued.map(\.id), [parent.id, child.id])
    }

    func testPersistedJWTReasonStillRequiresAuthenticationRecovery() {
        XCTAssertEqual(
            SyncFailurePolicy.classify(persistedReason: "JWT issued at future"),
            .authenticationRequired
        )
        XCTAssertEqual(
            SyncFailurePolicy.category(persistedReason: "permission denied for table logged_meals"),
            .permission
        )
        XCTAssertEqual(
            SyncFailurePolicy.category(persistedReason: "workout_logs_session_id_fkey"),
            .missingDependency
        )
    }

    func testMealTimeEditBuildsAnAtomicReplacementDraft() {
        let mealID = UUID()
        let originalTime = Date(timeIntervalSince1970: 1_777_777_777)
        let correctedTime = originalTime.addingTimeInterval(90 * 60)
        let original = MealComposerDraft(
            id: mealID,
            localDate: "2026-08-27",
            mealSlot: "breakfast",
            displayName: "Breakfast",
            finishedAt: originalTime,
            sourcePresetID: nil,
            sourcePlannedMealID: nil,
            replaceMealID: nil,
            loggedAs: "custom",
            items: []
        )

        let replacement = MealFinishedAtReplacement.retime(original, to: correctedTime)

        XCTAssertEqual(replacement.id, mealID)
        XCTAssertEqual(replacement.replaceMealID, mealID)
        XCTAssertEqual(replacement.finishedAt, correctedTime)
        XCTAssertEqual(replacement.localDate, original.localDate)
        XCTAssertEqual(replacement.mealSlot, original.mealSlot)
        XCTAssertEqual(replacement.displayName, original.displayName)
        XCTAssertEqual(replacement.loggedAs, original.loggedAs)
        XCTAssertEqual(replacement.items.count, original.items.count)
    }

    func testJWTClaimValidationFailuresRequireAuthenticationRecovery() {
        XCTAssertEqual(
            SyncFailurePolicy.classify(
                statusCode: nil,
                databaseCode: "PGRST303",
                isNetworkFailure: false
            ),
            .authenticationRequired
        )
        XCTAssertEqual(
            SyncFailurePolicy.classify(JWTIssuedAtFutureError()),
            .authenticationRequired
        )
    }

    func testAvatarPublicationWaitsForCoverageColumnDuringRollout() {
        for code in ["PGRST204", "42703"] {
            XCTAssertEqual(SyncFailurePolicy.classify(statusCode: 400, databaseCode: code,
                databaseMessage: "Column verified_avatar not found", isNetworkFailure: false), .transient)
            XCTAssertEqual(SyncFailurePolicy.classify(statusCode: 400, databaseCode: code,
                databaseMessage: "Column invalid_field not found", isNetworkFailure: false), .permanent)
        }
    }

    func testTheDeviceAdoptsTheServersRulesDayEvenWhenLaterButNeverBeforeTheFloor() async {
        let later = await AvatarRulesDay.reconcile(local: "2026-12-12") { _ in "2026-12-14" }
        XCTAssertEqual(later, "2026-12-14", "every device scores the account from the day the server keeps")
        let early = await AvatarRulesDay.reconcile(local: "2026-12-12") { _ in "2026-12-05" }
        XCTAssertEqual(early, "2026-12-11", "never before the day the rules shipped")
        let garbled = await AvatarRulesDay.reconcile(local: "2026-12-12") { _ in "tomorrow" }
        XCTAssertEqual(garbled, "2026-12-12")
    }

    func testARefusedRulesDayWriteKeepsTheLocalDayAndNeverRidesOnSettingsOrTheQueue() async throws {
        // A server without the column refuses the one-column write: the device keeps its day, once.
        let attempts = RulesDayWriteCount()
        let kept = await AvatarRulesDay.reconcile(local: "2026-12-12") { _ in
            await attempts.bump()
            throw URLError(.badServerResponse)
        }
        XCTAssertEqual(kept, "2026-12-12")
        let tried = await attempts.value
        XCTAssertEqual(tried, 1)
        let adopted = await AvatarRulesDay.reconcile(local: "2026-12-14") { _ in "2026-12-12" }
        XCTAssertEqual(adopted, "2026-12-12", "the server keeps the earliest day")
        let unanswered = await AvatarRulesDay.reconcile(local: "2026-12-12") { _ in nil }
        XCTAssertEqual(unanswered, "2026-12-12")

        // Settings writes and the sync queue never carry the column, so its absence can refuse none of them.
        let settings = UserSettings(userID: UUID(), voiceOn: true, ticksOn: true, notificationsOn: true,
                                    guardianFactor: 1, addons: [:])
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        XCTAssertNil(encoded["avatar_rules_from"])
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXRulesDay-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let store = OfflineStore(rootURL: rootURL)
        let owner = UUID()
        try await store.enqueue(.upsert(settings, table: "settings", onConflict: "user_id"), for: owner)
        let queued = try await store.pendingOperations(for: owner)
        XCTAssertEqual(queued.count, 1)
        XCTAssertFalse(String(decoding: try XCTUnwrap(queued.first?.payload), as: UTF8.self).contains("avatar_rules_from"))
    }

    func testAnonymousRLSFailureRequiresRefreshWithoutReclassifyingRealPermissionDenial() {
        XCTAssertEqual(
            SyncFailurePolicy.classify(
                statusCode: nil,
                databaseCode: "42501",
                databaseMessage: "new row violates row-level security policy for table workout_logs",
                isNetworkFailure: false
            ),
            .authenticationRequired
        )
        XCTAssertEqual(
            SyncFailurePolicy.classify(
                statusCode: nil,
                databaseCode: "42501",
                databaseMessage: "permission denied for table workout_logs",
                isNetworkFailure: false
            ),
            .permanent
        )
    }

    func testAuthenticationFailuresRequeueWithoutLosingPermanentFailures() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let userID = UUID()
        let authenticationFailure = OfflineOperation.delete(table: "health_metrics", id: UUID())
        let permanentFailure = OfflineOperation.delete(table: "meal_logs", id: UUID())
        let store = OfflineStore(rootURL: rootURL)

        try await store.recordFailure(
            authenticationFailure,
            reason: "JWT issued at future",
            for: userID
        )
        try await store.recordFailure(
            permanentFailure,
            reason: "permission denied for table meal_logs",
            for: userID
        )

        let correction = try OfflineOperation.upsert(WorkoutSyncFixture(id: try XCTUnwrap(authenticationFailure.recordID)),
                                                     table: "health_metrics", onConflict: nil)
        try await store.enqueue(correction, for: userID)
        let restored = try await store.requeueAuthenticationFailures(for: userID)
        let pendingIDs = try await store.pendingOperations(for: userID).map(\.id)
        let failedIDs = try await store.failedOperations(for: userID).map(\.id)

        XCTAssertEqual(restored, 1)
        XCTAssertEqual(pendingIDs, [authenticationFailure.id, correction.id])
        XCTAssertEqual(failedIDs, [permanentFailure.id])
    }

    func testReconciliationRepairsAnInvalidMealButKeepsAnAmbiguousDuplicate() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let failedMealID = UUID()
        let currentMealID = UUID()
        let entryID = UUID()
        let payload = makeStructuredMealPayload(mealID: failedMealID, entryID: entryID, loggedAs: "actual")
        let invalid = try OfflineOperation.rpc("log_structured_meal", params: payload)
        let duplicate = try OfflineOperation.rpc("log_structured_meal", params: payload)
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(
            invalid,
            reason: "new row for relation logged_meals violates check constraint logged_meal_kind",
            for: ownerID
        )
        try await store.recordFailure(
            duplicate,
            reason: "duplicate key value violates unique constraint logged_food_entries_pkey",
            for: ownerID
        )

        var dashboard = DashboardData.empty
        dashboard.loggedMeals = [makeLoggedMeal(id: currentMealID, ownerID: ownerID, key: "new-key")]
        dashboard.loggedFoodEntries = [makeLoggedFoodEntry(id: entryID, mealID: currentMealID, ownerID: ownerID)]

        let report = try await store.reconcileFailures(for: ownerID, dashboard: dashboard)
        let failures = try await store.failedOperations(for: ownerID)
        let pending = try await store.pendingOperations(for: ownerID)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(
                resolved: 0,
                requeued: 1,
                remaining: 1,
                requeuedOperationIDs: [invalid.id]
            )
        )
        XCTAssertEqual(failures.map(\.id), [duplicate.id])
        XCTAssertEqual(pending.map(\.id), [invalid.id])
    }

    func testReconciliationRetriesLegacyRecoveryMealWithoutChangingItsFoodsOrOwner() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let owner = UUID()
        let original = makeStructuredMealPayload(mealID: UUID(), entryID: UUID(), loggedAs: "custom")
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        var meal = try XCTUnwrap(raw["p_meal"] as? [String: Any])
        meal["meal_slot"] = "post_workout"
        raw["p_meal"] = meal
        let op = OfflineOperation(id: UUID(), kind: .rpc, table: "",
            payload: try JSONSerialization.data(withJSONObject: raw), recordID: nil,
            onConflict: nil, rpcFunction: "log_structured_meal", createdAt: .now)
        try await store.recordFailure(op, reason: "invalid input value for enum apex_meal_slot: post_workout", for: owner)
        let report = try await store.reconcileFailures(for: owner, dashboard: .empty)
        XCTAssertEqual(report.requeued, 1)
        let pending = try await store.pendingOperations(for: owner)
        if let payload = pending.first?.payload {
            let repaired = try JSONDecoder().decode(StructuredMealRPCPayload.self, from: payload)
            XCTAssertEqual(repaired.pMeal.mealSlot, "snack")
            XCTAssertEqual(repaired.pMeal.clientIdempotencyKey,
                original.pMeal.clientIdempotencyKey + "|apex-meal-block=post_workout")
            XCTAssertEqual(repaired.pMeal.id, original.pMeal.id)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            XCTAssertEqual(try encoder.encode(repaired.pEntries), try encoder.encode(original.pEntries))
        }
        let foreign = try await store.pendingOperations(for: UUID())
        XCTAssertTrue(foreign.isEmpty)
    }

    func testReconciliationRepairsAnUnsupersededLegacyMealKindBeforeRetry() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let operation = try OfflineOperation.rpc(
            "log_structured_meal",
            params: makeStructuredMealPayload(mealID: UUID(), entryID: UUID(), loggedAs: "actual")
        )
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(
            operation,
            reason: "new row for relation logged_meals violates check constraint logged_meal_kind",
            for: ownerID
        )

        let report = try await store.reconcileFailures(for: ownerID, dashboard: DashboardData.empty)
        let pending = try await store.pendingOperations(for: ownerID)
        let encodedPayload = try XCTUnwrap(pending.first?.payload)
        let repaired = try JSONDecoder().decode(StructuredMealRPCPayload.self, from: encodedPayload)
        let failures = try await store.failedOperations(for: ownerID)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(
                resolved: 0,
                requeued: 1,
                remaining: 0,
                requeuedOperationIDs: [operation.id]
            )
        )
        XCTAssertEqual(pending.map(\.id), [operation.id])
        XCTAssertEqual(repaired.pMeal.loggedAs, "custom")
        XCTAssertTrue(failures.isEmpty)
    }

    func testReconciliationKeepsAmbiguousLegacyWritesAndAbsentWorkouts() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let mealID = UUID()
        let entryID = UUID()
        let failedMeal = makeLoggedMeal(id: mealID, ownerID: ownerID, key: "legacy-key")
        let directMealWrite = try OfflineOperation.upsert(failedMeal, table: "logged_meals", onConflict: nil)
        let failedMetric = try OfflineOperation.upsert(
            HealthMetric(
                id: UUID(),
                userID: ownerID,
                date: "2026-08-24",
                weightKG: 68,
                vo2Max: 36.5,
                restingHeartRate: 51
            ),
            table: "health_metrics",
            onConflict: "user_id,date"
        )
        let orphanedLog = try OfflineOperation.upsert(
            WorkoutLogFailureFixture(id: UUID(), sessionID: UUID()),
            table: "workout_logs",
            onConflict: nil
        )
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(
            directMealWrite,
            reason: "permission denied for table logged_meals",
            for: ownerID
        )
        try await store.recordFailure(
            failedMetric,
            reason: "duplicate key value violates unique constraint health_metrics_pkey",
            for: ownerID
        )
        try await store.recordFailure(
            orphanedLog,
            reason: "workout_logs_session_id_fkey",
            for: ownerID
        )
        try await store.saveDashboard(.empty, for: ownerID)

        var dashboard = DashboardData.empty
        dashboard.loggedMeals = [makeLoggedMeal(id: mealID, ownerID: ownerID, key: "replacement-key")]
        dashboard.loggedFoodEntries = [makeLoggedFoodEntry(id: entryID, mealID: mealID, ownerID: ownerID)]
        dashboard.healthMetrics = [
            HealthMetric(
                id: UUID(),
                userID: ownerID,
                date: "2026-08-24",
                weightKG: 68,
                vo2Max: 36.5,
                restingHeartRate: 54
            ),
        ]

        let report = try await store.reconcileFailures(for: ownerID, dashboard: dashboard)
        let failures = try await store.failedOperations(for: ownerID)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(resolved: 0, requeued: 0, remaining: 3)
        )
        XCTAssertEqual(failures.count, 3)
    }

    func testReconciliationKeepsAnOrphanedWorkoutStillPresentInTheLocalCache() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let sessionID = UUID()
        let operation = try OfflineOperation.upsert(
            WorkoutLogFailureFixture(id: UUID(), sessionID: sessionID),
            table: "workout_logs",
            onConflict: nil
        )
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(operation, reason: "workout_logs_session_id_fkey", for: ownerID)
        var cached = DashboardData.empty
        cached.workoutSessions = [makeWorkoutSession(id: sessionID, ownerID: ownerID)]
        try await store.saveDashboard(cached, for: ownerID)

        let report = try await store.reconcileFailures(for: ownerID, dashboard: .empty)
        let failureIDs = try await store.failedOperations(for: ownerID).map(\.id)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(resolved: 0, requeued: 0, remaining: 1)
        )
        XCTAssertEqual(failureIDs, [operation.id])
    }

    func testReconciliationRetriesAWorkoutLogOnceItsParentExists() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let sessionID = UUID()
        let operation = try OfflineOperation.upsert(
            WorkoutLogFailureFixture(id: UUID(), sessionID: sessionID),
            table: "workout_logs",
            onConflict: nil
        )
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(operation, reason: "workout_logs_session_id_fkey", for: ownerID)
        var dashboard = DashboardData.empty
        dashboard.workoutSessions = [makeWorkoutSession(id: sessionID, ownerID: ownerID)]

        let report = try await store.reconcileFailures(for: ownerID, dashboard: dashboard)
        let pendingIDs = try await store.pendingOperations(for: ownerID).map(\.id)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(
                resolved: 0,
                requeued: 1,
                remaining: 0,
                requeuedOperationIDs: [operation.id]
            )
        )
        XCTAssertEqual(pendingIDs, [operation.id])
    }

    func testReconciliationDoesNotRetryANonSessionWorkoutForeignKeyFailure() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let sessionID = UUID()
        let operation = try OfflineOperation.upsert(
            WorkoutLogFailureFixture(id: UUID(), sessionID: sessionID),
            table: "workout_logs",
            onConflict: nil
        )
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(
            operation,
            reason: "workout_logs_exercise_id_fkey",
            for: ownerID
        )
        var dashboard = DashboardData.empty
        dashboard.workoutSessions = [makeWorkoutSession(id: sessionID, ownerID: ownerID)]

        let report = try await store.reconcileFailures(for: ownerID, dashboard: dashboard)
        let failures = try await store.failedOperations(for: ownerID)
        let pending = try await store.pendingOperations(for: ownerID)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(resolved: 0, requeued: 0, remaining: 1)
        )
        XCTAssertEqual(failures.map(\.id), [operation.id])
        XCTAssertTrue(pending.isEmpty)
    }

    func testReconciliationClearsALegacyMealWriteWhenTheExactRowAlreadyExists() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let mealID = UUID()
        let meal = makeLoggedMeal(id: mealID, ownerID: ownerID, key: "same-key")
        let operation = try OfflineOperation.upsert(meal, table: "logged_meals", onConflict: nil)
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(
            operation,
            reason: "permission denied for table logged_meals",
            for: ownerID
        )
        var dashboard = DashboardData.empty
        dashboard.loggedMeals = [meal]

        let report = try await store.reconcileFailures(for: ownerID, dashboard: dashboard)
        let failureIDs = try await store.failedOperations(for: ownerID).map(\.id)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(resolved: 1, requeued: 0, remaining: 0)
        )
        XCTAssertTrue(failureIDs.isEmpty)
    }

    func testReconciliationClearsAHealthMetricOnlyWhenTheExactRowAlreadyExists() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let metric = HealthMetric(
            id: UUID(),
            userID: ownerID,
            date: "2026-08-24",
            weightKG: 68,
            vo2Max: 36.5,
            restingHeartRate: 51
        )
        let operation = try OfflineOperation.upsert(
            metric,
            table: "health_metrics",
            onConflict: "user_id,date"
        )
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(
            operation,
            reason: "duplicate key value violates unique constraint health_metrics_pkey",
            for: ownerID
        )
        var dashboard = DashboardData.empty
        dashboard.healthMetrics = [metric]

        let report = try await store.reconcileFailures(for: ownerID, dashboard: dashboard)
        let failures = try await store.failedOperations(for: ownerID)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(resolved: 1, requeued: 0, remaining: 0)
        )
        XCTAssertTrue(failures.isEmpty)
    }

    func testReconciliationClearsASupplementTickTheServerAlreadyHolds() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let saved = SupplementLog(id: UUID(), userID: ownerID, date: "2026-11-02",
            supplementID: UUID(), checkedAt: "2026-11-02T20:32:52Z")
        let missing = SupplementLog(id: UUID(), userID: ownerID, date: "2026-11-05",
            supplementID: saved.supplementID, checkedAt: "2026-11-05T11:25:38Z")
        let store = OfflineStore(rootURL: rootURL)
        for row in [saved, missing] {
            try await store.recordFailure(
                OfflineOperation.upsert(row, table: "supplement_logs", onConflict: "user_id,date,supplement_id"),
                reason: "duplicate key value violates unique constraint \"supplement_logs_pkey\"",
                for: ownerID
            )
        }
        var dashboard = DashboardData.empty
        // The server sends the same instant back in its own timestamp format.
        dashboard.supplementLogs = [SupplementLog(id: saved.id, userID: ownerID, date: saved.date,
            supplementID: saved.supplementID, checkedAt: "2026-11-02T20:32:52+00:00")]

        let report = try await store.reconcileFailures(for: ownerID, dashboard: dashboard)
        let failures = try await store.failedOperations(for: ownerID)

        XCTAssertEqual(report, OfflineFailureReconciliationReport(resolved: 1, requeued: 0, remaining: 1))
        XCTAssertEqual(failures.count, 1)
        let kept = try JSONDecoder().decode(SupplementLog.self, from: try XCTUnwrap(failures.first?.operation.payload))
        XCTAssertEqual(kept.id, missing.id)
    }

    func testReconciliationInsertsARepairedFailureBeforeNewerPendingWork() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APEXSyncRepairTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let ownerID = UUID()
        let failed = try OfflineOperation.rpc(
            "log_structured_meal",
            params: makeStructuredMealPayload(mealID: UUID(), entryID: UUID(), loggedAs: "actual")
        )
        let generatedNewer = try OfflineOperation.rpc("newer_mutation", params: WorkoutSyncFixture(id: UUID()))
        let newer = OfflineOperation(
            id: generatedNewer.id,
            kind: generatedNewer.kind,
            table: generatedNewer.table,
            payload: generatedNewer.payload,
            recordID: generatedNewer.recordID,
            onConflict: generatedNewer.onConflict,
            rpcFunction: generatedNewer.rpcFunction,
            createdAt: failed.createdAt.addingTimeInterval(60)
        )
        let store = OfflineStore(rootURL: rootURL)
        try await store.recordFailure(
            failed,
            reason: "new row for relation logged_meals violates check constraint logged_meal_kind",
            for: ownerID
        )
        try await store.enqueue(newer, for: ownerID)

        let report = try await store.reconcileFailures(for: ownerID, dashboard: .empty)
        let pendingIDs = try await store.pendingOperations(for: ownerID).map(\.id)

        XCTAssertEqual(
            report,
            OfflineFailureReconciliationReport(
                resolved: 0,
                requeued: 1,
                remaining: 0,
                requeuedOperationIDs: [failed.id]
            )
        )
        XCTAssertEqual(pendingIDs, [failed.id, newer.id])
    }

    private func makeStructuredMealPayload(
        mealID: UUID,
        entryID: UUID,
        loggedAs: String
    ) -> StructuredMealRPCPayload {
        StructuredMealRPCPayload(
            pMeal: StructuredMealRequest(
                id: mealID,
                localDate: "2026-08-21",
                mealSlot: "breakfast",
                displayName: "Breakfast",
                sourcePresetID: nil,
                sourcePlannedMealID: nil,
                loggedAt: "2026-08-21T06:00:00Z",
                clientIdempotencyKey: "meal-\(mealID.uuidString.lowercased())",
                loggedAs: loggedAs,
                replaceMealID: nil
            ),
            pEntries: [
                StructuredFoodEntryRequest(
                    id: entryID,
                    foodID: nil,
                    sortOrder: 0,
                    snapshotName: "Oats",
                    snapshotBrand: nil,
                    snapshotPreparationState: "as_sold",
                    snapshotNutritionBasis: "per_100g",
                    snapshotKcal100: 100,
                    snapshotProtein100: 10,
                    snapshotCarbs100: 10,
                    snapshotFat100: 2,
                    snapshotFibre100: nil,
                    snapshotSugar100: nil,
                    snapshotSaturatedFat100: nil,
                    snapshotSalt100: nil,
                    snapshotWaterML100: nil,
                    quantity: 100,
                    unit: "g",
                    equivalentAmount: 100
                ),
            ]
        )
    }

    private func makeLoggedMeal(id: UUID, ownerID: UUID, key: String) -> LoggedMeal {
        LoggedMeal(
            id: id,
            userID: ownerID,
            localDate: "2026-08-27",
            mealSlot: "breakfast",
            displayName: "Breakfast",
            sourcePresetID: nil,
            sourcePlannedMealID: nil,
            loggedAt: "2026-08-27T06:30:00Z",
            clientIdempotencyKey: key,
            loggedAs: "custom",
            totalKcal: 100,
            totalProteinG: 10,
            totalCarbsG: 10,
            totalFatG: 2
        )
    }

    private func makeLoggedFoodEntry(id: UUID, mealID: UUID, ownerID: UUID) -> LoggedFoodEntry {
        LoggedFoodEntry(
            id: id,
            mealID: mealID,
            userID: ownerID,
            foodID: nil,
            sortOrder: 0,
            snapshotName: "Oats",
            snapshotBrand: nil,
            snapshotPreparationState: "as_sold",
            snapshotNutritionBasis: "per_100g",
            snapshotKcal100: 100,
            snapshotProtein100: 10,
            snapshotCarbs100: 10,
            snapshotFat100: 2,
            quantity: 100,
            unit: "g",
            equivalentAmount: 100,
            kcal: 100,
            proteinG: 10,
            carbsG: 10,
            fatG: 2
        )
    }

    private func makeWorkoutSession(id: UUID, ownerID: UUID) -> WorkoutSession {
        WorkoutSession(
            id: id,
            userID: ownerID,
            date: "2026-08-27",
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

private struct JWTIssuedAtFutureError: LocalizedError {
    var errorDescription: String? { "JWT issued at future" }
}

private actor RulesDayWriteCount {
    var value = 0
    func bump() { value += 1 }
}

/// Stands in for the server. Every test gets a host of its own, so a late request of one never reaches another.
final class StubServer: Sendable {
    enum Reply: Sendable {
        case noNetwork
        case json(Int, String)
        /// The answer comes, but only after this many seconds.
        indirect case late(Double, Reply)
    }
    typealias Answer = @Sendable (_ path: String, _ method: String) -> Reply?

    private struct State {
        var answer: Answer = { _, _ in .noNetwork }
        var seen: [String] = []
        var refusedRow: String?
        var tables: StubTables?
    }
    private static let running = OSAllocatedUnfairLock(initialState: [String: StubServer]())
    let host = "\(UUID().uuidString.lowercased()).test"
    private let state = OSAllocatedUnfairLock(initialState: State())

    init() { Self.running.withLock { $0[host] = self } }
    static func at(_ host: String?) -> StubServer? { running.withLock { $0[host ?? ""] } }

    /// Requests as "METHOD /path?query body".
    var seen: [String] { state.withLock { $0.seen } }
    func forgetRequests() { state.withLock { $0.seen = [] } }
    /// Anything without an answer of its own is an empty list.
    func answers(_ answer: @escaping Answer) { state.withLock { $0.answer = answer } }
    func goesDown() { answers { _, _ in .noNetwork } }
    /// Every write that names this row breaks a rule of its table.
    func refusesRowsNaming(_ id: UUID) { state.withLock { $0.refusedRow = id.uuidString } }
    /// These tables answer before anything else does.
    func keeps(_ tables: StubTables) { state.withLock { $0.tables = tables } }

    fileprivate func reply(to request: URLRequest, body: String) -> Reply {
        let path = request.url?.path ?? "", method = request.httpMethod ?? "GET"
        let query = request.url?.query(percentEncoded: false) ?? ""
        let (answer, refusedRow, tables) = state.withLock {
            $0.seen.append("\(method) \(path)?\(query) \(body)")
            return ($0.answer, $0.refusedRow, $0.tables)
        }
        if let refusedRow, method == "POST", body.contains(refusedRow) {
            return .json(400, #"{"code":"23514","message":"new row violates check constraint"}"#)
        }
        let reply = tables?.reply(path: path, method: method, body: body) ?? answer(path, method) ?? .json(200, "[]")
        // Every list here fits on its first page.
        if case .json(200, _) = reply, method == "GET", query.contains("offset="), !query.contains("offset=0") {
            return .json(200, "[]")
        }
        return reply
    }
}

final class StubServerProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { StubServer.at(request.url?.host()) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = Data()
        if let data = request.httpBody { body = data }
        else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
                body.append(contentsOf: buffer[0..<count])
            }
        }
        deliver(StubServer.at(request.url?.host())?.reply(to: request, body: String(decoding: body, as: UTF8.self)) ?? .noNetwork)
    }

    private func deliver(_ reply: StubServer.Reply) {
        switch reply {
        case .noNetwork:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        case let .late(seconds, reply):
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { self.deliver(reply) }
        case let .json(status, text):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json", "X-Supabase-Api-Version": "2024-01-01"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

final class StubKeychain: AuthLocalStorage, Sendable {
    private let values = OSAllocatedUnfairLock(initialState: [String: Data]())
    /// Nothing can be read before the first unlock after a phone restart.
    let unlocked = OSAllocatedUnfairLock(initialState: true)
    func store(key: String, value: Data) throws { values.withLock { $0[key] = value } }
    func retrieve(key: String) throws -> Data? {
        guard unlocked.withLock({ $0 }) else { throw CocoaError(.fileReadNoPermission) }
        return values.withLock { $0[key] }
    }
    func remove(key: String) throws { values.withLock { $0[key] = nil } }
}

/// A signed-in phone: its saved copy, its queue, its sign-in and the server it talks to.
@MainActor
final class StubPhone {
    let owner = UUID()
    let server = StubServer()
    let keychain = StubKeychain()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("stub-phone-\(UUID())")
    let store: OfflineStore
    static let refusedSignIn = StubServer.Reply.json(
        400, #"{"code":"refresh_token_not_found","message":"Invalid Refresh Token: Refresh Token Not Found"}"#)

    init(signInAge: TimeInterval, saved: Bool = true, expiresAt: String? = nil,
         confirmed: Date = Date().addingTimeInterval(-60), boot: String? = SystemBootSession.identifier()) async throws {
        store = OfflineStore(rootURL: root)
        let session = Session(
            accessToken: "stub", tokenType: "bearer", expiresIn: 3_600,
            expiresAt: Date().timeIntervalSince1970 + 3_600 - signInAge, refreshToken: "stub-refresh",
            user: User(id: owner, appMetadata: [:], userMetadata: [:], aud: "authenticated", createdAt: .now, updatedAt: .now))
        try keychain.store(key: "stub", value: JSONEncoder().encode(session))
        guard saved else { return }
        try await store.saveDashboard(APEXDebugFixture.dashboard(userID: owner), for: owner)
        try await store.saveAccountAccess(access(expiresAt: expiresAt), for: owner, savedAt: confirmed,
                                          systemUptime: ProcessInfo.processInfo.systemUptime + confirmed.timeIntervalSinceNow)
        guard boot != SystemBootSession.identifier() else { return }
        let file = root.appendingPathComponent(owner.uuidString.lowercased()).appendingPathComponent("access.json")
        var written = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        written["savedBootSessionID"] = boot
        try JSONSerialization.data(withJSONObject: written).write(to: file)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// The app as it starts on this phone. Asking again is a restart.
    func app() -> AppSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServerProtocol.self]
        return AppSession(offlineStore: store, service: SupabaseService(client: SupabaseClient(
            supabaseURL: URL(string: "https://\(server.host)")!, supabaseKey: "test",
            options: .init(auth: .init(storage: keychain, storageKey: "stub", autoRefreshToken: false,
                                       emitLocalSessionAsInitialSession: true),
                           global: .init(session: URLSession(configuration: configuration)),
                           // Nobody answers live updates here: give up at once, not after 15 seconds.
                           realtime: .init(reconnectDelay: 0.01, timeoutInterval: 0.1, maxRetryAttempts: 1)))))
    }

    func access(state: AccountAccessEnvelope.State = .granted, expiresAt: String? = nil) -> AccountAccessEnvelope {
        AccountAccessEnvelope(userID: owner, state: state, expiresAt: expiresAt, updatedAt: nil,
                              serverNow: Date().ISO8601Format(), sponsoredSeatActive: false, minimumBuild: 0,
                              updateRequired: false, webBetaCodesEnabled: false)
    }

    /// A server that knows this account: a renewed sign-in, its access and the given rows.
    func serverAnswers(_ rows: DashboardData? = nil, access: AccountAccessEnvelope? = nil,
                       token: StubServer.Reply? = nil, first: @escaping StubServer.Answer = { _, _ in nil }) throws {
        func json(_ value: some Encodable) throws -> StubServer.Reply {
            .json(200, String(decoding: try JSONEncoder().encode(value), as: UTF8.self))
        }
        let renewed = StubServer.Reply.json(200, #"{"access_token":"new","token_type":"bearer","expires_in":3600,"expires_at":4102444800,"refresh_token":"r","user":{"id":"\#(owner.uuidString.lowercased())","app_metadata":{},"user_metadata":{},"aud":"authenticated","created_at":"2026-12-01T00:00:00Z","updated_at":"2026-12-01T00:00:00Z"}}"#)
        var tables: [String: StubServer.Reply] = [:]
        if let rows {
            tables = ["profile": try json(rows.profile.map { [$0] } ?? []), "settings": try json(rows.settings.map { [$0] } ?? []),
                      "programs": try json(rows.programs), "program_days": try json(rows.programDays),
                      "exercises": try json(rows.exercises), "workout_sessions": try json(rows.workoutSessions),
                      "supplements": try json(rows.supplements), "deload_marks": try json(rows.deloadMarks ?? []),
                      "health_metrics": try json(rows.healthMetrics), "imported_activities": try json(rows.importedActivities),
                      "orbit_routes": try json(rows.orbitRoutes), "orbit_runs": try json(rows.orbitRuns),
                      "orbit_shoes": try json(rows.orbitShoes), "orbit_segments": try json(rows.orbitSegments),
                      "orbit_posters": try json(rows.orbitPosters), "orbit_inductions": try json(rows.orbitInductions),
                      "orbit_campaigns": try json(rows.orbitCampaigns),
                      "orbit_campaign_sessions": try json(rows.orbitCampaignSessions)]
        }
        let granted = try json([access ?? self.access()]), changed = try json([["user_id": owner.uuidString]])
        server.answers { [tables] path, method in
            if let reply = first(path, method) { return reply }
            if path.hasSuffix("/token") { return token ?? renewed }
            if path.hasSuffix("get_my_app_access") { return granted }
            let table = String(path.split(separator: "/").last ?? "")
            // A row all devices share is changed in place, and the answer names it.
            if method == "PATCH", ["profile", "settings", "hydration_preferences"].contains(table) { return changed }
            guard method == "GET" else { return .json(200, "null") }
            return tables[table]
        }
    }

    func drink() throws -> OfflineOperation {
        let now = Date().ISO8601Format()
        return try .upsert(
            HydrationEvent(id: UUID(), userID: owner, clientIdempotencyKey: UUID().uuidString, localDate: Date().apexDateKey,
                           occurredAt: now, amountML: 250, kind: .water, paletteToken: "aqua", iconToken: "drop.fill",
                           source: .iPhone, healthKitSampleID: nil, createdAt: now, updatedAt: now),
            table: "hydration_events", onConflict: "user_id,client_idempotency_key")
    }
}

/// What a person sees when the app starts or returns with an old sign-in, no signal or a server that says no.
@MainActor
final class SignedInStartTests: XCTestCase {
    override func setUp() async throws { EntitlementStore.shared.resetAccount() }
    override func tearDown() async throws { EntitlementStore.shared.resetAccount() }

    private func eventually(within seconds: Double = 8, _ condition: () async throws -> Bool) async rethrows -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            if try await condition() { return true }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return try await condition()
    }

    func testWithoutNetworkASignedInPersonStaysInAndEverythingGoesOutWhenTheSignalReturns() async throws {
        for age in [600.0, 7_200, 43_200] {
            let phone = try await StubPhone(signInAge: age)
            try await phone.store.enqueue(phone.drink(), for: phone.owner)
            let app = phone.app()
            await app.bootstrap()
            XCTAssertEqual(app.route, .portal, "Last used \(Int(age / 60)) minutes ago.")
            XCTAssertFalse(app.data.workoutSessions.isEmpty, "Last used \(Int(age / 60)) minutes ago.")
            // The app may queue rows of its own beside the drink.
            XCTAssertGreaterThan(app.pendingSyncCount, 0, "The waiting drink shows. Last used \(Int(age / 60)) minutes ago.")

            // The signal comes back and the person returns to the app: no restart.
            try phone.serverAnswers(APEXDebugFixture.dashboard(userID: phone.owner))
            let returned = Task { await app.onAppBecameActive() }
            let sent = try await eventually { try await phone.store.pendingOperations(for: phone.owner).isEmpty }
            XCTAssertTrue(sent, "Last used \(Int(age / 60)) minutes ago.")
            XCTAssertTrue(phone.server.seen.contains { $0.hasPrefix("POST /rest/v1/hydration_events") })
            XCTAssertEqual(app.route, .portal)
            returned.cancel()
            await app.signOut()
        }
    }

    func testAVerySlowNetworkShowsTheSavedDataAtOnceAndARefusalStillEndsAtWelcome() async throws {
        let phone = try await StubPhone(signInAge: 7_200)
        try await phone.store.enqueue(phone.drink(), for: phone.owner)
        try phone.serverAnswers(token: .late(4, StubPhone.refusedSignIn))
        let app = phone.app()
        let start = Task { await app.bootstrap() }
        let shown = await eventually(within: 2) { app.route == .portal }
        XCTAssertTrue(shown, "Route while the sign-in is still being renewed: \(app.route)")
        XCTAssertFalse(app.data.workoutSessions.isEmpty)

        await start.value
        XCTAssertEqual(app.route, .welcome)
        XCTAssertNil(app.data.profile)
        XCTAssertTrue(app.data.workoutSessions.isEmpty)
        XCTAssertFalse(app.isAuthenticated)
        XCTAssertFalse(EntitlementStore.shared.isUnlocked)
        let kept = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertTrue(kept.contains { $0.table == "hydration_events" }, "The waiting drink is kept for the next sign-in.")
        XCTAssertFalse(phone.server.seen.contains { $0.contains("/rest/v1/hydration_events") }, "Nothing is sent as nobody.")
        // The next start has no sign-in left to show anything with.
        let restarted = phone.app()
        await restarted.bootstrap()
        XCTAssertEqual(restarted.route, .welcome)
    }

    func testOnlyARefusalByTheServerSignsAPersonOut() async throws {
        let busy = #"{"message":"upstream unavailable"}"#
        for (name, reply, stays) in [
            ("busy sign-in service", StubServer.Reply.json(503, busy), true),
            ("too many requests", .json(429, #"{"code":"over_request_rate_limit","message":"slow down"}"#), true),
            ("a network's own login page", .json(403, "<html>Log in to this network</html>"), true),
            ("a sign-in the server ended", StubPhone.refusedSignIn, false),
            ("a blocked account", .json(403, #"{"code":"user_banned","message":"User is banned"}"#), false),
        ] {
            let phone = try await StubPhone(signInAge: 7_200)
            try phone.serverAnswers(token: reply)
            let app = phone.app()
            await app.bootstrap()
            XCTAssertEqual(app.route, stays ? .portal : .welcome, name)
            XCTAssertEqual(app.data.profile != nil, stays, name)
            if !stays {
                let restarted = phone.app()
                phone.server.goesDown()
                await restarted.bootstrap()
                XCTAssertEqual(restarted.route, .welcome, "\(name), at the next start without signal")
            }
            await app.signOut()
        }
    }

    func testAStartBeforeTheFirstUnlockOfThePhoneIsRepeatedOnReturn() async throws {
        let phone = try await StubPhone(signInAge: 60)
        phone.keychain.unlocked.withLock { $0 = false }
        let app = phone.app()
        await app.bootstrap()
        XCTAssertEqual(app.route, .welcome)

        phone.keychain.unlocked.withLock { $0 = true }
        await app.onAppBecameActive()
        XCTAssertEqual(app.route, .portal)
        XCTAssertNotNil(app.data.profile)

        await app.signOut()
        await app.onAppBecameActive()
        XCTAssertEqual(app.route, .welcome, "Who signed out stays out.")
    }

    /// Siri can be asked before the app was opened again. "You are signed out" would be wrong.
    func testAnOrderAfterAStartBeforeTheFirstUnlockFindsTheAccount() async throws {
        let phone = try await StubPhone(signInAge: 60)
        phone.keychain.unlocked.withLock { $0 = false }
        let app = phone.app()
        await app.bootstrap()
        XCTAssertEqual(app.route, .welcome)
        phone.keychain.unlocked.withLock { $0 = true }
        await app.loadForAnswer(newest: false)
        XCTAssertEqual(app.route, .portal)
        await app.signOut()
    }

    func testAPersonWhoSignedOutStaysOutWithoutNetwork() async throws {
        let phone = try await StubPhone(signInAge: 7_200)
        let app = phone.app()
        await app.bootstrap()
        await app.signOut()
        XCTAssertNil(app.data.profile)
        let restarted = phone.app()
        await restarted.bootstrap()
        XCTAssertEqual(restarted.route, .welcome)
        XCTAssertNil(restarted.data.profile)
    }

    func testASignInEndedMeanwhileLeavesOnReturnButNeverUnderAnOpenWorkout() async throws {
        let phone = try await StubPhone(signInAge: 7_200)
        let app = phone.app()
        await app.bootstrap()
        try await phone.store.enqueue(phone.drink(), for: phone.owner)
        try phone.serverAnswers(token: StubPhone.refusedSignIn)
        app.openWorkoutScreens = 1
        await app.onAppBecameActive()
        XCTAssertEqual(app.route, .portal, "The open workout stays on screen.")
        XCTAssertNotNil(app.data.profile)
        app.openWorkoutScreens = 0
        await app.onAppBecameActive()
        XCTAssertEqual(app.route, .welcome)
        XCTAssertNil(app.data.profile)
        let kept = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertTrue(kept.contains { $0.table == "hydration_events" })
    }

    func testNothingLeavesTheQueueWhileTheSignInCannotBeRenewed() async throws {
        let phone = try await StubPhone(signInAge: 7_200)
        let app = phone.app()
        app.data = APEXDebugFixture.dashboard(userID: phone.owner)
        app.debugConfigureSignedInOwner(phone.owner)
        // The sign-in service is down, the tables answer. A removal sent as nobody would be answered with success.
        try phone.serverAnswers(token: .json(503, #"{"message":"busy"}"#))
        let writes = [OfflineOperation.delete(table: "hydration_events", id: UUID()), try phone.drink()]
        for write in writes { try await phone.store.enqueue(write, for: phone.owner) }
        await app.debugDrainQueue(for: phone.owner)
        let waiting = try await phone.store.pendingOperations(for: phone.owner)
        let refused = try await phone.store.failedOperations(for: phone.owner)
        XCTAssertTrue(Set(waiting.map(\.id)).isSuperset(of: writes.map(\.id)))
        XCTAssertTrue(refused.isEmpty)
        XCTAssertFalse(phone.server.seen.contains { $0.contains("/rest/v1/hydration_events") })

        try phone.serverAnswers()
        await app.debugDrainQueue(for: phone.owner)
        let left = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertTrue(left.isEmpty)
    }

    // MARK: A first load that fails

    func testAFailedFirstLoadNeverOpensTheSetupQuestions() async throws {
        let phone = try await StubPhone(signInAge: 60, saved: false)
        let account = APEXDebugFixture.dashboard(userID: phone.owner)
        try phone.serverAnswers { path, _ in
            path.hasPrefix("/rest/v1/") && !path.contains("/rpc/") ? .json(503, #"{"message":"busy"}"#) : nil
        }
        let app = phone.app()
        await app.bootstrap()
        XCTAssertEqual(app.route, .loadFailed)

        // The server answers again and the person returns: their own account opens.
        try phone.serverAnswers(account)
        let returned = Task { await app.onAppBecameActive() }
        let opened = await eventually { app.route == .portal }
        XCTAssertTrue(opened, "Route: \(app.route)")
        XCTAssertEqual(app.data.profile?.userID, phone.owner)
        returned.cancel()
        await app.signOut()
    }

    func testAnAccountWhoseAccessReturnsOpensInsteadOfAskingTheSetupQuestions() async throws {
        let phone = try await StubPhone(signInAge: 60, saved: false)
        let account = APEXDebugFixture.dashboard(userID: phone.owner)
        try phone.serverAnswers(account, access: phone.access(state: .locked))
        let app = phone.app()
        await app.bootstrap()
        XCTAssertFalse(EntitlementStore.shared.isUnlocked)
        XCTAssertNotEqual(app.route, .induction)

        try phone.serverAnswers(account)
        let returned = Task { await app.onAppBecameActive() }
        let opened = await eventually { app.route == .portal }
        XCTAssertTrue(opened, "Route: \(app.route)")
        returned.cancel()
        await app.signOut()
    }

    func testARealNewAccountStillGetsTheSetupQuestions() async throws {
        let phone = try await StubPhone(signInAge: 60, saved: false)
        try phone.serverAnswers()
        let app = phone.app()
        let start = Task { await app.bootstrap() }
        let asked = await eventually { app.route == .induction }
        XCTAssertTrue(asked, "Route: \(app.route)")
        start.cancel()
        await app.signOut()
    }

    // MARK: A phone restarted without signal

    func testAConfirmedPlanOpensForSeventyTwoHoursAfterAPhoneRestartWithoutSignal() async throws {
        for (name, hours, expiry, opens) in [
            ("one hour after the last confirmation", 1.0, "2099-12-31T23:59:59Z", true),
            ("71 hours after it", 71, "2099-12-31T23:59:59Z", true),
            ("73 hours after it", 73, "2099-12-31T23:59:59Z", false),
            ("with the clock set back", -2, "2099-12-31T23:59:59Z", false),
            ("a plan that ran out", 1, "2020-01-01T00:00:00Z", false),
        ] {
            let phone = try await StubPhone(signInAge: 60, expiresAt: expiry,
                                            confirmed: Date().addingTimeInterval(-hours * 3_600), boot: "earlier-start")
            let app = phone.app()
            await app.bootstrap()
            XCTAssertEqual(EntitlementStore.shared.isUnlocked, opens, name)
            XCTAssertEqual(app.data.workoutSessions.isEmpty, !opens, name)
            XCTAssertNotEqual(app.route, .induction, name)
            await app.signOut()
        }
    }

    func testAccessRenewedOnTheServerOpensOnTheFirstStartAndEndedAccessStaysShut() async throws {
        for boot in [SystemBootSession.identifier(), "earlier-start"] {
            for (state, opens) in [(AccountAccessEnvelope.State.granted, true), (.revoked, false)] {
                let name = "\(state), \(boot == "earlier-start" ? "after a phone restart" : "same phone start")"
                let phone = try await StubPhone(signInAge: 60, expiresAt: "2020-01-01T00:00:00Z", boot: boot)
                try phone.serverAnswers(APEXDebugFixture.dashboard(userID: phone.owner),
                                        access: phone.access(state: state, expiresAt: "2099-12-31T23:59:59Z"))
                let app = phone.app()
                await app.bootstrap()
                XCTAssertTrue(phone.server.seen.contains { $0.contains("get_my_app_access") }, name)
                XCTAssertEqual(EntitlementStore.shared.isUnlocked, opens, name)
                XCTAssertEqual(app.data.workoutSessions.isEmpty, !opens, name)
                XCTAssertEqual(app.route, opens ? .portal : .loadFailed, name)
                await app.signOut()
            }
        }
    }

    func testAccessThatEndsWhileTheAppIsOpenAsksTheServerBeforeItLocks() async throws {
        // The server's answer when the known access ends, and whether the app stays open.
        let cases: [(String, AccountAccessEnvelope.State?, Bool)] = [
            ("renewed", .granted, true), ("revoked", .revoked, false), ("no signal", nil, false)]
        for (name, state, staysOpen) in cases {
            let phone = try await StubPhone(signInAge: 60)
            if let state {
                try phone.serverAnswers(access: phone.access(state: state, expiresAt: "2099-12-31T23:59:59Z"))
            }
            let (app, _) = try openApp(phone, showing: APEXDebugFixture.dashboard(userID: phone.owner))
            app.route = .portal
            // Server times have whole seconds, so this access ends within 1 to 2 seconds.
            XCTAssertTrue(EntitlementStore.shared.resolve(
                envelope: phone.access(expiresAt: Date().addingTimeInterval(2).ISO8601Format()), expectedUserID: phone.owner))
            XCTAssertTrue(EntitlementStore.shared.isUnlocked, name)

            let deadline = try XCTUnwrap(EntitlementStore.shared.scheduledAccessDeadlineUptime)
            let settled = await eventually {
                ProcessInfo.processInfo.systemUptime > deadline + 0.5
                    && phone.server.seen.contains { $0.contains("get_my_app_access") }
                    && (staysOpen || !EntitlementStore.shared.isUnlocked)
            }
            XCTAssertTrue(settled, "\(name): the server is asked, then the answer counts")
            XCTAssertEqual(EntitlementStore.shared.isUnlocked, staysOpen, name)
            XCTAssertEqual(app.route, .portal, name)
            await app.signOut()
        }
    }

    func testARefusedAccessWaitsForTheEndOfARunAndKeepsTheRunGoing() async throws {
        let recorder = OrbitLocationManager.shared
        let phone = try await StubPhone(signInAge: 60)
        try phone.serverAnswers(access: phone.access(state: .revoked))
        let (app, operation) = try openApp(phone, showing: APEXDebugFixture.dashboard(userID: phone.owner))
        app.route = .portal
        recorder.prepare(ownerID: phone.owner, mission: "easy", routeID: nil)
        recorder.state = .running
        defer { recorder.cancel() }

        try await app.refreshAccountAccess(expectedUserID: phone.owner)
        XCTAssertFalse(EntitlementStore.shared.isUnlocked)
        XCTAssertEqual(recorder.state, .running, "The run goes on.")
        XCTAssertTrue(app.isTraining)
        XCTAssertTrue(app.accountOperationIsCurrent(operation), "It can still be saved.")

        recorder.state = .finished
        let closed = await eventually(within: 12) { !app.accountOperationIsCurrent(operation) }
        XCTAssertTrue(closed, "Then the refusal counts.")
        await app.signOut()
    }

    /// The battery died in a run. The next day the person opens the Orbit page, sees the run and goes back.
    func testARunThatWasCutOffHoldsNothingBackUntilItIsResumed() async throws {
        let recorder = OrbitLocationManager.shared
        let phone = try await StubPhone(signInAge: 60)
        let begun = Date().addingTimeInterval(-20 * 3_600)
        recorder.prepare(ownerID: phone.owner, mission: "easy", routeID: nil)
        recorder.startedAt = begun
        recorder.samples = [OrbitLocationSample(latitude: 47.3769, longitude: 8.5417, altitude: 408, horizontalAccuracy: 4, timestamp: begun)]
        recorder.state = .running
        recorder.releaseForAccountBoundary()
        defer { recorder.restoreDraft(for: phone.owner); recorder.cancel() }

        let (app, operation) = try openApp(phone, showing: APEXDebugFixture.dashboard(userID: phone.owner))
        app.route = .portal
        recorder.restoreDraft(for: phone.owner)
        XCTAssertTrue(recorder.hasRecoverableRun(for: phone.owner))
        XCTAssertFalse(app.isTraining, "Nobody is running, so a tapped reminder opens")
        recorder.resume()
        XCTAssertTrue(app.isTraining)
        recorder.pause()
        XCTAssertTrue(app.isTraining, "A pause the person made is part of the run")

        recorder.releaseForAccountBoundary()
        recorder.restoreDraft(for: phone.owner)
        try phone.serverAnswers(access: phone.access(state: .revoked))
        try await app.refreshAccountAccess(expectedUserID: phone.owner)
        XCTAssertFalse(app.accountOperationIsCurrent(operation), "The refusal counts at once")
        recorder.restoreDraft(for: phone.owner)
        XCTAssertTrue(recorder.hasRecoverableRun(for: phone.owner), "The run stays on the phone")
        await app.signOut()
    }

    /// Access ends while Apple's own sheet is open. The sheet can no longer give its turn back.
    func testAfterRefusedAccessOtherThingsMayOpenAgain() async throws {
        let phone = try await StubPhone(signInAge: 60)
        let (app, operation) = try openApp(phone, showing: APEXDebugFixture.dashboard(userID: phone.owner))
        app.route = .portal
        app.healthAccessWaits = true
        app.popUp = .healthAccess
        app.trainTogetherJoinRequested = true
        app.trainTogetherStartRequested = true
        try phone.serverAnswers(access: phone.access(state: .revoked))
        try await app.refreshAccountAccess(expectedUserID: phone.owner)
        XCTAssertFalse(app.accountOperationIsCurrent(operation))
        XCTAssertNil(app.popUp)
        XCTAssertFalse(app.healthAccessWaits)
        await app.signOut()
        XCTAssertFalse(app.trainTogetherJoinRequested || app.trainTogetherStartRequested, "The next account asked for no sheet")
    }

    // MARK: A refresh

    /// The app open on this account, with these rows on screen.
    private func openApp(_ phone: StubPhone, showing rows: DashboardData) throws -> (AppSession, AccountOperationLease) {
        let app = phone.app()
        app.data = rows
        app.debugConfigureSignedInOwner(phone.owner)
        return (app, try XCTUnwrap(app.accountOperationLease()))
    }

    private func copy<Row: Codable>(_ row: Row, _ changes: [String: Any]) throws -> Row {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
        json.merge(changes) { $1 }
        return try JSONDecoder().decode(Row.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// One row of every kind the queue can hold, each still as the server has it.
    private func everyKind(owner: UUID) throws -> DashboardData {
        var rows = APEXDebugFixture.dashboard(userID: owner)
        let now = "2026-12-01T10:00:00Z", day = "2026-12-01"
        let campaign = OrbitCampaignEngine.createCampaign(induction: marathon(owner: owner), programDays: [], events: [])
        rows.deloadMarks = [DeloadMark(id: UUID(), userID: owner, date: day)]
        rows.importedActivities = [ImportedActivity(id: UUID(), userID: owner, date: day, kind: "strength", activity: "Strength",
                                                    durationMinutes: 60, source: "Apple Watch", healthKitWorkoutID: UUID())]
        rows.healthMetrics = [HealthMetric(id: UUID(), userID: owner, date: day, weightKG: 70, vo2Max: 44, restingHeartRate: 56)]
        rows.orbitRoutes = [OrbitRouteRecord(
            id: UUID(), userID: owner, clientIdempotencyKey: "route", name: "Lake", note: "", points: [], distanceM: 5_000,
            surface: "road", terrain: "flat", shape: "loop", navigationComplexity: "simple", favourite: false, missionTags: [],
            preferredSections: [], avoidedSections: [], provider: "", attribution: "", createdAt: now, updatedAt: now)]
        rows.orbitRuns = [try copy(rows.orbitRuns[0], ["samples": [["lat": 47.3, "lng": 8.5]]])]
        rows.orbitShoes = [OrbitShoe(id: UUID(), userID: owner, name: "Daily", brand: "", firstUseDate: day, preferredSurfaces: [],
                                     notes: "", archived: false, createdAt: now, updatedAt: now)]
        rows.orbitSegments = [OrbitSegment(id: UUID(), userID: owner, routeID: rows.orbitRoutes[0].id, name: "Hill",
                                           startDistanceM: 0, endDistanceM: 500, createdAt: now, updatedAt: now)]
        rows.orbitPosters = [OrbitPoster(id: UUID(), userID: owner, runID: rows.orbitRuns[0].id, style: "night", privacyTrimM: 200,
                                         includeHeartRate: false, note: "", createdAt: now)]
        rows.orbitInductions = [marathon(owner: owner)]
        rows.orbitCampaigns = [campaign.campaign]
        rows.orbitCampaignSessions = [try XCTUnwrap(campaign.sessions.first)]
        return rows
    }

    private func marathon(owner: UUID) -> OrbitInduction {
        var answers = OrbitCampaignEngine.emptyAnswers
        for (key, value) in [
            "race_name": "Marathon", "race_date": Date.now.addingTimeInterval(200 * 86_400).apexDateKey,
            "race_goal": "finish_comfortably", "course_profile": "rolling", "course_surface": "road", "climate_familiar": "yes",
            "running_frequency": "four", "weekly_distance": "20_35", "longest_run": "10_15", "consistency": "over_six_months",
            "race_experience": "half", "marathon_experience": "never", "structured_plan": "completed_one",
            "running_style": "continuous", "available_days": "four", "long_run_day": "sunday", "previous_issue": "none",
            "previous_surgery": "no", "issue_status": "resolved", "medication": "none",
        ] { answers[key] = .string(value) }
        answers["strength_days_per_week"] = .number(2)
        return OrbitInduction(id: UUID(), userID: owner, answers: answers, currentStep: 24, completed: true, outcome: "ready",
                              outcomeReason: "", createdAt: "2026-12-01T10:00:00Z", updatedAt: "2026-12-01T10:00:00Z")
    }

    /// Changes one row, removes one and adds one, on screen and in the queue. The server keeps the first two as they were.
    private func edit<Row: Codable & Hashable & Identifiable & Sendable>(
        _ list: WritableKeyPath<DashboardData, [Row]>, _ table: String, _ field: String, _ value: Any,
        key: (String, [String])? = nil, onConflict: String? = nil,
        server: inout DashboardData, phone: inout DashboardData, queue: inout [OfflineOperation]
    ) throws where Row.ID == UUID {
        func own(_ index: Int) -> [String: Any] {
            var changes: [String: Any] = ["id": UUID().uuidString]
            if let key { changes[key.0] = key.1[index] }
            return changes
        }
        let base = try XCTUnwrap(server[keyPath: list].first)
        let changed = try copy(base, own(0)), removed = try copy(base, own(1)), added = try copy(base, own(2))
        let edited = try copy(changed, [field: value])
        XCTAssertNotEqual(edited, changed, table)
        server[keyPath: list] = [changed, removed]
        phone[keyPath: list] = [added, edited]
        queue += [
            try .upsert(edited, table: table, onConflict: onConflict), .delete(table: table, id: removed.id),
            try .upsert(added, table: table, onConflict: onConflict),
        ]
    }

    private func editEveryKind(_ server: inout DashboardData) throws -> (phone: DashboardData, queue: [OfflineOperation]) {
        var phone = server, queue: [OfflineOperation] = []
        let days = ("date", ["2026-12-02", "2026-12-03", "2026-12-04"]), ids = (0..<3).map { _ in UUID().uuidString }
        try edit(\.programs, "programs", "name", "Renamed", key: ("slug", ids), server: &server, phone: &phone, queue: &queue)
        try edit(\.programDays, "program_days", "name", "Renamed", server: &server, phone: &phone, queue: &queue)
        try edit(\.exercises, "exercises", "sets", 9, server: &server, phone: &phone, queue: &queue)
        try edit(\.supplements, "supplements", "archived", true, onConflict: "id", server: &server, phone: &phone, queue: &queue)
        try edit(\.healthMetrics, "health_metrics", "vo2max", 51, key: days, onConflict: "user_id,date",
                 server: &server, phone: &phone, queue: &queue)
        try edit(\.importedActivities, "imported_activities", "hidden_at", "2026-12-02T08:00:00Z", key: ("healthkit_workout_id", ids),
                 onConflict: "user_id,healthkit_workout_id", server: &server, phone: &phone, queue: &queue)
        let keys = ("client_idempotency_key", ids), byKey = "user_id,client_idempotency_key"
        try edit(\.orbitRoutes, "orbit_routes", "favourite", true, key: keys, onConflict: byKey, server: &server, phone: &phone, queue: &queue)
        try edit(\.orbitRuns, "orbit_runs", "check_in", ["note": "Good"], key: keys, onConflict: byKey,
                 server: &server, phone: &phone, queue: &queue)
        try edit(\.orbitShoes, "orbit_shoes", "archived", true, server: &server, phone: &phone, queue: &queue)
        try edit(\.orbitSegments, "orbit_segments", "name", "Renamed", server: &server, phone: &phone, queue: &queue)
        try edit(\.orbitPosters, "orbit_posters", "note", "Mine", server: &server, phone: &phone, queue: &queue)
        try edit(\.orbitInductions, "orbit_inductions", "completed", false, server: &server, phone: &phone, queue: &queue)
        try edit(\.orbitCampaigns, "orbit_campaigns", "status", "paused", key: keys, onConflict: byKey,
                 server: &server, phone: &phone, queue: &queue)
        try edit(\.orbitCampaignSessions, "orbit_campaign_sessions", "status", "missed", server: &server, phone: &phone, queue: &queue)
        let marks = (0..<2).map { DeloadMark(id: UUID(), userID: server.programs[0].userID, date: "2026-12-0\($0 + 2)") }
        server.deloadMarks = [marks[0]]
        phone.deloadMarks = [marks[1]]
        queue += [.delete(table: "deload_marks", id: marks[0].id), try .upsert(marks[1], table: "deload_marks", onConflict: "user_id,date")]
        return (phone, queue)
    }

    private func assertSame(_ shown: DashboardData, _ expected: DashboardData, line: UInt = #line) {
        func check<Row: Hashable>(_ list: KeyPath<DashboardData, [Row]>, _ name: String) {
            XCTAssertEqual(Set(shown[keyPath: list]), Set(expected[keyPath: list]), name, line: line)
            XCTAssertEqual(shown[keyPath: list].count, expected[keyPath: list].count, "\(name), each row once", line: line)
        }
        check(\.programs, "programmes"); check(\.programDays, "days"); check(\.exercises, "exercises")
        check(\.supplements, "supplements"); check(\.healthMetrics, "body values"); check(\.importedActivities, "recordings")
        check(\.orbitRoutes, "routes"); check(\.orbitRuns, "runs"); check(\.orbitShoes, "shoes"); check(\.orbitSegments, "segments")
        check(\.orbitPosters, "posters"); check(\.orbitInductions, "marathon answers"); check(\.orbitCampaigns, "marathon plans")
        check(\.orbitCampaignSessions, "marathon days")
        XCTAssertEqual(Set(shown.deloadMarks ?? []), Set(expected.deloadMarks ?? []), "deload marks", line: line)
    }

    func testARefreshKeepsEveryKindOfRowThatStillWaitsToBeSent() async throws {
        let phone = try await StubPhone(signInAge: 60)
        var server = try everyKind(owner: phone.owner)
        let (shown, queue) = try editEveryKind(&server)
        // The tables can be read, but take no changes yet.
        try phone.serverAnswers(server) { path, method in
            method != "GET" && path.hasPrefix("/rest/v1/") && !path.contains("/rpc/") ? .json(503, #"{"message":"busy"}"#) : nil
        }
        let (app, _) = try openApp(phone, showing: shown)
        for write in queue { try await phone.store.enqueue(write, for: phone.owner) }
        try await app.refreshDashboard(expectedUserID: phone.owner, refreshAccess: false)
        assertSame(app.data, shown)
        let saved = try await phone.store.loadDashboard(for: phone.owner)
        assertSame(try XCTUnwrap(saved), shown)
        XCTAssertGreaterThanOrEqual(app.pendingSyncCount, queue.count)
        await app.signOut()
    }

    func testARefreshThatStartedBeforeTheRowsWereSentKeepsThemToo() async throws {
        let phone = try await StubPhone(signInAge: 60)
        var server = try everyKind(owner: phone.owner)
        let (shown, queue) = try editEveryKind(&server)
        let old = String(decoding: try JSONEncoder().encode(server.deloadMarks), as: UTF8.self)
        // This copy is read before the queue goes out, and arrives after it.
        try phone.serverAnswers(server) { path, method in
            if method != "GET", path.hasPrefix("/rest/v1/"), !path.contains("/rpc/") { return .json(503, #"{"message":"busy"}"#) }
            return method == "GET" && path.hasSuffix("/deload_marks") ? .late(6, .json(200, old)) : nil
        }
        let (app, operation) = try openApp(phone, showing: shown)
        for write in queue { try await phone.store.enqueue(write, for: phone.owner) }
        let refresh = Task { try await app.refreshDashboard(expectedUserID: phone.owner, refreshAccess: false) }
        let reading = await eventually { phone.server.seen.contains { $0.hasPrefix("GET /rest/v1/deload_marks") } }
        XCTAssertTrue(reading)
        try phone.serverAnswers(server)
        // And one more change made while it is read.
        try await app.addSupplement(name: "Creatine", dose: "5 g", groupLabel: "Wake", operation: operation)
        await app.debugDrainQueue(for: phone.owner)
        let left = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertTrue(left.isEmpty)
        var expected = shown
        expected.supplements = app.data.supplements
        XCTAssertEqual(expected.supplements.count, shown.supplements.count + 1)
        try await refresh.value
        assertSame(app.data, expected)
        await app.signOut()
    }

    func testAStrengthResultWaitingToBeSentStaysOnceAfterARefresh() async throws {
        let phone = try await StubPhone(signInAge: 60)
        let account = APEXDebugFixture.dashboard(userID: phone.owner)
        func result(_ key: String) -> FitnessEvidenceRecord {
            FitnessEvidenceRecord(
                id: UUID(), userID: phone.owner, metric: .vo2Max, value: 44, unit: "ml/kg/min", source: .userEnteredExternalResult,
                protocol: nil, device: nil, measuredAt: "2026-12-01T10:00:00Z", importedAt: "2026-12-01T10:00:00Z",
                confidence: .low, metadata: [:], supersedesID: nil, clientIdempotencyKey: key)
        }
        let arrived = result("arrived"), waiting = result("waiting")
        let known = String(decoding: try JSONEncoder().encode([arrived]), as: UTF8.self)
        try phone.serverAnswers(account) { path, method in
            if path.hasSuffix("/record_user_fitness_evidence") { return .json(503, #"{"message":"busy"}"#) }
            return path.hasSuffix("/fitness_evidence") ? .json(200, known) : nil
        }
        var shown = account
        shown.fitnessEvidence = [waiting, result("arrived")]
        let (app, _) = try openApp(phone, showing: shown)
        for key in ["arrived", "waiting"] {
            try await phone.store.enqueue(.rpc("record_user_fitness_evidence", params: ["p_client_idempotency_key": key]), for: phone.owner)
        }
        try await app.refreshDashboard(expectedUserID: phone.owner, refreshAccess: false)
        XCTAssertEqual(Set((app.data.fitnessEvidence ?? []).map(\.id)), [arrived.id, waiting.id])
        await app.signOut()
    }

    func testRemovingAllOrbitDataWithoutNetworkQueuesEveryRemovalAtOnce() async throws {
        let phone = try await StubPhone(signInAge: 60)
        let account = try everyKind(owner: phone.owner)
        let (app, operation) = try openApp(phone, showing: account)
        // Sending takes a while: the first request is still on its way when the app is closed.
        try phone.serverAnswers(account) { path, method in method == "DELETE" ? .late(3, .noNetwork) : nil }
        let removal = Task { try await app.deleteAllOrbitData(operation: operation) }
        let sending = await eventually { phone.server.seen.contains { $0.hasPrefix("DELETE ") } }
        XCTAssertTrue(sending)
        let queued = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertEqual(Set(queued.map(\.table)), [
            "orbit_posters", "orbit_segments", "orbit_runs", "orbit_campaign_sessions", "orbit_campaigns", "orbit_inductions",
            "orbit_routes", "orbit_shoes",
        ])
        try await removal.value
        await app.signOut()
    }

    // MARK: Tracks

    func testARefreshDownloadsATrackOnlyForARunThatIsNewOrChanged() async throws {
        let phone = try await StubPhone(signInAge: 60)
        var account = APEXDebugFixture.dashboard(userID: phone.owner)
        let base = account.orbitRuns[0], track: [[String: Any]] = (0..<3).map { ["lat": 47.3, "lng": 8.5 + Double($0) / 1_000] }
        func run(_ day: Int, route: UUID? = nil, track: [[String: Any]]) throws -> OrbitRunRecord {
            try copy(base, ["id": UUID().uuidString, "client_idempotency_key": "run-\(day)", "local_date": "2026-12-0\(day)",
                            "updated_at": "2026-12-0\(day)T10:00:00+00:00", "samples": track, "route_id": route?.uuidString ?? NSNull()])
        }
        account.orbitRuns = [try run(4, route: UUID(), track: track), try run(3, track: track), try run(2, track: track), try run(1, track: track)]
        let (app, _) = try openApp(phone, showing: APEXDebugFixture.dashboard(userID: phone.owner))
        func refresh() async throws -> [String] {
            phone.server.forgetRequests()
            try await app.refreshDashboard(expectedUserID: phone.owner, refreshAccess: false)
            return phone.server.seen.filter { $0.hasPrefix("GET /rest/v1/orbit_runs") && ($0.contains("select=*") || $0.contains("samples")) }
        }
        try phone.serverAnswers(account)
        var downloads = try await refresh()
        XCTAssertFalse(downloads.isEmpty)
        XCTAssertEqual(app.data.orbitRuns, account.orbitRuns, "Newest first, every track whole.")

        downloads = try await refresh()
        XCTAssertEqual(downloads, [], "Nothing changed, nothing downloaded again.")
        XCTAssertEqual(app.data.orbitRuns, account.orbitRuns)

        // One run got a check-in elsewhere, one lost its route, one is new, one is gone.
        let untouched = account.orbitRuns[1], gone = account.orbitRuns[3]
        account.orbitRuns[0] = try copy(account.orbitRuns[0], ["route_id": NSNull()])
        account.orbitRuns[2] = try copy(account.orbitRuns[2], ["check_in": ["note": "Good"], "updated_at": "2026-12-05T10:00:00+00:00"])
        account.orbitRuns.removeLast()
        account.orbitRuns.insert(try run(5, track: track), at: 0)
        try phone.serverAnswers(account)
        downloads = try await refresh()
        XCTAssertEqual(app.data.orbitRuns, account.orbitRuns)
        for run in account.orbitRuns where run.id != untouched.id {
            XCTAssertTrue(downloads.contains { $0.lowercased().contains(run.id.uuidString.lowercased()) }, run.localDate)
        }
        for run in [untouched, gone] {
            XCTAssertFalse(downloads.contains { $0.lowercased().contains(run.id.uuidString.lowercased()) }, run.localDate)
        }

        // A phone whose saved copy has no track for a run gets it, though the run did not change.
        app.data.orbitRuns[1] = try copy(app.data.orbitRuns[1], ["samples": []])
        _ = try await refresh()
        XCTAssertEqual(app.data.orbitRuns, account.orbitRuns)

        // Tracks that cannot be fetched leave the saved ones on screen.
        try phone.serverAnswers(account) { path, _ in path.hasSuffix("/orbit_runs") ? .json(503, #"{"message":"busy"}"#) : nil }
        do { _ = try await refresh(); XCTFail("A refresh without its runs is not a refresh.") } catch {}
        XCTAssertEqual(app.data.orbitRuns, account.orbitRuns)
        await app.signOut()
    }

    // MARK: A marathon plan

    func testAChangedMarathonAnswerReachesTheServerAsOneChange() async throws {
        let phone = try await StubPhone(signInAge: 60)
        var account = APEXDebugFixture.dashboard(userID: phone.owner)
        account.orbitRuns = []
        let (app, operation) = try openApp(phone, showing: account)
        try phone.serverAnswers(account)
        let first = try await app.completeOrbitInduction(marathon(owner: phone.owner), operation: operation)
        let replaced = app.data.orbitCampaignSessions
        phone.server.goesDown()
        let second = try await app.completeOrbitInduction(marathon(owner: phone.owner), operation: operation)
        await app.debugDrainQueue(for: phone.owner)
        let waiting = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertEqual(waiting.filter { $0.kind == .delete }.count, replaced.count, "the old days wait with the new plan")

        phone.server.forgetRequests()
        try phone.serverAnswers(account)
        await app.debugDrainQueue(for: phone.owner)
        let still = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertTrue(still.isEmpty)
        let seen = phone.server.seen
        XCTAssertTrue(app.data.orbitCampaignSessions.allSatisfy { day in
            seen.contains { $0.hasPrefix("POST /rest/v1/orbit_campaign_sessions") && $0.contains(day.id.uuidString) }
        })
        XCTAssertTrue(replaced.allSatisfy { day in
            seen.contains { $0.hasPrefix("DELETE /rest/v1/orbit_campaign_sessions") && $0.lowercased().contains(day.id.uuidString.lowercased()) }
        })
        XCTAssertTrue(seen.contains { $0.hasPrefix("POST /rest/v1/orbit_campaigns") && $0.contains(first.id.uuidString) && $0.contains("completed") })
        XCTAssertEqual(app.data.orbitCampaigns.filter { $0.status == "active" }.map(\.id), [second.id])
        XCTAssertNil(app.alertMessage)
        await app.signOut()
    }

    func testAMarathonPlanGoesOutInOneRequestAndARefusedDayCostsOnlyItself() async throws {
        let phone = try await StubPhone(signInAge: 60)
        var account = APEXDebugFixture.dashboard(userID: phone.owner)
        account.orbitRuns = []
        let (app, operation) = try openApp(phone, showing: account)
        try phone.serverAnswers(account)
        let plan = try await app.completeOrbitInduction(marathon(owner: phone.owner), operation: operation)
        let days = app.data.orbitCampaignSessions
        XCTAssertGreaterThan(days.count, 70)
        // A pass of the queue that is already running takes the plan along in its next round.
        let sent = try await eventually { try await phone.store.pendingOperations(for: phone.owner).isEmpty }
        XCTAssertTrue(sent)
        var requests = phone.server.seen.filter { $0.hasPrefix("POST /rest/v1/orbit_campaign_sessions") }
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertTrue(days.allSatisfy { day in request.contains(day.id.uuidString) })
        XCTAssertTrue(phone.server.seen.contains { $0.hasPrefix("POST /rest/v1/orbit_campaigns") && $0.contains(plan.id.uuidString) })
        XCTAssertNil(app.alertMessage)

        // The same plan again without signal: everything waits together.
        phone.server.goesDown()
        for day in days { try await phone.store.enqueue(.upsert(day, table: "orbit_campaign_sessions", onConflict: nil), for: phone.owner) }
        await app.debugDrainQueue(for: phone.owner)
        let waiting = try await phone.store.pendingOperations(for: phone.owner)
        XCTAssertEqual(waiting.count, days.count)

        // The server refuses one day: that one is reported, all others arrive.
        let refused = days[40]
        phone.server.forgetRequests()
        try phone.serverAnswers(account)
        phone.server.refusesRowsNaming(refused.id)
        await app.debugDrainQueue(for: phone.owner)
        let still = try await phone.store.pendingOperations(for: phone.owner)
        let failed = try await phone.store.failedOperations(for: phone.owner)
        XCTAssertTrue(still.isEmpty)
        XCTAssertEqual(failed.count, 1)
        XCTAssertTrue(String(decoding: try XCTUnwrap(failed.first?.operation.payload), as: UTF8.self).contains(refused.id.uuidString))
        requests = phone.server.seen.filter { $0.hasPrefix("POST /rest/v1/orbit_campaign_sessions") }
        XCTAssertTrue(days.allSatisfy { day in requests.contains { $0.contains(day.id.uuidString) } })
        XCTAssertNotNil(app.alertMessage)
        await app.signOut()
    }

    func testDaysThatFillDifferentColumnsAreNeverSentTogether() async throws {
        let phone = try await StubPhone(signInAge: 60)
        let account = try everyKind(owner: phone.owner)
        let (app, _) = try openApp(phone, showing: account)
        try phone.serverAnswers(account)
        let open = account.orbitCampaignSessions[0]
        let done = try copy(open, ["id": UUID().uuidString, "completion_run_id": UUID().uuidString])
        let next = try copy(open, ["id": UUID().uuidString]), again = try copy(next, ["status": "missed"])
        for day in [open, done, next, again] {
            try await phone.store.enqueue(.upsert(day, table: "orbit_campaign_sessions", onConflict: nil), for: phone.owner)
        }
        await app.debugDrainQueue(for: phone.owner)
        let requests = phone.server.seen.filter { $0.hasPrefix("POST /rest/v1/orbit_campaign_sessions") }
        // One request with both would empty the finished run of the others, or name the same day twice.
        XCTAssertFalse(requests.contains { $0.contains(open.id.uuidString) && $0.contains(done.id.uuidString) })
        XCTAssertFalse(requests.contains { $0.components(separatedBy: next.id.uuidString).count > 2 })
        XCTAssertTrue(try XCTUnwrap(requests.last { $0.contains(next.id.uuidString) }).contains("missed"), "The last change arrives last.")
        await app.signOut()
    }

    // MARK: Deleting the account

    func testDeletingTheAccountRemovesItsUnfinishedRunFromThePhoneAndNobodyElses() async throws {
        let phone = try await StubPhone(signInAge: 60)
        let account = APEXDebugFixture.dashboard(userID: phone.owner)
        let recorder = OrbitLocationManager.shared, other = UUID()
        func interruptedRun(of owner: UUID) {
            recorder.prepare(ownerID: owner, mission: "easy", routeID: nil)
            recorder.startedAt = Date(timeIntervalSince1970: 1_788_225_200)
            recorder.samples = [OrbitLocationSample(latitude: 47.3769, longitude: 8.5417, altitude: 408, horizontalAccuracy: 4,
                                                    timestamp: Date(timeIntervalSince1970: 1_788_225_205))]
            recorder.state = .paused
        }
        func kept(for owner: UUID) -> Bool {
            recorder.releaseForAccountBoundary()
            recorder.restoreDraft(for: owner)
            return recorder.hasRecoverableRun(for: owner)
        }
        interruptedRun(of: other)
        recorder.releaseForAccountBoundary()
        interruptedRun(of: phone.owner)
        let (app, operation) = try openApp(phone, showing: account)
        try phone.serverAnswers(account) { path, _ in path.hasSuffix("/my_account_file_batch") ? .json(200, "[]") : nil }
        try await app.deleteMyAccount(operation: operation)
        XCTAssertEqual(app.route, .welcome)
        XCTAssertFalse(kept(for: phone.owner))
        XCTAssertTrue(kept(for: other))
        recorder.cancel()
        XCTAssertFalse(kept(for: other))
    }
}
