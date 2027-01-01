import Foundation
import Supabase

enum SyncFailureDisposition: Equatable, Sendable {
    case transient
    case authenticationRequired
    case permanent
}

enum PersistedSyncFailureCategory: Equatable, Sendable {
    case authentication
    case duplicate
    case missingDependency
    case invalidValue
    case permission
    case rejected
}

enum SyncFailurePolicy {
    private static func serviceUnavailable(_ code: String) -> Bool {
        code.hasPrefix("08") || code.hasPrefix("53") || code.hasPrefix("PGRST00")
            || ["57P01", "57P02", "57P03"].contains(code)
    }

    static func canRetryIndependently(_ error: Error) -> Bool {
        guard let code = (error as? PostgrestError)?.code?.uppercased(), !code.isEmpty else { return false }
        return !serviceUnavailable(code)
    }

    // Existing servers report a version conflict through PostgreSQL's generic raise code.
    static let relatedEdit = "The related edit was refused. Retry both changes together."
    static let presetConflict = "Preset changed on another device"
    static let presetConflictHelp = "This meal preset changed on another device. Refresh before editing it again."

    static func classify(
        statusCode: Int?,
        databaseCode: String?,
        databaseMessage: String? = nil,
        isNetworkFailure: Bool,
        signInIsFresh: Bool = false
    ) -> SyncFailureDisposition {
        if isNetworkFailure { return .transient }
        if let code = databaseCode?.uppercased(), ["42703", "PGRST204"].contains(code),
           databaseMessage?.localizedCaseInsensitiveContains("verified_avatar") == true {
            // An app update may arrive before the new score column reaches the API schema cache.
            return .transient
        }

        if let statusCode {
            if statusCode == 401 { return .authenticationRequired }
            if statusCode == 408 || statusCode == 425 || statusCode == 429 || statusCode >= 500 {
                return .transient
            }
            if (400..<500).contains(statusCode) { return .permanent }
        }

        // The SDK decodes message-only JSON into PostgrestError without its HTTP status.
        if databaseCode == nil, let message = databaseMessage?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           ["payload too large", "request entity too large", "content too large",
            "request body too large", "request size limit exceeded"].contains(where: message.contains) {
            return .permanent
        }
        if let databaseCode = databaseCode?.uppercased() {
            if ["PGRST301", "PGRST302", "PGRST303"].contains(databaseCode) {
                return .authenticationRequired
            }
            /* PostgREST returns SQLSTATE 42501 both when a real authenticated
               account lacks permission and when an expired session falls back
               to the anonymous role. The latter is exposed as HTTP 401, but
               supabase-swift decodes PostgrestError without retaining the HTTP
               status. Its RLS-specific body is the remaining distinction. */
            if databaseCode == "42501",
               databaseMessage?.localizedCaseInsensitiveContains("row-level security") == true {
                // A sign-in refreshed a moment ago rules the expired session out: the write itself is refused.
                return signInIsFresh ? .permanent : .authenticationRequired
            }
            if serviceUnavailable(databaseCode) { return .transient }
            if databaseCode == "P0001", databaseMessage == presetConflict { return .permanent }
            if databaseCode == "PT409" || databaseCode.hasPrefix("22")
                || databaseCode.hasPrefix("23")
                || databaseCode.hasPrefix("42")
                || databaseCode.hasPrefix("PGRST") {
                return .permanent
            }
        }

        // Unknown failures remain retryable so a write is never discarded
        // unless the server has identified it as permanently invalid.
        return .transient
    }

    /// The reading of a failure that came back right after the sign-in was refreshed.
    static func classifyUnderFreshSignIn(_ error: Error) -> SyncFailureDisposition {
        guard let postgrest = error as? PostgrestError else { return classify(error) }
        return classify(
            statusCode: nil,
            databaseCode: postgrest.code,
            databaseMessage: postgrest.message,
            isNetworkFailure: false,
            signInIsFresh: true
        )
    }

    static func classify(_ error: Error) -> SyncFailureDisposition {
        if error is URLError { return .transient }
        // A payload size refusal is specific to the one write. Gateway failures and rate limits pause the pass.
        if let http = error as? HTTPError, http.response.statusCode == 413 { return .permanent }
        if let postgrest = error as? PostgrestError {
            return classify(
                statusCode: nil,
                databaseCode: postgrest.code,
                databaseMessage: postgrest.message,
                isNetworkFailure: false
            )
        }
        if let serviceError = error as? APEXServiceError {
            switch serviceError {
            case .invalidOfflineOperation, .incompleteFood, .staleMeal, .configurationMissing:
                return .permanent
            }
        }

        let message = error.localizedDescription.lowercased()
        let authenticationTerms = [
            "status code 401", "http 401", "jwt expired", "invalid jwt",
            "jwt issued at future", "token has expired", "authentication required"
        ]
        if authenticationTerms.contains(where: message.contains) { return .authenticationRequired }

        let networkTerms = [
            "network connection", "not connected to the internet", "timed out",
            "could not connect", "connection lost", "offline", "dns"
        ]
        if networkTerms.contains(where: message.contains) { return .transient }

        let permanentTerms = [
            "row-level security", "permission denied", "invalid input syntax",
            "violates check constraint", "duplicate key", "foreign key constraint",
            "status code 400", "status code 403", "status code 404",
            "http 400", "http 403", "http 404"
        ]
        if permanentTerms.contains(where: message.contains) { return .permanent }
        return .transient
    }
}

enum OfflineOperationKind: String, Codable, Sendable {
    case upsert
    case delete
    case rpc
}

struct OfflineOperation: Codable, Identifiable, Sendable {
    let id: UUID
    let kind: OfflineOperationKind
    let table: String
    let payload: Data?
    let recordID: UUID?
    let onConflict: String?
    let rpcFunction: String?
    let createdAt: Date
    // ISO dates persist only seconds. A monotonic tie-breaker keeps back-to-back writes in order.
    var creationOrder: UInt64? = DispatchTime.now().uptimeNanoseconds
    /// Added only where the server has no such row. For values the app made up (the planned sets of a
    /// receipt that looks empty): the real set may be on the server and unknown to this phone.
    var insertOnly: Bool? = nil
    // Deletes and unlinks no longer carry the foreign key of their parent in the request.
    // Key by queued write ID so a rejected edit cannot cancel a later edit to the same row.
    var parentKeys: [UUID: String]? = nil
    // Local relationship metadata only. The DELETE request still sends just the row ID.
    var deleteLinks: [String: UUID]? = nil
    // False for silent background writes (Health imports, snapshots, shadow telemetry).
    // Nil decodes as true so persisted queues from older builds still alert on user refusals.
    var surfacePermanentFailure: Bool? = nil
    /// What the save changed in a row all devices share. Nil, as in a queue from build 485 or older: the whole row.
    var changes: RowChanges? = nil

    var surfacesPermanentFailure: Bool { surfacePermanentFailure ?? true }

    static func upsert<T: Encodable & Sendable>(
        _ value: T,
        table: String,
        onConflict: String?,
        id: UUID = UUID(),
        surfacePermanentFailure: Bool = true
    ) throws -> OfflineOperation {
        let payload = table == "profile" ? try encoded(RemoteProfilePayload(value)) : try encoded(value)
        return OfflineOperation(
            id: id,
            kind: .upsert,
            table: table,
            payload: payload,
            recordID: nil,
            onConflict: onConflict,
            rpcFunction: nil,
            createdAt: .now,
            surfacePermanentFailure: surfacePermanentFailure ? nil : false
        )
    }

    static func encoded(_ value: some Encodable) throws -> Data { try JSONEncoder.apex.encode(value) }

    static func delete(
        table: String,
        id: UUID,
        links: [String: UUID]? = nil,
        surfacePermanentFailure: Bool = true
    ) -> OfflineOperation {
        OfflineOperation(
            id: UUID(),
            kind: .delete,
            table: table,
            payload: nil,
            recordID: id,
            onConflict: nil,
            rpcFunction: nil,
            createdAt: .now,
            deleteLinks: links,
            surfacePermanentFailure: surfacePermanentFailure ? nil : false
        )
    }

    static func rpc<T: Encodable & Sendable>(
        _ function: String,
        params: T,
        surfacePermanentFailure: Bool = true
    ) throws -> OfflineOperation {
        OfflineOperation(
            id: UUID(),
            kind: .rpc,
            table: "",
            payload: try JSONEncoder.apex.encode(params),
            recordID: nil,
            onConflict: nil,
            rpcFunction: function,
            createdAt: .now,
            surfacePermanentFailure: surfacePermanentFailure ? nil : false
        )
    }
}

struct FailedOfflineOperation: Codable, Identifiable, Sendable, LocalizedError {
    var errorDescription: String? { reason }
    let id: UUID
    var operation: OfflineOperation
    let reason: String
    let failedAt: Date
    var superseded: Bool? = nil

    // A refused bundle is one decision, whether opened on the edit or on a dependent removal.
    static func relatedIDs(to id: UUID, in failures: [Self]) -> Set<UUID> {
        let byID = Dictionary(uniqueKeysWithValues: failures.map { ($0.id, $0) })
        guard let target = byID[id] else { return [] }
        // A superseded row stands alone: discarding it must not drop retryable removals,
        // and retrying it must stay blocked without blocking those removals.
        if target.superseded == true { return [id] }
        let scopes = Dictionary(uniqueKeysWithValues: failures.map { ($0.id, ReplayScope($0.operation)) })
        let concreteWritesByID = Dictionary(uniqueKeysWithValues: failures.map {
            ($0.id, (scopes[$0.id]?.writes ?? []).filter { !$0.hasSuffix(":*") })
        })
        let missingParentsByID = Dictionary(uniqueKeysWithValues: failures.map { failure -> (UUID, Set<String>) in
            guard SyncFailurePolicy.category(persistedReason: failure.reason) == .missingDependency,
                  let scope = scopes[failure.id] else { return (failure.id, []) }
            return (failure.id, scope.missingParentKeys(for: failure.reason))
        })
        var ids: Set<UUID> = [id]
        var previousCount = 0
        while ids.count != previousCount {
            previousCount = ids.count
            for failure in failures {
                if failure.reason == SyncFailurePolicy.relatedEdit, let keys = failure.operation.parentKeys {
                    let group = Set(keys.keys).union([failure.id])
                    if !group.isDisjoint(with: ids) { ids.formUnion(group) }
                } else if let missingParents = missingParentsByID[failure.id], !missingParents.isEmpty {
                    let matchingParents = failures.filter {
                        $0.id != failure.id && $0.superseded != true && $0.operation.kind != .delete
                            && !missingParents.isDisjoint(with: concreteWritesByID[$0.id] ?? [])
                    }.map(\.id)
                    if !matchingParents.isEmpty {
                        let group = Set(matchingParents).union([failure.id])
                        if !group.isDisjoint(with: ids) { ids.formUnion(group) }
                    }
                }
            }
        }
        return ids.filter { byID[$0] != nil && byID[$0]?.superseded != true }
    }

    init(operation: OfflineOperation, reason: String, failedAt: Date = .now) {
        id = operation.id
        self.operation = operation
        self.reason = reason
        self.failedAt = failedAt
    }
}

struct OfflineQueueDrainReport: Equatable, Sendable {
    let succeeded: Int
    let quarantined: Int
    let paused: Bool
    var resumeAfterID: UUID? = nil
}

struct OfflineFailureReconciliationReport: Equatable, Sendable {
    let resolved: Int
    let requeued: Int
    let remaining: Int
    let requeuedOperationIDs: Set<UUID>

    init(
        resolved: Int,
        requeued: Int,
        remaining: Int,
        requeuedOperationIDs: Set<UUID> = []
    ) {
        self.resolved = resolved
        self.requeued = requeued
        self.remaining = remaining
        self.requeuedOperationIDs = requeuedOperationIDs
    }
}

enum OfflineFailureReplayRefreshPlan: Equatable, Sendable {
    case useRemote
    case preserveCached
    case reloadRemote

    static func make(
        requeuedOperationIDs: Set<UUID>,
        pendingOperationIDs: Set<UUID>?,
        failedOperationIDs: Set<UUID>?,
        hasCachedDashboard: Bool
    ) -> Self {
        guard requeuedOperationIDs.isEmpty == false else { return .useRemote }
        if let pendingOperationIDs,
           let failedOperationIDs,
           pendingOperationIDs.isEmpty,
           requeuedOperationIDs.isDisjoint(with: failedOperationIDs) {
            return .reloadRemote
        }
        return hasCachedDashboard ? .preserveCached : .useRemote
    }
}

private enum OfflineFailureReconciliationDisposition {
    case resolved
    case retry(OfflineOperation)
    case attention
}

private struct FailedWorkoutLogReference: Decodable {
    let id: UUID
    let sessionID: UUID

    enum CodingKeys: String, CodingKey {
        case id
        case sessionID = "session_id"
    }
}

extension MealPresetRPCPayload {
    // A response can be lost after the server commits the RPC. A version alone cannot prove success.
    func matches(_ preset: MealPreset, items: [MealPresetItem], owner: UUID) -> Bool {
        guard preset.userID == owner, preset.id == pPreset.id, preset.version > 0,
              preset.version - 1 == pExpectedVersion,
              preset.name == String(String.UnicodeScalarView(pPreset.name.unicodeScalars.prefix(120))),
              preset.mealSlot == MealBlocks.storageSlot(pPreset.mealSlot),
              preset.sourcePlannedMealID == pPreset.sourcePlannedMealID, preset.archived == pPreset.archived,
              !pItems.isEmpty, items.count == pItems.count else { return false }
        let requested = pItems.map { item in
            MealPresetItem(
                id: item.id, presetID: pPreset.id, userID: owner, foodID: item.foodID, sortOrder: item.sortOrder,
                quantity: item.quantity, unit: item.unit, optional: item.optional, locked: item.locked,
                adjustable: item.adjustable, minimumAmount: item.minimumAmount, maximumAmount: item.maximumAmount,
                stepAmount: item.stepAmount, adjustmentRole: item.adjustmentRole
            )
        }
        return Set(items) == Set(requested)
    }
}

private enum OfflineFailureReconciler {
    static func disposition(
        for failure: FailedOfflineOperation,
        dashboard: DashboardData
    ) -> OfflineFailureReconciliationDisposition {
        let operation = failure.operation
        let category = SyncFailurePolicy.category(persistedReason: failure.reason)

        if operation.rpcFunction == "save_meal_preset", let owner = dashboard.profile?.userID,
           let payload = operation.payload, let request = try? JSONDecoder().decode(MealPresetRPCPayload.self, from: payload),
           let preset = dashboard.mealPresets.first(where: { $0.id == request.pPreset.id && $0.userID == owner }),
           request.matches(preset, items: dashboard.mealPresetItems.filter { $0.presetID == preset.id }, owner: owner) {
            return .resolved
        }

        if operation.rpcFunction == "log_structured_meal",
           let payloadData = operation.payload,
           let payload = try? JSONDecoder().decode(StructuredMealRPCPayload.self, from: payloadData) {
            if category == .invalidValue {
                let normalized = MealLogKind.normalized(payload.pMeal.loggedAs)
                if normalized != payload.pMeal.loggedAs
                    || MealBlocks.storageSlot(payload.pMeal.mealSlot) != payload.pMeal.mealSlot {
                    let meal = payload.pMeal
                    let repaired = StructuredMealRPCPayload(
                        pMeal: StructuredMealRequest(
                            id: meal.id,
                            localDate: meal.localDate,
                            mealSlot: meal.mealSlot,
                            displayName: meal.displayName,
                            sourcePresetID: meal.sourcePresetID,
                            sourcePlannedMealID: meal.sourcePlannedMealID,
                            loggedAt: meal.loggedAt,
                            clientIdempotencyKey: meal.clientIdempotencyKey,
                            loggedAs: normalized,
                            replaceMealID: meal.replaceMealID
                        ),
                        pEntries: payload.pEntries
                    )
                    if let encoded = try? JSONEncoder().encode(repaired) {
                        return .retry(operation.replacingPayload(encoded))
                    }
                }
            }
            return .attention
        }

        if operation.kind == .upsert,
           operation.table == "logged_meals",
           category == .permission,
           let payloadData = operation.payload,
           let failedMeal = try? JSONDecoder().decode(LoggedMeal.self, from: payloadData),
           dashboard.loggedMeals.contains(failedMeal) {
            // The authoritative row already has every value this operation
            // attempted to write, so its failed legacy mutation has no
            // remaining effect to preserve.
            return .resolved
        }

        if operation.kind == .upsert,
           operation.table == "health_metrics",
           category == .duplicate,
           let payloadData = operation.payload,
           let failedMetric = try? JSONDecoder().decode(HealthMetric.self, from: payloadData),
           dashboard.healthMetrics.contains(failedMetric) {
            return .resolved
        }

        if operation.kind == .upsert,
           operation.table == "supplement_logs",
           category == .duplicate,
           let payloadData = operation.payload,
           let failedLog = try? JSONDecoder().decode(SupplementLog.self, from: payloadData),
           // The server returns `checked_at` in its own format, so the row is matched on what it records.
           dashboard.supplementLogs.contains(where: {
               $0.id == failedLog.id && $0.userID == failedLog.userID
                   && $0.date == failedLog.date && $0.supplementID == failedLog.supplementID
           }) {
            return .resolved
        }

        if operation.kind == .upsert,
           operation.table == "workout_logs",
           category == .missingDependency,
           failure.reason.lowercased().contains("workout_logs_session_id_fkey"),
           let payloadData = operation.payload,
           let failedLog = try? JSONDecoder().decode(FailedWorkoutLogReference.self, from: payloadData) {
            if let exactLog = try? JSONDecoder().decode(WorkoutLog.self, from: payloadData),
               dashboard.workoutLogs.contains(exactLog) {
                return .resolved
            }
            if dashboard.workoutSessions.contains(where: { $0.id == failedLog.sessionID }) {
                return .retry(operation)
            }
            return .attention
        }

        return .attention
    }
}

private extension OfflineOperation {
    func replacingPayload(_ payload: Data) -> OfflineOperation {
        OfflineOperation(
            id: id,
            kind: kind,
            table: table,
            payload: payload,
            recordID: recordID,
            onConflict: onConflict,
            rpcFunction: rpcFunction,
            createdAt: createdAt,
            creationOrder: creationOrder,
            insertOnly: insertOnly,
            parentKeys: parentKeys, deleteLinks: deleteLinks, changes: changes
        )
    }

    func precedes(_ other: OfflineOperation) -> Bool {
        if createdAt != other.createdAt { return createdAt < other.createdAt }
        return (creationOrder ?? 0) < (other.creationOrder ?? 0)
    }
}

/// Main-actor callers coalesce refreshes while retaining one ordered writer
/// per account. A new request schedules one more pass, never a polling loop.
struct OfflineQueueDrainGate {
    private var active: Set<UUID> = []
    private(set) var requested: Set<UUID> = []
    var resumeAfterID: [UUID: UUID] = [:]
    private var waiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    func isActive(for ownerID: UUID) -> Bool { active.contains(ownerID) }

    mutating func begin(for ownerID: UUID) -> Bool {
        guard active.insert(ownerID).inserted else {
            requested.insert(ownerID)
            return false
        }
        return true
    }

    mutating func waitForDrain(for ownerID: UUID, _ waiter: CheckedContinuation<Void, Never>) {
        waiters[ownerID, default: []].append(waiter)
    }

    mutating func nextPass(for ownerID: UUID) -> Bool {
        if requested.remove(ownerID) != nil { return true }
        active.remove(ownerID)
        waiters.removeValue(forKey: ownerID)?.forEach { $0.resume() }
        return false
    }
}

/// The queue is already account-scoped. Match both the row id (including deletes) and the
/// server's unique key, since two offline edits of the same day can have different ids.
private struct ReplayScope {
    var writes: Set<String> = []
    var parents: Set<String> = []
    var parentsByColumn: [String: Set<String>] = [:]

    init(_ operation: OfflineOperation) {
        let body = operation.payload.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if let keys = operation.parentKeys { parents = Set(keys.values) }
        if operation.kind == .delete && operation.parentKeys == nil && operation.deleteLinks == nil {
            // Older queues have only a child ID. Wait conservatively if a possible parent is blocked.
            switch operation.table {
            case "workout_logs": parents.insert("workout_sessions:*")
            case "exercises": parents.formUnion(["program_days:*", "programs:*"])
            default: break
            }
        }
        var table = operation.table
        var row = body
        if let links = operation.deleteLinks {
            for (column, value) in links { row[column] = value.uuidString }
        }
        switch operation.rpcFunction {
        case "log_structured_meal":
            table = "logged_meals"
            row = body["p_meal"] as? [String: Any] ?? [:]
            if let id = row["replace_meal_id"] as? String { writes.insert("logged_meals:\(id.lowercased())") }
            if let id = row["source_planned_meal_id"] as? String, let date = row["local_date"] as? String {
                writes.insert("meal_logs:\(date):\(id.lowercased())")
            }
        case "delete_structured_meal_checked", "delete_structured_meal":
            table = "logged_meals"
            row["id"] = body["p_meal_id"]
        case "save_meal_preset":
            table = "meal_presets"
            row = body["p_preset"] as? [String: Any] ?? [:]
        case "delete_meal_preset":
            table = "meal_presets"
            row["id"] = body["p_preset_id"]
        case let function?:
            let key = (body["p_client_idempotency_key"] ?? body["p_observed_on"]) as? String
            writes.insert("\(function):\(key ?? "*")")
            return
        case nil: break
        }
        if let id = operation.recordID?.uuidString ?? row["id"] as? String {
            writes.insert("\(table):\(id.lowercased())")
        }
        let conflict = operation.onConflict ?? (table == "daily_logs" || table == "rpg_snapshots" ? "user_id,date" : "")
        if !conflict.isEmpty {
            let columns = conflict.split(separator: ",").filter { $0 != "user_id" }
            let values = columns.compactMap { row[String($0)] as? String }
            if values.count == columns.count {
                writes.insert("\(table):" + values.joined(separator: ":").lowercased())
            }
        }
        if writes.isEmpty { writes.insert("\(table):*") }
        if table == "workout_sessions", let payload = operation.payload,
           let session = try? JSONDecoder().decode(WorkoutSession.self, from: payload) {
            for suffix in ["", ":focus-t25"] {
                let id = WorkoutReceipt.generatedActivityID(for: session, suffix: suffix)
                writes.insert("activity_logs:\(id.uuidString.lowercased())")
            }
        }
        if table == "settings", let addons = row["addons"] as? [String: Any] {
            let plan = addons["training_induction"] as? [String: Any]
            for key in ["main_day_ids", "transition_day_ids"] {
                for id in plan?[key] as? [String] ?? [] { parents.insert("program_days:\(id.lowercased())") }
            }
        }
        // A food typed in offline has to be on the server before the meal or preset that uses it.
        for item in (body["p_entries"] ?? body["p_items"]) as? [[String: Any]] ?? [] {
            guard let id = item["food_id"] as? String else { continue }
            parents.insert("foods:\(id.lowercased())")
            parentsByColumn["food_id", default: []].insert("foods:\(id.lowercased())")
        }
        for (column, parent) in [
            ("program_id", "programs"), ("program_day_id", "program_days"), ("exercise_id", "exercises"),
            ("session_id", "workout_sessions"), ("apex_workout_session_id", "workout_sessions"),
            ("source_preset_id", "meal_presets"), ("supplement_id", "supplements"),
            ("source_planned_meal_id", "meals"), ("preset_id", "meal_presets"), ("food_id", "foods"),
            ("meal_id", table == "logged_food_entries" ? "logged_meals" : "meals"),
            ("reference_photo_id", "progress_photos"),
            ("induction_id", "orbit_inductions"), ("campaign_id", "orbit_campaigns"),
            ("route_id", "orbit_routes"), ("campaign_session_id", "orbit_campaign_sessions"),
            ("shoe_id", "orbit_shoes"), ("completion_run_id", "orbit_runs"), ("run_id", "orbit_runs")
        ] {
            if let id = row[column] as? String {
                let key = "\(parent):\(id.lowercased())"
                parents.insert(key)
                parentsByColumn[column, default: []].insert(key)
            }
        }
    }

    /// Resolve only the parent key(s) named by a foreign-key error message, so unrelated
    /// failed parents referenced by other columns on the same child row stay separate.
    func missingParentKeys(for reason: String) -> Set<String> {
        let lower = reason.lowercased()
        let tokens = lower.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)
        let columnsByLength = parentsByColumn.keys.sorted { $0.count > $1.count }
        for token in tokens {
            // Orbit names its composite owner constraints by relationship, not by column.
            let orbitColumn: String? = switch token {
            case "orbit_session_completion_run_fk", "orbit_session_run_owner_fk": "completion_run_id"
            case "orbit_run_session_owner_fk": "campaign_session_id"
            case "orbit_run_route_owner_fk", "orbit_segment_route_owner_fk": "route_id"
            case "orbit_run_shoe_owner_fk": "shoe_id"
            case "orbit_session_campaign_owner_fk": "campaign_id"
            case "orbit_campaign_induction_owner_fk": "induction_id"
            case "orbit_poster_run_owner_fk": "run_id"
            default: nil
            }
            if let orbitColumn { return parentsByColumn[orbitColumn] ?? [] }
            guard token.hasSuffix("_fkey") else { continue }
            let base = String(token.dropLast(5))
            if let column = columnsByLength.first(where: { base == $0 || base.hasSuffix("_\($0)") }) {
                return parentsByColumn[column] ?? []
            }
            // Constraint named a column we do not carry in this payload: do not guess another parent.
            return []
        }
        for column in columnsByLength where lower.contains("key (\(column))=") {
            return parentsByColumn[column] ?? []
        }
        if let range = lower.range(of: "is not present in table \"") {
            let rest = lower[range.upperBound...]
            if let end = rest.firstIndex(of: "\"") {
                let parentTable = String(rest[..<end])
                return parents.filter { $0.hasPrefix("\(parentTable):") }
            }
        }
        let concrete = parents.filter { !$0.hasSuffix(":*") }
        return concrete.count == 1 ? concrete : []
    }

    static func overlaps(_ keys: Set<String>, _ blocked: Set<String>) -> Bool {
        keys.contains { key in
            let table = key.prefix { $0 != ":" }
            if key.hasSuffix(":*") { return blocked.contains { $0.hasPrefix("\(table):") } }
            return blocked.contains(key) || blocked.contains("\(table):*")
        }
    }
}

private struct WaitingRows {
    var writes: Set<String> = []
    var parents: Set<String> = []
    var parentsByColumn: [String: Set<String>] = [:]

    mutating func hold(_ operation: OfflineOperation) {
        let scope = ReplayScope(operation)
        writes.formUnion(scope.writes)
        parents.formUnion(scope.parents)
    }

    func blocks(_ operation: OfflineOperation) -> Bool {
        guard !writes.isEmpty else { return false }
        let scope = ReplayScope(operation)
        return ReplayScope.overlaps(scope.writes.union(scope.parents), writes)
            || (operation.kind == .delete && ReplayScope.overlaps(scope.writes, parents))
    }
}

enum OfflineQueueDrainer {
    // A pair of stuck writes must not end every pass before an independent save gets a turn.
    // Move the entire earlier prefix and its dependents together, leaving disk order unchanged.
    private static func replayOrder(_ operations: [OfflineOperation], after id: UUID?) -> [OfflineOperation] {
        guard let id, let index = operations.firstIndex(where: { $0.id == id }) else { return operations }
        var earlier = WaitingRows()
        var deferred: [OfflineOperation] = [], ready: [OfflineOperation] = []
        for (offset, operation) in operations.enumerated() {
            if offset <= index || earlier.blocks(operation) {
                earlier.hold(operation)
                deferred.append(operation)
            } else {
                ready.append(operation)
            }
        }
        return ready + deferred
    }

    /// A marathon plan is one row per day. Neighbouring days travel in one request when they fill the same
    /// columns: a request names one set of columns, and would empty those that only some of its days leave out.
    private static func marathonDays(
        from operations: ArraySlice<OfflineOperation>, blocked: WaitingRows
    ) -> [OfflineOperation] {
        var days: [OfflineOperation] = [], ids: Set<String> = [], columns: Set<String> = []
        for operation in operations {
            guard operation.kind == .upsert, operation.table == "orbit_campaign_sessions", operation.onConflict == nil,
                  operation.insertOnly != true, !blocked.blocks(operation), let payload = operation.payload,
                  let row = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  let id = row["id"] as? String, days.isEmpty || Set(row.keys) == columns,
                  ids.insert(id.lowercased()).inserted else { break }
            columns = Set(row.keys)
            days.append(operation)
        }
        return days
    }

    static func drain(
        _ operations: [OfflineOperation],
        resumeAfterID: UUID? = nil,
        replayTogether: (@Sendable ([OfflineOperation]) async throws -> Void)? = nil,
        replay: @Sendable (OfflineOperation) async throws -> Void,
        remove: @Sendable (OfflineOperation) async throws -> Void,
        quarantine: @Sendable (OfflineOperation, String) async throws -> Void,
        refreshAuthentication: @Sendable () async throws -> Void,
        classify: @Sendable (Error) -> SyncFailureDisposition,
        classifyUnderFreshSignIn: (@Sendable (Error) -> SyncFailureDisposition)? = nil
    ) async -> OfflineQueueDrainReport {
        var succeeded = 0
        var quarantined = 0
        var rejectedDependents: Set<UUID> = []
        var blocked = WaitingRows()
        var previousTransientCode: String?
        func paused() -> OfflineQueueDrainReport {
            OfflineQueueDrainReport(succeeded: succeeded, quarantined: quarantined, paused: true)
        }

        let ordered = replayOrder(operations, after: resumeAfterID)
        var accepted: Set<UUID> = [], oneByOne: Set<UUID> = []
        for (index, operation) in ordered.enumerated() {
            if rejectedDependents.contains(operation.id) { continue }
            if blocked.blocks(operation) {
                blocked.hold(operation)
                continue
            }
            if let replayTogether, !accepted.contains(operation.id), !oneByOne.contains(operation.id) {
                let days = marathonDays(from: ordered[index...], blocked: blocked)
                if days.count > 1 {
                    do {
                        try await replayTogether(days)
                        accepted.formUnion(days.map(\.id))
                    } catch {
                        if classify(error) == .transient, !SyncFailurePolicy.canRetryIndependently(error) { return paused() }
                        // One by one, so a refusal costs only the day it is about.
                        oneByOne.formUnion(days.map(\.id))
                    }
                }
            }
            var refreshed = false
            while true {
                do {
                    if !accepted.contains(operation.id) { try await replay(operation) }
                } catch {
                    let disposition = refreshed ? (classifyUnderFreshSignIn?(error) ?? classify(error)) : classify(error)
                    switch disposition {
                    case .authenticationRequired:
                        guard !refreshed else { return paused() }
                        do { try await refreshAuthentication() } catch { return paused() }
                        refreshed = true
                        continue
                    case .permanent:
                        // Preserve grouped removals for retry before taking the refused edit off disk.
                        if operation.kind == .upsert, ["workout_sessions", "programs", "program_days"].contains(operation.table) {
                            for child in operations where child.parentKeys?[operation.id] != nil && rejectedDependents.insert(child.id).inserted {
                                do { try await quarantine(child, SyncFailurePolicy.relatedEdit) }
                                catch { return paused() }
                                quarantined += 1
                            }
                        }
                        do { try await quarantine(operation, error.localizedDescription) } catch { return paused() }
                        previousTransientCode = nil
                        quarantined += 1
                    case .transient:
                        guard SyncFailurePolicy.canRetryIndependently(error) else { return paused() }
                        // A second independent failure with the same code suggests a wider outage.
                        let code = (error as? PostgrestError)?.code?.uppercased()
                        if code == previousTransientCode {
                            var report = paused()
                            report.resumeAfterID = operation.id
                            return report
                        }
                        previousTransientCode = code
                        blocked.hold(operation)
                    }
                    break
                }
                do { try await remove(operation) } catch { return paused() }
                previousTransientCode = nil
                succeeded += 1
                break
            }
        }
        return OfflineQueueDrainReport(succeeded: succeeded, quarantined: quarantined, paused: !blocked.writes.isEmpty)
    }
}

extension SyncFailurePolicy {
    static func classify(persistedReason: String) -> SyncFailureDisposition {
        classify(
            NSError(
                domain: "APEXPersistedSyncFailure",
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: persistedReason]
            )
        )
    }

    static func category(persistedReason: String) -> PersistedSyncFailureCategory {
        if classify(persistedReason: persistedReason) == .authenticationRequired {
            return .authentication
        }
        let reason = persistedReason.lowercased()
        if reason.contains("duplicate key") { return .duplicate }
        if reason.contains("foreign key") || reason.contains("_fkey") {
            return .missingDependency
        }
        if reason.contains("check constraint") || reason.contains("invalid input value for enum") { return .invalidValue }
        if reason.contains("permission denied") { return .permission }
        return .rejected
    }
}

actor OfflineStore {
    static let shared = OfflineStore()

    private let fileManager = FileManager.default
    private let rootURL: URL
    private let memoryOnly: Bool
    /// Writes the server accepted while a dashboard was being read, by read: that copy can lack them.
    private var acceptedDuringRead: [UUID: [OfflineOperation]] = [:]

    init(rootURL: URL? = nil, memoryOnly: Bool = false) {
        self.memoryOnly = memoryOnly
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.rootURL = base.appendingPathComponent("APEXNative", isDirectory: true)
        }
    }

    func loadDashboard(for userID: UUID) throws -> DashboardData? {
        if memoryOnly { return nil }
        let url = dashboardURL(for: userID)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder.apex.decode(DashboardData.self, from: Data(contentsOf: url))
    }

    func saveDashboard(_ dashboard: DashboardData, for userID: UUID) throws {
        if memoryOnly { return }
        try prepareDirectory(for: userID)
        let url = dashboardURL(for: userID)
        var migratedDashboard = dashboard
        RestingEnergyPolicy.migrateLegacyProfileValue(in: &migratedDashboard, ownerID: userID)
        try JSONEncoder.apex.encode(migratedDashboard).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func loadAccountAccess(for userID: UUID) throws -> CachedAccountAccess? {
        if memoryOnly { return nil }
        let url = accountAccessURL(for: userID)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let cached = try JSONDecoder.apex.decode(
            CachedAccountAccess.self,
            from: Data(contentsOf: url)
        )
        guard cached.envelope.userID == userID else { return nil }
        return cached
    }

    func saveAccountAccess(
        _ envelope: AccountAccessEnvelope,
        for userID: UUID,
        savedAt: Date = Date(),
        systemUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) throws {
        guard envelope.userID == userID else { throw APEXServiceError.configurationMissing }
        if memoryOnly { return }
        try prepareDirectory(for: userID)
        let cached = CachedAccountAccess(
            envelope: envelope,
            savedAt: savedAt,
            savedSystemUptime: systemUptime
        )
        try JSONEncoder.apex.encode(cached).write(
            to: accountAccessURL(for: userID),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    func enqueue(_ operation: OfflineOperation, for userID: UUID) throws {
        var operations = try pendingOperations(for: userID)
        operations.append(operation)
        try saveOperations(operations, for: userID)
    }

    func enqueueAvatarPublication(_ publication: AvatarScorePublication, for ownerID: UUID) throws {
        guard publication.row.userID == ownerID else { throw APEXServiceError.invalidOfflineOperation }
        let operation = try OfflineOperation.upsert(
            publication, table: "rpg_snapshots", onConflict: nil, surfacePermanentFailure: false
        )
        var pending = try pendingOperations(for: ownerID)
        pending.removeAll { item in
            guard item.kind == .upsert, item.table == operation.table, let payload = item.payload,
                  let previous = try? JSONDecoder.apex.decode(RPGSnapshot.self, from: payload) else { return false }
            return previous.userID == ownerID && previous.date == publication.row.date
        }
        pending.append(operation)
        try saveOperations(pending, for: ownerID)
    }

    func enqueueLatestFitnessBrainShadowObservation(
        _ operation: OfflineOperation,
        for userID: UUID
    ) throws {
        guard operation.kind == .rpc,
              operation.rpcFunction == "record_fitness_brain_shadow_observation",
              let payload = operation.payload,
              let parameters = try? JSONDecoder.apex.decode(
                FitnessBrainShadowRPCParameters.self,
                from: payload
              ) else {
            throw APEXServiceError.invalidOfflineOperation
        }
        var operations = try pendingOperations(for: userID)
        operations.removeAll { candidate in
            guard candidate.kind == .rpc,
                  candidate.rpcFunction == operation.rpcFunction,
                  let candidatePayload = candidate.payload,
                  let candidateParameters = try? JSONDecoder.apex.decode(
                    FitnessBrainShadowRPCParameters.self,
                    from: candidatePayload
                  ) else { return false }
            return candidateParameters.outboxKey == parameters.outboxKey
        }
        var silentOperation = operation
        silentOperation.surfacePermanentFailure = false
        operations.append(silentOperation)
        try saveOperations(operations, for: userID)
    }

    func pendingOperations(for userID: UUID) throws -> [OfflineOperation] {
        if memoryOnly { return [] }
        let url = outboxURL(for: userID)
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder.apex.decode([OfflineOperation].self, from: Data(contentsOf: url))
    }

    func acknowledge(_ accepted: OfflineOperation, for owner: UUID) throws {
        // Retrying an older full row after a later edit succeeded would undo the newer edit.
        if ["workout_sessions", "workout_logs", "imported_activities", "activity_logs",
            "programs", "program_days", "exercises", "foods", "food_preferences"].contains(accepted.table),
           fileManager.fileExists(atPath: failedOutboxURL(for: owner).path) {
            var failures = try failedOperations(for: owner)
            let writes = ReplayScope(accepted).writes
            var changed = false
            for index in failures.indices {
                let old = failures[index].operation
                guard old.table == accepted.table, old.precedes(accepted), failures[index].superseded != true,
                      !ReplayScope(old).writes.isDisjoint(with: writes) else { continue }
                failures[index].superseded = true
                changed = true
            }
            if changed { try saveFailures(failures, for: owner) }
        }
        try removeOperation(accepted.id, for: owner)
        for read in acceptedDuringRead.keys { acceptedDuringRead[read]?.append(accepted) }
    }

    func removeOperation(_ id: UUID, for userID: UUID) throws {
        let remaining = try pendingOperations(for: userID).filter { $0.id != id }
        try saveOperations(remaining, for: userID)
    }

    func quarantine(_ operation: OfflineOperation, reason: String, for userID: UUID) throws {
        try recordFailure(operation, reason: reason, for: userID)
        try removeOperation(operation.id, for: userID)
    }

    private func backgroundRows(_ operation: OfflineOperation) -> Set<String> {
        guard !operation.surfacesPermanentFailure, operation.parentKeys == nil else { return [] }
        if operation.rpcFunction == "record_fitness_brain_shadow_observation",
           let payload = operation.payload,
           let parameters = try? JSONDecoder.apex.decode(FitnessBrainShadowRPCParameters.self, from: payload) {
            return [parameters.outboxKey]
        }
        // Build 471 also marked some user actions silent. Only combine known background rows,
        // never a whole-table replay barrier such as a batch with no single row ID.
        guard ["health_metrics", "daily_logs", "settings", "rpg_snapshots", "hydration_events",
               "hydration_preferences", "hydration_presets", "imported_activities", "activity_logs"]
            .contains(operation.table) else { return [] }
        return ReplayScope(operation).writes.filter { !$0.hasSuffix(":*") }
    }

    /// Preserve diagnostics for a permanently rejected write without adding
    /// it to the retry queue that carries valid offline work.
    func recordFailure(_ operation: OfflineOperation, reason: String, for userID: UUID) throws {
        var failures = try failedOperations(for: userID)
        let rows = backgroundRows(operation)
        var latest = FailedOfflineOperation(operation: operation, reason: reason)
        failures.removeAll { failure in
            if failure.id == operation.id { return true }
            guard !rows.isEmpty, failure.operation.kind == operation.kind,
                  failure.operation.table == operation.table,
                  !rows.isDisjoint(with: backgroundRows(failure.operation)) else { return false }
            // The newer row holds the values of both, so it also keeps both lists of what changed.
            let changes = latest.operation.changes.flatMap { one in failure.operation.changes.map { RowChanges(one, $0) } }
            if latest.operation.precedes(failure.operation) { latest = failure }
            latest.operation.changes = changes
            return true
        }
        failures.append(latest)
        try saveFailures(failures, for: userID)
    }

    func failedOperations(for userID: UUID) throws -> [FailedOfflineOperation] {
        if memoryOnly { return [] }
        let url = failedOutboxURL(for: userID)
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder.apex.decode([FailedOfflineOperation].self, from: Data(contentsOf: url))
            .sorted { $0.failedAt < $1.failedAt }
    }

    /// Reconcile quarantine records only against a dashboard that was just
    /// loaded successfully from the server. Proven replacements disappear,
    /// repairable legacy writes return to the durable queue, and anything
    /// ambiguous remains visible for the user.
    func reconcileFailures(
        for userID: UUID,
        dashboard: DashboardData
    ) throws -> OfflineFailureReconciliationReport {
        let failures = try failedOperations(for: userID)
        guard failures.isEmpty == false else {
            return OfflineFailureReconciliationReport(resolved: 0, requeued: 0, remaining: 0)
        }

        var pending = try pendingOperations(for: userID)
        var pendingIDs = Set(pending.map(\.id))
        var remaining: [FailedOfflineOperation] = []
        var resolved = 0
        var requeued = 0
        var requeuedOperationIDs: Set<UUID> = []

        for failure in failures {
            if failure.superseded == true {
                remaining.append(failure)
                continue
            }
            switch OfflineFailureReconciler.disposition(
                for: failure,
                dashboard: dashboard
            ) {
            case .resolved:
                resolved += 1
            case let .retry(operation):
                requeuedOperationIDs.insert(operation.id)
                if pendingIDs.insert(operation.id).inserted {
                    let insertionIndex = pending.firstIndex {
                        operation.precedes($0)
                    } ?? pending.endIndex
                    pending.insert(operation, at: insertionIndex)
                }
                requeued += 1
            case .attention:
                remaining.append(failure)
            }
        }

        if requeued > 0 {
            // Write retryable work first: a later failure-file write can leave
            // a duplicate notice, but can never lose the original change.
            try saveOperations(pending, for: userID)
        }
        if remaining.count != failures.count {
            try saveFailures(remaining, for: userID)
        }
        return OfflineFailureReconciliationReport(
            resolved: resolved,
            requeued: requeued,
            remaining: remaining.count,
            requeuedOperationIDs: requeuedOperationIDs
        )
    }

    func resolveFailure(_ id: UUID, retry: Bool, for owner: UUID) throws {
        let failures = try failedOperations(for: owner)
        let ids = FailedOfflineOperation.relatedIDs(to: id, in: failures)
        guard !ids.isEmpty else { return }
        if retry {
            guard !failures.contains(where: { ids.contains($0.id) && $0.superseded == true }) else { return }
            try requeueFailures(ids: ids, for: owner)
        } else {
            // A crash between the two durable file writes can leave the same ID in both files.
            let pending = try pendingOperations(for: owner)
            if pending.contains(where: { ids.contains($0.id) }) {
                try saveOperations(pending.filter { !ids.contains($0.id) }, for: owner)
            }
            try saveFailures(failures.filter { !ids.contains($0.id) }, for: owner)
        }
    }

    /// Move explicitly selected failures back to the durable retry queue.
    /// The outbox is written first so a second file-write failure can create
    /// a duplicate notice, but can never lose the user's original change.
    @discardableResult
    func requeueFailures(ids: Set<UUID>, for userID: UUID) throws -> Int {
        guard ids.isEmpty == false else { return 0 }
        let failures = try failedOperations(for: userID)
        let selected = failures.filter { ids.contains($0.id) && $0.superseded != true }
        guard selected.isEmpty == false else { return 0 }

        var pending = try pendingOperations(for: userID)
        var pendingIDs = Set(pending.map(\.id))
        for failure in selected where pendingIDs.insert(failure.operation.id).inserted {
            let index = pending.firstIndex { failure.operation.precedes($0) } ?? pending.endIndex
            pending.insert(failure.operation, at: index)
        }
        try saveOperations(pending, for: userID)
        try saveFailures(failures.filter { !ids.contains($0.id) || $0.superseded == true }, for: userID)
        return selected.count
    }

    /// Persist a parent write and its dependent writes in one ordered file
    /// replacement so a child can never race ahead of its required row.
    func enqueue(
        parent: OfflineOperation,
        dependents: [OfflineOperation],
        for userID: UUID
    ) throws {
        var pending = try pendingOperations(for: userID)
        var pendingIDs = Set(pending.map(\.id))
        let bundle = [parent] + dependents
        // A Quick Log can begin with program/day writes and a full deletion ends with the
        // session itself. Look up the actual parents across the bundle, ignoring unrelated edits.
        let parentTables: Set<String> = ["workout_sessions", "programs", "program_days"]
        var keys: [UUID: String] = [:]
        for row in bundle where parentTables.contains(row.table) {
            keys[row.id] = ReplayScope(row).writes.first { $0.hasPrefix(row.table + ":") }
        }
        for var operation in bundle where pendingIDs.insert(operation.id).inserted {
            if operation.kind == .delete || operation.table == "imported_activities" {
                let related = keys.filter { _, key in
                    switch operation.table {
                    case "workout_logs", "activity_logs", "imported_activities": return key.hasPrefix("workout_sessions:")
                    case "exercises": return key.hasPrefix("program_days:") || key.hasPrefix("programs:")
                    default: return false
                    }
                }
                if !related.isEmpty { operation.parentKeys = related }
            }
            pending.append(operation)
        }
        try saveOperations(pending, for: userID)
    }

    @discardableResult
    func requeueAuthenticationFailures(for userID: UUID) throws -> Int {
        let ids = Set(
            try failedOperations(for: userID)
                .filter {
                    SyncFailurePolicy.classify(persistedReason: $0.reason)
                        == .authenticationRequired
                }
                .map(\.id)
        )
        return try requeueFailures(ids: ids, for: userID)
    }

    private func saveOperations(_ operations: [OfflineOperation], for userID: UUID) throws {
        if memoryOnly { return }
        try prepareDirectory(for: userID)
        try JSONEncoder.apex.encode(operations).write(
            to: outboxURL(for: userID),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    private func saveFailures(_ failures: [FailedOfflineOperation], for userID: UUID) throws {
        if memoryOnly { return }
        try prepareDirectory(for: userID)
        try JSONEncoder.apex.encode(failures).write(
            to: failedOutboxURL(for: userID),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    func loadMealPlan(for userID: UUID) throws -> PlanRecord {
        let url = mealPlanURL(for: userID)
        guard !memoryOnly, fileManager.fileExists(atPath: url.path) else { return PlanRecord() }
        // A file that cannot be opened yet must not look like an empty one. A broken one can only be replaced.
        let data = try Data(contentsOf: url)
        return (try? JSONDecoder().decode(PlanRecord.self, from: data)) ?? PlanRecord()
    }

    func saveMealPlan(_ record: PlanRecord, for userID: UUID) throws {
        if memoryOnly { return }
        try prepareDirectory(for: userID)
        try JSONEncoder().encode(record).write(
            to: mealPlanURL(for: userID),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    func eraseAccount(_ owner: UUID) throws {
        let url = userDirectory(for: owner)
        if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
    }

    private func prepareDirectory(for userID: UUID) throws {
        let directory = userDirectory(for: userID)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
    }

    private func userDirectory(for userID: UUID) -> URL {
        rootURL.appendingPathComponent(userID.uuidString.lowercased(), isDirectory: true)
    }

    private func dashboardURL(for userID: UUID) -> URL {
        userDirectory(for: userID).appendingPathComponent("dashboard.json")
    }

    private func accountAccessURL(for userID: UUID) -> URL {
        userDirectory(for: userID).appendingPathComponent("access.json")
    }

    private func mealPlanURL(for userID: UUID) -> URL {
        userDirectory(for: userID).appendingPathComponent("meal-plan.json")
    }

    private func outboxURL(for userID: UUID) -> URL {
        userDirectory(for: userID).appendingPathComponent("outbox.json")
    }

    private func failedOutboxURL(for userID: UUID) -> URL {
        userDirectory(for: userID).appendingPathComponent("failed-outbox.json")
    }
}

extension OfflineStore {
    func beginRead(_ read: UUID, for ownerID: UUID) -> [OfflineOperation] {
        acceptedDuringRead[read] = []
        return (try? pendingOperations(for: ownerID)) ?? []
    }

    func endRead(_ read: UUID) { acceptedDuringRead[read] = nil }

    // A rejection can move from pending to failed while the dashboard is loading.
    func dashboardOutbox(
        for ownerID: UUID, read: UUID
    ) -> (pending: [OfflineOperation]?, failed: [FailedOfflineOperation]?, accepted: [OfflineOperation]) {
        (try? pendingOperations(for: ownerID), try? failedOperations(for: ownerID), acceptedDuringRead[read] ?? [])
    }
}

/// The pending lists alone miss saves that both start and finish while the server is answering.
struct DashboardRefreshWrites {
    let owner: UUID
    var staged: [OfflineOperation] = []

    /// `accepted` also has a save that was on its way to the disk when the read began, and at the server before it ended.
    func overlay(
        atStart: [OfflineOperation], accepted: [OfflineOperation] = [], now: [OfflineOperation], failed: [FailedOfflineOperation]
    ) -> [OfflineOperation] {
        let waiting = Set(now.map(\.id))
        let newIDs = Set(staged.map(\.id))
        let rejected = Set(failed.map(\.id)).subtracting(waiting)
        // Keep the queue's order for retries. Changes staged during this read always follow older edits.
        let startIDs = Set(atStart.map(\.id))
        let sent = (atStart + accepted.filter { !startIDs.contains($0.id) }).filter { !waiting.contains($0.id) && !newIDs.contains($0.id) }
        return (sent + now.filter { !newIDs.contains($0.id) } + staged).filter { !rejected.contains($0.id) }
    }
}

/// A partial upsert. A drink and an activity estimate must never send each other's columns.
struct DailyLogWrite: Codable, Sendable {
    enum Fields { case water, activity }
    let id: UUID
    let userID: UUID
    let date: String
    let waterL: Double?
    let estimatedTDEE: Int?
    let computedPAL: Double?
    let activityMode: String?
    let weightKG: Double? // Also reads existing weigh-in writes during refresh.

    init(_ row: DailyLog, fields: Fields) {
        id = row.id
        userID = row.userID
        date = row.date
        waterL = fields == .water ? row.waterL : nil
        estimatedTDEE = fields == .activity ? row.estimatedTDEE : nil
        computedPAL = fields == .activity ? row.computedPAL : nil
        activityMode = fields == .activity ? row.activityMode : nil
        weightKG = nil
    }

    enum CodingKeys: String, CodingKey {
        case id, date
        case userID = "user_id"
        case waterL = "water_l"
        case estimatedTDEE = "estimated_tdee"
        case computedPAL = "computed_pal"
        case activityMode = "activity_mode"
        case weightKG = "weight_kg"
    }
}

private struct QueuedMealReference: Decodable {
    struct Meal: Decodable {
        let id: UUID
        let replace_meal_id: UUID?
        let expected_meal_version: String?
    }
    let p_meal: Meal
}

extension OfflineOperation {
    /// The meal this write saves, if it saves one.
    var savedMealID: UUID? {
        guard rpcFunction == "log_structured_meal", let payload else { return nil }
        return try? JSONDecoder.apex.decode(QueuedMealReference.self, from: payload).p_meal.id
    }
}

extension DashboardData {
    mutating func applyQueuedNutrition(_ writes: [OfflineOperation], ownerID: UUID, phone: DashboardData) {
        let decoder = JSONDecoder.apex
        var mealDays = Set<String>()
        var conflictingMeals = Set<UUID>()
        for write in writes {
            if write.kind == .delete, let id = write.recordID {
                switch write.table {
                case "hydration_events": hydrationEvents?.removeAll { $0.userID == ownerID && $0.id == id }
                case "hydration_presets": hydrationPresets?.removeAll { $0.userID == ownerID && $0.id == id }
                case "meal_logs": mealLogs.removeAll { $0.userID == ownerID && $0.id == id }
                default: break
                }
                continue
            }
            guard let payload = write.payload else { continue }
            switch write.rpcFunction ?? write.table {
            case "daily_logs":
                guard let patch = try? decoder.decode(DailyLogWrite.self, from: payload),
                      patch.userID == ownerID else { continue }
                let index = dailyLogs.firstIndex { $0.userID == ownerID && $0.date == patch.date } ?? dailyLogs.endIndex
                if index == dailyLogs.endIndex {
                    let held = phone.dailyLogs.first { $0.userID == ownerID && $0.date == patch.date }
                    dailyLogs.append(held ?? DailyLog(id: patch.id, userID: ownerID, date: patch.date,
                                                      waterL: 0, activityMode: "quick"))
                }
                if let water = patch.waterL { dailyLogs[index].waterL = water }
                if let weight = patch.weightKG { dailyLogs[index].weightKG = weight }
                if let tdee = patch.estimatedTDEE { dailyLogs[index].estimatedTDEE = tdee }
                if let pal = patch.computedPAL { dailyLogs[index].computedPAL = pal }
                if let mode = patch.activityMode { dailyLogs[index].activityMode = mode }
            case "profile":
                guard var row = try? write.row(over: profile?.userID == ownerID ? profile : nil),
                      row.userID == ownerID else { continue }
                // Membership and avatar requirements come from the current server response.
                if let profile, profile.userID == ownerID {
                    row.customBMR = profile.customBMR
                    row.foundingMember = profile.foundingMember
                    row.betaCodeRedeemed = profile.betaCodeRedeemed
                    row.trialStartedAt = profile.trialStartedAt
                    row.subscriptionTier = profile.subscriptionTier
                    row.subscriptionExpiresAt = profile.subscriptionExpiresAt
                    row.avatarStartingPointsRequired = profile.avatarStartingPointsRequired
                    row.avatarStartingPoints = profile.avatarStartingPoints
                }
                profile = row
            case "settings":
                guard let row = try? write.row(over: settings?.userID == ownerID ? settings : nil),
                      row.userID == ownerID else { continue }
                settings = row
            case "hydration_preferences":
                guard let row = try? write.row(over: hydrationPreferences?.userID == ownerID ? hydrationPreferences : nil),
                      row.userID == ownerID else { continue }
                hydrationPreferences = row
            case "hydration_presets":
                guard let row = try? decoder.decode(HydrationPreset.self, from: payload), row.userID == ownerID else { continue }
                var rows = hydrationPresets ?? []
                rows.removeAll { $0.userID == ownerID && $0.id == row.id }
                rows.append(row)
                hydrationPresets = rows
            case "hydration_events":
                guard let row = try? decoder.decode(HydrationEvent.self, from: payload), row.userID == ownerID else { continue }
                var rows = hydrationEvents ?? []
                rows.removeAll { $0.userID == ownerID && ($0.id == row.id || $0.clientIdempotencyKey == row.clientIdempotencyKey) }
                rows.insert(row, at: 0)
                hydrationEvents = rows
            case "foods":
                guard let row = try? decoder.decode(Food.self, from: payload), row.isOwn(of: ownerID) else { continue }
                foods.removeAll { $0.id.lowercased() == row.id.lowercased() }
                foods.insert(row, at: 0)
            case "food_preferences":
                guard let row = try? decoder.decode(FoodPreference.self, from: payload), row.userID == ownerID else { continue }
                foodPreferences.removeAll { $0.userID == ownerID && $0.foodID == row.foodID }
                foodPreferences.append(row)
            case "save_meal_preset", "delete_meal_preset":
                let saved = try? decoder.decode(MealPresetRPCPayload.self, from: payload)
                let deletion = try? decoder.decode([String: UUID].self, from: payload)
                guard let id = saved?.pPreset.id ?? deletion?["p_preset_id"] else { continue }
                mealPresets.removeAll { $0.userID == ownerID && $0.id == id }
                mealPresetItems.removeAll { $0.userID == ownerID && $0.presetID == id }
                if saved != nil, let preset = phone.mealPresets.first(where: { $0.userID == ownerID && $0.id == id }) {
                    mealPresets.append(preset)
                    mealPresetItems.append(contentsOf: phone.mealPresetItems.filter { $0.userID == ownerID && $0.presetID == id })
                }
            case "meals":
                guard let row = try? decoder.decode(Meal.self, from: payload), row.userID == ownerID else { continue }
                if let index = meals.firstIndex(where: { $0.userID == ownerID && $0.id == row.id }) {
                    meals[index].time = row.time
                } else {
                    meals.append(row)
                }
            case "meal_logs":
                guard let row = try? decoder.decode(MealLog.self, from: payload), row.userID == ownerID else { continue }
                mealLogs.removeAll { $0.userID == ownerID && $0.date == row.date && $0.mealID == row.mealID }
                mealLogs.append(row)
            case "log_structured_meal":
                guard let request = try? decoder.decode(QueuedMealReference.self, from: payload).p_meal else { continue }
                if let replaced = request.replace_meal_id {
                    let previous = loggedMeals.first { $0.userID == ownerID && $0.id == replaced }
                    // A conflicting replacement and its later edits cannot be counted alongside the server meal.
                    if conflictingMeals.contains(replaced) || previous.map({ $0.clientIdempotencyKey != request.expected_meal_version }) == true {
                        conflictingMeals.insert(request.id)
                        continue
                    }
                    if let previous, !phone.loggedMeals.contains(where: { $0.userID == ownerID && $0.id == replaced }) {
                        removeQueuedMeal(previous, days: &mealDays)
                    }
                }
                guard let meal = phone.loggedMeals.first(where: { $0.userID == ownerID && $0.id == request.id }) else { continue }
                if let old = loggedMeals.first(where: { $0.userID == ownerID &&
                    ($0.id == meal.id || $0.clientIdempotencyKey == meal.clientIdempotencyKey) }) {
                    removeQueuedMeal(old, days: &mealDays)
                }
                loggedMeals.insert(meal, at: 0)
                loggedFoodEntries.insert(contentsOf: phone.loggedFoodEntries.filter {
                    $0.userID == ownerID && $0.mealID == meal.id
                }, at: 0)
                mealDays.insert(meal.localDate)
            case "delete_structured_meal_checked":
                guard let params = try? decoder.decode([String: String].self, from: payload),
                      let id = params["p_meal_id"].flatMap(UUID.init(uuidString:)),
                      !phone.loggedMeals.contains(where: { $0.userID == ownerID && $0.id == id }),
                      let meal = loggedMeals.first(where: { $0.userID == ownerID && $0.id == id }),
                      meal.clientIdempotencyKey == params["p_expected_meal_version"] else { continue }
                removeQueuedMeal(meal, days: &mealDays)
            case "record_user_fitness_evidence":
                // The queue holds the question to the server, the phone holds the result it shows meanwhile.
                guard let key = (try? decoder.decode([String: JSONValue].self, from: payload))?["p_client_idempotency_key"]?.stringValue,
                      fitnessEvidence?.contains(where: { $0.clientIdempotencyKey == key }) != true,
                      let result = phone.fitnessEvidence?.first(where: { $0.userID == ownerID && $0.clientIdempotencyKey == key })
                else { continue }
                fitnessEvidence = [result] + (fitnessEvidence ?? [])
            default: break
            }
        }
        for date in mealDays {
            StructuredNutritionDayProjection.apply(date: date, ownerID: ownerID, to: &self)
        }
    }

    private mutating func removeQueuedMeal(_ meal: LoggedMeal, days: inout Set<String>) {
        loggedMeals.removeAll { $0.userID == meal.userID && $0.id == meal.id }
        loggedFoodEntries.removeAll { $0.userID == meal.userID && $0.mealID == meal.id }
        days.insert(meal.localDate)
    }

    /// A copy from the server with the rows still waiting to upload laid over it. Without them a refresh
    /// hides a finished workout, a run or a plan until the queue drains, and brings a queued removal back.
    /// A row sent while the copy was being read may be missing from it or already changed again, so it is
    /// taken as `phone` holds it now, not as it was queued. Food, drinks and settings have their own rules
    /// in `applyQueuedNutrition`.
    func keepingPendingRows(
        _ waiting: [OfflineOperation], ownerID: UUID,
        sentDuringRead: (operations: [OfflineOperation], phone: DashboardData)? = nil
    ) -> DashboardData {
        // `key` is what the server allows once besides the id, so two phones can hold one row under two ids.
        // `newestFirst` lists get a new row at the top, as the screens that add one do.
        func settle<Row: Decodable & Identifiable>(
            _ operation: OfflineOperation, in rows: inout [Row], phone: [Row]?, owner: KeyPath<Row, UUID>,
            key: (Row) -> String? = { _ in nil }, newestFirst: Bool = false,
            filling: (_ queued: Row, _ server: Row) -> Row = { queued, _ in queued }
        ) where Row.ID == UUID {
            func put(_ row: Row?, replacing isSame: (Row) -> Bool) {
                if let index = rows.firstIndex(where: isSame) {
                    if let row { rows[index] = row } else { rows.remove(at: index) }
                } else if let row {
                    rows.insert(row, at: newestFirst ? 0 : rows.endIndex)
                }
            }
            if operation.kind == .delete {
                put(phone?.first { $0.id == operation.recordID }) { $0.id == operation.recordID }
                return
            }
            guard let payload = operation.payload else { return }
            // Health imports send several recordings in one write.
            let queued = (try? JSONDecoder.apex.decode([Row].self, from: payload))
                ?? (try? JSONDecoder.apex.decode(Row.self, from: payload)).map { [$0] } ?? []
            for row in queued where row[keyPath: owner] == ownerID {
                let isSame = { (other: Row) in other.id == row.id || (key(row) != nil && key(other) == key(row)) }
                if let phone {
                    put(phone.first(where: isSame), replacing: isSame)
                } else {
                    put(rows.first(where: isSame).map { filling(row, $0) } ?? row, replacing: isSame)
                }
            }
        }
        var next = self
        func apply(_ operation: OfflineOperation, phone: DashboardData?) {
            switch operation.table {
            case "programs":
                settle(operation, in: &next.programs, phone: phone?.programs, owner: \.userID)
            case "program_days":
                settle(operation, in: &next.programDays, phone: phone?.programDays, owner: \.userID)
            case "exercises":
                settle(operation, in: &next.exercises, phone: phone?.exercises, owner: \.userID)
            case "supplements":
                settle(operation, in: &next.supplements, phone: phone?.supplements, owner: \.userID)
            case "deload_marks":
                var marks = next.deloadMarks ?? []
                settle(operation, in: &marks, phone: phone.map { $0.deloadMarks ?? [] }, owner: \.userID, key: \.date)
                next.deloadMarks = marks
            case "health_metrics":
                settle(operation, in: &next.healthMetrics, phone: phone?.healthMetrics, owner: \.userID, key: \.date) { queued, server in
                    // A value Health did not give is left out of the write, and the server keeps its own.
                    var row = queued
                    row.weightKG = queued.weightKG ?? server.weightKG
                    row.vo2Max = queued.vo2Max ?? server.vo2Max
                    row.restingHeartRate = queued.restingHeartRate ?? server.restingHeartRate
                    return row
                }
            case "imported_activities":
                settle(operation, in: &next.importedActivities, phone: phone?.importedActivities, owner: \.userID,
                       key: { $0.healthKitWorkoutID?.uuidString })
            case "orbit_routes":
                settle(operation, in: &next.orbitRoutes, phone: phone?.orbitRoutes, owner: \.userID, newestFirst: true)
            case "orbit_runs":
                settle(operation, in: &next.orbitRuns, phone: phone?.orbitRuns, owner: \.userID, newestFirst: true)
            case "orbit_shoes":
                settle(operation, in: &next.orbitShoes, phone: phone?.orbitShoes, owner: \.userID)
            case "orbit_segments":
                settle(operation, in: &next.orbitSegments, phone: phone?.orbitSegments, owner: \.userID)
            case "orbit_posters":
                settle(operation, in: &next.orbitPosters, phone: phone?.orbitPosters, owner: \.userID, newestFirst: true)
            case "orbit_inductions":
                settle(operation, in: &next.orbitInductions, phone: phone?.orbitInductions, owner: \.userID, newestFirst: true)
            case "orbit_campaigns":
                settle(operation, in: &next.orbitCampaigns, phone: phone?.orbitCampaigns, owner: \.userID, newestFirst: true)
            case "orbit_campaign_sessions":
                settle(operation, in: &next.orbitCampaignSessions, phone: phone?.orbitCampaignSessions, owner: \.userID)
            case "workout_sessions":
                settle(operation, in: &next.workoutSessions, phone: phone?.workoutSessions, owner: \.userID)
            case "workout_logs":
                settle(operation, in: &next.workoutLogs, phone: phone?.workoutLogs, owner: \.userID)
            case "activity_logs":
                settle(operation, in: &next.activityLogs, phone: phone?.activityLogs, owner: \.userID)
            default: break
            }
        }
        for operation in sentDuringRead?.operations ?? [] { apply(operation, phone: sentDuringRead?.phone) }
        for operation in waiting { apply(operation, phone: nil) }
        return next
    }

    /// A Watch recording tied to a workout that is no longer there stands on its own again, as it does once
    /// its unlink has uploaded. The app's own recording of a deleted workout stays tied, so it stays hidden.
    func freeingRecordingsOfMissingWorkouts() -> DashboardData {
        let workouts = Set(workoutSessions.map(\.id))
        var next = self
        next.importedActivities = importedActivities.map { recording in
            guard let linked = recording.apexWorkoutSessionID, !workouts.contains(linked),
                  !ExternalWorkoutImport.isAPEXBundleIdentifier(recording.sourceBundleIdentifier ?? "")
            else { return recording }
            return recording.linkingToAPEXSession(nil)
        }
        return next
    }
}

private extension JSONEncoder {
    static var apex: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var apex: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
