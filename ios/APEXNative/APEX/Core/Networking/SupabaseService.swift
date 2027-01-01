import Foundation
import AuthenticationServices
import Supabase

extension Food: FoodLibraryRow {}

enum APEXRuntimeEnvironment {
    static func usesLocalUITestFixture(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        #if DEBUG
        arguments.contains("-apex-ui-test")
            || arguments.contains("-apex-ui-test-first-run")
            || closedFixture != nil
        #else
        false
        #endif
    }

    #if DEBUG
    /// iOS starts a closed app without arguments. A screen test that quits the app with `-fitr-ui-test-closed <card>` leaves
    /// the same person for that start. Unit tests never see it.
    static var closedFixture: String? {
        NSClassFromString("XCTestCase") == nil ? UserDefaults.standard.string(forKey: "fitr-ui-test-closed") : nil
    }
    #endif
}

struct ProfileCreationRequest: Encodable, Sendable {
    let id: UUID
    let userID: UUID
    let goal: String?
    let sex: String?
    let weightKG: Double?
    let heightCM: Double?
    let birthdate: String?
    let activityLevel: ActivityLevel?
    let avatarStartingPoints: [String: Int]?
    /// The person's own calendar day. Left to the server it is the UTC date, which is
    /// tomorrow on a signup evening west of Greenwich.
    let baselineDate = Date().apexDateKey
    let profileKind = ProfileIntegrityPolicy.Kind.standard
    let displayName = PersonName.stored
    let seedVersion = SeedVersion.current

    init(
        userID: UUID,
        goal: String?,
        baseline: TrainingInduction.BodyBaseline? = nil,
        activityLevel: ActivityLevel? = nil,
        avatarStartingPoints: [String: Int]? = nil
    ) {
        /* One account owns one profile. Reusing the authenticated UUID makes
           retries deterministic and satisfies the schema's non-null primary
           key without inventing a second account identity. */
        id = userID
        self.userID = userID
        self.goal = goal
        sex = baseline?.sex
        weightKG = baseline?.weightKG
        heightCM = baseline?.heightCM
        birthdate = baseline?.birthdate
        self.activityLevel = activityLevel
        self.avatarStartingPoints = avatarStartingPoints
    }

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case goal
        case sex
        case weightKG = "weight_kg"
        case heightCM = "height_cm"
        case birthdate
        case activityLevel = "activity_level"
        case profileKind = "profile_kind"
        case avatarStartingPoints = "avatar_starting_points"
        case baselineDate = "baseline_date"
        case displayName = "display_name"
        case seedVersion = "seed_version"
    }
}

struct SettingsCreationRequest: Encodable, Sendable {
    let userID: UUID

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
    }
}

actor SupabaseService {
    static let shared = SupabaseService()

    private func assertRemoteMutationAllowed(_ function: StaticString = #function) {
        #if DEBUG
        precondition(
            APEXRuntimeEnvironment.usesLocalUITestFixture() == false,
            "Local UI-test fixture attempted a remote Supabase mutation in \(function)."
        )
        #endif
    }

    /// The smallest server row that can identify an APEX-authored HealthKit
    /// mirror. Receipt details and set logs stay on the bounded dashboard;
    /// historical reconciliation only needs this account-owned identity.
    struct WorkoutSessionIdentityRow: Decodable, Equatable, Sendable {
        let id: UUID
        let userID: UUID
        let date: String
        let startedAt: String?
        let completedAt: String?

        enum CodingKeys: String, CodingKey {
            case id, date
            case userID = "user_id"
            case startedAt = "started_at"
            case completedAt = "completed_at"
        }
    }

    private func optionalSchemaRows<Value: Decodable & Sendable>(
        _ load: @Sendable () async throws -> [Value]
    ) async throws -> [Value] {
        do {
            return try await load()
        } catch let error as PostgrestError where error.code == "PGRST205"
            || error.localizedDescription.localizedCaseInsensitiveContains("schema cache")
            || error.localizedDescription.localizedCaseInsensitiveContains("could not find the table") {
            return []
        }
    }

    nonisolated let client: SupabaseClient?
    private var realtimeCallbacks: [RealtimeSubscription] = []
    private var realtimeChannel: RealtimeChannelV2?
    #if DEBUG
    /// Stands in for the server's live channel in a test. It gets the way to say something.
    private var debugLiveChannel: (isJoining: @Sendable () -> Bool, open: @Sendable (@escaping @Sendable (LiveSignal) -> Void) -> Void)?
    func debugUseLiveChannel(
        isJoining: @escaping @Sendable () -> Bool = { false },
        _ open: @escaping @Sendable (@escaping @Sendable (LiveSignal) -> Void) -> Void
    ) {
        debugLiveChannel = (isJoining, open)
    }
    #endif

    /// A service that talks through the client it is given, so a test can
    /// stand in for the server.
    init(client: SupabaseClient) {
        self.client = client
    }

    init(localOnly: Bool = false) {
        if localOnly {
            client = nil
            return
        }
        if let url = APEXConfiguration.supabaseURL, let key = APEXConfiguration.supabaseKey {
            client = SupabaseClient(
                supabaseURL: url,
                supabaseKey: key,
                options: .init(
                    auth: .init(
                        redirectToURL: URL(string: "apex://auth-callback"),
                        emitLocalSessionAsInitialSession: true
                    ),
                    global: .init(headers: ["x-apex-client": "ios-native"])
                )
            )
        } else {
            client = nil
        }
    }

    /// A list read by offset returns a row twice when a newer row arrives between two pages. Rows that
    /// carry an id are collected through this, so each counts once.
    nonisolated static func collectPaginatedRows<Row: Identifiable>(
        pageSize: Int = 500,
        fetch: (_ range: ClosedRange<Int>) async throws -> [Row]
    ) async rethrows -> [Row] {
        var seen = Set<Row.ID>()
        return try await everyPage(pageSize: pageSize, fetch: fetch).filter { seen.insert($0.id).inserted }
    }

    nonisolated static func collectPaginatedRows<Row>(
        pageSize: Int = 500,
        fetch: (_ range: ClosedRange<Int>) async throws -> [Row]
    ) async rethrows -> [Row] {
        try await everyPage(pageSize: pageSize, fetch: fetch)
    }

    private nonisolated static func everyPage<Row>(
        pageSize: Int,
        fetch: (_ range: ClosedRange<Int>) async throws -> [Row]
    ) async rethrows -> [Row] {
        precondition(pageSize > 0)
        var rows: [Row] = []
        var offset = 0

        while true {
            let page = try await fetch(offset ... (offset + pageSize - 1))
            guard page.isEmpty == false else { return rows }
            rows.append(contentsOf: page)
            // Advance by what the server actually returned. PostgREST may
            // enforce a smaller maximum than the requested page size.
            offset += page.count
        }
    }

    nonisolated static func collectWorkoutSessionIdentities(
        ownerID: UUID,
        pageSize: Int = 250,
        fetch: (
            _ scopedOwnerID: UUID,
            _ range: ClosedRange<Int>
        ) async throws -> [WorkoutSessionIdentityRow]
    ) async rethrows -> [ExternalWorkoutImport.APEXSessionIdentity] {
        let rows = try await collectPaginatedRows(pageSize: pageSize) { range in
            try await fetch(ownerID, range)
        }
        return rows.compactMap { row in
            guard row.userID == ownerID,
                  let startedAt = ExternalWorkoutImport.parseTimestamp(
                      row.startedAt ?? row.completedAt
                  ) else { return nil }
            return .init(id: row.id, startedAt: startedAt)
        }
    }

    /// Whose sign-in this phone holds, without asking the server. Nil once it has been ended.
    nonisolated var storedUserID: UUID? { client?.auth.currentUser?.id }

    /// Who is signed in. Without an answer from the server that is still the person of the stored sign-in.
    func currentUserID() async -> UUID? {
        guard let client else { return nil }
        do { return try await client.auth.session.user.id }
        catch { return Self.endedSignIn(error) ? nil : storedUserID }
    }

    /// Renews an expired sign-in. A valid one needs no network.
    func renewSignIn() async throws {
        _ = try await client?.auth.session
    }

    /// The server said no to the stored sign-in. No signal, a slow or busy server and the login page of
    /// somebody's Wi-Fi are not a no.
    nonisolated static func endedSignIn(_ error: Error) -> Bool {
        switch error as? AuthError {
        case .sessionMissing: true
        case let .api(_, code, _, _): code == .userBanned || code == .userNotFound
        default: false
        }
    }

    func loadWorkoutSessionIdentities(
        ownerID: UUID
    ) async throws -> [ExternalWorkoutImport.APEXSessionIdentity] {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await Self.collectWorkoutSessionIdentities(ownerID: ownerID) {
            scopedOwnerID,
            range in
            try await client
                .from("workout_sessions")
                .select("id,user_id,date,started_at,completed_at")
                .eq("user_id", value: scopedOwnerID)
                .eq("completed", value: true)
                .order("date", ascending: false)
                .order("id", ascending: false)
                .range(from: range.lowerBound, to: range.upperBound)
                .execute()
                .value
        }
    }

    func refreshAuthenticationSession() async throws {
        guard let client else { throw APEXServiceError.configurationMissing }
        _ = try await client.auth.refreshSession()
    }

    func signIn(email: String, password: String) async throws -> UUID {
        guard let client else { throw APEXServiceError.configurationMissing }
        let session = try await client.auth.signIn(email: email, password: password)
        return session.user.id
    }

    /// Create an account with an email and a password.
    /// What happened when an account was created.
    ///
    /// Supabase returns a user either way, so the user id alone cannot tell
    /// these apart. Only the session can: it is nil when the address still has
    /// to be confirmed, and nil again when the address was already registered,
    /// which Supabase does deliberately so that signing up cannot be used to
    /// discover who has an account.
    enum SignUpOutcome {
        case signedIn(UUID)
        case awaitingEmailConfirmation
    }

    func signUp(email: String, password: String) async throws -> SignUpOutcome {
        guard let client else { throw APEXServiceError.configurationMissing }
        let response = try await client.auth.signUp(email: email, password: password)
        guard response.session != nil else { return .awaitingEmailConfirmation }
        return .signedIn(response.user.id)
    }

    /// Sign in with Apple, using the identity token the system hands back.
    ///
    /// Native rather than web based, so the sheet is the one iOS draws and the
    /// user never leaves the app. The nonce is passed through unhashed because
    /// Supabase compares it against the hashed copy inside the token.
    func signInWithApple(idToken: String, nonce: String) async throws -> UUID {
        guard let client else { throw APEXServiceError.configurationMissing }
        let session = try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken, nonce: nonce)
        )
        return session.user.id
    }

    func requestPasswordReset(email: String) async throws {
        guard let client else { throw APEXServiceError.configurationMissing }
        try await client.auth.resetPasswordForEmail(email, redirectTo: URL(string: "apex://auth-callback"))
    }

    func updateRecoveredPassword(_ password: String, owner: UUID) async throws {
        guard let client, try await client.auth.session.user.id == owner else { throw CancellationError() }
        _ = try await client.auth.update(user: UserAttributes(password: password))
    }

    func deleteAuthenticatedAccount(owner: UUID) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let params = ["p_owner": owner.uuidString]
        var previous: [String] = []
        while true {
            guard try await client.auth.session.user.id == owner else { throw CancellationError() }
            let files: [String] = try await client.rpc("my_account_file_batch", params: params).execute().value
            if files.isEmpty { break }
            guard files != previous, files.allSatisfy({ $0.hasPrefix(owner.uuidString.lowercased() + "/") })
            else { throw APEXServiceError.configurationMissing }
            previous = files
            _ = try await client.storage.from("apex-progress").remove(paths: files)
        }
        try await client.rpc("delete_my_account", params: params).execute()
    }

    func signOut(scope: SignOutScope = .local) async throws {
        guard let client else { return }
        await stopRealtime()
        try await client.auth.signOut(scope: scope)
    }

    func handleAuthCallback(_ url: URL) async throws -> UUID {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await client.auth.session(from: url).user.id
    }

    /// Create the profile row for a brand-new account, or return the one that
    /// is already there.
    ///
    /// First-run body facts are supplied only after the person explicitly
    /// enters them. Legacy recovery calls may omit the baseline and retain the
    /// database defaults rather than guessing new facts client side.
    func createProfileIfNeeded(
        userID: UUID,
        goal: String?,
        baseline: TrainingInduction.BodyBaseline? = nil,
        activityLevel: ActivityLevel? = nil,
        avatarStartingPoints: [String: Int]? = nil
    ) async throws -> Profile {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let existing: [Profile] = try await client.from("profile")
            .select().eq("user_id", value: userID).limit(1).execute().value
        if let profile = existing.first {
            if let avatarStartingPoints, profile.avatarStartingPoints == nil, ProfileIntegrityPolicy.authorizedProtocol(for: profile) == nil {
                return try await setAvatarStartingPoints(avatarStartingPoints, ownerID: userID)
            }
            return profile
        }

        let inserted: [Profile] = try await client.from("profile")
            .insert(ProfileCreationRequest(
                userID: userID,
                goal: goal,
                baseline: baseline,
                activityLevel: activityLevel, avatarStartingPoints: avatarStartingPoints
            ))
            .select()
            .execute().value
        guard let profile = inserted.first else { throw APEXServiceError.configurationMissing }
        return profile
    }

    func setAvatarStartingPoints(_ points: [String: Int], ownerID: UUID) async throws -> Profile {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        // A second device may already have saved the one-time choice.
        try await client.from("profile").update(["avatar_starting_points": points])
            .eq("user_id", value: ownerID).is("avatar_starting_points", value: nil).execute()
        return try await client.from("profile").select().eq("user_id", value: ownerID).single().execute().value
    }

    /// Records the day this account's current Avatar rules start, in a write of its own column only.
    /// The server keeps the earliest day any client wrote and returns it.
    func recordAvatarRulesDay(_ day: String, ownerID: UUID) async throws -> String? {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Row: Decodable { let avatar_rules_from: String? }
        let rows: [Row] = try await client.from("settings").update(["avatar_rules_from": day])
            .eq("user_id", value: ownerID).select("avatar_rules_from").execute().value
        return rows.first?.avatar_rules_from
    }

    /// A skipped questionnaire still needs writable account settings so the
    /// plan builder it leaves behind can install a programme later.
    func createSettingsIfNeeded(userID: UUID) async throws -> UserSettings {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let existing: [UserSettings] = try await client.from("settings")
            .select().eq("user_id", value: userID).limit(1).execute().value
        if let settings = existing.first { return settings }

        let inserted: [UserSettings] = try await client.from("settings")
            .insert(SettingsCreationRequest(userID: userID))
            .select()
            .execute().value
        guard let settings = inserted.first else { throw APEXServiceError.configurationMissing }
        return settings
    }

    /// Stage complete, owner-scoped PDF definitions before making them runnable.
    func installBespokeProgramme(_ installation: BespokeProgrammeUpgrade.Installation) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        try await BespokeProgrammeUpgrade.deliver { phase in
            guard try await client.auth.session.user.id == installation.ownerID else {
                throw CancellationError()
            }
            switch phase {
            case .stagedDays:
                if !installation.stagedDays.isEmpty {
                    // A competing or retried installation may already have
                    // activated these IDs. Never turn a working card off.
                    try await client.from("program_days").upsert(
                        installation.stagedDays, onConflict: "id", ignoreDuplicates: true
                    ).execute()
                }
            case .exercises:
                try await client.from("exercises").upsert(installation.exercises, onConflict: "id").execute()
            case .activeDays:
                // One database statement activates complete cards and retires
                // their predecessors. Historical rows are never deleted.
                try await client.from("program_days").upsert(installation.days, onConflict: "id").execute()
            case .program:
                try await client.from("programs").upsert(installation.program, onConflict: "id").execute()
            case .settings:
                try await replay(.change(installation.settings, from: installation.settingsBefore, table: "settings"))
            case .version:
                try await client.from("profile").update(["seed_version": 8])
                    .eq("user_id", value: installation.ownerID).execute()
            }
        }
    }

    /// Write the generated first twelve weeks.
    func saveInductionPlan(_ plan: TrainingInduction.GeneratedPlan) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        /* Ordered deliberately: days reference programmes and exercises
           reference days, so a partial failure never leaves an orphan row. */
        try await client.from("programs").upsert(plan.programs, onConflict: "id").execute()
        try await client.from("program_days").upsert(plan.programDays, onConflict: "id").execute()
        try await client.from("exercises").upsert(plan.exercises, onConflict: "id").execute()
    }

    func loadAccountAccess(platform: String, build: Int) async throws -> AccountAccessEnvelope {
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable {
            let p_platform: String
            let p_build: Int
        }
        let rows: [AccountAccessEnvelope] = try await client
            .rpc(
                "get_my_app_access",
                params: Params(p_platform: platform, p_build: build)
            )
            .execute()
            .value
        guard let envelope = rows.first else { throw APEXServiceError.configurationMissing }
        return envelope
    }

    /// `heldRuns` are the runs this phone already has, with their tracks.
    func loadDashboard(heldRuns: [OrbitRunRecord] = []) async throws -> DashboardData {
        guard let client else { throw APEXServiceError.configurationMissing }
        let user = try await client.auth.session.user
        let ownerID = user.id

        // Every table is a task of its own that says where its rows belong. As forty `async let` in one function the compiler
        // needed 10 GB: it writes out for each of them what happens to all the others when it fails.
        typealias Part = @Sendable (inout DashboardData) -> Void
        return try await withThrowingTaskGroup(of: Part.self) { group in
            func load<Rows: Sendable>(
                _ field: WritableKeyPath<DashboardData, Rows> & Sendable, _ rows: @escaping @Sendable () async throws -> Rows
            ) {
                group.addTask {
                    let found = try await rows()
                    return { $0[keyPath: field] = found }
                }
            }

            load(\.profile) {
                let rows: [Profile] = try await client.from("profile").select().limit(1).execute().value
                return rows.first
            }
            load(\.settings) {
                let rows: [UserSettings] = try await client.from("settings").select().limit(1).execute().value
                return rows.first
            }
            load(\.meals) { try await client.from("meals").select().order("sort_order").execute().value }
            load(\.mealLogs) { try await self.loadOwnedRows(client: client, table: "meal_logs", ownerID: ownerID, orderBy: "date", ascending: false) }
            load(\.supplements) { try await client.from("supplements").select().order("sort_order").execute().value }
            load(\.supplementLogs) { try await self.loadOwnedRows(client: client, table: "supplement_logs", ownerID: ownerID, orderBy: "date", ascending: false) }
            load(\.programs) { try await self.loadOwnedRows(client: client, table: "programs", ownerID: ownerID) }
            load(\.programDays) { try await self.loadOwnedRows(client: client, table: "program_days", ownerID: ownerID, orderBy: "sort_order") }
            load(\.exercises) { try await self.loadOwnedRows(client: client, table: "exercises", ownerID: ownerID, orderBy: "sort_order") }
            load(\.workoutSessions) { try await self.loadAllWorkoutSessions(client: client, ownerID: ownerID) }
            load(\.workoutLogs) { try await self.loadAllWorkoutLogs(client: client, ownerID: ownerID) }
            load(\.deloadMarks) { try await client.from("deload_marks").select().order("date", ascending: false).limit(180).execute().value }
            load(\.activityTypes) { try await client.from("activity_types").select().execute().value }
            load(\.activityLogs) { try await self.loadOwnedRows(client: client, table: "activity_logs", ownerID: ownerID, orderBy: "date", ascending: false) }
            load(\.dailyLogs) { try await self.loadOwnedRows(client: client, table: "daily_logs", ownerID: ownerID, orderBy: "date", ascending: false) }
            load(\.hydrationEvents) {
                try await self.optionalSchemaRows {
                    try await self.loadOwnedRows(client: client, table: "hydration_events", ownerID: ownerID, orderBy: "occurred_at", ascending: false)
                }
            }
            load(\.hydrationPresets) {
                try await self.optionalSchemaRows {
                    try await client.from("hydration_presets").select().order("sort_order").execute().value
                }
            }
            load(\.hydrationPreferences) {
                let rows: [HydrationAccountPreferences] = try await self.optionalSchemaRows {
                    try await client.from("hydration_preferences").select().limit(1).execute().value
                }
                return rows.first
            }
            load(\.events) { try await client.from("events").select().order("start_date", ascending: false).limit(180).execute().value }
            load(\.mealPresets) {
                let rows: [MealPreset] = try await self.loadOwnedRows(client: client, table: "meal_presets", ownerID: ownerID)
                return rows.filter { !$0.archived }
            }
            load(\.loggedMeals) { try await self.loadOwnedRows(client: client, table: "logged_meals", ownerID: ownerID) }
            load(\.snapshots) { try await self.loadOwnedRows(client: client, table: "rpg_snapshots", ownerID: ownerID, orderBy: "date", ascending: false) }
            load(\.healthMetrics) { try await self.loadOwnedRows(client: client, table: "health_metrics", ownerID: ownerID, orderBy: "date", ascending: false) }
            load(\.fitnessEvidence) {
                try await self.optionalSchemaRows {
                    try await Self.collectPaginatedRows { range in
                        try await client
                            .from("fitness_evidence").select()
                            .eq("user_id", value: ownerID)
                            .order("measured_at", ascending: false)
                            .order("id", ascending: true)
                            .range(from: range.lowerBound, to: range.upperBound)
                            .execute()
                            .value
                    }
                }
            }
            load(\.importedActivities) {
                try await Self.collectPaginatedRows { range in
                    try await client
                        .from("imported_activities")
                        .select()
                        .eq("user_id", value: ownerID)
                        .order("date", ascending: false)
                        .order("id", ascending: false)
                        .range(from: range.lowerBound, to: range.upperBound)
                        .execute()
                        .value
                }
            }
            load(\.progressPhotos) { try await client.from("progress_photos").select().order("local_date", ascending: false).limit(ProgressPhotoEngine.pageSize).execute().value }
            load(\.orbitRoutes) { try await client.from("orbit_routes").select().order("updated_at", ascending: false).limit(120).execute().value }
            load(\.orbitRuns) { try await self.loadOrbitRuns(client: client, ownerID: ownerID, held: heldRuns) }
            load(\.orbitShoes) { try await client.from("orbit_shoes").select().order("updated_at", ascending: false).limit(80).execute().value }
            load(\.orbitSegments) { try await client.from("orbit_segments").select().order("updated_at", ascending: false).limit(240).execute().value }
            load(\.orbitPosters) { try await client.from("orbit_posters").select().order("created_at", ascending: false).limit(180).execute().value }
            load(\.orbitInductions) { try await client.from("orbit_inductions").select().order("updated_at", ascending: false).limit(20).execute().value }
            load(\.orbitCampaigns) { try await client.from("orbit_campaigns").select().order("updated_at", ascending: false).limit(20).execute().value }
            load(\.orbitCampaignSessions) { try await client.from("orbit_campaign_sessions").select().order("date").limit(800).execute().value }
            group.addTask {
                let (foods, preferences, presetItems, entries, plan) = try await self.loadFoods(client: client, ownerID: ownerID)
                return {
                    $0.foundMealPlan = plan
                    $0.foods = foods
                    $0.foodPreferences = preferences
                    $0.mealPresetItems = presetItems
                    $0.loggedFoodEntries = entries
                }
            }

            var data = DashboardData()
            data.accountCreation = .init(userID: ownerID, date: user.createdAt)
            data.hasCompleteMealHistory = true
            for try await part in group { part(&data) }
            return data
        }
    }

    /// The newest foods, and every older one that a favourite, a saved meal, a logged meal or the meal plan still names.
    private func loadFoods(
        client: SupabaseClient, ownerID: UUID
    ) async throws -> (
        foods: [Food], preferences: [FoodPreference], presetItems: [MealPresetItem], entries: [LoggedFoodEntry], plan: FoundMealPlan?
    ) {
        async let recentFoods: [Food] = client.from("foods").select().order("updated_at", ascending: false).order("id").limit(250).execute().value
        async let foodPreferences: [FoodPreference] = loadOwnedRows(client: client, table: "food_preferences", ownerID: ownerID)
        async let mealPresetItems: [MealPresetItem] = loadOwnedRows(client: client, table: "meal_preset_items", ownerID: ownerID)
        async let loggedFoodEntries: [LoggedFoodEntry] = loadOwnedRows(client: client, table: "logged_food_entries", ownerID: ownerID)
        async let mealPlan = findMealPlan(client: client, ownerID: ownerID)

        let preferences = try await foodPreferences
        let presetItems = try await mealPresetItems
        let foodEntries = try await loggedFoodEntries
        let plan = try await mealPlan
        let requiredFoodIDs = Set(
            preferences.filter { $0.userID == ownerID }.map(\.foodID)
                + presetItems.filter { $0.userID == ownerID }.map(\.foodID)
                + foodEntries.filter { $0.userID == ownerID }.compactMap(\.foodID)
                + ((plan?.row?.plan).flatMap(PlanRecord.read)?.foreignFoods ?? [])
        )
        let foods = try await FoodLibraryHydration.complete(
            initial: recentFoods, ownerID: ownerID, referencedIDs: requiredFoodIDs
        ) { request in
            let query = switch request.scope {
            case .owned:
                client.from("foods").select().eq("owner_user_id", value: request.ownerID)
            case .referenced(let ids):
                client.from("foods").select().in("id", values: ids.map(\.uuidString))
                    .or("owner_user_id.is.null,owner_user_id.eq.\(request.ownerID.uuidString)")
            }
            return try await query
                .order("id")
                .range(from: request.range.lowerBound, to: request.range.upperBound)
                .execute().value
        }
        return (foods, preferences, presetItems, foodEntries, plan)
    }

    private func findMealPlan(client: SupabaseClient, ownerID: UUID) async throws -> FoundMealPlan? {
        struct Access: Decodable { let allowed: Bool }
        async let rows: [PlanRow] = optionalSchemaRows {
            try await client.from("meal_plans").select("id,revision,plan").eq("user_id", value: ownerID)
                .is("ended_at", value: nil).limit(1).execute().value
        }
        let access: Access? = try? await client.rpc("meal_plan_my_access").execute().value
        let row = try await rows.first
        // No row and no answer about access: the server does not know meal plans, which is not the same as having none.
        guard row != nil || access != nil else { return nil }
        return FoundMealPlan(row: row, allowed: access?.allowed ?? true)
    }

    /// What the person answered for their newest plan, ended or not.
    func lastPlanTools(ownerID: UUID) async throws -> [String]? {
        struct Row: Decodable { let tools: [String]? }
        guard let client else { throw APEXServiceError.configurationMissing }
        let rows: [Row] = try await client.from("meal_plans").select("tools:plan->answers->appliances").eq("user_id", value: ownerID)
            .order("created_at", ascending: false).limit(1).execute().value
        return rows.first?.tools
    }

    /// `revision` is the one the plan was changed from. An older one is refused with the newest plan.
    func saveMealPlan(_ change: PlanRecord.Change, revision: Int) async throws -> PlanReply {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable { let p_id: UUID; let p_revision: Int; let p_plan: JSONValue }
        struct Reply: Decodable { let accepted: Bool; let row: PlanRow? }
        do {
            let reply: Reply = try await client.rpc("save_meal_plan", params: Params(
                p_id: change.id, p_revision: revision, p_plan: change.plan)).execute().value
            if reply.accepted, let row = reply.row { return .saved(row) }
            return .refused(reply.row)
        } catch let error as PostgrestError where error.message == "premium_required" {
            return .closed
        }
    }

    func endMealPlan(_ id: UUID) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        try await client.rpc("end_meal_plan", params: ["p_id": id.uuidString]).execute()
    }

    /// A run without its track. Every edit moves `updated_at`; a removed route, marathon day or shoe only
    /// clears its link.
    private struct OrbitRunState: Decodable, Identifiable, Sendable {
        static let columns = "id,updated_at,route_id,campaign_session_id,shoe_id"
        let id: UUID
        let updated_at: String
        let route_id: UUID?
        let campaign_session_id: UUID?
        let shoe_id: UUID?

        func isHeld(as run: OrbitRunRecord) -> Bool {
            !run.samples.isEmpty && route_id == run.routeID && campaign_session_id == run.campaignSessionID
                && shoe_id == run.shoeID
                && (updated_at == run.updatedAt || ExternalWorkoutImport.parseTimestamp(updated_at)
                    .map { $0 == ExternalWorkoutImport.parseTimestamp(run.updatedAt) } == true)
        }
    }

    /// A track is several thousand points and never changes, so only runs that are new or changed are downloaded.
    private func loadOrbitRuns(client: SupabaseClient, ownerID: UUID, held: [OrbitRunRecord]) async throws -> [OrbitRunRecord] {
        let states: [OrbitRunState] = try await loadOwnedRows(client: client, table: "orbit_runs", ownerID: ownerID,
            orderBy: "local_date", ascending: false, columns: OrbitRunState.columns)
        let mine = Dictionary(held.filter { $0.userID == ownerID }.map { ($0.id, $0) }) { first, _ in first }
        var runs: [UUID: OrbitRunRecord] = [:]
        for state in states {
            if let run = mine[state.id], state.isHeld(as: run) { runs[state.id] = run }
        }
        let missing = states.map(\.id).filter { runs[$0] == nil }
        for start in stride(from: 0, to: missing.count, by: 20) {
            let rows: [OrbitRunRecord] = try await client.from("orbit_runs").select().eq("user_id", value: ownerID)
                .in("id", values: missing[start..<min(start + 20, missing.count)].map(\.uuidString))
                .execute().value
            for run in rows { runs[run.id] = run }
        }
        return states.compactMap { runs[$0.id] }
    }

    private func loadOwnedRows<Row: Decodable & Sendable & Identifiable>(
        client: SupabaseClient,
        table: String,
        ownerID: UUID,
        orderBy: String? = nil,
        ascending: Bool = true,
        columns: String = "*"
    ) async throws -> [Row] {
        try await Self.collectPaginatedRows { range in
            let query = client.from(table).select(columns).eq("user_id", value: ownerID)
            if let orderBy { _ = query.order(orderBy, ascending: ascending) }
            return try await query.order("id")
                .range(from: range.lowerBound, to: range.upperBound)
                .execute().value
        }
    }

    private func loadAllWorkoutSessions(client: SupabaseClient, ownerID: UUID) async throws -> [WorkoutSession] {
        try await Self.collectPaginatedRows { range in
            try await client
                .from("workout_sessions")
                .select()
                .eq("user_id", value: ownerID)
                .order("date", ascending: false)
                .order("id", ascending: false)
                .range(from: range.lowerBound, to: range.upperBound)
                .execute()
                .value
        }
    }

    private func loadAllWorkoutLogs(client: SupabaseClient, ownerID: UUID) async throws -> [WorkoutLog] {
        try await Self.collectPaginatedRows { range in
            try await client
                .from("workout_logs")
                .select()
                .eq("user_id", value: ownerID)
                .order("created_at", ascending: false)
                .order("id", ascending: false)
                .range(from: range.lowerBound, to: range.upperBound)
                .execute()
                .value
        }
    }

    func upsert<T: Encodable & Sendable>(_ value: T, table: String, onConflict: String? = nil) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        if table == "profile" {
            let payload = try RemoteProfilePayload(value)
            if let onConflict {
                try await client.from(table).upsert(payload, onConflict: onConflict).execute()
            } else {
                try await client.from(table).upsert(payload).execute()
            }
            return
        }
        if let onConflict {
            try await client.from(table).upsert(value, onConflict: onConflict).execute()
        } else {
            try await client.from(table).upsert(value).execute()
        }
    }

    func delete(table: String, id: UUID) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        try await client.from(table).delete().eq("id", value: id.uuidString).execute()
    }

    func recordUserFitnessEvidence(
        _ evidence: NormalizedFitnessEvidence
    ) async throws -> FitnessEvidenceRecord {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        guard evidence.confidence == .low,
              evidence.source == .structuredSelfReport
                || evidence.source == .userEnteredExternalResult else {
            throw FitnessEvidenceRecordingError.trustedSourceRequiresIngestion
        }
        return try await client
            .rpc("record_user_fitness_evidence", params: RecordUserFitnessEvidenceParameters(evidence))
            .execute()
            .value
    }

    /// Without a sign-in a request goes out as nobody, and a removal sent as nobody is answered with success.
    private func requireSignIn(of ownerID: UUID?) async throws {
        guard let client, let ownerID else { return }
        guard try await client.auth.session.user.id == ownerID else { throw CancellationError() }
    }

    /// Rows of one table that fill the same columns, in one request: the server takes all of them or none.
    func replay(together operations: [OfflineOperation], ownerID: UUID) async throws {
        assertRemoteMutationAllowed()
        try await requireSignIn(of: ownerID)
        guard let first = operations.first else { return }
        let rows = try operations.map { operation in
            guard let payload = operation.payload else { throw APEXServiceError.invalidOfflineOperation }
            return try JSONDecoder().decode(JSONValue.self, from: payload)
        }
        try await upsert(rows, table: first.table, onConflict: first.onConflict)
    }

    /// Writes only what changed into a row that all devices of a person share.
    /// shortcut: the add-ons are read and written in two requests, so two devices that change different add-ons within the
    /// same moment can still lose one; a server function that lays them over the row is the next step.
    private func save(_ changes: RowChanges, of operation: OfflineOperation) async throws {
        struct Stored: Decodable { let addons: RowChanges.Fields? }
        struct Saved: Decodable { let user_id: UUID }
        let row = try operation.fields()
        guard let client, let owner = row["user_id"]?.stringValue else { throw APEXServiceError.invalidOfflineOperation }
        let stored: [Stored] = changes.addons.isEmpty ? [] : try await client.from(operation.table)
            .select("addons").eq("user_id", value: owner).execute().value
        let values = changes.values(of: row, over: stored.first?.addons ?? [:])
        guard !values.isEmpty else { return }
        let saved: [Saved] = try await client.from(operation.table).update(values)
            .eq("user_id", value: owner).select("user_id").execute().value
        // The account has no such row yet.
        if saved.isEmpty { try await upsert(row, table: operation.table, onConflict: operation.onConflict) }
    }

    func replay(_ operation: OfflineOperation, ownerID: UUID? = nil) async throws {
        assertRemoteMutationAllowed()
        try await requireSignIn(of: ownerID)
        switch operation.kind {
        case .upsert:
            guard let payload = operation.payload else { throw APEXServiceError.invalidOfflineOperation }
            let value = try JSONDecoder().decode(JSONValue.self, from: payload)
            if operation.insertOnly == true, let client {
                try await client.from(operation.table)
                    .upsert(value, onConflict: operation.onConflict, ignoreDuplicates: true).execute()
            } else if let changes = operation.changes {
                try await save(changes, of: operation)
            } else {
                try await upsert(value, table: operation.table, onConflict: operation.onConflict)
            }
        case .delete:
            guard let id = operation.recordID else { throw APEXServiceError.invalidOfflineOperation }
            try await delete(table: operation.table, id: id)
        case .rpc:
            guard let function = operation.rpcFunction, let payload = operation.payload, let client
            else { throw APEXServiceError.invalidOfflineOperation }
            if function == "save_meal_preset", let ownerID,
               let request = try? JSONDecoder().decode(MealPresetRPCPayload.self, from: payload) {
                _ = try await saveMealPreset(preset: request.pPreset, items: request.pItems,
                                             expectedVersion: request.pExpectedVersion, ownerID: ownerID)
                return
            }
            let params = try JSONDecoder().decode(JSONValue.self, from: payload)
            try await client.rpc(function, params: params).execute()
        }
    }

    func lookupFood(barcode: String) async throws -> FoodLookupEnvelope {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await client.functions.invoke(
            "food-lookup",
            options: .init(body: ["barcode": barcode])
        )
    }

    /// An exercise name in the workout voice, made once by the server and kept there for every phone.
    func workoutVoiceClip(name: String, spoken: String, language: String) async throws -> Data {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await client.functions.invoke(
            "workout-voice",
            options: .init(body: ["name": name, "spoken": spoken, "language": language])
        ) { data, _ in data }
    }

    func searchFoods(query: String) async throws -> FoodLookupEnvelope {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await client.functions.invoke(
            "food-lookup",
            options: .init(body: ["query": query])
        )
    }

    func loadMealEditSnapshot(_ id: UUID) async throws -> MealEditSnapshot? {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await client.rpc("get_meal_edit_snapshot", params: ["p_meal_id": id.uuidString]).execute().value
    }

    func logStructuredMeal(
        meal: StructuredMealRequest,
        entries: [StructuredFoodEntryRequest]
    ) async throws -> UUID {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let params = StructuredMealRPCPayload(pMeal: meal, pEntries: entries)
        return try await client.rpc("log_structured_meal", params: params).execute().value
    }

    func deleteStructuredMeal(_ id: UUID, expectedVersion: String) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let _: Bool = try await client
            .rpc("delete_structured_meal_checked", params: ["p_meal_id": id.uuidString, "p_expected_meal_version": expectedVersion])
            .execute()
            .value
    }

    func saveMealPreset(
        preset: MealPresetRequest,
        items: [MealPresetItemRequest],
        expectedVersion: Int,
        ownerID: UUID
    ) async throws -> UUID {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let params = MealPresetRPCPayload(
            pPreset: preset,
            pItems: items,
            pExpectedVersion: expectedVersion
        )
        do {
            return try await client.rpc("save_meal_preset", params: params).execute().value
        } catch let error as PostgrestError where error.message == SyncFailurePolicy.presetConflict {
            let saved: [MealPreset] = try await client.from("meal_presets").select()
                .eq("user_id", value: ownerID).eq("id", value: preset.id).execute().value
            guard let row = saved.first else { throw error }
            let foods: [MealPresetItem] = try await client.from("meal_preset_items").select()
                .eq("user_id", value: ownerID).eq("preset_id", value: preset.id).execute().value
            guard params.matches(row, items: foods, owner: ownerID) else { throw error }
            return row.id
        }
    }

    func deleteMealPreset(_ id: UUID) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let _: Bool = try await client
            .rpc("delete_meal_preset", params: ["p_preset_id": id.uuidString])
            .execute()
            .value
    }

    func loadCoachContext() async throws -> CoachAccountContext {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await client.rpc("coach_get_my_context").execute().value
    }

    func loadCoachRoster(query: String = "") async throws -> [CoachRosterEntry] {
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable { let p_query: String? }
        return try await client
            .rpc("coach_get_roster", params: Params(p_query: query.isEmpty ? nil : query))
            .execute()
            .value
    }

    func createCoachInvitation(
        email: String,
        scopes: Set<CoachConsentScope>,
        visualProgressRequested: Bool
    ) async throws -> CoachInvitationReceipt {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable {
            let p_email: String
            let p_scopes: [String]
            let p_visual_progress_requested: Bool
        }
        return try await client.rpc("coach_create_invitation", params: Params(
            p_email: email,
            p_scopes: scopes.map(\.rawValue).sorted(),
            p_visual_progress_requested: visualProgressRequested
        )).execute().value
    }

    func previewCoachInvitation(token: String) async throws -> CoachInvitationPreview {
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable { let p_token: String }
        return try await client
            .rpc("coach_preview_invitation", params: Params(p_token: token))
            .execute()
            .value
    }

    func acceptCoachInvitation(
        token: String,
        scopes: Set<CoachConsentScope>,
        visualProgressConsent: Bool
    ) async throws -> CoachAccountContext {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable {
            let p_token: String
            let p_scopes: [String]
            let p_visual_progress_consent: Bool
        }
        return try await client.rpc("coach_accept_invitation", params: Params(
            p_token: token,
            p_scopes: scopes.map(\.rawValue).sorted(),
            p_visual_progress_consent: visualProgressConsent
        )).execute().value
    }

    func loadCoachClientOverview(relationshipID: UUID) async throws -> CoachClientOverview {
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable { let p_relationship_id: UUID }
        return try await client
            .rpc("coach_get_client_overview", params: Params(p_relationship_id: relationshipID))
            .execute()
            .value
    }

    func saveCoachPlan(
        relationshipID: UUID,
        plan: CoachPlanDraft,
        expectedVersion: Int,
        publish: Bool
    ) async throws -> CoachPlanVersionReceipt {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable {
            let p_relationship_id: UUID
            let p_plan: CoachPlanDraft
            let p_expected_version: Int
        }
        let function = publish ? "coach_publish_plan" : "coach_save_plan_draft"
        return try await client.rpc(function, params: Params(
            p_relationship_id: relationshipID,
            p_plan: plan,
            p_expected_version: expectedVersion
        )).execute().value
    }

    func acknowledgeCoachPlan(planVersionID: UUID) async throws -> Bool {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable { let p_plan_version_id: UUID }
        return try await client
            .rpc("client_acknowledge_coach_plan", params: Params(p_plan_version_id: planVersionID))
            .execute()
            .value
    }

    func activateCoachPlan(planVersionID: UUID) async throws -> CoachPlanActivationReceipt {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable { let p_plan_version_id: UUID }
        return try await client
            .rpc("client_activate_coach_plan", params: Params(p_plan_version_id: planVersionID))
            .execute()
            .value
    }

    func updateCoachScopes(
        relationshipID: UUID,
        scopes: Set<CoachConsentScope>,
        visualProgressConsent: Bool
    ) async throws -> CoachAccountContext {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable {
            let p_relationship_id: UUID
            let p_scopes: [String]
            let p_visual_progress_consent: Bool
        }
        return try await client.rpc("client_update_coach_scopes", params: Params(
            p_relationship_id: relationshipID,
            p_scopes: scopes.map(\.rawValue).sorted(),
            p_visual_progress_consent: visualProgressConsent
        )).execute().value
    }

    func endCoachRelationship(relationshipID: UUID) async throws -> Bool {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        struct Params: Encodable, Sendable { let p_relationship_id: UUID }
        return try await client
            .rpc("end_coach_relationship", params: Params(p_relationship_id: relationshipID))
            .execute()
            .value
    }

    /// Asks for the whole schema, as the website does. The server then listens to whatever it publishes. Asked for by name, one
    /// table it does not publish makes it refuse all of them.
    func startRealtime(onSignal: @escaping @Sendable (LiveSignal) -> Void) async throws {
        guard let client else { throw APEXServiceError.configurationMissing }
        await stopRealtime()
        #if DEBUG
        if let debugLiveChannel { return debugLiveChannel.open(onSignal) }
        #endif
        _ = try await client.auth.session
        await client.realtimeV2.connect()
        let channel = client.realtimeV2.channel("apex-native-\(UUID().uuidString.lowercased())")
        realtimeChannel = channel
        realtimeCallbacks = [
            channel.onPostgresChange(AnyAction.self, schema: "public") { LiveSignal($0.rawMessage).map(onSignal) },
            // A refusal is no error of `subscribeWithError`. It only comes as a message like this.
            channel.onSystem { LiveSignal($0).map(onSignal) }
        ]
        do {
            try await channel.subscribeWithError()
        } catch {
            await stopRealtime()
            throw error
        }
        // The library leaves a channel the server closed, and some closed connections, as they are. After a lost one it joins again.
        realtimeCallbacks += [
            channel.onStatusChange { if $0 == .unsubscribed { onSignal(.ended) } },
            client.realtimeV2.onStatusChange { if $0 == .disconnected { onSignal(.ended) } }
        ]
    }

    /// The library connects or joins by itself.
    var isJoiningLive: Bool {
        #if DEBUG
        if let debugLiveChannel { return debugLiveChannel.isJoining() }
        #endif
        return client?.realtimeV2.status == .connecting || realtimeChannel?.status == .subscribing
    }

    func stopRealtime() async {
        realtimeCallbacks.removeAll()
        guard let channel = realtimeChannel else { return }
        realtimeChannel = nil
        await channel.unsubscribe()
        // One that is only unsubscribed joins again with the next connection.
        await client?.realtimeV2.removeChannel(channel)
    }

    func uploadProgressPhoto(
        row: ProgressPhoto,
        original: Data,
        thumbnail: Data
    ) async throws {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let bucket = client.storage.from("apex-progress")
        do {
            try await bucket.upload(
                row.storagePath,
                data: original,
                options: .init(cacheControl: "31536000", contentType: "image/jpeg", upsert: false)
            )
            try await bucket.upload(
                row.thumbnailPath,
                data: thumbnail,
                options: .init(cacheControl: "31536000", contentType: "image/jpeg", upsert: false)
            )
            try await upsert(row, table: "progress_photos", onConflict: "user_id,client_idempotency_key")
        } catch {
            _ = try? await bucket.remove(paths: [row.storagePath, row.thumbnailPath])
            throw error
        }
    }

    /// Upload a prepared avatar and return the path it was stored at.
    ///
    /// Overwrites in place rather than accumulating one file per change: a
    /// profile picture has exactly one current value, and old ones are not
    /// history anybody wants kept.
    func uploadAvatar(userID: UUID, data: Data) async throws -> String {
        assertRemoteMutationAllowed()
        guard let client else { throw APEXServiceError.configurationMissing }
        let path = "\(userID.uuidString.lowercased())/avatar.jpg"
        try await client.storage.from("apex-progress").upload(
            path,
            data: data,
            options: .init(cacheControl: "3600", contentType: "image/jpeg", upsert: true)
        )
        return path
    }

    /// The next page of progress photos older than the ones already loaded.
    func loadEarlierProgressPhotos(
        ownerID: UUID,
        firstPage: [ProgressPhoto],
        earlier: [ProgressPhoto]
    ) async throws -> (photos: [ProgressPhoto], reachedEnd: Bool) {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await ProgressPhotoEngine.earlierPage(firstPage: firstPage, earlier: earlier) { day, limit in
            try await client
                .from("progress_photos")
                .select()
                .eq("user_id", value: ownerID)
                .lte("local_date", value: day)
                .order("local_date", ascending: false)
                .order("id", ascending: false)
                .limit(limit)
                .execute()
                .value
        }
    }

    func signedProgressURL(path: String, expiresIn: Int = 3_600) async throws -> URL {
        guard let client else { throw APEXServiceError.configurationMissing }
        return try await client.storage
            .from("apex-progress")
            .createSignedURL(path: path, expiresIn: expiresIn)
    }
}

enum APEXServiceError: LocalizedError {
    case configurationMissing
    case invalidOfflineOperation
    case incompleteFood
    case staleMeal

    var errorDescription: String? {
        switch self {
        case .configurationMissing:
            "The native Supabase configuration is missing."
        case .invalidOfflineOperation:
            "A queued offline change could not be decoded."
        case .incompleteFood:
            "This food does not contain enough portion or nutrition data to log accurately."
        case .staleMeal:
            "This meal changed or its full ingredient list is unavailable. Refresh and reopen it before editing."
        }
    }
}

/// What the server and the system answer are English sentences for developers. This is the sentence a person reads,
/// as a key of the language tables, or nil for cancelled work: the account changed or the screen closed.
enum AuthFailureCopy {
    static func key(for error: any Error) -> String? {
        switch error {
        case is CancellationError: return nil
        case let error as URLError:
            return error.code == .cancelled ? nil : "Could not reach FITR MAX. Try again when you are online."
        case APEXServiceError.configurationMissing, APEXServiceError.invalidOfflineOperation: break
        case is APEXServiceError, is StructuredMealDeletionError, is HealthWaterWriteError,
             is WatchHydrationPreferences.ValidationError, is CustomWorkoutLifecycle.Error, is OrbitRouteError,
             is OrbitPosterError, is OrbitGPXError, is VisualProgressError:
            // The app's own errors are written for the person already.
            return error.localizedDescription
        case let error as AuthError: return signInKey(for: error)
        case let error as PostgrestError:
            if let refusal = refusal(error.message) { return refusal }
        case let error as FailedOfflineOperation:
            return refusal(error.reason)
                ?? "FITR MAX could not sync that change. Please try again after refreshing your account."
        default: break
        }
        return "That did not work. Please try again in a moment."
    }

    /// Refusals of the database that tell a person what to do. All others are for developers.
    private static func refusal(_ message: String) -> String? {
        switch message {
        case SyncFailurePolicy.presetConflictHelp, "This meal changed. Reopen it before saving.",
             "This meal changed. Reopen it before removing it.",
             "Reopen this meal to load every ingredient before saving.": message
        case SyncFailurePolicy.presetConflict: SyncFailurePolicy.presetConflictHelp
        case "authentication required", "Authentication required", "Authentication is required": "Sign in again to continue."
        case "sign in with the invited email address": "Sign in with the email address your coach invited."
        case "invitation is invalid", "invitation is unavailable", "invitation has expired":
            "This invitation is no longer valid. Ask your coach for a new one."
        case "client already has a live coach relationship":
            "You already have a coach. End that connection before you accept a new invitation."
        case "coach has no sponsored seat available", "no sponsored seat available": "No sponsored seat is free right now."
        case "valid invitee email required": "This email address cannot be used. Check it or try another one."
        case "plan changed on another device": "This plan changed on another device. Reopen it before saving."
        default: nil
        }
    }

    private static func signInKey(for error: AuthError) -> String {
        if case .pkceGrantCodeExchange = error { return "This link is no longer valid. Request a new one." }
        if case .implicitGrantRedirect = error { return "This link is no longer valid. Request a new one." }
        return switch error.errorCode {
        case .invalidCredentials: "The email address or password is incorrect."
        case .emailNotConfirmed: "Confirm your email first. Open the link we sent you, then sign in here."
        case .userAlreadyExists, .emailExists: "This email address already has an account. Sign in instead."
        case .weakPassword: "Choose a longer password that is hard to guess."
        case .samePassword: "Choose a password that is different from your old one."
        case ErrorCode("email_address_invalid"), .emailAddressNotAuthorized:
            "This email address cannot be used. Check it or try another one."
        case .validationFailed: "Check your email address and password, then try again."
        case .signupDisabled: "New accounts cannot be created right now. Please try again later."
        case .overRequestRateLimit, .overEmailSendRateLimit: "Too many attempts. Wait a few minutes, then try again."
        case .otpExpired, .flowStateExpired, .flowStateNotFound, .badCodeVerifier:
            "This link is no longer valid. Request a new one."
        case .sessionNotFound, .sessionExpired, .refreshTokenNotFound, .refreshTokenAlreadyUsed, .badJWT, .invalidJWT,
             .reauthenticationNeeded:
            "Sign in again to continue."
        case .userBanned: "This account is blocked and cannot sign in."
        default: "That did not work. Please try again in a moment."
        }
    }
}
