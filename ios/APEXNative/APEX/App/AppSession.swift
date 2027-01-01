import Foundation
import Observation
import OSLog
import Supabase
import UIKit
import CoreFoundation

struct AccountGenerationGate: Sendable {
    private(set) var token: UInt64 = 0

    mutating func advance() {
        token &+= 1
    }

    func accepts(_ candidate: UInt64) -> Bool {
        candidate == token
    }
}

/// The account whose settings row this session has loaded from the server. A row restored
/// from the offline cache can be older than the server's, so a whole-row save the person
/// did not ask for waits until the server's copy is on screen.
struct ServerSettingsGate: Sendable {
    /// An Apple Health read, as the change it makes to the settings addons.
    typealias HealthRead = @Sendable (inout [String: JSONValue]) -> Void

    private var ownerID: UUID?
    // shortcut: reads wait one by one, a few an hour while the server's row is not in memory;
    // merge them per day if a session ever stays that way for weeks.
    private var waitingReads: [HealthRead] = []
    /// A plan is saved in several writes, each with its own settings row. A copy sent beside them is older, and
    /// when it arrives last the plan's marks are gone. It waits for the next load.
    var savesPlan = false

    /// Opens the gate for the account whose server row is now in memory. Health reads that
    /// waited are re-applied to that row; the addons to send come back, or nil when nothing changed.
    @discardableResult
    mutating func serverCopyLoaded(for ownerID: UUID?, addons: [String: JSONValue]? = nil) -> [String: JSONValue]? {
        self.ownerID = ownerID
        guard ownerID != nil, !savesPlan, let addons, !waitingReads.isEmpty else { return nil }
        var carried = addons
        for read in waitingReads { read(&carried) }
        waitingReads = []
        return carried == addons ? nil : carried
    }

    mutating func reset() {
        self = ServerSettingsGate()
    }

    /// Changes made elsewhere stop arriving once the app is off screen, so the row in memory
    /// counts as older until the next load. Reads that wait are kept.
    mutating func serverCopyAged() {
        ownerID = nil
    }

    func allowsSave(for ownerID: UUID) -> Bool {
        self.ownerID == ownerID && !savesPlan
    }

    /// Whether a Health read already applied in memory is sent now. Over an older row it waits,
    /// so the phone's copy never replaces settings changed on the website since.
    mutating func sends(_ read: @escaping HealthRead, for ownerID: UUID) -> Bool {
        if allowsSave(for: ownerID) { return true }
        waitingReads.append(read)
        return false
    }
}

/// An opaque proof of which authenticated account initiated a UI action.
/// Views capture it synchronously, before creating an unstructured Task, so
/// delayed work can never adopt whichever account happens to be active later.
struct AccountOperationLease: Sendable, Equatable {
    let ownerID: UUID
    fileprivate let generation: UInt64
}

enum StructuredMealDeletionError: LocalizedError, Equatable {
    case targetChanged
    case durabilityUnavailable

    var errorDescription: String? {
        switch self {
        case .targetChanged:
            "That meal changed before it could be removed. Refresh and try again."
        case .durabilityUnavailable:
            "That meal could not be removed safely. Refresh and try again."
        }
    }
}

enum ConfirmedMealDeletionPersistence {
    enum Outcome: Equatable {
        case remote
        case queued
    }

    /// A confirmed destructive edit is complete only when its local snapshot
    /// is durable and the server either accepted it or the outbox retained it.
    @MainActor
    static func persist(
        local: @MainActor () async throws -> Void,
        remote: @MainActor () async throws -> Void,
        enqueue: @MainActor () async throws -> Void
    ) async throws -> Outcome {
        do {
            try await local()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw StructuredMealDeletionError.durabilityUnavailable
        }

        return try await synchronize(remote: remote, enqueue: enqueue)
    }

    @MainActor
    static func synchronize(
        remote: @MainActor () async throws -> Void,
        enqueue: @MainActor () async throws -> Void
    ) async throws -> Outcome {
        do {
            try await remote()
            return .remote
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            do {
                try await enqueue()
                return .queued
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw StructuredMealDeletionError.durabilityUnavailable
            }
        }
    }

    @MainActor
    static func persistMergedBeforePublishing(
        snapshot: @MainActor () -> (revision: UInt64, dashboard: DashboardData),
        merge: @MainActor (DashboardData) throws -> DashboardData,
        persist: @MainActor (DashboardData) async throws -> Void
    ) async throws -> DashboardData {
        while true {
            let base = snapshot()
            let proposed = try merge(base.dashboard)
            do {
                try await persist(proposed)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as StructuredMealDeletionError {
                throw error
            } catch {
                throw StructuredMealDeletionError.durabilityUnavailable
            }
            guard snapshot().revision == base.revision else { continue }
            return proposed
        }
    }
}

struct StructuredMealDeletionScope: Sendable, Equatable {
    let ownerID: UUID
    let mealID: UUID
    let localDate: String

    init?(meal: LoggedMeal, ownerID: UUID) {
        guard meal.userID == ownerID else { return nil }
        self.ownerID = ownerID
        mealID = meal.id
        localDate = meal.localDate
    }

    func removeConfirmedMeal(from data: inout DashboardData) throws {
        let currentTargets = data.loggedMeals.filter { meal in
            meal.id == mealID && meal.userID == ownerID
        }
        guard currentTargets.count == 1,
              currentTargets[0].localDate == localDate else {
            throw StructuredMealDeletionError.targetChanged
        }
        data.loggedMeals.removeAll { meal in
            meal.id == mealID
                && meal.userID == ownerID
                && meal.localDate == localDate
        }
        data.loggedFoodEntries.removeAll { entry in
            entry.mealID == mealID && entry.userID == ownerID
        }
    }
}

enum StructuredNutritionDayProjection {
    static func apply(
        date: String,
        ownerID: UUID,
        to data: inout DashboardData
    ) {
        let meals = data.loggedMeals.filter {
            $0.userID == ownerID && $0.localDate == date
        }
        let existing = data.dailyLogs.first {
            $0.userID == ownerID && $0.date == date
        }
        let manualKcal = existing?.nutritionSource == "manual" ? existing?.kcal : existing?.manualKcal
        let manualProtein = existing?.nutritionSource == "manual" ? existing?.proteinG : existing?.manualProteinG
        let manualFat = existing?.nutritionSource == "manual" ? existing?.fatG : existing?.manualFatG
        let manualCarbs = existing?.nutritionSource == "manual" ? existing?.carbsG : existing?.manualCarbsG
        let row = DailyLog(
            id: existing?.id ?? APEXStableID.scopedUUID(
                namespace: "daily-log",
                date: date,
                userID: ownerID
            ),
            userID: ownerID,
            date: date,
            kcal: meals.isEmpty ? manualKcal : Int(meals.reduce(0) { $0 + $1.totalKcal }.rounded()),
            proteinG: meals.isEmpty ? manualProtein : Int(meals.reduce(0) { $0 + $1.totalProteinG }.rounded()),
            fatG: meals.isEmpty ? manualFat : Int(meals.reduce(0) { $0 + $1.totalFatG }.rounded()),
            carbsG: meals.isEmpty ? manualCarbs : Int(meals.reduce(0) { $0 + $1.totalCarbsG }.rounded()),
            waterL: existing?.waterL ?? 0,
            estimatedTDEE: existing?.estimatedTDEE,
            computedPAL: existing?.computedPAL,
            activityMode: existing?.activityMode ?? "quick",
            weightKG: existing?.weightKG,
            nutritionSource: meals.isEmpty ? "manual" : "structured",
            manualKcal: manualKcal,
            manualProteinG: manualProtein,
            manualFatG: manualFat,
            manualCarbsG: manualCarbs
        )
        data.dailyLogs.removeAll {
            $0.userID == ownerID && $0.date == date
        }
        data.dailyLogs.append(row)
    }
}

struct StructuredMealDeletionChange: Sendable {
    let scope: StructuredMealDeletionScope
    private let removedMeal: LoggedMeal
    private let removedMealIndex: Int
    private let removedEntries: [LoggedFoodEntry]

    init(scope: StructuredMealDeletionScope, data: DashboardData) throws {
        let matches = data.loggedMeals.enumerated().filter { _, meal in
            meal.id == scope.mealID && meal.userID == scope.ownerID
        }
        guard matches.count == 1,
              matches[0].element.localDate == scope.localDate else {
            throw StructuredMealDeletionError.targetChanged
        }
        self.scope = scope
        removedMeal = matches[0].element
        removedMealIndex = matches[0].offset
        removedEntries = data.loggedFoodEntries.filter {
            $0.mealID == scope.mealID && $0.userID == scope.ownerID
        }
    }

    func deleting(from base: DashboardData) throws -> DashboardData {
        let currentMeals = base.loggedMeals.filter {
            $0.id == scope.mealID && $0.userID == scope.ownerID
        }
        let currentEntries = base.loggedFoodEntries.filter {
            $0.mealID == scope.mealID && $0.userID == scope.ownerID
        }
        guard currentMeals == [removedMeal],
              Set(currentEntries) == Set(removedEntries) else {
            throw StructuredMealDeletionError.targetChanged
        }

        var proposed = base
        try scope.removeConfirmedMeal(from: &proposed)
        StructuredNutritionDayProjection.apply(
            date: scope.localDate,
            ownerID: scope.ownerID,
            to: &proposed
        )
        return proposed
    }

    /// Restores only this change's rows over the latest dashboard. Unrelated
    /// nutrition, hydration, workout, and profile mutations stay intact.
    func restoring(in base: DashboardData) -> DashboardData {
        let targetExists = base.loggedMeals.contains {
            $0.id == scope.mealID && $0.userID == scope.ownerID
        }
        let targetEntriesExist = base.loggedFoodEntries.contains {
            $0.mealID == scope.mealID && $0.userID == scope.ownerID
        }
        guard targetExists == false, targetEntriesExist == false else { return base }

        var restored = base
        restored.loggedMeals.insert(
            removedMeal,
            at: min(removedMealIndex, restored.loggedMeals.endIndex)
        )
        restored.loggedFoodEntries.append(contentsOf: removedEntries)
        StructuredNutritionDayProjection.apply(
            date: scope.localDate,
            ownerID: scope.ownerID,
            to: &restored
        )
        return restored
    }
}

private struct SyncAccountBoundaryError: Error, Sendable {}

private enum AccountAccessValidationError: Error, Sendable {
    case invalidEnvelope
}

private struct PendingHydrationMutationRetry: Codable, Sendable {
    let mutation: HydrationCompanionMutation
}

typealias FoodSearchProvider = @Sendable (String) async throws -> FoodLookupEnvelope

@MainActor
@Observable
final class AppSession {
    @ObservationIgnored private var dashboardMutationRevision: UInt64 = 0
    var route: AppRoute = .launching
    /// The signed-in account waiting to say whether this iPhone's Apple Health and Watch are its own.
    var healthLinkQuestion: UUID?
    /// Apple Health has something new to ask. Its sheet waits for a quiet moment.
    var healthAccessWaits = false
    /// This phone reads nothing from Apple Health yet, so its sheet does not wait two minutes.
    @ObservationIgnored private(set) var healthWasNeverAsked = false
    /// The one thing that may open by itself now (`PopUps`). Only the portal's `popUpFlow` sets it.
    var popUp: PopUp?
    /// Shown briefly after a bespoke account signs in by email.
    var greetingPersona: Persona?
    /// The address a confirmation link was just sent to, if any. Held so the
    /// sign-up screen can say what happened rather than appear to do nothing.
    var awaitingConfirmationFor: String?
    /// Debug only: opens access recovery straight away for visual checking.
    var previewAccessRecovery = false
    var data: DashboardData = .empty {
        didSet {
            dashboardMutationRevision &+= 1
            recomputeBrain()
            updateWidgets()
            if data.profile?.userID != mealPlanMemory?.owner { openMealPlan() }
            tendMealPlanSoon()
        }
    }
    /// Written by AppSession+MealPlan.swift, like the six below it.
    var mealPlanMemory: MealPlanMemory? {
        didSet {
            let now = mealPlanMemory?.shown, before = oldValue?.shown
            if now?.plan != before?.plan || now?.allowed != before?.allowed { mealPlanChanged() }
        }
    }
    var planBook: (language: AppLanguage, book: Cookbook, words: Cookbook.Words)?
    /// Changes with the plan and with the words of the cookbook, so a view can wait for both.
    var planRevision = 0
    @ObservationIgnored var planTending: Task<Void, Never>?
    /// Another device saved the plan on screen, and brought it up to today with what it knows.
    @ObservationIgnored var isPlanHeard = false
    /// What this phone knew when it last looked at the plan.
    @ObservationIgnored var planTendedWith: (at: Date, facts: PlanFacts)?
    @ObservationIgnored let mealPlanQueue = SupplementMutationQueue()
    @ObservationIgnored var boxMemory: BoxMemory?
    /// The app's own session writes for the home screen and the lock screen. No other one has this.
    @ObservationIgnored var widgets: WidgetWriter?
    /// Changes whenever `data` does, so a view can wait for new data without comparing it.
    var dataRevision: UInt64 {
        _ = data
        return dashboardMutationRevision
    }
    private var coachRefreshRevision: UInt64 = 0
    var coachContext: CoachAccountContext = .empty
    /* Receipts from the interconnection engine, for the Avatar feed */
    var brainSynergies: [FBSynergyEvent] = []
    private(set) var avatarDomainScores: [String: Double] = [:]
    /// The last seven days as Health reads them, for the Avatar's needs card.
    private(set) var healthWeek: FBWeekHabit?
    @ObservationIgnored private var lastAvatarPublication: AvatarScorePublication?
    @ObservationIgnored private var avatarPublicationTask: Task<Void, Never>?
    /// Owner and day pairs this launch already sent; the column write is never retried in a loop.
    @ObservationIgnored private var recordedAvatarRulesDays = Set<String>()
    @ObservationIgnored private var brainRecomputing = false
    var isBusy = false
    var isRefreshing = false
    var alertMessage: String?

    /// Says in the app's own words what went wrong. Cancelled work says nothing and leaves an open message alone.
    func showAlert(for error: any Error) {
        if let key = AuthFailureCopy.key(for: error) { alertMessage = key }
    }
    var lastSyncAt: Date?
    var pendingSyncCount = 0
    var failedSyncCount = 0
    var failedSyncOperations: [FailedOfflineOperation] = []
    var navigationPath: [PortalDestination] = []
    /// Shared UI date survives Simple/Advanced navigation, never crosses accounts.
    var browsingDate = Date()
    @ObservationIgnored private var followedToday = Date().apexDateKey
    @ObservationIgnored private var browsingDateHeld = false


    private func updateSandboxPlanReceipt(planVersionID: UUID, activate: Bool, ownerID: UUID) throws {
        guard let plan = coachContext.currentPlan, plan.id == planVersionID,
              coachClientPolicy.canFollowCoachPlan else { throw CancellationError() }
        let updated = CoachCurrentPlan(id: plan.id, relationshipID: plan.relationshipID,
            version: plan.version, status: plan.status, title: plan.title,
            objective: plan.objective, coachNote: plan.coachNote, reviewDate: plan.reviewDate,
            checklist: plan.checklist, plan: plan.plan, publishedAt: plan.publishedAt,
            acknowledgedAt: plan.acknowledgedAt ?? Date().ISO8601Format(),
            activatedAt: activate ? Date().ISO8601Format() : plan.activatedAt)
        coachContext = CoachAccountContext(coach: coachContext.coach,
            sponsorship: coachContext.sponsorship, currentPlan: updated,
            capabilities: coachContext.capabilities)
        guard activate else { return }
        let slug = "coach"
        let previousIDs = Set(data.programs.filter { $0.slug == slug }.map(\.id))
        let previousDays = Set(data.programDays.filter { previousIDs.contains($0.programID) }.map(\.id))
        data.exercises.removeAll { previousDays.contains($0.programDayID) }
        data.programDays.removeAll { previousIDs.contains($0.programID) }
        data.programs.removeAll { previousIDs.contains($0.id) }
        let program = Program(id: UUID(), userID: ownerID, slug: slug, name: plan.title, description: plan.objective)
        data.programs.append(program)
        for (index, template) in plan.plan.sessions.enumerated() {
            let day = ProgramDay(id: template.id, userID: ownerID, programID: program.id,
                weekday: template.weekday, name: template.name, dayType: "coach",
                estimatedMinutes: template.estimatedMinutes, warmupNote: template.warmupNote, sortOrder: index)
            data.programDays.append(day)
            for (order, item) in template.exercises.enumerated() {
                data.exercises.append(Exercise(id: item.id, userID: ownerID, programDayID: day.id,
                    name: item.name, movementID: item.movementID, workGroupID: item.groupID,
                    workGroupPosition: item.groupPosition, sets: item.sets,
                    repMin: item.targetMin, repMax: item.targetMax, repUnit: item.unit, perSide: item.perSide,
                    restSeconds: item.restSeconds, tempoUp: item.tempoUpSeconds,
                    tempoDown: item.tempoDownSeconds, tempoPause: item.tempoPauseSeconds,
                    tempoNote: "", notes: item.notes, incrementKG: 1, isLite: false,
                    optional: item.optional, sortOrder: order))
            }
        }
    }

    let service: SupabaseService
    let developerSandboxRole: DeveloperSandboxRole?
    var isDeveloperSandbox: Bool { developerSandboxRole != nil }
    @ObservationIgnored private let sandboxSamples: DeveloperSandboxSamples?
    @ObservationIgnored private let foodSearchProvider: FoodSearchProvider
    let offlineStore: OfflineStore
    let defaults: UserDefaults
    @ObservationIgnored private let sandboxDefaultsSuiteName: String?
    /// A sandbox delete returns at once. A test waits here to act while one is still on its way to the server.
    @ObservationIgnored var sandboxDeleteInFlight: (@MainActor () async -> Void)?
    @ObservationIgnored private let hydrationConnectivity: HydrationPhoneConnectivity?
    /// Apple Health can take a minute to answer. Drinks go there one after another, and no tap waits for it.
    @ObservationIgnored private let healthDrinkQueue = HydrationMutationQueue()
    @ObservationIgnored private let supplementMutationQueue = SupplementMutationQueue()
    /// The same one-at-a-time order, for meals added on the Watch.
    @ObservationIgnored private let watchMealQueue = SupplementMutationQueue()
    @ObservationIgnored private var watchAnswersInFlight: Set<UUID> = []
    @ObservationIgnored private var publishedNextStep: Int?
    @ObservationIgnored private var watchNextStepTask: Task<Void, Never>?
    @ObservationIgnored private var watchCookTask: Task<Void, Never>?
    @ObservationIgnored private var watchMealSnapshotCache: (fingerprint: Int, snapshot: WatchMealSnapshot)?
    @ObservationIgnored private var hydrationMutationsInFlight: Set<UUID> = []
    private var bootstrapped = false
    private var realtimeDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var workoutSyncTask: Task<Void, Never>?
    @ObservationIgnored private var accountGeneration = AccountGenerationGate()
    @ObservationIgnored var syncDrainGate = OfflineQueueDrainGate()
    @ObservationIgnored private let outboxWrites = SupplementMutationQueue()
    // A save can enter and leave the outbox entirely during a server read.
    @ObservationIgnored private var writesDuringRefresh: [UUID: DashboardRefreshWrites] = [:]
    @ObservationIgnored private var authenticatedOwnerID: UUID? {
        // A waiting workout code belongs to one account, and so does what is on at the stove.
        didSet {
            guard authenticatedOwnerID != oldValue else { return }
            pendingTrainTogetherCode = PopUps.joinCode(for: authenticatedOwnerID, defaults: defaults)
            if !isDeveloperSandbox { CookStove.shared.open(authenticatedOwnerID) }
        }
    }
    /// The account whose profile this setup has already sent, so a corrected answer replaces it.
    @ObservationIgnored private var inductionProfileOwnerID: UUID?
    #if DEBUG
    @ObservationIgnored var debugReplayOverride: (@Sendable (OfflineOperation) async throws -> Void)?
    @ObservationIgnored var debugOfflineDirectWrites = false
    func debugDrainQueue(for ownerID: UUID) async {
        await flushPendingChanges(for: ownerID, waitForActiveDrain: true)
    }

    func debugConfigureSignedInOwner(_ ownerID: UUID, enableHealthImport: Bool = false) {
        authenticatedOwnerID = ownerID
        EntitlementStore.shared.resolveDebugFixture(userID: ownerID)
        if enableHealthImport {
            defaults.set(true, forKey: Self.healthImportOptInKey(ownerID: ownerID))
            let device = HealthDeviceLink.deviceID(in: defaults)
            if var settings = data.settings {
                settings.addons = HealthDeviceLink.adding(device, to: settings.addons)
                data.settings = settings
            }
            serverSettings.serverCopyLoaded(for: ownerID)
        }
    }

    func debugHandleWatchHydrationMutation(_ mutation: HydrationCompanionMutation) async {
        await handleHydrationMutation(mutation)
    }

    func debugRetryPendingWatchHydration() async {
        guard let operation = accountOperationLease() else { return }
        await retryPendingHydrationMutations(operation: operation)
    }
    #endif
    private var customWorkoutMutationGate = CustomWorkoutMutationGate()
    @ObservationIgnored private var serverSettings = ServerSettingsGate()
    /// False from a start, or a return to the app, until the server has answered. The phone may be behind the website then.
    var hasServerCopy: Bool {
        isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture()
            || authenticatedOwnerID.map(serverSettings.allowsSave) == true
    }
    @ObservationIgnored private var lastShadowObservationSignature: String?
    @ObservationIgnored private var suspendedAccessOwnerID: UUID?
    /// A refusal of access that waits for the end of a run.
    @ObservationIgnored private var accessRefusalWait: Task<Void, Never>?
    @ObservationIgnored private var accessServiceSuspensionTask: Task<Void, Never>?
    /// Live updates could not start, for example without signal, or the server refused or ended them. `resumeLive` starts them again.
    @ObservationIgnored private var liveSyncWaiting = false
    @ObservationIgnored private var liveRetryTask: Task<Void, Never>?
    /// Tries since live updates last worked.
    @ObservationIgnored private var liveRetries = 0
    /// How long each try waits. The last one repeats. A test cannot wait that long.
    @ObservationIgnored var liveRetryWaits: [Duration] = [.seconds(30), .seconds(60), .seconds(300)]
    /// What another device saved is being read. Nobody asked for it, so nothing turns on the home page.
    private(set) var isReadingLive = false
    /// Heard, and not yet compared with what the phone holds. The last change of each row.
    @ObservationIgnored private var liveChanges: [String: LiveChange] = [:]
    /// When the phone last found something in there that it does not hold. A read that begins later has it.
    @ObservationIgnored private var liveNewsAt: ContinuousClock.Instant?
    /// When the last read of the dashboard began, and the one on screen.
    @ObservationIgnored private var dashboardReadAt: ContinuousClock.Instant?
    @ObservationIgnored private var dashboardShownAt: ContinuousClock.Instant?
    @ObservationIgnored private var isOffScreen = false

    #if DEBUG
    private static let firstRunFixtureOwnerID = UUID(
        uuidString: "7d3e70bf-c420-4b66-90ae-5a103465f1c1"
    )!
    #endif

    init(
        developerSandboxRole: DeveloperSandboxRole? = nil,
        offlineStore: OfflineStore? = nil,
        service injected: SupabaseService? = nil,
        foodSearchProvider: @escaping FoodSearchProvider = { query in
            try await SupabaseService.shared.searchFoods(query: query)
        }
    ) {
        self.developerSandboxRole = developerSandboxRole
        let isSandbox = developerSandboxRole != nil
        service = injected ?? (isSandbox ? SupabaseService(localOnly: true) : .shared)
        self.offlineStore = offlineStore ?? (isSandbox ? OfflineStore(memoryOnly: true) : .shared)
        let suiteName = isSandbox ? "apex.developer-sandbox.\(UUID().uuidString)" : nil
        sandboxDefaultsSuiteName = suiteName
        defaults = suiteName.map { UserDefaults(suiteName: $0)! } ?? .standard
        hydrationConnectivity = isSandbox ? nil : HydrationPhoneConnectivity()
        sandboxSamples = isSandbox ? DeveloperSandboxSamples() : nil
        self.foodSearchProvider = isSandbox ? { @Sendable query in
            let matches = DeveloperSandboxSamples.catalogue.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            return FoodLookupEnvelope(state: "ok", source: "sample", food: nil, results: matches, message: nil)
        } : foodSearchProvider
        if let developerSandboxRole {
            let ownerID = UUID()
            authenticatedOwnerID = ownerID
            data = DeveloperSandboxSamples.dashboard(ownerID: ownerID, name: "Sample")
            if developerSandboxRole.startsWithOnboarding {
                data = .empty
                route = .induction
            } else {
                switch developerSandboxRole {
                case .coach: coachContext = sandboxSamples!.coachWorkspaceContext()
                case .invitedClient: coachContext = sandboxSamples!.coachPlanContext()
                default: coachContext = .empty
                }
                route = .portal
            }
            return
        }
        pendingTrainTogetherCode = PopUps.joinCode(for: nil, defaults: defaults)
        EntitlementStore.shared.setAccessDeniedHandler { [weak self] ownerID in
            self?.routeToAccessRecoveryBoundary(for: ownerID)
        }
        EntitlementStore.shared.setAccessEndingHandler { [weak self] ownerID in
            guard await Self.runHasEnded() else { return }
            try? await self?.refreshAccountAccess(expectedUserID: ownerID)
        }
        hydrationConnectivity?.mutationHandler = { [weak self] mutation in
            await self?.handleHydrationMutation(mutation)
        }
        hydrationConnectivity?.supplementMutationHandler = { [weak self] mutation in
            await self?.handleWatchSupplementMutation(mutation)
        }
        hydrationConnectivity?.mealMutationHandler = { [weak self] mutation in
            await self?.handleWatchMealMutation(mutation)
        }
        hydrationConnectivity?.cookAnswerHandler = { [weak self] answer in
            await self?.handleWatchCookAnswer(answer)
        }
        hydrationConnectivity?.companionRefreshHandler = { [weak self] in
            self?.publishHydrationState()
        }
        hydrationConnectivity?.requestHandler = { [weak self] in
            guard let self else { return }
            if self.bootstrapped { return self.publishHydrationState() }
            await Self.withBackgroundTime {
                await self.bootstrap()
                self.publishHydrationState()
            }
        }
        followStove()
    }

    @discardableResult
    func beginAccountBoundary() -> UInt64 {
        if isDeveloperSandbox {
            invalidateDeveloperSandbox()
            return accountGeneration.token
        }
        accountGeneration.advance()
        accessRefusalWait?.cancel()
        accessRefusalWait = nil
        authenticatedOwnerID = nil
        healthLinkQuestion = nil
        healthAccessWaits = false
        popUp = nil
        trainTogetherJoinRequested = false
        trainTogetherStartRequested = false
        dayMoment = nil
        liveSyncWaiting = false
        browsingDate = .now
        followedToday = browsingDate.apexDateKey
        browsingDateHeld = false
        suspendedAccessOwnerID = nil
        EntitlementStore.shared.resetAccount()
        OrbitLocationManager.shared.releaseForAccountBoundary()
        NudgeCenter.shared.clearAccountBoundary()
        clearOutside()
        HealthKitManager.shared.resetAccountBoundary()
        /* Authentication is an immediate privacy boundary. Do not leave the
           previous person's portrait, Avatar evidence, navigation history or
           transient messages visible while the next network request is in
           flight. The account's persisted cache remains owner-scoped and can
           be restored only after that owner authenticates again. */
        data = .empty
        brainSynergies = []
        avatarDomainScores = [:]
        healthWeek = nil
        lastAvatarPublication = nil
        avatarPublicationTask?.cancel()
        avatarPublicationTask = nil
        navigationPath.removeAll()
        greetingPersona = nil
        awaitingConfirmationFor = nil
        alertMessage = nil
        hydrationConnectivity?.publishDisconnected()
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        endLiveRetries()
        (liveChanges, liveNewsAt, dashboardReadAt, dashboardShownAt, isReadingLive) = ([:], nil, nil, nil, false)
        workoutSyncTask?.cancel()
        workoutSyncTask = nil
        writesDuringRefresh.removeAll()
        pendingSyncCount = 0
        failedSyncCount = 0
        failedSyncOperations = []
        coachContext = .empty
        customWorkoutMutationGate.reset()
        serverSettings.reset()
        lastShadowObservationSignature = nil
        isBusy = false
        isRefreshing = false
        return accountGeneration.token
    }

    var customWorkoutMutationIsActive: Bool {
        customWorkoutMutationGate.isActive
    }

    private func beginCustomWorkoutMutation() -> UUID? {
        customWorkoutMutationGate.begin()
    }

    private func finishCustomWorkoutMutation(_ token: UUID) {
        customWorkoutMutationGate.finish(token)
    }

    @discardableResult
    private func completeAccountBoundary() -> UInt64 {
        accountGeneration.advance()
        return accountGeneration.token
    }

    private func hydrationOperationIsCurrent(ownerID: UUID, token: UInt64) -> Bool {
        accountGeneration.accepts(token) && verifiedPersistenceOwnerID() == ownerID
    }

    private func requireCurrentSyncAccount(ownerID: UUID, token: UInt64) throws {
        guard accountGeneration.accepts(token),
              verifiedPersistenceOwnerID(ownerID) == ownerID else {
            throw SyncAccountBoundaryError()
        }
    }

    func accountOperationLease() -> AccountOperationLease? {
        guard let ownerID = authenticatedOwnerID ?? verifiedPersistenceOwnerID() else { return nil }
        return AccountOperationLease(ownerID: ownerID, generation: accountGeneration.token)
    }

    func accountOperationIsCurrent(_ operation: AccountOperationLease) -> Bool {
        guard accountGeneration.accepts(operation.generation) else { return false }
        if let authenticatedOwnerID {
            guard authenticatedOwnerID == operation.ownerID else { return false }
            let hasNoDashboardIdentity = data.profile == nil && data.settings == nil
            return hasNoDashboardIdentity
                || TrainingInduction.belongsToAccount(data, userID: operation.ownerID)
        }
        return verifiedPersistenceOwnerID(operation.ownerID) == operation.ownerID
    }

    func requireCurrentAccountOperation(_ operation: AccountOperationLease) throws {
        guard accountOperationIsCurrent(operation) else { throw CancellationError() }
    }

    static func healthImportOptInKey(ownerID: UUID) -> String {
        "apex.health-import.opt-in.\(ownerID.uuidString.lowercased())"
    }

    var healthImportIsEnabledForCurrentAccount: Bool {
        if isDeveloperSandbox { return false }
        guard let ownerID = authenticatedOwnerID ?? verifiedPersistenceOwnerID() else { return false }
        return defaults.bool(forKey: Self.healthImportOptInKey(ownerID: ownerID))
            && healthLinkIsConfirmed(ownerID: ownerID)
    }

    private func healthImportIsEnabled(operation: AccountOperationLease) -> Bool {
        !isDeveloperSandbox && accountOperationIsCurrent(operation)
            && defaults.bool(forKey: Self.healthImportOptInKey(ownerID: operation.ownerID))
            && healthLinkIsConfirmed(ownerID: operation.ownerID)
    }

    private func enableHealthImport(operation: AccountOperationLease) async throws {
        guard !isDeveloperSandbox else { throw CancellationError() }
        try requireCurrentAccountOperation(operation)
        defaults.set(true, forKey: Self.healthImportOptInKey(ownerID: operation.ownerID))
        await linkHealthDevice(operation: operation)
    }

    /// Whether this iPhone's Apple Health and Watch may read into and write from this account.
    /// The account keeps the list, so signing in to another person's account never brings this
    /// phone's sleep, heart, steps, workouts or water into it without asking.
    func healthLinkIsConfirmed(ownerID: UUID) -> Bool {
        HealthDeviceLink.isConfirmed(ownerID: ownerID, settings: data.settings, defaults: defaults)
    }

    private func linkHealthDevice(operation: AccountOperationLease) async {
        let ownerID = operation.ownerID
        defaults.removeObject(forKey: HealthDeviceLink.declinedKey(ownerID: ownerID))
        if healthLinkQuestion == ownerID { healthLinkQuestion = nil }
        guard var settings = data.settings, settings.userID == ownerID else {
            defaults.set(true, forKey: HealthDeviceLink.pendingKey(ownerID: ownerID))
            return
        }
        defaults.removeObject(forKey: HealthDeviceLink.pendingKey(ownerID: ownerID))
        let device = HealthDeviceLink.deviceID(in: defaults)
        let read: ServerSettingsGate.HealthRead = { addons in addons = HealthDeviceLink.adding(device, to: addons) }
        let before = settings
        read(&settings.addons)
        guard settings != before else { return }
        data.settings = settings
        // Over an older row the link waits and is sent with the server's copy.
        guard serverSettings.sends(read, for: ownerID) else { return }
        await persistUpsert(
            settings, from: before, table: "settings", onConflict: "user_id", ownerID: ownerID,
            expectedAccountToken: operation.generation
        )
    }

    /// Asks whether this iPhone's Apple Health and Watch belong to the signed-in account (`HealthDeviceLink.shouldAsk`).
    /// The Watch waits while it is asked.
    private func askHealthLinkIfNeeded(ownerID: UUID, moment: HealthDeviceLink.Moment) {
        var ask = false
        var eligible = !isDeveloperSandbox && authenticatedOwnerID == ownerID && data.settings?.userID == ownerID
        #if DEBUG
        if APEXRuntimeEnvironment.usesLocalUITestFixture() { eligible = false }
        #endif
        if eligible {
            let declinedKey = HealthDeviceLink.declinedKey(ownerID: ownerID)
            let declined = defaults.bool(forKey: declinedKey)
            // A sign-in or a fresh launch is a new session: an earlier "Not this session" is asked again.
            if moment != .foreground, declined { defaults.removeObject(forKey: declinedKey) }
            if defaults.bool(forKey: HealthDeviceLink.pendingKey(ownerID: ownerID)),
               let operation = accountOperationLease(), operation.ownerID == ownerID {
                Task { [weak self] in await self?.linkHealthDevice(operation: operation) }
            } else if !healthLinkIsConfirmed(ownerID: ownerID) {
                ask = HealthDeviceLink.shouldAsk(at: moment, declined: declined,
                                                 optedIn: defaults.bool(forKey: Self.healthImportOptInKey(ownerID: ownerID)))
            }
        }
        if ask { healthLinkQuestion = ownerID } else if healthLinkQuestion == ownerID { healthLinkQuestion = nil }
        publishHydrationState()
    }

    /// The answer to `healthLinkQuestion`. Linking connects Apple Health for this account;
    /// "Not this session" keeps this iPhone's Health and Watch out of it until the next sign-in.
    func answerHealthLink(link: Bool) {
        guard let ownerID = healthLinkQuestion else { return }
        healthLinkQuestion = nil
        guard let operation = accountOperationLease(), operation.ownerID == ownerID else { return }
        if link {
            Task { [weak self] in
                guard let self else { return }
                _ = await self.connectHealth(operation: operation)
                self.publishHydrationState()
            }
        } else {
            defaults.set(true, forKey: HealthDeviceLink.declinedKey(ownerID: ownerID))
            publishHydrationState()
        }
    }

    var profile: Profile? { data.profile }
    var isAuthenticated: Bool { authenticatedOwnerID != nil }

    var canOpenDeveloperSandbox: Bool {
        guard !isDeveloperSandbox, let owner = authenticatedOwnerID,
              let profile = data.profile, profile.userID == owner else { return false }
        #if DEBUG
        if ProcessInfo.processInfo.environment["APEX_UI_TESTING"] == "1",
           ProcessInfo.processInfo.arguments.contains("-apex-ui-test-developer-mode") { return true }
        #endif
        return ProfileIntegrityPolicy.authorizedProtocol(for: profile) == .constantineV85
    }

    var developerSandboxHasExternalDependencies: Bool {
        service.client != nil || hydrationConnectivity != nil
    }

    func invalidateDeveloperSandbox() {
        guard isDeveloperSandbox else { return }
        accountGeneration.advance()
        authenticatedOwnerID = nil
        realtimeDebounceTask?.cancel()
        workoutSyncTask?.cancel()
        data = .empty
        coachContext = .empty
        navigationPath = []
        if let sandboxDefaultsSuiteName {
            defaults.removePersistentDomain(forName: sandboxDefaultsSuiteName)
        }
    }

    func accountAccessAllowsPrivateWork(for ownerID: UUID) -> Bool {
        if isDeveloperSandbox { return false }
        let entitlements = EntitlementStore.shared
        return authenticatedOwnerID == ownerID
            && entitlements.resolvedUserID == ownerID
            && entitlements.isUnlocked
    }

    /// Move an authenticated but denied account onto a protected route so the
    /// root can present recovery without exposing or loading private content.
    private func routeToAccessRecoveryBoundary(for ownerID: UUID) {
        guard authenticatedOwnerID == ownerID else { return }
        // A run being recorded is finished first, as when access ends on its day.
        guard !Self.isRunOpen else {
            guard accessRefusalWait == nil else { return }
            accessRefusalWait = Task { [weak self] in
                guard await Self.runHasEnded(), let self else { return }
                accessRefusalWait = nil
                // Access can have come back meanwhile.
                guard !accountAccessAllowsPrivateWork(for: ownerID) else { return }
                routeToAccessRecoveryBoundary(for: ownerID)
            }
            return
        }
        if suspendedAccessOwnerID != ownerID {
            suspendedAccessOwnerID = ownerID
            accountGeneration.advance()
            // Whatever is open belongs to the generation that ends here and can no longer give its turn back.
            healthAccessWaits = false
            popUp = nil
            OrbitLocationManager.shared.releaseForAccountBoundary()
            clearOutside()
            HealthKitManager.shared.suspendPrivateWorkForAccessDenial()
            hydrationConnectivity?.publishDisconnected()
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            endLiveRetries()
            workoutSyncTask?.cancel()
            workoutSyncTask = nil
            // Denial deliberately advances the account generation. Clear
            // activity flags synchronously because their old-token defers must
            // not mutate this new protected boundary.
            isBusy = false
            isRefreshing = false
            accessServiceSuspensionTask = Task { [service] in
                await service.stopRealtime()
            }
            liveSyncWaiting = true
        }
        if data.profile == nil && data.settings == nil {
            route = .loadFailed
        } else {
            route = TrainingInduction.shouldEnterPortal(profile: data.profile, settings: data.settings)
                ? .portal : .induction
        }
    }

    /// Opens the account again after nothing of it could be read.
    func retryFirstLoad() async {
        guard route == .loadFailed else { return }
        await startAgain()
    }

    private func startAgain() async {
        beginAccountBoundary()
        completeAccountBoundary()
        route = .launching
        bootstrapped = false
        await bootstrap()
    }

    var interfaceMode: PortalUIMode { PortalUIMode.current(from: data.settings) }
    /// Presentation-only sample access never changes the server-owned entitlement store.
    var interfaceAccess: Entitlement.Access {
        guard let developerSandboxRole else { return EntitlementStore.shared.access }
        switch developerSandboxRole {
        case .individual: return .subscribed(.premium)
        case .coach: return .subscribed(.coach)
        case .trial: return .beta
        case .invitedClient, .unsubscribed:
            return coachContext.sponsorship?.relationshipStatus == .active
                && coachContext.sponsorship?.seatState == .active ? .sponsored : .locked
        }
    }
    var coachClientPolicy: CoachClientPolicy {
        CoachClientPolicy.resolve(
            relationshipStatus: coachContext.sponsorship?.relationshipStatus,
            seatState: coachContext.sponsorship?.seatState,
            consentedScopes: coachContext.sponsorship?.consentedScopes ?? [],
            individualAccess: developerSandboxRole.map(\.hasIndividualAccess)
                ?? EntitlementStore.shared.hasIndividualAccess
        )
    }

    func portalDestinationIsAllowed(_ destination: PortalDestination) -> Bool {
        if isDeveloperSandbox && !Entitlement.isUnlocked(interfaceAccess) { return false }
        return coachClientPolicy.allows(
            destination,
            accountCapabilities: coachContext.capabilities
        )
    }

    @ObservationIgnored private var medalCache: (owner: UUID, revision: UInt64, standings: [SkillMedals.Standing])?
    @ObservationIgnored private var rankCache: (owner: UUID, revision: UInt64, day: String, summary: ExerciseRanks.Summary)?

    @ObservationIgnored private var questCache: (owner: UUID, revision: UInt64, day: String, history: MedalQuest.History)?

    func questHistory(for ownerID: UUID, now: Date = .now) -> MedalQuest.History {
        let today = data.accountCalendarDate(at: now)
        if let cached = questCache, cached.owner == ownerID, cached.revision == dashboardMutationRevision,
           cached.day == today.apexDateKey { return cached.history }
        let history = MedalQuest.history(medalStandings(for: ownerID), exerciseRanks(for: ownerID, now: now).ranks, today: today)
        questCache = (ownerID, dashboardMutationRevision, today.apexDateKey, history)
        return history
    }

    func exerciseRanks(for ownerID: UUID, now: Date = .now) -> ExerciseRanks.Summary {
        let snapshot = data
        let today = snapshot.accountCalendarDate(at: now)
        if let cached = rankCache, cached.owner == ownerID, cached.revision == dashboardMutationRevision,
           cached.day == today.apexDateKey { return cached.summary }
        let summary = ExerciseRanks.summary(ownerID: ownerID, data: snapshot, today: today)
        rankCache = (ownerID, dashboardMutationRevision, today.apexDateKey, summary)
        return summary
    }


    /// A dashboard revision includes backdated edits, imports and plan-unit changes.
    func medalStandings(for ownerID: UUID) -> [SkillMedals.Standing] {
        let snapshot = data  // Keep the view subscribed even when this read hits the cache.
        if let cached = medalCache, cached.owner == ownerID, cached.revision == dashboardMutationRevision {
            return cached.standings
        }
        let result = SkillMedals.standings(ownerID: ownerID, sessions: snapshot.workoutSessions,
                                           logs: snapshot.workoutLogs, exercises: snapshot.exercises)
        medalCache = (ownerID, dashboardMutationRevision, result)
        return result
    }

    /// The medal closest to done, for someone who may open the Avatar; nil when there is nothing to say.
    var closestMedal: SkillMedals.Next? {
        guard portalDestinationIsAllowed(.avatar), let ownerID = accountOperationLease()?.ownerID else { return nil }
        return SkillMedals.next(in: medalStandings(for: ownerID))
    }

    @discardableResult
    func openPortalDestination(_ destination: PortalDestination) -> Bool {
        guard portalDestinationIsAllowed(destination) else {
            alertMessage = LanguageState.shared.text(
                "Your sponsored account keeps nutrition, Avatar and the coach plan focused. An individual subscription restores personal builders and Orbit."
            )
            return false
        }
        navigationPath.append(destination)
        return true
    }

    /// A person's last choice is local device preference, deliberately kept
    /// apart from a programme day's authored default.
    func workoutSessionMode(for day: ProgramDay) -> WorkoutSessionMode {
        let key = profile.map { "apex.workout-session-mode.\($0.userID.uuidString)" }
        return WorkoutSessionMode.resolve(
            lastUsed: key.flatMap { defaults.string(forKey: $0) },
            dayDefault: day.sessionMode
        )
    }

    func rememberWorkoutSessionMode(_ mode: WorkoutSessionMode) {
        guard let userID = profile?.userID else { return }
        defaults.set(mode.rawValue, forKey: "apex.workout-session-mode.\(userID.uuidString)")
    }

    func bootstrap() async {
        if isDeveloperSandbox { return }
        guard !bootstrapped else { return }
        let accountToken = accountGeneration.token
        bootstrapped = true
        EntitlementStore.shared.resetAccount()

        #if DEBUG
        /* Jump straight to a first-run screen for visual checking. Debug only,
           and it never touches the network, so inspecting the questionnaire
           does not leave a stray account behind. */
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-apex-preview"),
           index + 1 < ProcessInfo.processInfo.arguments.count {
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-first-run") {
                LanguageState.shared.language = AppLanguage(
                    rawValue: UserDefaults.standard.string(forKey: "apex.ui-test-language") ?? "en"
                ) ?? .english
                authenticatedOwnerID = Self.firstRunFixtureOwnerID
            }
            switch ProcessInfo.processInfo.arguments[index + 1] {
            case "welcome":
                authenticatedOwnerID = nil
                route = .welcome
            case "induction": route = .induction
            case "load-failed": route = .loadFailed
            case "consent":
                route = .consent
                // One of the persons the first look at the plan is different for.
                if let person = defaults.string(forKey: "fitr-ui-test-reveal"), let operation = accountOperationLease() {
                    submitInductionToFirstRunFixture(APEXDebugFixture.setup(of: person), operation: operation)
                }
            case "persona": route = .persona
            case "access-recovery":
                route = .persona
                previewAccessRecovery = true
            default: route = .welcome
            }
            bootstrapped = true
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test") {
            let given = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            for key in ["fitr-ui-test-closed", "fitr-ui-test-owner"] { UserDefaults.standard.set(given[key], forKey: key) }
        }
        if APEXRuntimeEnvironment.usesLocalUITestFixture() {
            /* Preferences outlive a relaunch, so one test could otherwise hand
               the next a screen with different sections open. Start every run
               from the same layout. */
            let defaults = UserDefaults.standard
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("apex.section.expanded.") {
                defaults.removeObject(forKey: key)
            }
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("apex.baseline-calibration.v1.") {
                defaults.removeObject(forKey: key)
            }
            defaults.removeObject(forKey: "guided-alternate-lunges")
            // Launch with `-apex.ui-test-language de` to check a translation on screen.
            LanguageState.shared.language = AppLanguage(rawValue: defaults.string(forKey: "apex.ui-test-language") ?? "en") ?? .english
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-june-sunday") {
                data = APEXDebugFixture.juneSunday()
                browsingDate = APEXDateMath.date(from: "2026-11-08")!
            } else {
                // Launch twice with the same `-fitr-ui-test-owner <uuid>` to see what this phone remembers of a person.
                data = APEXDebugFixture.dashboard(userID: defaults.string(forKey: "fitr-ui-test-owner").flatMap(UUID.init) ?? UUID())
            }
            let lowTargetWeight = defaults.double(forKey: "fitr-ui-test-low-target")
            if lowTargetWeight > 0 {
                APEXDebugFixture.lowTarget(weightKG: lowTargetWeight, in: &data)
                navigationPath = [.nutrition]
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-food-gaps") {
                APEXDebugFixture.foodGaps(in: &data)
                navigationPath = [.nutrition]
            }
            if let step = defaults.string(forKey: "fitr-ui-test-next-card") ?? APEXRuntimeEnvironment.closedFixture {
                APEXDebugFixture.nextCard(step, in: &data)
                if step == "plan" { Task { await APEXDebugFixture.planMeals(in: self) } }
            }
            if let hints = defaults.string(forKey: "fitr-ui-test-hints") { APEXDebugFixture.hints(hints, in: &data) }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-usual-lunch") {
                APEXDebugFixture.usualLunches(in: &data)
                navigationPath = [.nutrition]
            }
            if let days = defaults.string(forKey: "fitr-ui-test-same-lunch") {
                APEXDebugFixture.sameLunch(daysAgo: days, in: &data)
                navigationPath = [.nutrition]
                if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-built-by-hand"),
                   let newest = data.loggedMeals.filter({ $0.mealSlot == "lunch" }).max(by: { $0.localDate < $1.localDate }) {
                    UsualMeal.rememberBuiltByHand(newest.id, ownerID: newest.userID)
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-last-time") { APEXDebugFixture.lastTime(in: &data) }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-reminders") {
                APEXDebugFixture.reminders(in: &data)
                // Launch with `-fitr-ui-test-visit breakfast|supplements|evening` as if that reminder had started the app.
                if let owner = data.profile?.userID, let visit = defaults.string(forKey: "fitr-ui-test-visit") {
                    let today = data.accountDay()
                    let usual = MealReminders.usualMeal(kind: "breakfast", on: today, ownerID: owner, data: data)
                    let subject: ReminderTopic.Subject = switch visit {
                    case "supplements": .supplements(day: today, slot: "", ids: [])
                    case "evening": .evening(.proteinShort)
                    default: .meal(day: today, kind: "breakfast", usual: usual?.offer)
                    }
                    reminderVisit = ReminderTopic(ownerID: owner, subject: subject)
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-player") {
                navigationPath = [.transition]
                data.settings?.voiceOn = false
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-health-week") {
                // Health starts lowest, so the needs card explains it and names this week's habit.
                data.profile?.avatarStartingPoints = ["health": 20, "joint": 60, "flexibility": 55, "endurance": 55,
                                                      "strength_upper": 60, "strength_lower": 50]
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-finished-without-sets") {
                // A workout saved as done from outside the player: finished, with no set rows.
                let finished = Set(data.workoutSessions.filter(\.completed).map(\.id))
                data.workoutLogs.removeAll { finished.contains($0.sessionID) }
                // One exercise carries its catalogue movement, as a real plan's do.
                if let index = data.exercises.firstIndex(where: { $0.name == "Goblet squats" }) {
                    data.exercises[index].movementID = "goblet_squat"
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-completion-repair"),
               var exercise = data.exercises.first {
                exercise.sets = 2
                data.exercises.removeAll { $0.programDayID == exercise.programDayID }
                data.exercises.append(exercise)
                data.settings?.voiceOn = false
                // A pre-update completed draft with the first set absent.
                // It must reopen, request explicit facts, and survive failed saving.
                PlayerTimeline.DraftStore.save(PlayerTimeline.SessionDraft(
                    userID: exercise.userID, dayID: exercise.programDayID,
                    date: Date().apexDateKey, lite: false, exerciseIDs: [exercise.id],
                    phase: "complete", currentIndex: 0, currentSet: 2,
                    actualReps: 8, currentWeight: 0,
                    timerRemaining: 0, timerTotal: 0, paused: false,
                    setInputs: [WorkoutSetInput(
                        exerciseID: exercise.id, exerciseName: exercise.name,
                        setNumber: 2, weightKG: nil, reps: 8, rir: nil,
                        movementID: exercise.movementID, skipped: false
                    )],
                    startedAt: Date().addingTimeInterval(-120),
                    repElapsed: 0, announcedRep: 8, persistedAt: Date().ISO8601Format(),
                    performedFinish: Date().addingTimeInterval(-60).ISO8601Format()
                ))
            }
            if let amount = defaults.string(forKey: "fitr-ui-test-medals"), let ownerID = data.profile?.userID {
                // Launch with `-fitr-ui-test-medals none|few|one-left|all` to open the Avatar on that many medals.
                let history = APEXDebugFixture.skillMedalHistory(userID: ownerID, planDay: data.workoutSessions.first?.programDayID ?? UUID(),
                                                                 amount: amount)
                data.workoutSessions += history.sessions
                data.workoutLogs += history.logs
                navigationPath = [.avatar]
            }
            let posture = ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-posture")
            if posture || ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-elevated"),
               var exercise = data.exercises.first {
                exercise.name = posture ? "Posture and Wrist Circuit" : "Weighted or Feet-Elevated Push-Up"
                exercise.movementID = posture ? "bird_dog" : "weighted_push_up"
                exercise.sets = posture ? 2 : 1
                if posture {
                    exercise.repMin = 1
                    exercise.repMax = 1
                    exercise.repUnit = "rounds"
                    exercise.restSeconds = 45
                    exercise.perSide = false
                }
                if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-circuit-reopened") {
                    // The app was closed on the fourth movement of the first round.
                    var execution = GuidedSetExecution(perSide: false)
                    execution.circuitStep = 3
                    PlayerTimeline.DraftStore.save(PlayerTimeline.SessionDraft(
                        userID: exercise.userID, dayID: exercise.programDayID,
                        date: Date().apexDateKey, lite: false, exerciseIDs: [exercise.id],
                        phase: "active", currentIndex: 0, currentSet: 1, actualReps: 1, currentWeight: 0,
                        timerRemaining: 0, timerTotal: 0, paused: false, setInputs: [],
                        startedAt: Date().addingTimeInterval(-120), repElapsed: 20, announcedRep: 0,
                        persistedAt: Date().ISO8601Format(), setExecution: execution
                    ))
                }
                data.exercises.removeAll { $0.programDayID == exercise.programDayID }
                data.exercises.append(exercise)
                data.settings?.voiceOn = false
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-medal-receipt"),
               var exercise = data.exercises.first {
                // A finished L-Sit held past the Gold time: saving it announces the medal on the receipt.
                exercise.name = "L-Sit"
                exercise.movementID = "l_sit"
                exercise.sets = 1
                exercise.repMin = 20
                exercise.repMax = 30
                exercise.repUnit = "seconds"
                data.exercises.removeAll { $0.programDayID == exercise.programDayID }
                data.exercises.append(exercise)
                data.settings?.voiceOn = false
                PlayerTimeline.DraftStore.save(PlayerTimeline.SessionDraft(
                    userID: exercise.userID, dayID: exercise.programDayID,
                    date: Date().apexDateKey, lite: false, exerciseIDs: [exercise.id],
                    phase: "complete", currentIndex: 0, currentSet: 1,
                    actualReps: 0, currentWeight: 0,
                    timerRemaining: 0, timerTotal: 0, paused: false,
                    setInputs: [WorkoutSetInput(
                        exerciseID: exercise.id, exerciseName: exercise.name,
                        setNumber: 1, weightKG: nil, reps: nil, rir: nil,
                        movementID: exercise.movementID, durationSeconds: 32, skipped: false
                    )],
                    startedAt: Date().addingTimeInterval(-120),
                    repElapsed: 0, announcedRep: 0, persistedAt: Date().ISO8601Format(),
                    performedFinish: Date().addingTimeInterval(-60).ISO8601Format()
                ))
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-warmup-walk"),
               let program = data.programs.first(where: { $0.slug == "transition" }),
               let index = data.programDays.firstIndex(where: { $0.programID == program.id }) {
                data.settings?.voiceOn = false
                var day = data.programDays[index]
                day.name = "Rest · Full recovery"
                day.warmupNote = "Full rest. A gentle walk is optional."
                day.dayType = "mobility"
                day.estimatedMinutes = 0
                day.weekday = APEXDateMath.isoWeekday(Date().apexDateKey)
                data.programDays.removeAll { $0.programID == program.id }
                data.programDays.append(day)
                data.exercises.removeAll { $0.programDayID == day.id }
                PlayerTimeline.DraftStore.save(.init(
                    userID: day.userID, dayID: day.id, date: Date().apexDateKey, lite: false, exerciseIDs: [],
                    phase: "complete", currentIndex: 0, currentSet: 1, actualReps: 0, currentWeight: 0,
                    timerRemaining: 60, timerTotal: 180, paused: false, setInputs: [],
                    startedAt: Date().addingTimeInterval(-3600), repElapsed: 0, announcedRep: 0,
                    persistedAt: Date().addingTimeInterval(-3480).ISO8601Format()
                ))
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-unilateral"),
               !data.exercises.isEmpty {
                data.settings?.voiceOn = false
                data.exercises[0].name = ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-lunge")
                    ? "Reverse Lunge" : "Bulgarian Split Squat"
                data.exercises[0].perSide = true
                data.exercises[0].sets = 2
                data.exercises[0].repMin = 2
                data.exercises[0].repMax = 2
                data.exercises[0].restSeconds = 120
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-hold"), !data.exercises.isEmpty {
                data.settings?.voiceOn = false
                data.exercises[0].name = "Plank"
                data.exercises[0].movementID = "plank"
                data.exercises[0].perSide = false
                data.exercises[0].sets = 2
                data.exercises[0].repMin = 60
                data.exercises[0].repMax = 60
                data.exercises[0].repUnit = "seconds"
                data.exercises[0].restSeconds = 120
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-flying"), !data.exercises.isEmpty {
                data.exercises[0].name = "Flying Lunge"
                data.exercises[0].movementID = "flying_lunge"
                data.exercises[0].perSide = true
                data.exercises[0].sets = 2
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-cat-cow"), !data.exercises.isEmpty {
                data.exercises[0].name = "Cat-Cow"
                data.exercises[0].movementID = "cat_cow"
                data.exercises[0].sets = ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-hold") ? 2 : 1
            }
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-bespoke-v85") {
                let owner = UUID(uuidString: "9a0fffbc-bb02-40ac-834a-d4e339b32574")!
                data = APEXDebugFixture.dashboard(userID: owner)
                data.profile?.profileKind = .bespoke
                data.profile?.bespokeProtocolID = .constantineV85
                data.profile?.seedVersion = 7
                data.settings?.addons["training_protocol"] = .object([
                    "version": .number(83), "start_date": .string(Date().apexDateKey)
                ])
                if let upgrade = try? BespokeProgrammeUpgrade.prepare(in: data, authenticatedOwnerID: owner) {
                    data = upgrade.dashboard
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-close-dayline-meals"),
               var settings = data.settings {
                settings.addons["meal_blocks"] = .object([
                    "blocks": .array([
                        .object(["id": .string("breakfast"), "time": .string("07:00"), "enabled": .bool(true)]),
                        .object(["id": .string("lunch"), "time": .string("07:10"), "enabled": .bool(true)]),
                    ]),
                ])
                data.settings = settings
            }
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-earlier-targets"),
               let input = FitnessBrainService.engineInput(from: data), let ownerID = data.profile?.userID {
                // Until today the goal was Maintain, and a week ago the person ate exactly its targets.
                var maintain = input.profile
                maintain.goal = .maintain
                let earlier = FitnessBrainTargets.computeTargets(maintain, asOf: Date().apexDateKey,
                                                                 trainingGoal: input.trainingGoal, planWeeks: input.planWeeks)
                var history = ScoreGoalHistory()
                history.past = [.init(until: Date().apexDateKey, goals: .init(customWaterML: nil, weightKG: maintain.weightKG, targets: earlier))]
                data.settings?.addons[ScoreGoalHistory.addonKey] = history.stored
                let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date())!
                data.dailyLogs.append(DailyLog(
                    id: UUID(), userID: ownerID, date: weekAgo.apexDateKey, kcal: Int(earlier.kcal), proteinG: Int(earlier.proteinG),
                    fatG: Int(earlier.fatG), carbsG: Int(earlier.carbsG), waterL: 0, estimatedTDEE: nil, computedPAL: nil,
                    activityMode: "quick", weightKG: nil))
                browsingDate = weekAgo
                navigationPath = [.nutrition]
            }
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-installed-plan"),
               var settings = data.settings {
                // The installed-plan walkthrough checks the controls of a prescribed Monday.
                let date = "2026-11-02"
                browsingDate = APEXDateMath.date(from: date)!
                let generated = TrainingInduction.generate(
                    userID: settings.userID,
                    input: TrainingInduction.Input(startDate: date),
                    existingPrograms: data.programs
                )
                settings.addons["training_induction"] = .object(generated.induction)
                data = TrainingInduction.applyingGeneratedPlan(
                    generated,
                    settings: settings,
                    to: data
                )
            }
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-incomplete-plan"),
               var settings = data.settings {
                func claimedIDs(_ slug: String) -> JSONValue {
                    let programIDs = Set(data.programs.filter { $0.slug == slug }.map(\.id))
                    return .array(
                        data.programDays
                            .filter { programIDs.contains($0.programID) }
                            .prefix(1)
                            .map { .string($0.id.uuidString.lowercased()) }
                    )
                }
                settings.addons["training_induction"] = .object([
                    "sessions_per_week": .number(3),
                    "transition_day_ids": claimedIDs("transition"),
                    "main_day_ids": claimedIDs("main"),
                ])
                data.settings = settings
            }
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-open-water"),
               var settings = data.settings {
                settings.addons["uiMode"] = .string(PortalUIMode.simple.rawValue)
                data.settings = settings
            }
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-coach-workspace") {
                coachContext = APEXDebugFixture.coachWorkspaceContext()
                navigationPath = [.coachWorkspace]
            }
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-coach-plan") {
                coachContext = APEXDebugFixture.coachPlanContext()
                navigationPath = [.coachPlan]
            }
            if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-failed-sync"),
               let debugProfile = data.profile,
               let operationID = UUID(uuidString: "B72E51D1-5D0B-4585-B361-9AF511F98964"),
               let recordID = UUID(uuidString: "B5325F4F-BCB4-48A2-AF63-2CD80312A14E") {
                let rejectedWrite = OfflineOperation(
                    id: operationID,
                    kind: .delete,
                    table: "meal_logs",
                    payload: nil,
                    recordID: recordID,
                    onConflict: nil,
                    rpcFunction: nil,
                    createdAt: .now
                )
                try? await offlineStore.recordFailure(
                    rejectedWrite,
                    reason: "UI fixture: server rejected this write",
                    for: debugProfile.userID
                )
                failedSyncCount = (try? await offlineStore.failedOperations(for: debugProfile.userID).count) ?? 1
            }
            if let debugProfile = data.profile {
                authenticatedOwnerID = debugProfile.userID
                EntitlementStore.shared.prepareForAccount(debugProfile.userID)
                let sponsored = coachContext.sponsorship?.relationshipStatus == .active
                    && coachContext.sponsorship?.seatState == .active
                EntitlementStore.shared.resolveDebugFixture(
                    userID: debugProfile.userID,
                    sponsoredSeatActive: sponsored
                )
                // What waits for its turn in the pop-up order.
                pendingTrainTogetherCode = defaults.string(forKey: "fitr-ui-test-join-code")
                if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-health-question") { healthLinkQuestion = debugProfile.userID }
                if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-run") { OrbitLocationManager.shared.state = .running }
            }
            route = .portal
            return
        }
        #endif

        // Only the stored sign-in decides what opens. Renewing it can take a minute on a slow network, so that
        // goes on behind the saved data.
        if let userID = service.storedUserID {
            authenticatedOwnerID = userID
            EntitlementStore.shared.prepareForAccount(userID)
            if let cachedAccess = try? await offlineStore.loadAccountAccess(for: userID) {
                _ = EntitlementStore.shared.resolve(
                    cached: cachedAccess,
                    expectedUserID: userID,
                    currentBuild: Self.clientBuildNumber
                )
            }
            if accountAccessAllowsPrivateWork(for: userID) {
                let cached = try? await offlineStore.loadDashboard(for: userID)
                guard accountGeneration.accepts(accountToken) else { return }
                if let cached, TrainingInduction.belongsToAccount(cached, userID: userID) {
                    var hydratedCache = cached
                    let migratedRestingEnergySettings = RestingEnergyPolicy.migrateLegacyProfileValue(
                        in: &hydratedCache,
                        ownerID: userID
                    )
                    hydratedCache.foods = hydratedCache.foods.map(FoodHydration.resolved)
                    data = hydratedCache
                    route = TrainingInduction.shouldEnterPortal(profile: data.profile, settings: data.settings)
                        ? .portal : .induction
                    if migratedRestingEnergySettings != nil {
                        try? await offlineStore.saveDashboard(hydratedCache, for: userID)
                        guard accountGeneration.accepts(accountToken) else { return }
                    }
                }
            }
            do {
                try await service.renewSignIn()
                guard accountGeneration.accepts(accountToken) else { return }
                do {
                    try await refreshAccountAccess(expectedUserID: userID)
                } catch {
                    EntitlementStore.shared.markUnavailable(expectedUserID: userID)
                }
                guard accountGeneration.accepts(accountToken) else { return }
                guard accountAccessAllowsPrivateWork(for: userID) else {
                    routeToAccessRecoveryBoundary(for: userID)
                    return
                }
                if data.profile == nil,
                   data.settings == nil,
                   let cached = try? await offlineStore.loadDashboard(for: userID),
                   TrainingInduction.belongsToAccount(cached, userID: userID) {
                    var hydratedCache = cached
                    let migratedRestingEnergySettings = RestingEnergyPolicy.migrateLegacyProfileValue(
                        in: &hydratedCache,
                        ownerID: userID
                    )
                    hydratedCache.foods = hydratedCache.foods.map(FoodHydration.resolved)
                    data = hydratedCache
                    route = TrainingInduction.shouldEnterPortal(profile: data.profile, settings: data.settings)
                        ? .portal : .induction
                    if migratedRestingEnergySettings != nil {
                        try? await offlineStore.saveDashboard(hydratedCache, for: userID)
                        guard accountGeneration.accepts(accountToken) else { return }
                    }
                }
                await flushPendingChanges(for: userID)
                guard accountGeneration.accepts(accountToken) else { return }
                try await refreshDashboard(expectedUserID: userID, refreshAccess: false)
                guard accountGeneration.accepts(accountToken) else { return }
                askHealthLinkIfNeeded(ownerID: userID, moment: .launch)
                route = TrainingInduction.shouldEnterPortal(profile: data.profile, settings: data.settings)
                    ? .portal : .induction
                guard let operation = accountOperationLease() else { return }
                await startRealtimeSync(operation: operation)
                guard accountGeneration.accepts(accountToken) else { return }
                await importHealthQuietly(operation: operation)
                return
            } catch {
                guard accountGeneration.accepts(accountToken) else { return }
                if SupabaseService.endedSignIn(error), await leaveEndedSignIn() { return }
                EntitlementStore.shared.markUnavailable(expectedUserID: userID)
                guard accountAccessAllowsPrivateWork(for: userID) else {
                    routeToAccessRecoveryBoundary(for: userID)
                    return
                }
                if TrainingInduction.belongsToAccount(data, userID: userID) {
                    liveSyncWaiting = true
                    let waiting = try? await offlineStore.pendingOperations(for: userID).count
                    guard accountGeneration.accepts(accountToken) else { return }
                    pendingSyncCount = waiting ?? pendingSyncCount
                    await refreshFailedSyncOperations()
                    guard accountGeneration.accepts(accountToken) else { return }
                    /* No alert: the sync indicator already shows this, and a modal on
                       every launch without signal trains people to dismiss modals. */
                    /* Health still imports. It comes off the phone, not the
                       network, so a failed refresh is no reason to leave the
                       day's steps unread. */
                    askHealthLinkIfNeeded(ownerID: userID, moment: .launch)
                    guard let operation = accountOperationLease() else { return }
                    tryLiveAgainLater(operation: operation)
                    await retryPendingHydrationMutations(operation: operation)
                    await importHealthQuietly(operation: operation)
                    return
                }
                route = .loadFailed
                return
            }
        }

        /* No session: the public front door, not the portrait wall. The four
           bespoke accounts reach their portraits from a link on it. */
        guard accountGeneration.accepts(accountToken) else { return }
        // The sign-in can have ended while the app was closed. Before the first unlock it only cannot be read yet.
        if UIApplication.shared.isProtectedDataAvailable {
            clearOutside()
            CookStove.shared.open(nil)
        }
        route = .welcome
    }

    func choose(_ persona: Persona) {
        route = .login(persona)
    }

    func returnToPersonas() {
        route = .persona
    }

    func signIn(email: String, password: String) async {
        if isDeveloperSandbox { return }
        var accountToken = beginAccountBoundary()
        var boundaryCompleted = false
        EntitlementStore.shared.resetAccount()
        isBusy = true
        defer {
            if accountGeneration.accepts(accountToken) { isBusy = false }
        }
        do {
            let userID = try await service.signIn(email: email, password: password)
            guard accountGeneration.accepts(accountToken) else { return }
            accountToken = completeAccountBoundary()
            boundaryCompleted = true
            healthLinkQuestion = userID
            authenticatedOwnerID = userID
            try await refreshDashboard(expectedUserID: userID)
            guard accountGeneration.accepts(accountToken) else { return }
            askHealthLinkIfNeeded(ownerID: userID, moment: .signIn)
            if let profile = data.profile, profile.foundingMember == true,
               ProfileIntegrityPolicy.authorizedProtocol(for: profile) != nil, route != .login(profile.persona) {
                greetingPersona = profile.persona
            }
            route = TrainingInduction.shouldEnterPortal(profile: data.profile, settings: data.settings)
                ? .portal : .induction
            guard let operation = accountOperationLease() else { return }
            await startRealtimeSync(operation: operation)
        } catch is CancellationError {
            return
        } catch {
            guard accountGeneration.accepts(accountToken) else { return }
            if !boundaryCompleted {
                accountToken = completeAccountBoundary()
                boundaryCompleted = true
            }
            showAlert(for: error)
        }
    }

    /// Create an account, then send it into the questionnaire only if the
    /// account is actually signed in.
    ///
    /// Supabase returns a user with no session when the address needs
    /// confirming, and again when the address was already registered, which it
    /// does deliberately so signing up cannot be used to discover who has an
    /// account. Taking the user id as proof of a session walked people through
    /// all six questions and then discarded the answers at the end, because
    /// saving them needs an authenticated request.
    func signUp(email: String, password: String) async {
        if isDeveloperSandbox { return }
        var accountToken = beginAccountBoundary()
        var boundaryCompleted = false
        EntitlementStore.shared.resetAccount()
        isBusy = true
        defer {
            if accountGeneration.accepts(accountToken) { isBusy = false }
        }
        do {
            let outcome = try await service.signUp(email: email, password: password)
            guard accountGeneration.accepts(accountToken) else { return }
            accountToken = completeAccountBoundary()
            boundaryCompleted = true
            switch outcome {
            case .signedIn(let userID):
                authenticatedOwnerID = userID
                EntitlementStore.shared.prepareForAccount(userID)
                do {
                    try await refreshAccountAccess(expectedUserID: userID)
                } catch {
                    EntitlementStore.shared.markUnavailable(expectedUserID: userID)
                }
                guard accountGeneration.accepts(accountToken) else { return }
                data = .empty
                route = .induction
            case .awaitingEmailConfirmation:
                awaitingConfirmationFor = email
            }
        } catch is CancellationError {
            return
        } catch {
            guard accountGeneration.accepts(accountToken) else { return }
            if !boundaryCompleted {
                accountToken = completeAccountBoundary()
                boundaryCompleted = true
            }
            showAlert(for: error)
        }
    }

    func signInWithApple(idToken: String, nonce: String, name: String? = nil) async {
        if isDeveloperSandbox { return }
        var accountToken = beginAccountBoundary()
        var boundaryCompleted = false
        EntitlementStore.shared.resetAccount()
        isBusy = true
        defer {
            if accountGeneration.accepts(accountToken) { isBusy = false }
        }
        do {
            let userID = try await service.signInWithApple(idToken: idToken, nonce: nonce)
            guard accountGeneration.accepts(accountToken) else { return }
            accountToken = completeAccountBoundary()
            boundaryCompleted = true
            healthLinkQuestion = userID
            authenticatedOwnerID = userID
            keepAppleName(name, for: userID)
            try await refreshDashboard(expectedUserID: userID)
            guard accountGeneration.accepts(accountToken) else { return }
            askHealthLinkIfNeeded(ownerID: userID, moment: .signIn)
            /* A returning Apple account already has a profile and goes home. A
               first-time one has none, and answers the questionnaire instead. */
            route = TrainingInduction.shouldEnterPortal(profile: data.profile, settings: data.settings)
                ? .portal : .induction
            guard let operation = accountOperationLease() else { return }
            try? await adoptAppleName(operation: operation)
            await startRealtimeSync(operation: operation)
        } catch is CancellationError {
            return
        } catch {
            guard accountGeneration.accepts(accountToken) else { return }
            if !boundaryCompleted {
                accountToken = completeAccountBoundary()
                boundaryCompleted = true
            }
            showAlert(for: error)
        }
    }

    /// Apple gives the name once, at the first sign-in, and the profile is only made at the end of the setup.
    func keepAppleName(_ name: String?, for ownerID: UUID) {
        guard let name = Profile.acceptedName(String((name ?? "").prefix(40))) else { return }
        defaults.set(name, forKey: Self.appleNameKey(ownerID))
    }

    func adoptAppleName(operation: AccountOperationLease) async throws {
        let key = Self.appleNameKey(operation.ownerID)
        guard let name = defaults.string(forKey: key), let profile, profile.userID == operation.ownerID else { return }
        if profile.hasDefaultName { try await updateProfile({ $0.displayName = name }, operation: operation) }
        defaults.removeObject(forKey: key)
    }

    private static func appleNameKey(_ ownerID: UUID) -> String { "fitr.apple-name." + ownerID.uuidString }

    var inductionRequiresStartingPoints: Bool {
        coachClientPolicy.canUseAvatar && (profile?.needsAvatarStartingPoints ?? true)
    }

    /// Turn questionnaire answers into a profile and a first twelve weeks.
    func completeInduction(
        _ input: TrainingInduction.Input,
        operation: AccountOperationLease
    ) async {
        await submitInduction(.answered(input), operation: operation)
    }

    /// Keep the facts required for honest nutrition, but leave every optional
    /// workout answer unclaimed when the person skips the remaining pages.
    func skipRemainingInduction(
        _ input: TrainingInduction.Input,
        operation: AccountOperationLease
    ) async {
        guard accountOperationIsCurrent(operation) else { return }
        guard TrainingInduction.canSkipRemaining(step: 3, input: input) else {
            alertMessage = "Complete consent, body details and your goal first."
            return
        }
        await submitInduction(.baselineOnly(input), operation: operation)
    }

    /// Continue without turning questionnaire defaults into claimed facts.
    /// Only an account-scoped settings marker is stored; there is deliberately
    /// no profile, generated programme or derived fitness snapshot.
    func skipInduction(operation: AccountOperationLease) async {
        await submitInduction(.skipped, operation: operation)
    }

    private func submitInduction(
        _ submission: TrainingInduction.Submission,
        operation: AccountOperationLease
    ) async {
        guard accountOperationIsCurrent(operation) else { return }
        if inductionRequiresStartingPoints && submission.avatarStartingPoints == nil {
            alertMessage = "Choose starting points"
            return
        }
        if isDeveloperSandbox {
            let baseline = DeveloperSandboxSamples.dashboard(ownerID: operation.ownerID, name: "Sample")
            var settings = data.settings ?? baseline.settings!
            let plan = submission.generatedPlan(userID: operation.ownerID, existingPrograms: data.programs)
            settings = submission.applyingAccountMetadata(to: settings, plan: plan, existingData: data)
            data.foods = baseline.foods
            data.profile = submission.requiresProfile ? baseline.profile : nil
            data.profile?.avatarStartingPointsRequired = true
            data.profile?.avatarStartingPoints = submission.avatarStartingPoints
            data.profile = data.profile.map(submission.applyingTyped)
            data.settings = settings
            if let plan { applyInductionPlan(plan, settings: settings) }
            try? await recordSignUpWeighIn(submission, operation: operation)
            await persistInductionEvidence(submission, operation: operation)
            guard accountOperationIsCurrent(operation) else { return }
            InductionView.clearDraft(operation.ownerID)
            openPlanReveal(after: submission, ownerID: operation.ownerID)
            return
        }
        do { try requireCurrentAccountOperation(operation) }
        catch { return }
        guard !isBusy else { return }
        isBusy = true
        defer {
            if accountOperationIsCurrent(operation) { isBusy = false }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-first-run") {
            submitInductionToFirstRunFixture(submission, operation: operation)
            return
        }
        #endif
        guard let userID = await service.currentUserID() else {
            guard accountOperationIsCurrent(operation) else { return }
            alertMessage = "Sign in again to continue."
            route = .welcome
            return
        }
        guard accountOperationIsCurrent(operation), userID == operation.ownerID else { return }
        serverSettings.savesPlan = true
        defer { serverSettings.savesPlan = false }
        do {
            var settings = try await service.createSettingsIfNeeded(userID: userID).rebound(to: userID)
            try requireCurrentAccountOperation(operation)
            var saved = settings
            // Before anything is marked, which makes the account look set up.
            settings = TrainingInduction.startingInSimple(settings, profile: data.profile)
            let plan = submission.generatedPlan(
                userID: userID,
                existingPrograms: data.programs,
                generationRevision: TrainingInduction.generationRevision(settings)
            )
            /* The typed numbers are saved before the plan. Whatever stops the
               rest leaves a person with these numbers and a way to build the
               plan, never a plan beside a body nobody described. */
            settings = plan == nil
                ? submission.applyingAccountMetadata(to: settings, plan: nil, existingData: data)
                : submission.markingPlanToCome(in: settings)
            try await service.replay(.change(settings, from: saved, table: "settings"))
            try requireCurrentAccountOperation(operation)
            data.settings = settings
            if submission.requiresProfile {
                let isAnotherTry = inductionProfileOwnerID == userID
                inductionProfileOwnerID = userID
                let profile = try await service.createProfileIfNeeded(
                    userID: userID,
                    goal: submission.profileGoal,
                    baseline: submission.profileBaseline,
                    activityLevel: submission.profileActivityLevel,
                    avatarStartingPoints: submission.avatarStartingPoints
                )
                try requireCurrentAccountOperation(operation)
                guard profile.userID == operation.ownerID else { throw CancellationError() }
                data.profile = profile
                if isAnotherTry, submission.applyingTyped(to: profile) != profile {
                    try await updateProfile({ $0 = submission.applyingTyped(to: $0) }, operation: operation)
                }
                try await adoptAppleName(operation: operation)
                try await recordSignUpWeighIn(submission, operation: operation)
            }
            if let plan {
                // The daily goals kept in the meantime are not sent yet.
                saved = settings
                settings = TrainingInduction.markingPendingPlan(data.settings ?? settings, plan: plan)
                try await service.replay(.change(settings, from: saved, table: "settings"))
                try requireCurrentAccountOperation(operation)
                data.settings = settings
                try await saveLocalSnapshot(operation: operation)
                try await service.saveInductionPlan(plan)
                try requireCurrentAccountOperation(operation)
                saved = settings
                settings = submission.applyingAccountMetadata(to: settings, plan: plan)
                try await service.replay(.change(settings, from: saved, table: "settings"))
                try requireCurrentAccountOperation(operation)
                applyInductionPlan(plan, settings: settings)
            }
            serverSettings.savesPlan = false
            // Everything typed is saved. Whoever quits during the rest still sees the plan at the next start.
            PopUps.keepReveal(submission.askedSessions, ownerID: userID, defaults: defaults)
            await persistInductionEvidence(submission, operation: operation)
            try await saveLocalSnapshot(operation: operation)
            do { try await refreshDashboard(expectedUserID: userID) }
            catch {
                try requireCurrentAccountOperation(operation)
                lastSyncAt = .now
            }
            try requireCurrentAccountOperation(operation)
            await resolveEntitlements()
            try requireCurrentAccountOperation(operation)
            InductionView.clearDraft(operation.ownerID)
            openPlanReveal(after: submission, ownerID: operation.ownerID)
        } catch is CancellationError {
            return
        } catch {
            guard accountOperationIsCurrent(operation) else { return }
            showAlert(for: error)
        }
    }

    /// The page after the questions. The mark outlives a quit on that page, and closing the reveal clears it.
    private func openPlanReveal(after submission: TrainingInduction.Submission, ownerID: UUID) {
        PopUps.keepReveal(submission.askedSessions, ownerID: ownerID, defaults: defaults)
        route = .consent
    }

    /// The first look at the own plan, for as long as nobody has closed it.
    var planReveal: PlanReveal? {
        guard let ownerID = accountOperationLease()?.ownerID, data.profile?.userID == ownerID,
              let asked = PopUps.reveal(ownerID: ownerID, defaults: defaults) else { return nil }
        // The coming days hold every weekday, and nothing done today raises them.
        let today = data.accountDay()
        let water = (1...7).compactMap { ISO8601DateFormatter.apexDateOnly.date(from: APEXDateMath.adding(days: $0, to: today)) }
            .map { hydrationTargetResolution(on: $0).targetML }
        guard let least = water.min(), let most = water.max() else { return nil }
        return PlanReveal.make(from: data, today: today, water: least...most, askedSessions: asked)
    }

    func closePlanReveal() {
        guard let ownerID = accountOperationLease()?.ownerID else { return }
        PopUps.keepReveal(nil, ownerID: ownerID, defaults: defaults)
        if popUp == .reveal { popUp = nil }
    }

    private func persistInductionEvidence(
        _ submission: TrainingInduction.Submission,
        operation: AccountOperationLease
    ) async {
        let userID = operation.ownerID
        let importedAt = ISO8601DateFormatter().string(from: .now)
        for draft in submission.fitnessEvidenceDrafts(userID: userID, importedAt: importedAt) {
            guard accountOperationIsCurrent(operation),
                  case .accepted(let evidence) = FitnessEvidenceNormalizer.normalize(
                    draft,
                    admission: .user,
                    referenceNow: importedAt
                  ) else { return }
            do {
                try await recordFitnessEvidence(evidence, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                // Raw answers remain in account-owned induction metadata and
                // transient RPC failures are already queued by the ledger.
                // A baseline sync issue must never strand a new account after
                // its profile and programme have been committed.
                continue
            }
        }
    }

    /// The weight typed at sign-up is that day's weigh-in, so a later reading is ordered against a dated one.
    private func recordSignUpWeighIn(
        _ submission: TrainingInduction.Submission,
        operation: AccountOperationLease
    ) async throws {
        // An account that already had a profile keeps its weight, and gets no weigh-in it never gave.
        guard let typed = submission.profileBaseline?.weightKG, data.profile?.weightKG == typed else { return }
        try await saveMorningWeight(typed, on: data.accountCalendarDate(), operation: operation)
    }

    #if DEBUG
    /// Deterministic authenticated first-run account used only by UI tests.
    /// It exercises the real submission and routing decisions without touching
    /// production Supabase data or allowing a preview-only no-op to pass.
    private func submitInductionToFirstRunFixture(
        _ submission: TrainingInduction.Submission,
        operation: AccountOperationLease
    ) {
        guard accountOperationIsCurrent(operation),
              operation.ownerID == Self.firstRunFixtureOwnerID else { return }
        let userID = operation.ownerID
        let fixture = APEXDebugFixture.dashboard(userID: userID)
        var settings = fixture.settings!
        settings.addons = [:]
        settings = TrainingInduction.startingInSimple(settings, profile: data.profile)
        let plan = submission.generatedPlan(userID: userID, existingPrograms: [])
        settings = submission.applyingAccountMetadata(to: settings, plan: plan, existingData: data)

        data.profile = submission.requiresProfile ? fixture.profile : nil
        data.profile?.avatarStartingPointsRequired = true
        data.profile?.avatarStartingPoints = submission.avatarStartingPoints
        data.profile = data.profile.map(submission.applyingTyped)
        data.settings = settings
        data.programs = plan?.programs ?? []
        data.programDays = plan?.programDays ?? []
        data.exercises = plan?.exercises ?? []
        data.snapshots = []
        EntitlementStore.shared.prepareForAccount(userID)
        if let profile = data.profile {
            EntitlementStore.shared.resolveDebugFixture(userID: profile.userID)
        }
        openPlanReveal(after: submission, ownerID: userID)
    }
    #endif

    /// The last step of a first run: permissions have been offered and the
    /// authenticated account opens for real.
    func finishOnboarding(operation: AccountOperationLease) async {
        guard accountOperationIsCurrent(operation) else { return }
        route = .portal
        await startRealtimeSync(operation: operation)
        guard accountOperationIsCurrent(operation) else { return }
        try? refreshNudges(operation: operation)
        guard accountOperationIsCurrent(operation) else { return }
    }

    private static let recoveryEmailKey = "fitr.pending-recovery.email"
    private static let recoveryExpiryKey = "fitr.pending-recovery.expiry"

    func requestPasswordReset(_ email: String) async throws {
        try await service.requestPasswordReset(email: email)
        UserDefaults.standard.set(email.lowercased(), forKey: Self.recoveryEmailKey)
        UserDefaults.standard.set(Date().addingTimeInterval(3600), forKey: Self.recoveryExpiryKey)
    }

    func finishPasswordReset(_ password: String) async throws {
        guard route == .resetPassword, let owner = authenticatedOwnerID else { throw CancellationError() }
        try await service.updateRecoveredPassword(password, owner: owner)
        guard authenticatedOwnerID == owner else { throw CancellationError() }
        await signOut(scope: .global)
        alertMessage = "Password updated. Sign in with your new password."
    }

    func deleteMyAccount(operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        guard !isDeveloperSandbox, !APEXRuntimeEnvironment.usesLocalUITestFixture() else { throw CancellationError() }
        try await service.deleteAuthenticatedAccount(owner: operation.ownerID)
        if accountOperationIsCurrent(operation) { await signOut() }
        let ownerKey = operation.ownerID.uuidString.lowercased()
        for key in defaults.dictionaryRepresentation().keys where key.lowercased().contains(ownerKey) {
            defaults.removeObject(forKey: key)
        }
        // Leaving the account above wrote an unfinished run to its draft once more.
        OrbitLocationManager.shared.clearPersistedDraft(for: operation.ownerID)
        try await offlineStore.eraseAccount(operation.ownerID)
    }

    func signOut(scope: SignOutScope = .local) async {
        if let owner = accountOperationLease()?.ownerID { InductionView.clearDraft(owner) }
        UserDefaults.standard.removeObject(forKey: Self.recoveryEmailKey)
        UserDefaults.standard.removeObject(forKey: Self.recoveryExpiryKey)
        if isDeveloperSandbox { invalidateDeveloperSandbox(); route = .welcome; return }
        var accountToken = beginAccountBoundary()
        accountToken = completeAccountBoundary()
        route = .welcome
        isBusy = true
        defer {
            if accountGeneration.accepts(accountToken) { isBusy = false }
        }
        do {
            try await service.signOut(scope: scope)
        } catch {
            /* The local privacy boundary and exit are already complete. If the
               network sign-out fails, keep the user safely outside rather than
               resurrecting the account or trapping them behind recovery. */
            guard accountGeneration.accepts(accountToken) else { return }
        }
    }

    /// The server ended this sign-in, so nothing can be read or saved any more: back to Welcome. The phone keeps
    /// the account's copy and its unsent changes for the next sign-in. An open workout or run is finished first.
    private func leaveEndedSignIn() async -> Bool {
        guard !isTraining else { return false }
        beginAccountBoundary()
        let accountToken = completeAccountBoundary()
        route = .welcome
        alertMessage = "Sign in again to continue."
        isBusy = true
        try? await service.signOut()
        if accountGeneration.accepts(accountToken) { isBusy = false }
        return true
    }

    /// The same, when the server ended it while the app was open or in the background.
    private func leftEndedSignIn() async -> Bool {
        guard authenticatedOwnerID != nil, service.client != nil, service.storedUserID == nil,
              !APEXRuntimeEnvironment.usesLocalUITestFixture() else { return false }
        return await leaveEndedSignIn()
    }

    func refreshDashboard(
        expectedUserID: UUID? = nil,
        refreshAccess: Bool = true
    ) async throws {
        if isDeveloperSandbox { return }
        let accountToken = accountGeneration.token
        isRefreshing = true
        defer {
            if accountGeneration.accepts(accountToken) {
                isRefreshing = false
                weighLiveChanges()
            }
        }
        guard let ownerID = expectedUserID ?? authenticatedOwnerID else {
            throw CancellationError()
        }
        if refreshAccess {
            await resolveEntitlements()
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        }
        guard accountAccessAllowsPrivateWork(for: ownerID) else {
            routeToAccessRecoveryBoundary(for: ownerID)
            throw CancellationError()
        }
        var followUpRefreshAvailable = true
        var refreshedUserID: UUID?
        while true {
        let readID = UUID(), readAt = ContinuousClock.now
        dashboardReadAt = readAt
        writesDuringRefresh[readID] = DashboardRefreshWrites(owner: ownerID)
        defer {
            writesDuringRefresh[readID] = nil
            Task { [offlineStore] in await offlineStore.endRead(readID) }
        }
        let supplementRefreshRevision = watchSupplementJournal(ownerID: ownerID).revision
        let pendingAtStart = await offlineStore.beginRead(readID, for: ownerID)
        guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        let planBefore = try? await planRecord(for: ownerID).row
        var next = try await service.loadDashboard(heldRuns: data.orbitRuns)
        let foundPlan = next.foundMealPlan
        var keptCachedDashboard = false
        guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        let currentUserID = await service.currentUserID()
        guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        if let profileID = next.profile?.userID,
           let settingsID = next.settings?.userID,
           profileID != settingsID {
            throw APEXServiceError.configurationMissing
        }
        if let expectedUserID,
           !TrainingInduction.isCompatibleDashboard(next, userID: expectedUserID) {
            throw APEXServiceError.configurationMissing
        }
        if let currentUserID {
            guard expectedUserID == nil || expectedUserID == currentUserID,
                  TrainingInduction.isCompatibleDashboard(next, userID: currentUserID)
            else { throw APEXServiceError.configurationMissing }
        }
        let authenticatedUserID = next.profile?.userID
            ?? next.settings?.userID
            ?? expectedUserID
            ?? currentUserID
        refreshedUserID = authenticatedUserID
        if let foundPlan, authenticatedUserID == ownerID {
            await adoptMealPlan(foundPlan, before: planBefore, ownerID: ownerID)
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        }
        if let authenticatedUserID,
           let bootstrap = TrainingInduction.missingProfileBootstrap(
               in: next,
               authenticatedUserID: authenticatedUserID
           ) {
            next.profile = try await service.createProfileIfNeeded(
                userID: bootstrap.userID,
                goal: bootstrap.goal
            )
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        }
        if let authenticatedUserID {
            EntitlementStore.shared.prepareForAccount(authenticatedUserID)
            next.settings = next.settings?.rebound(to: authenticatedUserID)
        }
        if let authenticatedUserID,
           let installation = try BespokeProgrammeUpgrade.prepare(in: next, authenticatedOwnerID: authenticatedUserID) {
            try await service.installBespokeProgramme(installation)
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
            next = installation.dashboard
        }
        var cachedDashboardForLegacyMigration: DashboardData?
        var pendingAfterReconciliation: [OfflineOperation]?
        var failuresAfterReconciliation: [FailedOfflineOperation]?
        if let userID = authenticatedUserID {
            let cachedDashboard = try? await offlineStore.loadDashboard(for: userID)
            cachedDashboardForLegacyMigration = cachedDashboard
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
            let reconciliation = try? await offlineStore.reconcileFailures(
                for: userID,
                dashboard: next
            )
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
            let requeuedOperationIDs = reconciliation?.requeuedOperationIDs ?? []
            if requeuedOperationIDs.isEmpty == false {
                await flushPendingChanges(for: userID)
                guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
                pendingAfterReconciliation = try? await offlineStore.pendingOperations(for: userID)
                guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
                failuresAfterReconciliation = try? await offlineStore.failedOperations(for: userID)
                guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
                switch OfflineFailureReplayRefreshPlan.make(
                    requeuedOperationIDs: requeuedOperationIDs,
                    pendingOperationIDs: pendingAfterReconciliation.map { Set($0.map(\.id)) },
                    failedOperationIDs: failuresAfterReconciliation.map { Set($0.map(\.id)) },
                    hasCachedDashboard: cachedDashboard != nil
                ) {
                case .reloadRemote:
                    if followUpRefreshAvailable {
                        followUpRefreshAvailable = false
                        continue
                    }
                    if let cachedDashboard { next = cachedDashboard; keptCachedDashboard = true }
                case .preserveCached:
                    if let cachedDashboard { next = cachedDashboard; keptCachedDashboard = true }
                case .useRemote:
                    break
                }
            }
        }
        let serverEatingTimes = next.settings?.addons[EatingTime.key]
        next = await preservingPendingRows(in: next, ownerID: ownerID, readID: readID,
            startedAtRevision: supplementRefreshRevision, pendingAtStart: pendingAtStart)
        guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        // A repair below sends only what it changed, never this copy's other settings over newer ones.
        let settingsBeforeRepairs = next.settings
        // Two reads can overlap. The older one knows less and must not come last.
        if let dashboardShownAt, dashboardShownAt > readAt { return }
        dashboardShownAt = readAt
        var settingsWithEatingTimes: UserSettings?
        if !keptCachedDashboard, let settings = next.settings {
            let held = data.settings?.userID == settings.userID ? data.settings?.addons[EatingTime.key] : nil
            if let addons = EatingTime.keepingEatingTimes(
                settings.addons, held: EatingTime.stored(EatingTime.joinEatingTimes(serverEatingTimes, held))
            ) {
                next.settings?.addons = addons
                settingsWithEatingTimes = serverSettings.savesPlan ? nil : next.settings
            }
        }
        let repairedPlanSettings: UserSettings?
        if let repaired = TrainingInduction.repairingProtectedOriginalProgramme(in: next) {
            next = repaired
            repairedPlanSettings = repaired.settings
        } else {
            repairedPlanSettings = nil
        }
        let migratedRestingEnergySettings: UserSettings?
        if let authenticatedUserID {
            migratedRestingEnergySettings = RestingEnergyPolicy.migrateLegacyProfileValue(
                in: &next,
                ownerID: authenticatedUserID,
                fallbackProfile: cachedDashboardForLegacyMigration?.profile
            )
        } else {
            migratedRestingEnergySettings = nil
        }
        next.foods = next.foods.map(FoodHydration.resolved)
        var settingsWithWaitingHealthReads: UserSettings?
        if !keptCachedDashboard,
           let addons = serverSettings.serverCopyLoaded(for: authenticatedUserID, addons: next.settings?.addons) {
            // Health reads made over the older row go onto the server's row and are sent with it.
            next.settings?.addons = addons
            settingsWithWaitingHealthReads = next.settings
        }
        data = next
        if let settingsToPersist = settingsWithWaitingHealthReads ?? migratedRestingEnergySettings ?? repairedPlanSettings
            ?? settingsWithEatingTimes {
            await persistUpsert(
                settingsToPersist,
                from: settingsBeforeRepairs,
                table: "settings",
                onConflict: "user_id",
                ownerID: settingsToPersist.userID,
                expectedAccountToken: accountToken,
                surfacePermanentFailure: false
            )
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        }
        if let authenticatedUserID {
            await ensureHydrationDefaults(ownerID: authenticatedUserID)
            publishHydrationState()
        }
        lastSyncAt = .now
        if let userID = authenticatedUserID {
            try? await offlineStore.saveDashboard(data, for: userID)
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
            let count: Int?
            if let pendingAfterReconciliation {
                count = pendingAfterReconciliation.count
            } else {
                count = try? await offlineStore.pendingOperations(for: userID).count
            }
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
            pendingSyncCount = count ?? 0
            let failures: [FailedOfflineOperation]?
            if let failuresAfterReconciliation {
                failures = failuresAfterReconciliation
            } else {
                failures = try? await offlineStore.failedOperations(for: userID)
            }
            guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
            if let failures {
                failedSyncOperations = failures
                failedSyncCount = failures.count
            }
        }
        break
        }
        if let operation = accountOperationLease() {
            try? await considerWeeklyCalibration(operation: operation)
        }
        guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
        await refreshCoachContext(expectedUserID: refreshedUserID)
        guard accountGeneration.accepts(accountToken) else { throw CancellationError() }
    }

    /// Store a new profile picture.
    ///
    /// Uploaded first, recorded second: a profile pointing at a file that was
    /// never stored would show a broken picture on every device the account
    /// opens on.
    func setAvatar(data: Data, operation: AccountOperationLease) async throws {
        if isDeveloperSandbox { throw CancellationError() }
        try requireCurrentAccountOperation(operation)
        guard verifiedPersistenceOwnerID(operation.ownerID) == operation.ownerID,
              profile?.userID == operation.ownerID else { throw CancellationError() }
        let path: String
        do {
            path = try await service.uploadAvatar(userID: operation.ownerID, data: data)
        } catch {
                try requireCurrentAccountOperation(operation)
                throw error
        }
        try requireCurrentAccountOperation(operation)
        // As it stands after the upload: a change made meanwhile stays.
        guard let before = profile else { throw CancellationError() }
        var profile = before
        profile.avatarPath = path
        profile.updatedAt = Date().ISO8601Format()
        self.data.profile = profile
        await persistUpsert(
            profile,
            from: before,
            table: "profile",
            onConflict: "user_id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func signedAvatarURL(operation: AccountOperationLease) async throws -> URL {
        if isDeveloperSandbox { throw CancellationError() }
        try requireCurrentAccountOperation(operation)
        guard let profile, profile.userID == operation.ownerID,
              let path = profile.avatarPath,
              path.hasPrefix(operation.ownerID.uuidString.lowercased() + "/") else {
            throw CancellationError()
        }
        let url = try await service.signedProgressURL(path: path)
        try requireCurrentAccountOperation(operation)
        return url
    }

    /// Pull today's activity from Apple Health on open, without prompting.
    ///
    /// The phone records steps by itself, and a watch writes to the same place,
    /// so there is nothing to wait for and no reason to make anyone press a
    /// button for data the system already has.
    func importHealthQuietly(operation: AccountOperationLease) async {
        if isDeveloperSandbox { return }
        guard accountAccessAllowsPrivateWork(for: operation.ownerID),
              healthImportIsEnabled(operation: operation) else { return }
        let hasNewQuestion = await HealthKitManager.shared.hasNewReadAccessToAsk()
        guard accountOperationIsCurrent(operation) else { return }
        if hasNewQuestion {
            healthWasNeverAsked = await HealthKitManager.shared.wasNeverAsked()
            guard accountOperationIsCurrent(operation) else { return }
            healthAccessWaits = true
        }
        await importGrantedHealth(operation: operation)
    }

    /// Apple's own permission sheet, once its turn has come (`PopUp.healthAccess`).
    func askForHealthAccess(operation: AccountOperationLease) async {
        await HealthKitManager.shared.requestNewReadAccessIfNeeded()
        guard accountOperationIsCurrent(operation) else { return }
        healthAccessWaits = false
        // Not the import above: after an error it would ask again at once.
        await importGrantedHealth(operation: operation)
    }

    private func importGrantedHealth(operation: AccountOperationLease) async {
        await mirrorFoodWaterToHealth(on: data.accountCalendarDate(), operation: operation)
        guard accountOperationIsCurrent(operation) else { return }
        HealthKitManager.shared.waterClock = data.companionDayClock(supportsAccountDay: true)
        if let snapshot = await HealthKitManager.shared.silentRefresh(ownerID: operation.ownerID) {
            guard accountOperationIsCurrent(operation) else { return }
            await applyHealthSnapshot(snapshot, operation: operation)
        } else {
            guard accountOperationIsCurrent(operation) else { return }
            await importHealthWorkoutChanges(operation: operation)
        }
    }

    func connectHealth(operation: AccountOperationLease) async -> Bool {
        if isDeveloperSandbox { return false }
        do {
            try await enableHealthImport(operation: operation)
        } catch {
            return false
        }
        guard accountOperationIsCurrent(operation) else { return false }
        HealthKitManager.shared.waterClock = data.companionDayClock(supportsAccountDay: true)
        let snapshot = await HealthKitManager.shared.requestAccessAndImport(
            ownerID: operation.ownerID
        )
        guard accountOperationIsCurrent(operation) else { return false }
        bindHealthBackgroundMonitoring(operation: operation)
        guard let snapshot else { return false }
        await applyHealthSnapshot(snapshot, operation: operation)
        return accountOperationIsCurrent(operation)
    }

    func reconnectHealthWaterAccess(operation: AccountOperationLease) async {
        if isDeveloperSandbox { return }
        do { try await enableHealthImport(operation: operation) }
        catch { return }
        await HealthKitManager.shared.reconnectWaterAccess()
        guard accountOperationIsCurrent(operation) else { return }
        if HealthKitManager.shared.waterWriteState == .authorized {
            await importHealthQuietly(operation: operation)
        }
    }

    func startWatchWorkout(
        day: ProgramDay,
        exercises: [Exercise],
        launchID: UUID,
        operation: AccountOperationLease
    ) async {
        if isDeveloperSandbox { return }
        guard Task.isCancelled == false,
              accountOperationIsCurrent(operation),
              healthLinkQuestion != operation.ownerID,
              !defaults.bool(forKey: HealthDeviceLink.declinedKey(ownerID: operation.ownerID)),
              TrainingInduction.workoutOwnerID(in: data, day: day) == operation.ownerID,
              exercises.allSatisfy({
                  $0.userID == operation.ownerID && $0.programDayID == day.id
              }) else { return }
        let kind = WatchWorkoutHandoff.resolve(
            dayType: day.dayType,
            name: day.name,
            exerciseNames: exercises.map(\.name)
        )
        // Preserve the request's causal time across the asynchronous HealthKit
        // handoff. If an account disconnect lands while this await is pending,
        // the Watch can reject the older launch even if its command arrives late.
        let launchCommand = WatchWorkoutCommand.starting(
            ownerID: operation.ownerID,
            launchID: launchID
        )
        let started = await HealthKitManager.shared.startWatchWorkout(kind)
        guard started else { return }
        // The Watch queues an early HKWorkoutConfiguration until this identity
        // arrives. Sending only after a successful handoff also prevents a
        // failed launch intent from consuming a later configuration.
        hydrationConnectivity?.send(launchCommand)
        guard Task.isCancelled == false,
              accountOperationIsCurrent(operation) else {
            /* Stop may have been sent while HealthKit was still launching the
               Watch app. Repeat it after a late successful launch so a
               dismissed or previous-account workout cannot remain active. */
            stopWatchWorkout(launchID: launchID, operation: operation)
            return
        }
    }

    func stopWatchWorkout(
        launchID: UUID,
        operation: AccountOperationLease
    ) {
        if isDeveloperSandbox { return }
        /* Disappearance can be caused by an account boundary. Owner plus launch
           identity means a delayed stop cannot terminate a newer session for
           that same owner. */
        hydrationConnectivity?.send(.stopping(
            ownerID: operation.ownerID,
            launchID: launchID
        ))
    }

    private static var clientBuildNumber: Int {
        let bundleVersionKey = kCFBundleVersionKey as String
        if let number = Bundle.main.object(forInfoDictionaryKey: bundleVersionKey) as? NSNumber {
            return number.intValue
        }
        if let string = Bundle.main.object(forInfoDictionaryKey: bundleVersionKey) as? String {
            return Int(string) ?? 0
        }
        return 0
    }

    /// Refresh the small account-access fact independently of the dashboard.
    /// This keeps a profileless first run and a slow/failed dashboard fetch
    /// from being misreported as an access denial.
    func refreshAccountAccess(expectedUserID: UUID? = nil) async throws {
        if isDeveloperSandbox { return }
        let accountToken = accountGeneration.token
        guard let ownerID = expectedUserID ?? authenticatedOwnerID,
              authenticatedOwnerID == ownerID else {
            throw CancellationError()
        }
        EntitlementStore.shared.prepareForAccount(ownerID)
        let envelope = try await service.loadAccountAccess(
            platform: "ios",
            build: Self.clientBuildNumber
        )
        guard accountGeneration.accepts(accountToken),
              authenticatedOwnerID == ownerID else { throw CancellationError() }
        guard EntitlementStore.shared.resolve(
            envelope: envelope,
            expectedUserID: ownerID
        ) else {
            EntitlementStore.shared.markUnavailable(expectedUserID: ownerID)
            throw AccountAccessValidationError.invalidEnvelope
        }
        if EntitlementStore.shared.isUnlocked {
            suspendedAccessOwnerID = nil
        }
        try? await offlineStore.saveAccountAccess(envelope, for: ownerID)
    }

    func resolveEntitlements() async {
        if isDeveloperSandbox { return }
        guard let ownerID = authenticatedOwnerID else { return }
        do {
            try await refreshAccountAccess(expectedUserID: ownerID)
        } catch is CancellationError {
            return
        } catch {
            EntitlementStore.shared.markUnavailable(expectedUserID: ownerID)
        }
    }

    /// Rebuild account services only after recovery has obtained a fresh,
    /// owner-matched grant. Sensor and realtime work were stopped at denial.
    func resumePrivateWorkAfterAccessRecovery(
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard accountAccessAllowsPrivateWork(for: operation.ownerID) else {
            throw AccountAccessValidationError.invalidEnvelope
        }
        if let accessServiceSuspensionTask {
            await accessServiceSuspensionTask.value
            self.accessServiceSuspensionTask = nil
        }
        try requireCurrentAccountOperation(operation)
        try await refreshDashboard(
            expectedUserID: operation.ownerID,
            refreshAccess: false
        )
        try requireCurrentAccountOperation(operation)
        route = TrainingInduction.shouldEnterPortal(profile: data.profile, settings: data.settings)
            ? .portal : .induction
        if route == .portal {
            await startRealtimeSync(operation: operation)
            try requireCurrentAccountOperation(operation)
            await importHealthQuietly(operation: operation)
        }
    }

    func refreshCoachContext(expectedUserID: UUID? = nil) async {
        if isDeveloperSandbox { return }
        guard let ownerID = verifiedPersistenceOwnerID(), expectedUserID == nil || expectedUserID == ownerID else {
            return
        }
        coachRefreshRevision &+= 1
        let revision = coachRefreshRevision
        let token = accountGeneration.token
        do {
            let context = try await service.loadCoachContext()
            guard coachRefreshRevision == revision, accountGeneration.accepts(token), verifiedPersistenceOwnerID(ownerID) == ownerID else { return }
            coachContext = context
        } catch is CancellationError {
            return
        } catch {
            // Preserve the last server-authoritative answer during a transient
            // outage. Account boundaries clear it synchronously above.
        }
    }

    func loadCoachRoster(
        query: String = "",
        operation: AccountOperationLease
    ) async throws -> [CoachRosterEntry] {
        if let sandboxSamples {
            try requireCurrentAccountOperation(operation)
            return sandboxSamples.coachRoster().filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }
        }
        try requireCurrentAccountOperation(operation)
        #if DEBUG
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            let roster = APEXDebugFixture.coachRoster()
            let result = query.isEmpty
                ? roster
                : roster.filter { $0.displayName.localizedCaseInsensitiveContains(query) }
            try requireCurrentAccountOperation(operation)
            return result
        }
        #endif
        do {
            let roster = try await service.loadCoachRoster(query: query)
            try requireCurrentAccountOperation(operation)
            return roster
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
    }

    func createCoachInvitation(
        email: String,
        scopes: Set<CoachConsentScope>,
        visualProgressRequested: Bool,
        operation: AccountOperationLease
    ) async throws -> CoachInvitationReceipt {
        if isDeveloperSandbox {
            try requireCurrentAccountOperation(operation)
            return CoachInvitationReceipt(invitationID: UUID(), token: "sample-only-\(UUID().uuidString)",
                expiresAt: Date().addingTimeInterval(86400).ISO8601Format())
        }
        try requireCurrentAccountOperation(operation)
        do {
            let receipt = try await service.createCoachInvitation(
                email: email,
                scopes: scopes,
                visualProgressRequested: visualProgressRequested
            )
            try requireCurrentAccountOperation(operation)
            return receipt
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
    }

    func previewCoachInvitation(
        token: String,
        operation: AccountOperationLease
    ) async throws -> CoachInvitationPreview {
        if isDeveloperSandbox {
            try requireCurrentAccountOperation(operation)
            guard token.hasPrefix("sample-only-") else { throw CancellationError() }
            return CoachInvitationPreview(coachDisplayName: LanguageState.shared.text("Sample coach"),
                requestedScopes: [.nutrition, .workouts, .hydration, .avatar],
                visualProgressRequested: false, expiresAt: Date().addingTimeInterval(86400).ISO8601Format())
        }
        try requireCurrentAccountOperation(operation)
        do {
            let preview = try await service.previewCoachInvitation(token: token)
            try requireCurrentAccountOperation(operation)
            return preview
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
    }

    func acceptCoachInvitation(
        token: String,
        scopes: Set<CoachConsentScope>,
        visualProgressConsent: Bool,
        operation: AccountOperationLease
    ) async throws {
        if let sandboxSamples {
            try requireCurrentAccountOperation(operation)
            guard token.hasPrefix("sample-only-") else { throw CancellationError() }
            coachContext = sandboxSamples.coachPlanContext()
            try await updateCoachScopes(relationshipID: sandboxSamples.relationshipID, scopes: scopes,
                visualProgressConsent: false, operation: operation)
            return
        }
        try requireCurrentAccountOperation(operation)
        let context: CoachAccountContext
        do {
            context = try await service.acceptCoachInvitation(
                token: token,
                scopes: scopes,
                visualProgressConsent: visualProgressConsent
            )
        } catch {
                try requireCurrentAccountOperation(operation)
                throw error
        }
        try requireCurrentAccountOperation(operation)
        coachContext = context
        try await refreshAccountAccess(expectedUserID: operation.ownerID)
        try requireCurrentAccountOperation(operation)
    }

    func loadCoachClientOverview(
        relationshipID: UUID,
        operation: AccountOperationLease
    ) async throws -> CoachClientOverview {
        if let sandboxSamples {
            try requireCurrentAccountOperation(operation)
            guard let overview = sandboxSamples.coachClientOverview(), overview.relationshipID == relationshipID else { throw CancellationError() }
            return overview
        }
        try requireCurrentAccountOperation(operation)
        #if DEBUG
        if APEXRuntimeEnvironment.usesLocalUITestFixture(),
           let overview = APEXDebugFixture.coachClientOverview(),
           overview.relationshipID == relationshipID {
            try requireCurrentAccountOperation(operation)
            return overview
        }
        #endif
        do {
            let overview = try await service.loadCoachClientOverview(relationshipID: relationshipID)
            try requireCurrentAccountOperation(operation)
            return overview
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
    }

    func saveCoachPlan(
        relationshipID: UUID,
        plan: CoachPlanDraft,
        expectedVersion: Int,
        operation: AccountOperationLease
    ) async throws -> CoachPlanVersionReceipt {
        if let sandboxSamples {
            try requireCurrentAccountOperation(operation)
            return try sandboxSamples.save(plan: plan, relationshipID: relationshipID, expectedVersion: expectedVersion, publish: false)
        }
        try requireCurrentAccountOperation(operation)
        do {
            let receipt = try await service.saveCoachPlan(
                relationshipID: relationshipID,
                plan: plan,
                expectedVersion: expectedVersion,
                publish: false
            )
            try requireCurrentAccountOperation(operation)
            return receipt
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
    }

    func publishCoachPlan(
        relationshipID: UUID,
        plan: CoachPlanDraft,
        expectedVersion: Int,
        operation: AccountOperationLease
    ) async throws -> CoachPlanVersionReceipt {
        if let sandboxSamples {
            try requireCurrentAccountOperation(operation)
            return try sandboxSamples.save(plan: plan, relationshipID: relationshipID, expectedVersion: expectedVersion, publish: true)
        }
        try requireCurrentAccountOperation(operation)
        do {
            let receipt = try await service.saveCoachPlan(
                relationshipID: relationshipID,
                plan: plan,
                expectedVersion: expectedVersion,
                publish: true
            )
            try requireCurrentAccountOperation(operation)
            return receipt
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
    }

    func acknowledgeCoachPlan(
        planVersionID: UUID,
        operation: AccountOperationLease
    ) async throws {
        if isDeveloperSandbox {
            try requireCurrentAccountOperation(operation)
            try updateSandboxPlanReceipt(planVersionID: planVersionID, activate: false, ownerID: operation.ownerID)
            return
        }
        try requireCurrentAccountOperation(operation)
        do {
            _ = try await service.acknowledgeCoachPlan(planVersionID: planVersionID)
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
        try requireCurrentAccountOperation(operation)
        await refreshCoachContext()
        try requireCurrentAccountOperation(operation)
    }

    func activateCoachPlan(
        planVersionID: UUID,
        operation: AccountOperationLease
    ) async throws {
        if isDeveloperSandbox {
            try requireCurrentAccountOperation(operation)
            try updateSandboxPlanReceipt(planVersionID: planVersionID, activate: true, ownerID: operation.ownerID)
            return
        }
        try requireCurrentAccountOperation(operation)
        do {
            _ = try await service.activateCoachPlan(planVersionID: planVersionID)
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
        try requireCurrentAccountOperation(operation)
        do {
            try await refreshDashboard()
            try requireCurrentAccountOperation(operation)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try requireCurrentAccountOperation(operation)
            // Activation already succeeded server-side. Preserve that causal
            // result and refresh the coach envelope independently instead of
            // surfacing a retry that could imply the activation failed.
            await refreshCoachContext()
            try requireCurrentAccountOperation(operation)
        }
    }

    func updateCoachScopes(
        relationshipID: UUID,
        scopes: Set<CoachConsentScope>,
        visualProgressConsent: Bool,
        operation: AccountOperationLease
    ) async throws {
        if isDeveloperSandbox {
            try requireCurrentAccountOperation(operation)
            guard let sponsorship = coachContext.sponsorship, sponsorship.relationshipID == relationshipID else { throw CancellationError() }
            let updated = CoachSponsorshipSummary(relationshipID: relationshipID,
                coachDisplayName: sponsorship.coachDisplayName,
                relationshipStatus: sponsorship.relationshipStatus, seatState: sponsorship.seatState,
                offeredScopes: sponsorship.offeredScopes, consentedScopes: scopes.intersection(sponsorship.offeredScopes),
                graceEndsAt: sponsorship.graceEndsAt)
            coachContext = CoachAccountContext(coach: coachContext.coach, sponsorship: updated,
                currentPlan: coachContext.currentPlan, capabilities: coachContext.capabilities)
            return
        }
        try requireCurrentAccountOperation(operation)
        let context: CoachAccountContext
        do {
            context = try await service.updateCoachScopes(
                relationshipID: relationshipID,
                scopes: scopes,
                visualProgressConsent: visualProgressConsent
            )
        } catch {
                try requireCurrentAccountOperation(operation)
                throw error
        }
        try requireCurrentAccountOperation(operation)
        coachContext = context
    }

    func endCoachRelationship(
        relationshipID: UUID,
        operation: AccountOperationLease
    ) async throws {
        if isDeveloperSandbox {
            try requireCurrentAccountOperation(operation)
            guard coachContext.sponsorship?.relationshipID == relationshipID else { throw CancellationError() }
            coachContext = .empty
            route = .welcome
            return
        }
        try requireCurrentAccountOperation(operation)
        do {
            _ = try await service.endCoachRelationship(relationshipID: relationshipID)
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }
        try requireCurrentAccountOperation(operation)
        coachRefreshRevision &+= 1
        if let previous = coachContext.sponsorship, previous.relationshipID == relationshipID {
            let archive = CoachSponsorshipSummary(relationshipID: relationshipID,
                coachDisplayName: previous.coachDisplayName, relationshipStatus: .grace, seatState: .grace,
                offeredScopes: previous.offeredScopes, consentedScopes: [], graceEndsAt: nil)
            coachContext = CoachAccountContext(coach: coachContext.coach, sponsorship: archive, currentPlan: coachContext.currentPlan,
                capabilities: .init(coachWorkspace: coachContext.capabilities.coachWorkspace, sponsoredClient: false))
        }
        await refreshCoachContext()
        try requireCurrentAccountOperation(operation)
        await resolveEntitlements()
        try requireCurrentAccountOperation(operation)
    }

    /*
     * The brain lives on the phone now. Every material data change replays
     * the deterministic engine from the baseline date, exactly like the web
     * client, and the newest snapshot is upserted under the same
     * deterministic per-user id so both clients converge on one row.
     * A missing network never freezes stats again: decay, synergies and
     * imports all keep computing offline.
     */
    private func recomputeBrain() {
        guard !brainRecomputing else { return }
        #if DEBUG
        // This explicit visual fixture supplies synthetic history; replaying
        // its single day of sample logs would replace the 90 plotted dates.
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test"),
           ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-avatar-history") {
            brainSynergies = []
            return
        }
        #endif
        let goals = DailyWaterTargets(data: data, coachManaged: coachContext.capabilities.sponsoredClient && !coachClientPolicy.canCreateCustomWorkouts,
                                      followsCoach: coachClientPolicy.canFollowCoachPlan, includeCustom: coachClientPolicy.canCreateCustomWorkouts)
        let now = Date()
        guard let userID = data.profile?.userID,
              let scored = FitnessBrainService.scoredInput(from: data, waterTargets: goals, now: now) else {
            avatarDomainScores = [:]
            healthWeek = nil
            brainSynergies = []
            return
        }
        var input = scored.input
        let today = data.accountDay(at: now)
        let rulesFrom = avatarRulesDay(for: userID, baselineDate: input.profile.baselineDate, today: today)
        input.rulesFrom = rulesFrom
        let result = FitnessBrainEngine.compute(input, throughDate: today)
        avatarDomainScores = result.domainScores
        healthWeek = result.week

        let published = result.publishableSnapshots
        let rows = FitnessBrainService.appSnapshots(published, userID: userID)
        brainRecomputing = true
        data.snapshots = rows
        brainSynergies = result.synergies
        brainRecomputing = false

        guard !isDeveloperSandbox, verifiedPersistenceOwnerID(userID) == userID else { return }
        storeScoreGoalHistory(scored.history, changed: scored.historyChanged, userID: userID)
        recordAvatarRulesDay(rulesFrom, userID: userID)
        if let raw = result.snapshots.last, let row = rows.last ?? FitnessBrainService.appSnapshots([raw], userID: userID).first {
            let publication = AvatarScorePublication(row: row, verified: published.last)
            guard lastAvatarPublication != publication else { scheduleFitnessBrainShadowObservation(); return }
            #if DEBUG
            // UI automation runs an unauthenticated local fixture; a remote
            // persist would fail into the offline path and raise an alert
            // over the screen mid-test.
            if APEXRuntimeEnvironment.usesLocalUITestFixture() { return }
            #endif
            let accountToken = accountGeneration.token
            let previous = avatarPublicationTask
            lastAvatarPublication = publication
            avatarPublicationTask = Task { [weak self] in
                await previous?.value
                guard let self,
                      !Task.isCancelled, self.lastAvatarPublication == publication,
                      self.accountGeneration.accepts(accountToken),
                      self.verifiedPersistenceOwnerID(userID) == userID else { return }
                do {
                    try await self.offlineStore.enqueueAvatarPublication(publication, for: userID)
                    guard self.accountGeneration.accepts(accountToken) else { return }
                    await self.flushPendingChanges(for: userID)
                } catch {
                    if self.accountGeneration.accepts(accountToken), self.lastAvatarPublication == publication {
                        self.lastAvatarPublication = nil
                    }
                }
            }
        }
        scheduleFitnessBrainShadowObservation()
    }

    private static func avatarRulesDayKey(_ userID: UUID) -> String {
        "apex.avatar-rules-from.v1.\(userID.uuidString.lowercased())"
    }

    /// The day this account's current Avatar rules start: tomorrow for an account with history, so an
    /// update moves nothing, or the start date of a new account. Kept on the device until the server has it.
    private func avatarRulesDay(for userID: UUID, baselineDate: String, today: String) -> String {
        let key = Self.avatarRulesDayKey(userID)
        let stored = UserDefaults.standard.string(forKey: key)
        let day = AvatarRulesDay.kept(stored, baselineDate: baselineDate, today: today)
        if stored != day { UserDefaults.standard.set(day, forKey: key) }
        return day
    }

    /// One direct write of the column per launch, never through the sync queue: a server without the
    /// column refuses only this write. The server keeps the earliest day any client wrote, and this
    /// device adopts it.
    private func recordAvatarRulesDay(_ day: String, userID: UUID) {
        #if DEBUG
        if APEXRuntimeEnvironment.usesLocalUITestFixture() { return }
        #endif
        guard recordedAvatarRulesDays.insert("\(userID.uuidString):\(day)").inserted else { return }
        let accountToken = accountGeneration.token
        let service = service
        Task { [weak self] in
            let saved = await AvatarRulesDay.reconcile(local: day) {
                try await service.recordAvatarRulesDay($0, ownerID: userID)
            }
            guard let self, saved != day, self.accountGeneration.accepts(accountToken),
                  self.verifiedPersistenceOwnerID(userID) == userID else { return }
            UserDefaults.standard.set(saved, forKey: Self.avatarRulesDayKey(userID))
            self.recomputeBrain()
        }
    }

    /// Keeps the goals earlier days were graded against with the settings, so a goal changed
    /// later applies from that day and never regrades history.
    private func storeScoreGoalHistory(_ history: ScoreGoalHistory, changed: Bool, userID: UUID) {
        guard changed, var settings = data.settings, settings.userID == userID else { return }
        #if DEBUG
        // The local UI-test fixture is unauthenticated and must not reach the remote store.
        if APEXRuntimeEnvironment.usesLocalUITestFixture() { return }
        #endif
        let before = settings
        settings.keep(history)
        brainRecomputing = true
        data.settings = settings
        brainRecomputing = false
        // The scores already use the history. Sending it waits for the server's settings row,
        // and the recalculation that follows that load records the same change.
        guard serverSettings.allowsSave(for: userID) else { return }
        let accountToken = accountGeneration.token
        Task { [weak self] in
            await self?.persistUpsert(
                settings, from: before, table: "settings", onConflict: "user_id", ownerID: userID,
                expectedAccountToken: accountToken, surfacePermanentFailure: false)
        }
    }

    private func scheduleFitnessBrainShadowObservation() {
        if isDeveloperSandbox { return }
        #if DEBUG
        let processInfo = ProcessInfo.processInfo
        if processInfo.environment["APEX_UI_TESTING"] == "1"
            || processInfo.arguments.contains(where: { $0.hasPrefix("-apex-ui-test") }) {
            return
        }
        #endif
        guard let profile,
              verifiedPersistenceOwnerID(profile.userID) == profile.userID else { return }
        let observedOn = data.accountDay()
        let resolved = ProfileIntegrityPolicy.resolve(profile)
        let observation = FitnessBrainShadowValidator.runtimeObservation(
            ownerID: profile.userID,
            observedOn: observedOn,
            platform: .ios,
            profileKind: resolved.kind == .bespoke ? .bespoke : .standard,
            birthdate: profile.birthdate,
            sex: profile.sex,
            legacySnapshots: data.snapshots,
            evidence: data.fitnessEvidence ?? []
        )
        let parameters = FitnessBrainShadowRPCParameters(observation: observation)
        guard let encoded = try? JSONEncoder().encode(parameters) else { return }
        let signature = "\(profile.userID.uuidString.lowercased()):\(encoded.base64EncodedString())"
        guard lastShadowObservationSignature != signature else { return }
        lastShadowObservationSignature = signature
        let ownerID = profile.userID
        let accountToken = accountGeneration.token

        Task { [weak self, offlineStore] in
            guard let self,
                  self.accountGeneration.accepts(accountToken),
                  self.verifiedPersistenceOwnerID(ownerID) == ownerID else { return }
            do {
                let operation = try OfflineOperation.rpc(
                    "record_fitness_brain_shadow_observation",
                    params: parameters
                )
                try await offlineStore.enqueueLatestFitnessBrainShadowObservation(
                    operation,
                    for: ownerID
                )
                guard self.accountGeneration.accepts(accountToken),
                      self.verifiedPersistenceOwnerID(ownerID) == ownerID else { return }
                self.pendingSyncCount = (try? await offlineStore.pendingOperations(for: ownerID).count)
                    ?? self.pendingSyncCount
                await self.flushPendingChanges(for: ownerID)
            } catch {
                // Shadow telemetry is observational only. A persistence error
                // must never alter or interrupt the user's visible v1 Avatar.
            }
        }
    }

    func refresh() async {
        if isDeveloperSandbox { return }
        await refresh(includeAccess: true)
    }

    private func refresh(includeAccess: Bool) async {
        if isDeveloperSandbox { return }
        if includeAccess { await resolveEntitlements() }
        if await leftEndedSignIn() { return }
        guard let ownerID = authenticatedOwnerID else { return }
        guard accountAccessAllowsPrivateWork(for: ownerID) else {
            routeToAccessRecoveryBoundary(for: ownerID)
            return
        }
        await flushPendingChanges(for: ownerID)
        do { try await refreshDashboard(refreshAccess: false) }
        catch is CancellationError {
            // Pull-to-refresh, realtime refreshes and scene transitions may
            // legitimately supersede one another. Cancellation is control
            // flow, not a user-facing sync failure.
        } catch let error as URLError where error.code == .cancelled {
            // URLSession reports the same benign cancellation separately.
        } catch {
            /* Falling back to the cache is the designed behaviour, and the
               underlying error is a developer detail, not a user message. */
        }
    }

    /// Moves the shared date to the new day when it was on today at the last check.
    /// A day the user browsed to stays put, and so does the day under an open workout.
    func followTodayAcrossMidnight(now: Date = .now) {
        guard !browsingDateHeld else { return }
        let today = data.accountDay(at: now)
        guard followedToday != today else { return }
        if browsingDate.apexDateKey == followedToday { browsingDate = data.accountCalendarDate(at: now) }
        followedToday = today
        // Without access every answer would end in "Not saved yet".
        if let ownerID = authenticatedOwnerID, accountAccessAllowsPrivateWork(for: ownerID) { refreshNudges() }
    }

    /// An open workout is built from the shared date, so the date holds while it is open
    /// and catches up with any day change when it closes.
    func holdBrowsingDate(_ held: Bool, now: Date = .now) {
        browsingDateHeld = held
        followTodayAcrossMidnight(now: now)
    }

    /// Apple Health still delivers readings while the app is off screen. They must not send
    /// the settings row in memory, which may now be behind the server's.
    func onAppEnteredBackground() {
        isOffScreen = true
        endLiveRetries()
        serverSettings.serverCopyAged()
        endUnsavedAnswer()
        publishNextStep()
    }

    func onAppBecameActive() async {
        isOffScreen = false
        followTodayAcrossMidnight()
        endUnsavedAnswer()
        #if DEBUG
        // UI automation uses a deterministic, local dashboard and must not
        // replace it with an unauthenticated network refresh when XCTest
        // brings the app to the foreground.
        if APEXRuntimeEnvironment.usesLocalUITestFixture() { return }
        #endif
        // iOS can start the app before the first unlock after a phone restart. The sign-in cannot be read then, so
        // that start ended at Welcome although nobody signed out.
        if route == .welcome, authenticatedOwnerID == nil, !isBusy, service.storedUserID != nil {
            await startAgain()
            return
        }
        await resolveEntitlements()
        if await leftEndedSignIn() { return }
        guard let ownerID = authenticatedOwnerID else { return }
        guard accountAccessAllowsPrivateWork(for: ownerID) else {
            routeToAccessRecoveryBoundary(for: ownerID)
            return
        }
        await retryFirstLoad()
        guard route == .portal else { return }
        guard let operation = accountOperationLease() else { return }
        // The bell is about today. Re-read it from what is on the phone before the slower sync,
        // so yesterday's card is gone on reopening, and again once the sync has landed.
        try? refreshNudges(operation: operation)
        await retryPendingHydrationMutations(operation: operation)
        guard accountOperationIsCurrent(operation) else { return }
        /* The refresh comes first: the Health import saves the whole settings row, so it
           has to start from the server's, or a change made on the website is overwritten.
           Health still imports when the refresh fails. It comes off the phone, not the
           network, and a failed request must not leave the day's steps unread. */
        await refresh(includeAccess: false)
        guard accountOperationIsCurrent(operation) else { return }
        askHealthLinkIfNeeded(ownerID: operation.ownerID, moment: .foreground)
        await importHealthQuietly(operation: operation)
        guard accountOperationIsCurrent(operation) else { return }
        try? refreshNudges(operation: operation)
        await resumeLive(operation: operation)
    }

    /// Only an invitation, the stove and the return from a sign-in mean anything. Every other link just opens the app, because
    /// taking it for a sign-in would put the account and a running workout off the screen.
    func open(_ url: URL) {
        switch url.host() {
        case "join": if let code = TrainTogether.code(in: url.absoluteString) { pendingTrainTogetherCode = code }
        case "cook": openStovePage()
        case "auth-callback": Task { await handleAuthCallback(url) }
        default: break
        }
    }

    func handleAuthCallback(_ url: URL) async {
        if isDeveloperSandbox { return }
        var accountToken = beginAccountBoundary()
        var switchedAccounts = false
        route = .launching
        EntitlementStore.shared.resetAccount()
        await service.stopRealtime()
        guard accountGeneration.accepts(accountToken) else { return }
        do {
            let userID = try await service.handleAuthCallback(url)
            if let expected = UserDefaults.standard.string(forKey: Self.recoveryEmailKey),
               let expiry = UserDefaults.standard.object(forKey: Self.recoveryExpiryKey) as? Date,
               expiry > Date(), let email = try await service.client?.auth.session.user.email,
               email.lowercased() == expected, accountGeneration.accepts(accountToken) {
                _ = completeAccountBoundary()
                authenticatedOwnerID = userID
                route = .resetPassword
                return
            }
            guard accountGeneration.accepts(accountToken) else { return }
            accountToken = completeAccountBoundary()
            switchedAccounts = true
            healthLinkQuestion = userID
            authenticatedOwnerID = userID
            EntitlementStore.shared.prepareForAccount(userID)
            if let cachedAccess = try? await offlineStore.loadAccountAccess(for: userID) {
                _ = EntitlementStore.shared.resolve(
                    cached: cachedAccess,
                    expectedUserID: userID,
                    currentBuild: Self.clientBuildNumber
                )
            }
            data = .empty
            pendingSyncCount = 0
            failedSyncCount = 0
            navigationPath.removeAll()
            /* A completed OAuth exchange proves identity, not that the
               account is new. Keep the route non-writable until either its
               owner-scoped cache or the server dashboard proves its state. */
            route = .launching
            if accountAccessAllowsPrivateWork(for: userID) {
                let cached = try? await offlineStore.loadDashboard(for: userID)
                guard accountGeneration.accepts(accountToken) else { return }
                if let cached,
                   TrainingInduction.belongsToAccount(cached, userID: userID) {
                    var hydratedCache = cached
                    RestingEnergyPolicy.migrateLegacyProfileValue(
                        in: &hydratedCache,
                        ownerID: userID
                    )
                    hydratedCache.foods = hydratedCache.foods.map(FoodHydration.resolved)
                    data = hydratedCache
                    route = TrainingInduction.shouldEnterPortal(
                        profile: hydratedCache.profile,
                        settings: hydratedCache.settings
                    ) ? .portal : .induction
                }
            }
            try await refreshDashboard(expectedUserID: userID)
            guard accountGeneration.accepts(accountToken) else { return }
            askHealthLinkIfNeeded(ownerID: userID, moment: .signIn)
            route = TrainingInduction.shouldEnterPortal(profile: data.profile, settings: data.settings)
                ? .portal : .induction
            if route == .portal, let operation = accountOperationLease() {
                await startRealtimeSync(operation: operation)
            }
        } catch is CancellationError {
            return
        } catch {
            guard accountGeneration.accepts(accountToken) else { return }
            if !switchedAccounts {
                let existingUserID = await service.currentUserID()
                guard accountGeneration.accepts(accountToken) else { return }
                if let existingUserID {
                    accountToken = completeAccountBoundary()
                    authenticatedOwnerID = existingUserID
                    EntitlementStore.shared.prepareForAccount(existingUserID)
                    if let cachedAccess = try? await offlineStore.loadAccountAccess(for: existingUserID) {
                        _ = EntitlementStore.shared.resolve(
                            cached: cachedAccess,
                            expectedUserID: existingUserID,
                            currentBuild: Self.clientBuildNumber
                        )
                    }
                    await resolveEntitlements()
                    guard accountGeneration.accepts(accountToken) else { return }
                    guard accountAccessAllowsPrivateWork(for: existingUserID) else {
                        routeToAccessRecoveryBoundary(for: existingUserID)
                        return
                    }
                    let cached = try? await offlineStore.loadDashboard(for: existingUserID)
                    guard accountGeneration.accepts(accountToken) else { return }
                    if let cached,
                       TrainingInduction.belongsToAccount(cached, userID: existingUserID) {
                        var hydratedCache = cached
                        RestingEnergyPolicy.migrateLegacyProfileValue(
                            in: &hydratedCache,
                            ownerID: existingUserID
                        )
                        hydratedCache.foods = hydratedCache.foods.map(FoodHydration.resolved)
                        data = hydratedCache
                        route = TrainingInduction.shouldEnterPortal(
                            profile: hydratedCache.profile,
                            settings: hydratedCache.settings
                        ) ? .portal : .induction
                        if route == .portal, let operation = accountOperationLease() {
                            await startRealtimeSync(operation: operation)
                        }
                    } else {
                        try? await service.signOut()
                        guard accountGeneration.accepts(accountToken) else { return }
                        accountToken = beginAccountBoundary()
                        route = .welcome
                    }
                } else {
                    accountToken = completeAccountBoundary()
                    route = .welcome
                }
            } else if switchedAccounts,
                      let ownerID = authenticatedOwnerID,
                      TrainingInduction.belongsToAccount(data, userID: ownerID) {
                /* The OAuth exchange and owner-scoped cache are enough to
                   restore a truthful offline portal, but not enough to leave
                   its account services dormant. Revalidate the auth session,
                   then rebuild all account-derived capabilities around the
                   cached owner. */
                let currentUserID = await service.currentUserID()
                guard accountGeneration.accepts(accountToken) else { return }
                if currentUserID == ownerID {
                    await refreshCoachContext(expectedUserID: ownerID)
                    guard accountGeneration.accepts(accountToken) else { return }
                    await resolveEntitlements()
                    guard accountGeneration.accepts(accountToken) else { return }
                    guard accountAccessAllowsPrivateWork(for: ownerID) else {
                        routeToAccessRecoveryBoundary(for: ownerID)
                        return
                    }
                    if route == .portal, let operation = accountOperationLease() {
                        await startRealtimeSync(operation: operation)
                    }
                } else {
                    try? await service.signOut()
                    guard accountGeneration.accepts(accountToken) else { return }
                    accountToken = beginAccountBoundary()
                    route = .welcome
                }
            } else if switchedAccounts {
                /* With neither server proof nor an owner-scoped cache, never
                   guess that a returning account is first-run. Return to a
                   clean auth surface and let the person retry safely. */
                try? await service.signOut()
                guard accountGeneration.accepts(accountToken) else { return }
                accountToken = beginAccountBoundary()
                route = .welcome
            }
            guard accountGeneration.accepts(accountToken) else { return }
            showAlert(for: error)
        }
    }

    func toggleMeal(
        _ meal: Meal,
        on date: Date = .now,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard meal.userID == operation.ownerID else { throw CancellationError() }
        let day = date.apexDateKey
        if let existing = data.mealLogs.first(where: {
            $0.userID == operation.ownerID && $0.date == day && $0.mealID == meal.id
        }) {
            data.mealLogs.removeAll {
                $0.id == existing.id && $0.userID == operation.ownerID
            }
            await persistDelete(
                table: "meal_logs",
                id: existing.id,
                links: ["meal_id": existing.mealID],
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
        } else {
            let row = MealLog(
                id: UUID(), userID: operation.ownerID, date: day,
                mealID: meal.id, checkedAt: Date().ISO8601Format()
            )
            data.mealLogs.append(row)
            await persistUpsert(
                row,
                table: "meal_logs",
                onConflict: "user_id,date,meal_id",
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
        }
        try refreshNudges(operation: operation)
    }

    /// The meal has this key until somebody changes it.
    static func plannedMealKey(_ id: UUID, on day: String, ownerID: UUID) -> String {
        "simple-planned:\(ownerID.uuidString.lowercased()):\(day):\(id.uuidString.lowercased())"
    }

    /// Mirrors the browser Simple Mode contract: one tap records both the
    /// planned-meal completion and an exact structured nutrition snapshot.
    /// The shared idempotency key lets web and iOS converge on one meal.
    func togglePlannedMeal(
        _ prescription: AdaptiveMeal,
        on date: Date,
        operation: AccountOperationLease,
        now: Date = .now
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, operation.ownerID == profile.userID else { throw CancellationError() }
        let meal = prescription.source
        guard meal.userID == operation.ownerID else { throw CancellationError() }
        let day = date.apexDateKey
        let existingCheck = data.mealLogs.first {
            $0.userID == operation.ownerID && $0.date == day && $0.mealID == meal.id
        }
        let existingStructured = data.loggedMeals.first {
            $0.userID == operation.ownerID
                && $0.localDate == day
                && $0.sourcePlannedMealID == meal.id
        }

        if existingCheck != nil || existingStructured != nil {
            if let existingStructured {
                try await deleteLoggedMeal(existingStructured, operation: operation)
                try requireCurrentAccountOperation(operation)
            }
            if let existingCheck {
                data.mealLogs.removeAll {
                    $0.id == existingCheck.id && $0.userID == operation.ownerID
                }
                await persistDelete(
                    table: "meal_logs",
                    id: existingCheck.id,
                    links: ["meal_id": existingCheck.mealID],
                    ownerID: operation.ownerID,
                    expectedAccountToken: operation.generation
                )
                try refreshNudges(operation: operation)
            }
            return
        }

        let loggedAt = now.ISO8601Format()
        let mealID = UUID()
        let entryID = UUID()
        let idempotencyKey = Self.plannedMealKey(meal.id, on: day, ownerID: operation.ownerID)
        let request = StructuredMealRequest(
            id: mealID,
            localDate: day,
            mealSlot: MealBlocks.plannedSlot(meal),
            displayName: meal.name,
            sourcePresetID: nil,
            sourcePlannedMealID: meal.id,
            loggedAt: loggedAt,
            clientIdempotencyKey: idempotencyKey,
            loggedAs: "planned",
            replaceMealID: nil
        )
        let entry = StructuredFoodEntryRequest(
            id: entryID,
            foodID: nil,
            sortOrder: 0,
            snapshotName: "\(meal.name) · planned prescription",
            snapshotBrand: "APEX plan",
            snapshotPreparationState: "prepared",
            snapshotNutritionBasis: "per_100g",
            snapshotKcal100: Double(prescription.kcal),
            snapshotProtein100: Double(prescription.proteinG),
            snapshotCarbs100: Double(prescription.carbsG),
            snapshotFat100: Double(prescription.fatG),
            snapshotFibre100: nil,
            snapshotSugar100: nil,
            snapshotSaturatedFat100: nil,
            snapshotSalt100: nil,
            snapshotWaterML100: nil,
            snapshotWaterBasis: "unknown",
            snapshotWaterSourceID: nil,
            quantity: 1,
            unit: "serving",
            equivalentAmount: 100
        )
        let localMeal = LoggedMeal(
            id: mealID,
            userID: operation.ownerID,
            localDate: day,
            mealSlot: MealBlocks.plannedSlot(meal),
            displayName: meal.name,
            sourcePresetID: nil,
            sourcePlannedMealID: meal.id,
            loggedAt: loggedAt,
            clientIdempotencyKey: idempotencyKey,
            loggedAs: "planned",
            totalKcal: Double(prescription.kcal),
            totalProteinG: Double(prescription.proteinG),
            totalCarbsG: Double(prescription.carbsG),
            totalFatG: Double(prescription.fatG)
        )
        let localEntry = LoggedFoodEntry(
            id: entryID,
            mealID: mealID,
            userID: operation.ownerID,
            foodID: nil,
            sortOrder: 0,
            snapshotName: "\(meal.name) · planned prescription",
            snapshotBrand: "APEX plan",
            snapshotPreparationState: "prepared",
            snapshotNutritionBasis: "per_100g",
            snapshotKcal100: Double(prescription.kcal),
            snapshotProtein100: Double(prescription.proteinG),
            snapshotCarbs100: Double(prescription.carbsG),
            snapshotFat100: Double(prescription.fatG),
            quantity: 1,
            unit: "serving",
            equivalentAmount: 100,
            kcal: Double(prescription.kcal),
            proteinG: Double(prescription.proteinG),
            carbsG: Double(prescription.carbsG),
            fatG: Double(prescription.fatG)
        )
        let check = MealLog(
            id: UUID(), userID: operation.ownerID, date: day,
            mealID: meal.id, checkedAt: loggedAt
        )

        let localOnly = isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture()
        if !localOnly {
            let payload = StructuredMealRPCPayload(pMeal: request, pEntries: [entry])
            try await stageWrite(
                .rpc("log_structured_meal", params: payload), for: operation.ownerID,
                dependents: [.upsert(check, table: "meal_logs", onConflict: "user_id,date,meal_id")]
            )
            try requireCurrentAccountOperation(operation)
        }
        data.loggedMeals.insert(localMeal, at: 0)
        data.loggedFoodEntries.insert(localEntry, at: 0)
        data.mealLogs.append(check)
        try await recalculateLocalStructuredDay(day, operation: operation)
        try refreshNudges(operation: operation)
        try await saveLocalSnapshot(operation: operation)
        if localOnly { lastSyncAt = .now; return }
        let refusedBefore = failedSyncOperations.count
        await syncStagedWrites(for: operation.ownerID, expectedAccountToken: operation.generation)
        try requireCurrentAccountOperation(operation)
        // Refused for good: only a read takes its calories off the page.
        if failedSyncOperations.count > refusedBefore { scheduleRealtimeRefresh(operation: operation) }
    }

    func toggleSupplement(
        _ supplement: Supplement,
        on date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard supplement.userID == operation.ownerID else { throw CancellationError() }
        let day = date.apexDateKey
        try await supplementMutationQueue.enqueue(requireCurrent: {
            try self.requireCurrentAccountOperation(operation)
        }) {
            let taken = !self.data.supplementLogs.contains {
                $0.userID == operation.ownerID && $0.date == day && $0.supplementID == supplement.id
            }
            try await self.persistSupplementTaken(supplement.id, taken: taken, day: day, operation: operation)
            try self.requireCurrentAccountOperation(operation)
            self.publishHydrationState()
        }.value
        try requireCurrentAccountOperation(operation)
        try refreshNudges(operation: operation)
        try requireCurrentAccountOperation(operation)
    }

    /// Sets the named supplements of one day to one value. Repeating it changes nothing.
    /// Returns the ones that changed.
    @discardableResult
    func setSupplements(
        _ ids: [UUID], taken: Bool, on day: String, operation: AccountOperationLease
    ) async throws -> [UUID] {
        try requireCurrentAccountOperation(operation)
        func isTaken(_ id: UUID) -> Bool {
            data.supplementLogs.contains { $0.userID == operation.ownerID && $0.date == day && $0.supplementID == id }
        }
        let changing = ids.filter { id in
            data.supplements.contains { $0.id == id && $0.userID == operation.ownerID } && isTaken(id) != taken
        }
        for id in changing {
            try await supplementMutationQueue.enqueue(requireCurrent: {
                try self.requireCurrentAccountOperation(operation)
            }) {
                try await self.persistSupplementTaken(id, taken: taken, day: day, operation: operation)
            }.value
            try requireCurrentAccountOperation(operation)
        }
        publishHydrationState()
        try refreshNudges(operation: operation)
        return changing
    }

    /// Explicit values make the immediate and durable Watch delivery paths
    /// idempotent. The shared queue also orders them with phone-origin taps.
    private func handleWatchSupplementMutation(_ mutation: WatchSupplementMutation) async {
        guard let operation = accountOperationLease(), operation.ownerID == mutation.ownerID,
              verifiedPersistenceOwnerID() == operation.ownerID,
              accountAccessAllowsPrivateWork(for: operation.ownerID) else { return }
        do {
            try await supplementMutationQueue.enqueue(requireCurrent: {
                try self.requireCurrentAccountOperation(operation)
            }) {
                guard self.accountAccessAllowsPrivateWork(for: operation.ownerID) else { throw CancellationError() }
                var journal = self.watchSupplementJournal(ownerID: operation.ownerID)
                let taken = self.data.supplementLogs.contains {
                    $0.userID == operation.ownerID && $0.date == mutation.day && $0.supplementID == mutation.itemID
                }
                journal.observePhoneValue(itemID: mutation.itemID, day: mutation.day, taken: taken)
                self.saveWatchSupplementJournal(journal, ownerID: operation.ownerID)
                let validDay = ISO8601DateFormatter.apexDateOnly.date(from: mutation.day)?.apexDateKey == mutation.day
                let exists = self.data.supplements.contains {
                    $0.userID == operation.ownerID && $0.id == mutation.itemID
                }
                if validDay, exists, journal.permits(mutation) {
                    try await self.persistSupplementTaken(
                        mutation.itemID, taken: mutation.taken, day: mutation.day,
                        operation: operation, watchMutation: mutation
                    )
                    try self.requireCurrentAccountOperation(operation)
                    journal = self.watchSupplementJournal(ownerID: operation.ownerID)
                }
                // Rejected conflicts are acknowledged too, so the phone value
                // replaces an obsolete optimistic tick instead of retrying it.
                journal.acknowledge(mutation)
                self.saveWatchSupplementJournal(journal, ownerID: operation.ownerID)
                self.publishHydrationState()
            }.value
            try requireCurrentAccountOperation(operation)
            try refreshNudges(operation: operation)
        } catch {
            // The Watch retains its owner-scoped intent until a later durable
            // commit. Account transitions deliberately do not acknowledge it.
        }
    }

    private func persistSupplementTaken(
        _ itemID: UUID, taken: Bool, day: String, operation: AccountOperationLease,
        watchMutation: WatchSupplementMutation? = nil
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let existing = data.supplementLogs.first {
            $0.userID == operation.ownerID && $0.date == day && $0.supplementID == itemID
        }
        guard taken != (existing != nil) else {
            if let watchMutation {
                var journal = watchSupplementJournal(ownerID: operation.ownerID)
                journal.recordWatchValue(watchMutation)
                saveWatchSupplementJournal(journal, ownerID: operation.ownerID)
            }
            return
        }
        let row = existing ?? SupplementLog(id: UUID(), userID: operation.ownerID, date: day,
            supplementID: itemID, checkedAt: Date().ISO8601Format())
        let remoteOperation: OfflineOperation?
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            remoteOperation = nil
        } else if taken {
            remoteOperation = try OfflineOperation.upsert(row, table: "supplement_logs",
                onConflict: "user_id,date,supplement_id")
        } else {
            remoteOperation = .delete(table: "supplement_logs", id: row.id, links: ["supplement_id": row.supplementID])
        }
        let committed = try await CustomWorkoutLifecycle.persistMutation(
            snapshot: { (self.dashboardMutationRevision, self.data) },
            merge: { latest in
                var next = latest
                next.supplementLogs.removeAll {
                    $0.userID == operation.ownerID && $0.date == day && $0.supplementID == itemID
                }
                if taken { next.supplementLogs.append(row) }
                return next
            },
            requireCurrent: { try self.requireCurrentAccountOperation(operation) },
            saveDashboard: { proposed in
                try await self.offlineStore.saveDashboard(proposed, for: operation.ownerID)
            },
            enqueue: {
                if let remoteOperation {
                    try await self.offlineStore.enqueue(remoteOperation, for: operation.ownerID)
                }
            }
        )
        try requireCurrentAccountOperation(operation)
        data = committed
        // Commit the source revision in the same actor turn as the value. A
        // reconnect callback must not mistake this Watch write for a phone edit.
        var journal = watchSupplementJournal(ownerID: operation.ownerID)
        if let watchMutation {
            journal.recordWatchValue(watchMutation)
        } else {
            journal.recordPhoneEdit(itemID: itemID, day: day, taken: taken)
        }
        saveWatchSupplementJournal(journal, ownerID: operation.ownerID)
        if remoteOperation != nil {
            pendingSyncCount += 1
            Task { @MainActor [weak self] in
                guard let self, self.accountOperationIsCurrent(operation) else { return }
                await self.flushPendingChanges(for: operation.ownerID)
            }
        }
    }

    private func watchSupplementJournal(ownerID: UUID) -> WatchSupplementJournal {
        defaults.data(forKey: WatchSupplementKeys.journal(ownerID: ownerID))
            .flatMap { try? JSONDecoder().decode(WatchSupplementJournal.self, from: $0) }
            ?? WatchSupplementJournal()
    }

    private func saveWatchSupplementJournal(_ journal: WatchSupplementJournal, ownerID: UUID) {
        guard let encoded = try? JSONEncoder().encode(journal) else { return }
        defaults.set(encoded, forKey: WatchSupplementKeys.journal(ownerID: ownerID))
    }

    private func makeWatchSupplementSnapshot(ownerID: UUID, day: String) -> WatchSupplementSnapshot {
        let items = activeSupplements.map { WatchSupplementItem(id: $0.id, name: $0.name, dose: $0.dose) }
        let checkedIDs = Set(data.supplementLogs.filter {
            $0.userID == ownerID && $0.date == day
        }.map(\.supplementID))
        var journal = watchSupplementJournal(ownerID: ownerID)
        for item in items {
            journal.observePhoneValue(itemID: item.id, day: day, taken: checkedIDs.contains(item.id))
        }
        let revision = journal.nextSnapshotRevision()
        saveWatchSupplementJournal(journal, ownerID: ownerID)
        return WatchSupplementSnapshot(ownerID: ownerID, day: day, revision: revision,
            items: items, checkedIDs: checkedIDs, acknowledgedIDs: Set(journal.acknowledgedIDs))
    }

    /// Keep local changes that are still waiting or that arrived while the dashboard was loading.
    private func preservingPendingRows(
        in incoming: DashboardData, ownerID: UUID, readID: UUID, startedAtRevision: UInt64,
        pendingAtStart: [OfflineOperation]
    ) async -> DashboardData {
        let token = accountGeneration.token
        let (pendingNow, failedNow, accepted) = await offlineStore.dashboardOutbox(for: ownerID, read: readID)
        guard accountGeneration.accepts(token),
              authenticatedOwnerID == ownerID || verifiedPersistenceOwnerID(ownerID) == ownerID else { return incoming }
        var next = incoming
        if verifiedPersistenceOwnerID(ownerID) == ownerID, let read = writesDuringRefresh[readID] {
            let writes = read.overlay(
                atStart: pendingAtStart, accepted: accepted, now: pendingNow ?? [], failed: failedNow ?? failedSyncOperations)
            next.applyQueuedNutrition(writes, ownerID: ownerID, phone: data)
        }
        guard let pendingNow else {
            if verifiedPersistenceOwnerID(ownerID) == ownerID {
                next.supplementLogs = data.supplementLogs.filter { $0.userID == ownerID }
            }
            return next.keepingPendingRows(pendingAtStart, ownerID: ownerID).freeingRecordingsOfMissingWorkouts()
        }
        let initialIDs = Set(pendingAtStart.map(\.id))
        let stillWaiting = Set(pendingNow.map(\.id))
        let acceptedLater = accepted.filter { !initialIDs.contains($0.id) }
        let operations = pendingAtStart + acceptedLater + pendingNow.filter { !initialIDs.contains($0.id) }
        let sent = pendingAtStart.filter { !stillWaiting.contains($0.id) } + acceptedLater
        // A row sent meanwhile is taken as it stands on screen, when the screen holds this account's data.
        next = (verifiedPersistenceOwnerID(ownerID) == ownerID
            ? next.keepingPendingRows(pendingNow, ownerID: ownerID, sentDuringRead: (sent, data))
            : next.keepingPendingRows(sent + pendingNow, ownerID: ownerID)
        ).freeingRecordingsOfMissingWorkouts()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for pending in operations where pending.table == "supplement_logs" {
            switch pending.kind {
            case .upsert:
                guard let payload = pending.payload,
                      let row = try? decoder.decode(SupplementLog.self, from: payload),
                      row.userID == ownerID else { continue }
                next.supplementLogs.removeAll {
                    $0.userID == ownerID && $0.date == row.date && $0.supplementID == row.supplementID
                }
                next.supplementLogs.append(row)
            case .delete:
                next.supplementLogs.removeAll { $0.userID == ownerID && $0.id == pending.recordID }
            case .rpc: break
            }
        }
        let changed = Set(watchSupplementJournal(ownerID: ownerID).localEdits
            .filter { $0.value > startedAtRevision }.keys)
        next.supplementLogs.removeAll {
            $0.userID == ownerID && changed.contains(WatchSupplementJournal.scope(itemID: $0.supplementID, day: $0.date))
        }
        next.supplementLogs.append(contentsOf: data.supplementLogs.filter {
            $0.userID == ownerID && changed.contains(WatchSupplementJournal.scope(itemID: $0.supplementID, day: $0.date))
        })
        return next
    }

    /// Adds a supplement to the plan from wherever the user happens to be.
    ///
    /// Previously the stack could only be checked off, never changed, so
    /// adding one meant leaving the thing you were doing and going to find the
    /// full editor. Sorting after the current last item keeps it in the group
    /// the user picked rather than jumping to the top.
    func addSupplement(
        name: String,
        dose: String,
        groupLabel: String,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let row = Supplement(
            id: UUID(),
            userID: operation.ownerID,
            name: trimmedName,
            dose: dose.trimmingCharacters(in: .whitespacesAndNewlines),
            timing: "anytime",
            clockTime: nil,
            offsetMinutes: nil,
            groupLabel: groupLabel.trimmingCharacters(in: .whitespacesAndNewlines),
            trainingDaysOnly: false,
            sortOrder: (data.supplements
                .filter { $0.userID == operation.ownerID }
                .map(\.sortOrder).max() ?? 0) + 1
        )
        data.supplements.append(row)
        await persistUpsert(
            row,
            table: "supplements",
            onConflict: "id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        publishHydrationState()
        try refreshNudges(operation: operation)
    }

    /// Retires a supplement from the plan, keeping what it recorded.
    ///
    /// supplement_logs cascades on delete, so removing the row would take
    /// every past check-off with it. For somebody paying for the app that is
    /// their data disappearing because they tidied a list, so the row stays
    /// and simply stops appearing in the plan.
    func archiveSupplement(
        _ supplement: Supplement,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard supplement.userID == operation.ownerID,
              let index = data.supplements.firstIndex(where: {
                  $0.id == supplement.id && $0.userID == operation.ownerID
              }) else { throw CancellationError() }
        data.supplements[index].archived = true
        let archived = data.supplements[index]
        await persistUpsert(
            archived,
            table: "supplements",
            onConflict: "id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        publishHydrationState()
        try refreshNudges(operation: operation)
    }

    /// Puts an archived supplement back into the plan.
    func restoreSupplement(
        _ supplement: Supplement,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard supplement.userID == operation.ownerID,
              let index = data.supplements.firstIndex(where: {
                  $0.id == supplement.id && $0.userID == operation.ownerID
              }) else { throw CancellationError() }
        data.supplements[index].archived = false
        let restored = data.supplements[index]
        await persistUpsert(
            restored,
            table: "supplements",
            onConflict: "id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        publishHydrationState()
        try refreshNudges(operation: operation)
    }

    /// Re-evaluate today's reminders from live data.
    ///
    /// Called on open and after anything that could change the answer, because
    /// a local notification is scheduled ahead of time and would otherwise fire
    /// on a stale reading. Being told you are short on protein an hour after
    /// hitting the target is the failure people actually notice.
    func refreshNudges(operation: AccountOperationLease) throws {
        if isDeveloperSandbox { return }
        try requireCurrentAccountOperation(operation)
        // An account may have its meals and supplements without a body profile.
        guard TrainingInduction.belongsToAccount(data, userID: operation.ownerID) else { throw CancellationError() }
        NudgeCenter.shared.activate(ownerID: operation.ownerID)
        NudgeCenter.shared.refresh(
            DailyNudges.nudges(ownerID: operation.ownerID, data: data, today: data.accountDay()),
            slots: MealReminders.open(ownerID: operation.ownerID, data: data, plan: planMenu, trainsOn: trains(on:)),
            data: data, plan: planMenu,
            timeZone: data.accountTimeZone
        )
        publishNextStep()
    }

    func refreshNudges() {
        if isDeveloperSandbox { return }
        guard let operation = accountOperationLease() else { return }
        try? refreshNudges(operation: operation)
    }

    /// What the plan should show: everything not retired.
    var activeSupplements: [Supplement] {
        guard let ownerID = verifiedPersistenceOwnerID() else { return [] }
        return data.supplements
            .filter { $0.userID == ownerID && !$0.archived }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    private func updateDailyLog(
        _ row: DailyLog,
        fields: DailyLogWrite.Fields,
        ownerID: UUID? = nil,
        expectedAccountToken: UInt64? = nil,
        surfacePermanentFailure: Bool = true
    ) async {
        if let expectedAccountToken {
            guard accountGeneration.accepts(expectedAccountToken),
                  verifiedPersistenceOwnerID(ownerID) == ownerID,
                  row.userID == ownerID else { return }
        }
        applyDailyLogLocally(row)
        await persistUpsert(
            DailyLogWrite(row, fields: fields),
            table: "daily_logs",
            onConflict: "user_id,date",
            ownerID: ownerID,
            expectedAccountToken: expectedAccountToken,
            surfacePermanentFailure: surfacePermanentFailure
        )
    }

    private func applyDailyLogLocally(_ row: DailyLog) {
        if let index = data.dailyLogs.firstIndex(where: { $0.id == row.id && $0.userID == row.userID }) {
            data.dailyLogs[index] = row
        } else {
            data.dailyLogs.append(row)
        }
    }

    /// A step on the Settings weight is today's weigh-in as well as the profile's weight, so it
    /// is the newest weight on record and every target follows it.
    func stepBodyweight(by delta: Double, operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        guard let recorded = data.weighedProfile()?.weightKG, recorded.isFinite else { throw CancellationError() }
        /* Stepped from the weight on record now, not the one on screen when the tap began, and
           kept to what the targets accept. The weigh-in goes first: it is on the day before
           this first waits on a save, so a tap that follows at once steps from it. */
        let limits = MorningCheckLogic.weightLimitsKG
        let weightKG = min(limits.upperBound, max(limits.lowerBound, recorded + delta))
        try await saveMorningWeight(weightKG, on: data.accountCalendarDate(), operation: operation)
        // Saves can finish out of order, so the profile takes whichever weight is on record by now.
        let newest = data.weighedProfile()?.weightKG ?? weightKG
        try await updateProfile({ $0.weightKG = newest }, operation: operation)
    }

    func saveMorningWeight(
        _ weightKG: Double,
        on date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard MorningCheckLogic.weightLimitsKG.contains(weightKG) else { return }
        let day = date.apexDateKey
        let existing = data.dailyLogs.first {
            $0.userID == operation.ownerID && $0.date == day
        }
        let activityMode = data.activityLogs.contains {
            $0.userID == operation.ownerID && $0.date == day
        } ? "precise" : "quick"
        let row = MorningCheckLogic.applyingWeight(
            weightKG,
            to: existing,
            userID: operation.ownerID,
            date: day,
            activityMode: activityMode
        )
        applyDailyLogLocally(row)
        let write = MorningCheckLogic.WeightWrite(
            id: row.id, userID: row.userID, date: day, weightKG: weightKG
        )
        await persistUpsert(
            write,
            table: "daily_logs",
            onConflict: "user_id,date",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    /// Water naturally present in foods logged for the selected day. This is
    /// deliberately kept separate from `DailyLog.waterL`, which represents
    /// drinks and Apple Health dietary-water samples.
    func foodHydrationLiters(on date: Date) -> Double {
        foodHydrationML(on: date) / 1_000
    }

    /// The same water in millilitres, summed portion by portion as the score engine sums it.
    /// Whole-millilitre figures are rounded from this, never from litres.
    func foodHydrationML(on date: Date) -> Double {
        let day = date.apexDateKey
        let mealIDs = Set(data.loggedMeals.lazy.filter { $0.localDate == day }.map(\.id))
        guard !mealIDs.isEmpty else { return 0 }
        return data.loggedFoodEntries.lazy
            .filter { mealIDs.contains($0.mealID) }
            .reduce(0.0) { $0 + (FoodHydration.loggedWater($1) ?? 0) }
    }

    func hydrationResolution(on date: Date) -> HydrationDayResolution {
        guard let ownerID = verifiedPersistenceOwnerID() else {
            return HydrationDayResolution(
                drinkML: 0, foodML: 0, totalML: 0,
                composition: [], usesLegacyAggregate: false
            )
        }
        return hydrationResolution(ownerID: ownerID, on: date)
    }

    /// The day's water the home gauge shows, from the calculation the score engine uses.
    func hydrationIntakeML(on date: Date) -> Int {
        hydrationResolution(on: date).intakeML(loggedFoodML: foodHydrationML(on: date))
    }

    private func hydrationResolution(ownerID: UUID, on date: Date) -> HydrationDayResolution {
        let day = date.apexDateKey
        let legacy = data.dailyLogs.first { $0.userID == ownerID && $0.date == day }?.waterL ?? 0
        return HydrationLedger.resolve(
            ownerID: ownerID,
            date: day,
            events: data.hydrationEvents ?? [],
            legacyDrinkLiters: legacy
        )
    }

    var hydrationPreferences: HydrationAccountPreferences? {
        guard let ownerID = verifiedPersistenceOwnerID(),
              data.hydrationPreferences?.userID == ownerID else { return nil }
        return data.hydrationPreferences
    }

    func hydrationTargetResolution(on date: Date, now: Date = .now) -> HydrationTargetResolution {
        let day = date.apexDateKey
        // A past day keeps the goal it had, the one the Avatar grades it against.
        let history = day < data.accountDay(at: now) ? data.scoreGoalHistory : ScoreGoalHistory()
        return DailyWaterTargets(data: data, coachManaged: coachContext.capabilities.sponsoredClient && !coachClientPolicy.canCreateCustomWorkouts,
                          followsCoach: coachClientPolicy.canFollowCoachPlan, includeCustom: coachClientPolicy.canCreateCustomWorkouts)
            .resolve(day: day, now: now, goals: history.earlierGoals(on: day), plannedMinutes: history.plannedMinutes?[day])
    }

    var hydrationPresets: [HydrationPreset] {
        guard let ownerID = verifiedPersistenceOwnerID() else { return [] }
        return (data.hydrationPresets ?? [])
            .filter { $0.userID == ownerID && $0.enabled }
            .sorted { ($0.sortOrder, $0.createdAt, $0.id) < ($1.sortOrder, $1.createdAt, $1.id) }
    }

    func logHydration(
        amountML: Int,
        kind: HydrationKind = .water,
        paletteToken: String = "aqua",
        iconToken: String = "drop.fill",
        source: HydrationSource = .iPhone,
        on date: Date = .now,
        eventID: UUID = UUID(),
        clientKey: String? = nil,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard amountML > 0, amountML <= 10_000 else { return }
        let ownerID = operation.ownerID
        let day = date.apexDateKey
        try await materializeLegacyHydrationIfNeeded(
            ownerID: ownerID,
            date: date,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
        let occurred = hydrationOccurrence(on: date)
        let now = Date().ISO8601Format()
        let event = HydrationEvent(
            id: eventID,
            userID: ownerID,
            clientIdempotencyKey: clientKey ?? "\(source.rawValue):\(eventID.uuidString.lowercased())",
            localDate: day,
            occurredAt: occurred.ISO8601Format(),
            amountML: amountML,
            kind: kind,
            paletteToken: paletteToken,
            iconToken: iconToken,
            source: source,
            healthKitSampleID: nil,
            createdAt: now,
            updatedAt: now
        )
        upsertHydrationEventLocally(event)
        var refusal: (any Error)?
        await persistUpsert(
            event,
            table: "hydration_events",
            onConflict: "user_id,client_idempotency_key",
            ownerID: ownerID,
            expectedAccountToken: operation.generation,
            onStorageFailure: { refusal = $0 }
        )
        try requireCurrentAccountOperation(operation)
        if let refusal {
            // It would be gone at the next start, so it is not shown as logged now.
            data.hydrationEvents?.removeAll { $0.id == eventID && $0.userID == ownerID }
            throw refusal
        }

        if source == .iPhone, healthImportIsEnabled(operation: operation) {
            bringHealthUpToDate(with: event, operation: operation)
        }
        try await mirrorHydrationAggregate(ownerID: ownerID, on: date, operation: operation)
        try requireCurrentAccountOperation(operation)
        publishHydrationState()
    }

    func logHydration(
        preset: HydrationPreset,
        on date: Date = .now,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard preset.userID == operation.ownerID else { throw CancellationError() }
        try await logHydration(
            amountML: preset.amountML,
            kind: preset.kind.eventKind,
            paletteToken: preset.paletteToken,
            iconToken: preset.iconToken,
            on: date,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
    }

    func deleteHydrationEvent(
        _ event: HydrationEvent,
        on date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard event.userID == operation.ownerID,
              event.source != .healthKitExternal, event.source != .food else {
            throw CancellationError()
        }
        let refusal = await removeHydrationEvent(event, operation: operation)
        try requireCurrentAccountOperation(operation)
        if let refusal {
            // It would be back at the next start, so it is not shown as gone now.
            data.hydrationEvents?.append(event)
            _ = stageHydrationTotal(ownerID: operation.ownerID, on: event.localDate)
            throw refusal
        }
        if event.source == .iPhone, healthImportIsEnabled(operation: operation) {
            bringHealthUpToDate(with: event, operation: operation)
        }
        publishHydrationState()
    }

    func saveHydrationPreset(
        _ preset: HydrationPreset,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard preset.userID == operation.ownerID else { throw CancellationError() }
        var rows = data.hydrationPresets ?? []
        rows.removeAll { $0.id == preset.id && $0.userID == operation.ownerID }
        rows.append(preset)
        data.hydrationPresets = rows
        await persistUpsert(
            preset,
            table: "hydration_presets",
            onConflict: "user_id,id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        publishHydrationState()
    }

    func deleteHydrationPreset(
        _ preset: HydrationPreset,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard preset.userID == operation.ownerID else { throw CancellationError() }
        data.hydrationPresets?.removeAll {
            $0.id == preset.id && $0.userID == operation.ownerID
        }
        await persistDelete(
            table: "hydration_presets",
            id: preset.id,
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        publishHydrationState()
    }

    /// `start` is what the person saw when they began to change it. What another device changed since then stays, and where
    /// both changed the same setting the later one counts, also when a change from the Watch arrives late.
    /// shortcut: a setting changed here and changed back before a late change arrives counts as untouched, a time per
    /// setting would tell them apart.
    func saveHydrationPreferences(
        _ edited: WatchHydrationPreferences,
        startedFrom start: WatchHydrationPreferences?,
        at changedAt: String = Date().ISO8601Format(),
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        let before = data.hydrationPreferences.flatMap { $0.userID == ownerID ? $0 : nil }
        var preferences = edited.accountRow(ownerID: ownerID, existing: before, now: changedAt)
        if let before, let start {
            let shown = start.accountRow(ownerID: ownerID, existing: before, now: changedAt)
            let isLater = HydrationMutationOrdering.acceptsPreference(incomingRevision: changedAt, currentRevision: before.updatedAt)
            let (earlier, later) = isLater ? (before, preferences) : (preferences, before)
            preferences = try OfflineOperation.change(later, from: shown, table: "hydration_preferences").row(over: earlier)
            preferences.updatedAt = later.updatedAt
        }
        data.hydrationPreferences = preferences
        // The quiet hours set the time of a supplement without a clock.
        try? refreshNudges(operation: operation)
        await persistUpsert(
            preferences,
            from: before,
            table: "hydration_preferences",
            onConflict: "user_id",
            ownerID: ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        publishHydrationState()
    }

    func setActivityLevel(
        _ level: ActivityLevel,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let before = profile, before.userID == operation.ownerID else { throw CancellationError() }
        var profile = before
        profile.activityLevel = level
        profile.updatedAt = Date().ISO8601Format()
        data.profile = profile
        await persistUpsert(
            profile,
            from: before,
            table: "profile",
            onConflict: "user_id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func setGoal(
        _ goal: Goal,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let before = profile, before.userID == operation.ownerID else { throw CancellationError() }
        var profile = before
        profile.goal = goal
        profile.updatedAt = Date().ISO8601Format()
        data.profile = profile
        await persistUpsert(
            profile,
            from: before,
            table: "profile",
            onConflict: "user_id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    var defaultRIRZeroEnabled: Bool {
        guard let ownerID = accountOperationLease()?.ownerID,
              let settings = data.settings, settings.userID == ownerID else { return false }
        return settings.defaultRIRZeroEnabled
    }

    func updateSettings(
        _ transform: (inout UserSettings) -> Void,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, profile.userID == operation.ownerID,
              let before = data.settings,
              before.userID == operation.ownerID else { throw CancellationError() }
        var settings = before
        transform(&settings)
        data.settings = settings
        // Meal times and the reminders themselves are settings.
        try? refreshNudges(operation: operation)
        await persistUpsert(
            settings,
            from: before,
            table: "settings",
            onConflict: "user_id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func setInterfaceMode(_ mode: PortalUIMode) {
        /* Simple and Advanced swap the *root* of the navigation stack, so
           switching while somewhere pushed -- Nutrition, Training, anywhere --
           changed the screen underneath and left the pushed one on top. From
           the outside the toggle simply did nothing. Returning to the root is
           what the switch is asking for: show me that mode. */
        navigationPath = []
        guard var settings = data.settings else { return }
        let ownerID = profile?.userID ?? settings.userID
        guard TrainingInduction.belongsToAccount(data, userID: ownerID) else { return }
        settings = settings.rebound(to: ownerID)
        let before = settings
        settings.addons["uiMode"] = .string(mode.rawValue)
        /* Root navigation must change in the button action itself. Deferring
           this mutation to a Task lets a dismissed briefing tear down before
           the task runs, visibly returning to the old Advanced root. */
        data.settings = settings
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-first-run") { return }
        #endif
        let accountToken = accountGeneration.token
        Task { [weak self] in
            guard let self,
                  self.accountGeneration.accepts(accountToken),
                  self.verifiedPersistenceOwnerID(ownerID) == ownerID else { return }
            await self.persistUpsert(
                settings,
                from: before,
                table: "settings",
                onConflict: "user_id",
                ownerID: ownerID
            )
        }
    }

    static func waterWatermarkKey(_ date: String, userID: UUID) -> String {
        "apex.hk.water.external.\(userID.uuidString.lowercased()).\(date)"
    }

    /*
     * Every water change flows through here so the HealthKit watermark stays
     * consistent. iPhone additions are tagged as APEX mirrors and excluded
     * from the external total, while Watch and third-party water flows back as
     * a reversible delta. A local correction therefore stays corrected.
    */
    @discardableResult
    func adjustWater(
        deltaLiters: Double,
        on date: Date,
        operation: AccountOperationLease
    ) async throws -> Double {
        try requireCurrentAccountOperation(operation)
        let value = await performWaterAdjustment(deltaLiters: deltaLiters, on: date, operation: operation)
        try requireCurrentAccountOperation(operation)
        return value
    }

    private func performWaterAdjustment(
        deltaLiters: Double,
        on date: Date,
        operation: AccountOperationLease
    ) async -> Double {
        guard accountOperationIsCurrent(operation) else { return 0 }
        guard deltaLiters.isFinite, deltaLiters != 0 else {
            return Double(hydrationResolution(ownerID: operation.ownerID, on: date).drinkML) / 1_000
        }
        if deltaLiters > 0 {
            try? await logHydration(
                amountML: Int((deltaLiters * 1_000).rounded()),
                on: date,
                operation: operation
            )
        } else {
            try? await reduceHydration(
                byML: Int((-deltaLiters * 1_000).rounded()),
                on: date,
                operation: operation
            )
        }
        guard accountOperationIsCurrent(operation) else { return 0 }
        return Double(hydrationResolution(ownerID: operation.ownerID, on: date).drinkML) / 1_000
    }

    func setWaterTotal(
        _ liters: Double,
        on date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let current = Double(
            hydrationResolution(ownerID: operation.ownerID, on: date).drinkML
        ) / 1_000
        _ = try await adjustWater(
            deltaLiters: liters - current,
            on: date,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
    }

    private func ensureHydrationDefaults(ownerID: UUID) async {
        let accountToken = accountGeneration.token
        guard hydrationOperationIsCurrent(ownerID: ownerID, token: accountToken) else { return }
        let now = Date().ISO8601Format()
        if (data.hydrationPresets ?? []).filter({ $0.userID == ownerID }).isEmpty {
            let presets = HydrationLedger.defaultPresetTemplates.map { template in
                HydrationPreset(
                    id: APEXStableID.scopedUUID(
                        namespace: "hydration-preset",
                        date: template.id.uuidString.lowercased(),
                        userID: ownerID
                    ),
                    userID: ownerID,
                    name: template.name,
                    amountML: template.amountML,
                    kind: template.kind,
                    paletteToken: template.paletteToken,
                    iconToken: template.iconToken,
                    sortOrder: template.sortOrder,
                    enabled: template.enabled,
                    createdAt: now,
                    updatedAt: now
                )
            }
            data.hydrationPresets = (data.hydrationPresets ?? []) + presets
            for preset in presets {
                await persistUpsert(
                    preset,
                    table: "hydration_presets",
                    onConflict: "user_id,id",
                    ownerID: ownerID,
                    expectedAccountToken: accountToken,
                    surfacePermanentFailure: false
                )
                guard hydrationOperationIsCurrent(ownerID: ownerID, token: accountToken) else { return }
            }
        }
        if data.hydrationPreferences?.userID != ownerID {
            let preferences = HydrationAccountPreferences(
                userID: ownerID,
                targetML: 2_750,
                targetMode: HydrationTargetMode.automatic.rawValue,
                displayUnit: "liters",
                remindersEnabled: false,
                reminderIntervalMinutes: 90,
                quietHoursStartMinutes: (21 * 60) + 30,
                quietHoursEndMinutes: 8 * 60,
                showsPresetNames: true,
                confirmationHaptics: true,
                motionIntensity: "subtle",
                createdAt: now,
                updatedAt: now
            )
            data.hydrationPreferences = preferences
            await persistUpsert(
                preferences,
                table: "hydration_preferences",
                onConflict: "user_id",
                ownerID: ownerID,
                expectedAccountToken: accountToken,
                surfacePermanentFailure: false,
                insertOnly: true
            )
            guard hydrationOperationIsCurrent(ownerID: ownerID, token: accountToken) else { return }
        }
    }

    private func materializeLegacyHydrationIfNeeded(
        ownerID: UUID,
        date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard ownerID == operation.ownerID else { throw CancellationError() }
        let day = date.apexDateKey
        let events = data.hydrationEvents ?? []
        guard !events.contains(where: {
            $0.userID == ownerID && $0.localDate == day && $0.kind != .food
        }), let legacy = data.dailyLogs.first(where: {
            $0.userID == ownerID && $0.date == day
        })?.waterL, legacy > 0 else { return }
        let anchor = hydrationOccurrence(on: date)
        let migration = HydrationLedger.legacyMigration(
            legacyDrinkLiters: legacy,
            previouslyImportedLiters: defaults.object(
                forKey: Self.waterWatermarkKey(day, userID: ownerID)
            ) as? Double,
            anchor: anchor
        )
        guard migration.baselineML > 0 else { return }
        let id = APEXStableID.scopedUUID(namespace: "hydration-legacy", date: day, userID: ownerID)
        let now = Date().ISO8601Format()
        let event = HydrationEvent(
            id: id,
            userID: ownerID,
            clientIdempotencyKey: "legacy:\(day)",
            localDate: day,
            occurredAt: anchor.ISO8601Format(),
            amountML: migration.baselineML,
            kind: .legacy,
            paletteToken: migration.importCutoff == nil
                ? HydrationLedger.legacyAdjustedPalette
                : HydrationLedger.legacyAnchorPalette,
            iconToken: "drop.circle",
            source: .legacy,
            healthKitSampleID: nil,
            createdAt: now,
            updatedAt: now
        )
        upsertHydrationEventLocally(event)
        await persistUpsert(
            event,
            table: "hydration_events",
            onConflict: "user_id,client_idempotency_key",
            ownerID: ownerID,
            expectedAccountToken: operation.generation,
            surfacePermanentFailure: false
        )
        try requireCurrentAccountOperation(operation)
        publishHydrationState()
    }

    private func materializeLegacyHydrationIfNeeded(ownerID: UUID, date: Date) async {
        guard let operation = accountOperationLease(), operation.ownerID == ownerID else { return }
        try? await materializeLegacyHydrationIfNeeded(
            ownerID: ownerID,
            date: date,
            operation: operation
        )
    }

    private func hydrationOccurrence(on date: Date) -> Date {
        // The picker represents a calendar day in device time, not a logged instant.
        let now = Date()
        if date.apexDateKey == data.accountDay(at: now) { return now }
        var selected = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        selected.hour = 12
        var account = Calendar(identifier: .gregorian)
        account.timeZone = data.accountTimeZone
        return account.date(from: selected) ?? date
    }

    /// Health gets the drink as it is when its turn comes, not as it was at the tap: saved, replaced by its new
    /// amount, or taken out once it is gone.
    private func bringHealthUpToDate(with event: HydrationEvent, operation: AccountOperationLease) {
        _ = healthDrinkQueue.enqueue { [weak self] in
            await self?.sendDrinkToHealth(event, operation: operation)
            return 0
        }
    }

    private func sendDrinkToHealth(_ event: HydrationEvent, operation: AccountOperationLease) async {
        func drink() -> HydrationEvent? {
            data.hydrationEvents?.first { $0.id == event.id && $0.userID == event.userID }
        }
        guard healthImportIsEnabled(operation: operation), drink()?.healthKitSampleID == nil,
              let occurred = ExternalWorkoutImport.parseTimestamp(event.occurredAt) else { return }
        do {
            if drink()?.amountML != event.amountML {
                try? await HealthKitManager.shared.deleteWater(eventID: event.id, date: occurred)
                try requireCurrentAccountOperation(operation)
            }
            guard let current = drink(), occurred <= Date().addingTimeInterval(60) else { return }
            let sampleID = try await HealthKitManager.shared.saveWater(
                liters: Double(current.amountML) / 1_000,
                date: occurred,
                eventID: current.id,
                ownerID: current.userID,
                kind: current.kind,
                paletteToken: current.paletteToken,
                iconToken: current.iconToken
            )
            if try await noteHealthSample(sampleID, of: current, operation: operation) == false {
                try? await HealthKitManager.shared.deleteWater(eventID: current.id, date: occurred)
            }
        } catch {
            guard !(error is CancellationError), accountOperationIsCurrent(operation) else { return }
            HealthKitManager.shared.message = AuthFailureCopy.key(for: error)
        }
    }

    /// The person can remove or reduce the drink while Health answers. The row as it is now counts, never the copy
    /// from before. False when the drink is gone.
    func noteHealthSample(_ sampleID: UUID, of saved: HydrationEvent, operation: AccountOperationLease) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        guard var row = data.hydrationEvents?.first(where: { $0.id == saved.id && $0.userID == saved.userID }) else { return false }
        guard row.amountML == saved.amountML else { return true }
        row.healthKitSampleID = sampleID
        row.updatedAt = Date().ISO8601Format()
        upsertHydrationEventLocally(row)
        await persistUpsert(
            row,
            table: "hydration_events",
            onConflict: "user_id,client_idempotency_key",
            ownerID: row.userID,
            expectedAccountToken: operation.generation,
            surfacePermanentFailure: false
        )
        try requireCurrentAccountOperation(operation)
        return true
    }

    private func upsertHydrationEventLocally(_ event: HydrationEvent) {
        var rows = data.hydrationEvents ?? []
        rows = HydrationLedger.merge(current: rows, incoming: [event])
        data.hydrationEvents = rows
    }

    private func mirrorHydrationAggregate(
        ownerID: UUID,
        on date: Date,
        movedAwayML: Int = 0,
        surfacePermanentFailure: Bool = true,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard ownerID == operation.ownerID else { throw CancellationError() }
        guard let row = hydrationTotal(ownerID: ownerID, on: date.apexDateKey, movedAwayML: movedAwayML) else { return }
        await updateDailyLog(
            row, fields: .water,
            ownerID: ownerID,
            expectedAccountToken: operation.generation,
            surfacePermanentFailure: surfacePermanentFailure
        )
        try requireCurrentAccountOperation(operation)
    }

    /// The day total as its drinks add up now, or nothing when it is on record already.
    private func hydrationTotal(ownerID: UUID, on day: String, movedAwayML: Int = 0) -> DailyLog? {
        let resolved = HydrationLedger.resolve(
            ownerID: ownerID,
            date: day,
            events: data.hydrationEvents ?? [],
            legacyDrinkLiters: 0
        )
        let existing = data.dailyLogs.first { $0.userID == ownerID && $0.date == day }
        // Only a refile can leave a website-only balance on the previous day.
        let remainingML = movedAwayML > 0 ? ((existing?.waterL ?? 0) * 1_000).rounded() - Double(movedAwayML) : 0
        let liters = max(Double(resolved.drinkML), remainingML) / 1_000
        guard abs((existing?.waterL ?? 0) - liters) > 0.000_5 || existing == nil else { return nil }
        var row = existing ?? DailyLog(
            id: APEXStableID.scopedUUID(namespace: "daily-log", date: day, userID: ownerID),
            userID: ownerID, date: day,
            kcal: nil, proteinG: nil, fatG: nil, carbsG: nil, waterL: 0,
            estimatedTDEE: nil, computedPAL: nil,
            activityMode: data.activityLogs.contains {
                $0.userID == ownerID && $0.date == day
            } ? "precise" : "quick",
            weightKG: nil
        )
        row.waterL = liters
        return row
    }

    /// Brings the day total on the phone up to its drinks. Its write is queued in one step with the change of the
    /// drink, so no refresh, next drink or closed app meets the one without the other.
    private func stageHydrationTotal(
        ownerID: UUID, on day: String, surfacePermanentFailure: Bool = true
    ) -> [OfflineOperation] {
        guard let row = hydrationTotal(ownerID: ownerID, on: day) else { return [] }
        applyDailyLogLocally(row)
        return [try? OfflineOperation.upsert(
            DailyLogWrite(row, fields: .water), table: "daily_logs", onConflict: "user_id,date",
            surfacePermanentFailure: surfacePermanentFailure
        )].compactMap { $0 }
    }

    private func mirrorHydrationAggregate(ownerID: UUID, on date: Date) async {
        guard let operation = accountOperationLease(), operation.ownerID == ownerID else { return }
        try? await mirrorHydrationAggregate(ownerID: ownerID, on: date, operation: operation)
    }

    /// Takes an event off the ledger. The stored day total goes with it, so a drink added while the delete is in
    /// flight does not find the old total and revive this one.
    @discardableResult
    private func removeHydrationEvent(
        _ event: HydrationEvent,
        surfacePermanentFailure: Bool = true,
        operation: AccountOperationLease
    ) async -> (any Error)? {
        guard accountOperationIsCurrent(operation) else { return nil }
        var refusal: (any Error)?
        data.hydrationEvents?.removeAll { $0.id == event.id && $0.userID == operation.ownerID }
        await persistDelete(
            table: "hydration_events",
            id: event.id,
            dependents: stageHydrationTotal(
                ownerID: operation.ownerID, on: event.localDate, surfacePermanentFailure: surfacePermanentFailure
            ),
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation,
            surfacePermanentFailure: surfacePermanentFailure,
            onStorageFailure: { refusal = $0 }
        )
        return refusal
    }

    private func reduceHydration(
        byML amountML: Int,
        on date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard amountML > 0 else { return }
        let ownerID = operation.ownerID
        let day = date.apexDateKey
        try await materializeLegacyHydrationIfNeeded(
            ownerID: ownerID,
            date: date,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
        let plan = HydrationLedger.reductionPlan(
            ownerID: ownerID,
            date: day,
            events: data.hydrationEvents ?? [],
            amountML: amountML,
            updatedAt: Date().ISO8601Format()
        )
        guard !plan.deletedEvents.isEmpty || !plan.replacements.isEmpty else { return }

        /* Queue the complete ledger and its legacy mirror together before the
           first suspension. Otherwise deleting the final event exposes the old
           DailyLog aggregate, which materialization can mistake for a fresh
           litre, and a refresh brings back the drinks not queued yet. */
        data.hydrationEvents = plan.resultingEvents
        let removals = plan.deletedEvents.map { OfflineOperation.delete(table: "hydration_events", id: $0.id) }
        let writes = removals + stageHydrationTotal(ownerID: ownerID, on: day)
        publishHydrationState()
        // At most one drink is lowered: the last one the minus reaches.
        if let lowered = plan.replacements.first?.replacement {
            await persistUpsert(
                ReducedHydrationEvent(event: lowered),
                table: "hydration_events",
                onConflict: "user_id,client_idempotency_key",
                dependents: writes,
                ownerID: ownerID,
                expectedAccountToken: operation.generation
            )
        } else if let removed = plan.deletedEvents.first {
            await persistDelete(
                table: "hydration_events",
                id: removed.id,
                dependents: Array(writes.dropFirst()),
                ownerID: ownerID,
                expectedAccountToken: operation.generation
            )
        }
        try requireCurrentAccountOperation(operation)
        for event in plan.deletedEvents + plan.replacements.map(\.original)
        where event.source == .iPhone && healthImportIsEnabled(operation: operation) {
            bringHealthUpToDate(with: event, operation: operation)
        }

        // A drink can arrive during the event writes or while the day total itself is being saved.
        while true {
            let events = data.hydrationEvents
            try await mirrorHydrationAggregate(ownerID: ownerID, on: date, operation: operation)
            try requireCurrentAccountOperation(operation)
            if events == data.hydrationEvents { break }
        }
        publishHydrationState()
    }

    private func syncFoodHydrationEvent(
        on date: Date,
        ownerID: UUID,
        operation: AccountOperationLease? = nil
    ) async {
        let accountToken = operation?.generation ?? accountGeneration.token
        if let operation {
            guard operation.ownerID == ownerID,
                  accountOperationIsCurrent(operation) else { return }
        }
        guard hydrationOperationIsCurrent(ownerID: ownerID, token: accountToken) else { return }
        let day = date.apexDateKey
        let key = "food:\(day)"
        let amountML = Int(foodHydrationML(on: date).rounded())
        let existing = (data.hydrationEvents ?? []).first {
            $0.userID == ownerID && $0.clientIdempotencyKey == key
        }
        guard amountML > 0 else {
            if let existing {
                data.hydrationEvents?.removeAll { $0.id == existing.id }
                await persistDelete(
                    table: "hydration_events",
                    id: existing.id,
                    ownerID: ownerID,
                    expectedAccountToken: operation?.generation
                )
                guard hydrationOperationIsCurrent(ownerID: ownerID, token: accountToken) else { return }
                publishHydrationState()
            }
            return
        }
        if existing?.amountML == amountML { return }
        let now = Date().ISO8601Format()
        let event = HydrationEvent(
            id: existing?.id ?? APEXStableID.scopedUUID(
                namespace: "hydration-food", date: day, userID: ownerID
            ),
            userID: ownerID,
            clientIdempotencyKey: key,
            localDate: day,
            occurredAt: hydrationOccurrence(on: date).ISO8601Format(),
            amountML: amountML,
            kind: .food,
            paletteToken: "food",
            iconToken: "fork.knife",
            source: .food,
            healthKitSampleID: nil,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )
        upsertHydrationEventLocally(event)
        await persistUpsert(
            event,
            table: "hydration_events",
            onConflict: "user_id,client_idempotency_key",
            ownerID: ownerID,
            expectedAccountToken: operation?.generation,
            surfacePermanentFailure: false
        )
        guard hydrationOperationIsCurrent(ownerID: ownerID, token: accountToken) else { return }
        publishHydrationState()
    }

    /// The day's food water goes to Health once its food event holds it. The Watch counts food water
    /// from that event alone, and a meal logged on the website arrives without one.
    func mirrorFoodWaterToHealth(on date: Date, operation: AccountOperationLease) async {
        await syncFoodHydrationEvent(on: date, ownerID: operation.ownerID, operation: operation)
        _ = await sendFoodWaterToHealth(on: date, operation: operation).value
    }

    /// Health gets the food water as it is when its turn comes. A saved meal does not wait for that:
    /// Health can take a minute on a busy phone.
    @discardableResult
    private func sendFoodWaterToHealth(on date: Date, operation: AccountOperationLease) -> Task<Double, Never> {
        healthDrinkQueue.enqueue { [weak self] in
            guard let self, self.healthImportIsEnabled(operation: operation),
                  HealthKitManager.shared.waterWriteState == .authorized else { return 0 }
            try? await HealthKitManager.shared.syncFoodWater(
                liters: self.foodHydrationLiters(on: date),
                on: date,
                accountID: operation.ownerID,
                timeZone: self.data.accountTimeZone
            )
            return 0
        }
    }

    private func reconcileHealthHydration(
        _ snapshot: HealthSnapshot,
        operation: AccountOperationLease
    ) async {
        guard snapshot.importableDietaryWaterL != nil else { return }
        let ownerID = operation.ownerID
        guard accountOperationIsCurrent(operation) else { return }
        let samples = snapshot.hydrationSamples.filter {
            ($0.source == .apexWatch || $0.source == .external)
                && hydrationHealthSampleBelongsToOwner($0, ownerID: ownerID)
        }
        let clock = data.companionDayClock(supportsAccountDay: true)
        func day(_ sample: HealthHydrationSample) -> String {
            sample.hydrationDay(fallback: snapshot.date, accountClock: clock)
        }
        var days = Set(samples.map(day)).union([clock.day()])
        let dates = days.sorted().compactMap { ISO8601DateFormatter.apexDateOnly.date(from: $0) }
        guard dates.count == days.count else { return }
        do {
            for date in dates {
                try await materializeLegacyHydrationIfNeeded(ownerID: ownerID, date: date, operation: operation)
            }
        } catch {
            return
        }
        guard accountOperationIsCurrent(operation) else { return }
        let imported = samples.filter {
            HydrationLedger.shouldImportHealthSample(
                occurredAt: $0.occurredAt,
                ownerID: ownerID,
                date: day($0),
                events: data.hydrationEvents ?? []
            )
        }
        let deleted = HydrationLedger.eventsDeletedByHealthKit(
            events: data.hydrationEvents ?? [],
            ownerID: ownerID,
            deletedSampleIDs: snapshot.deletedHydrationSampleIDs
        )
        for event in deleted {
            await removeHydrationEvent(event, surfacePermanentFailure: false, operation: operation)
            guard accountOperationIsCurrent(operation) else { return }
        }

        var movedAwayML: [String: Int] = [:]
        for sample in imported {
            let source: HydrationSource = sample.source == .apexWatch ? .watch : .healthKitExternal
            let key = "healthkit:\(sample.id.uuidString.lowercased())"
            let existing = (data.hydrationEvents ?? []).first {
                $0.userID == ownerID && $0.clientIdempotencyKey == key
            }
            let amountML = Int((sample.liters * 1_000).rounded())
            guard amountML > 0 else { continue }
            let kind: HydrationKind = source == .healthKitExternal ? .external : sample.kind
            let sampleDay = day(sample)
            if existing?.amountML == amountML, existing?.kind == kind,
               existing?.paletteToken == sample.paletteToken,
               existing?.localDate == sampleDay { continue }
            let now = Date().ISO8601Format()
            let event = HydrationEvent(
                id: existing?.id ?? APEXStableID.scopedUUID(
                    namespace: "hydration-healthkit",
                    date: sample.id.uuidString.lowercased(),
                    userID: ownerID
                ),
                userID: ownerID,
                clientIdempotencyKey: key,
                localDate: sampleDay,
                occurredAt: sample.occurredAt.ISO8601Format(),
                amountML: amountML,
                kind: kind,
                paletteToken: source == .healthKitExternal ? "external" : sample.paletteToken,
                iconToken: source == .healthKitExternal ? "heart.fill" : sample.iconToken,
                source: source,
                healthKitSampleID: sample.id,
                createdAt: existing?.createdAt ?? now,
                updatedAt: now
            )
            // A legacy Watch drink may move across midnight. Clear its old mirror before
            // the next import can turn the leftover water into a separate legacy drink.
            if let existing, existing.localDate != sampleDay {
                days.insert(existing.localDate)
                movedAwayML[existing.localDate, default: 0] += existing.amountML
            }
            upsertHydrationEventLocally(event)
            await persistUpsert(
                event,
                table: "hydration_events",
                onConflict: "user_id,client_idempotency_key",
                ownerID: ownerID,
                expectedAccountToken: operation.generation,
                surfacePermanentFailure: false
            )
            guard accountOperationIsCurrent(operation) else { return }
        }
        do {
            for day in days.sorted() {
                guard let date = ISO8601DateFormatter.apexDateOnly.date(from: day) else { continue }
                try await mirrorHydrationAggregate(
                    ownerID: ownerID,
                    on: date,
                    movedAwayML: movedAwayML[day] ?? 0,
                    surfacePermanentFailure: false,
                    operation: operation
                )
            }
        } catch {
            return
        }
        guard accountOperationIsCurrent(operation) else { return }
        publishHydrationState()
    }

    private func hydrationHealthSampleBelongsToOwner(
        _ sample: HealthHydrationSample,
        ownerID: UUID
    ) -> Bool {
        if let explicitOwnerID = sample.ownerID { return explicitOwnerID == ownerID }
        let key = "apex.hk.hydration.claim.\(sample.id.uuidString.lowercased())"
        if let claimed = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) {
            return claimed == ownerID
        }
        defaults.set(ownerID.uuidString.lowercased(), forKey: key)
        return true
    }

    /// The account this iPhone's Watch may show. Where there is one it may not, the Watch is told so.
    private func companionOwnerID() -> UUID? {
        if isDeveloperSandbox { return nil }
        guard let ownerID = verifiedPersistenceOwnerID() else { return nil }
        // Access recovery retains the dashboard for this account. A late
        // activation/request must keep the Watch disconnected until access is
        // granted again, including through the validated offline entitlement.
        guard accountAccessAllowsPrivateWork(for: ownerID) else {
            hydrationConnectivity?.publishDisconnected()
            return nil
        }
        // The Watch is this iPhone's wearer's: it stays out of an account that is still deciding or said no.
        guard healthLinkQuestion != ownerID,
              !defaults.bool(forKey: HealthDeviceLink.declinedKey(ownerID: ownerID)) else {
            hydrationConnectivity?.publishDisconnected()
            return nil
        }
        return ownerID
    }

    private func publishHydrationState() {
        guard let ownerID = companionOwnerID(), let link = hydrationConnectivity,
              let state = watchDaySnapshot(ownerID: ownerID, supportsAccountDay: link.supportsAccountDay) else { return }
        publishedNextStep = nextStepFingerprint
        link.publish(state.water, supplements: state.supplements, meals: state.meals, nextSteps: nextStepDays())
        publishStove()
    }

    /// The Watch hears of every change at the stove, whoever made it.
    private func followStove() {
        guard hydrationConnectivity != nil else { return }
        withObservationTracking {
            _ = (CookStove.shared.sign, CookStove.shared.cooking)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.publishStove()
                self?.followStove()
            }
        }
    }

    private func publishStove() {
        watchCookTask?.cancel()
        watchCookTask = Task { [weak self] in
            let stove = CookStove.shared
            await stove.settled()
            guard !Task.isCancelled, let self, let ownerID = self.companionOwnerID(), stove.owner == ownerID else { return }
            // Someone cooks, and right now nothing is on a clock.
            let sign = stove.sign ?? stove.cooking.map { _ in CookSign(owner: ownerID, dish: "", calls: []) }
            self.hydrationConnectivity?.publish(sign, ownerID: ownerID)
        }
    }

    /// This answer may be what started the app. It counts at once, and then the account is loaded: only its news tell the Watch.
    func handleWatchCookAnswer(_ answer: WatchCookAnswer) async {
        await Self.withBackgroundTime {
            let stove = CookStove.shared
            if stove.owner == nil { await self.loadForAnswer(newest: false) }
            await stove.settled()
            // Each answer comes twice, and the second may come after the tap was taken back. Not heard: the Watch keeps it and sends it again.
            if stove.owner == answer.ownerID, !WatchCook.heard().contains(answer.id), await Cookbook.open(in: LanguageState.shared.language) != nil {
                if let call = stove.sign?.calls.first(where: { answer.isMeant(card: $0.card, call: $0.call, at: $0.at) }) {
                    await stove.answer(call.id, of: answer.ownerID, isDone: answer.isDone, at: min(answer.at, .now))
                }
                WatchCook.hear(answer)
            }
            await self.loadForAnswer(newest: false)
            self.publishStove()
            await self.watchCookTask?.value
        }
    }

    /// The card also changes without a drink or a tick: a meal, a workout, "Not now", its switch, another language.
    /// Several changes in a row reach the Watch and the widgets as one.
    func publishNextStep() {
        updateWidgets()
        guard !isDeveloperSandbox, watchNextStepTask == nil, nextStepFingerprint != publishedNextStep else { return }
        watchNextStepTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self else { return }
            self.watchNextStepTask = nil
            if self.nextStepFingerprint != self.publishedNextStep { self.publishHydrationState() }
        }
    }

    private var nextStepFingerprint: Int? {
        guard let ownerID = data.profile?.userID else { return nil }
        let day = data.accountDay()
        var hasher = Hasher()
        hasher.combine(dashboardMutationRevision)
        hasher.combine(planRevision)
        hasher.combine(day)
        hasher.combine(LanguageState.shared.language.rawValue)
        hasher.combine(NextStep.skipped(on: day, ownerID: ownerID, defaults: defaults))
        return hasher.finalize()
    }

    /// Today's steps, and tomorrow's for a wrist that is up before the phone.
    func nextStepDays(now: Date = .now) -> [NextStepDay] {
        guard let today = nextStepDay(now: now) else { return [] }
        return [today] + [nextStepDay(now: today.until)].compactMap(\.self)
    }

    func watchDaySnapshot(ownerID: UUID, supportsAccountDay: Bool, now: Date = .now) -> (
        water: HydrationCompanionSnapshot, supplements: WatchSupplementSnapshot, meals: WatchMealSnapshot?
    )? {
        let clock = data.companionDayClock(supportsAccountDay: supportsAccountDay)
        let day = clock.day(at: now)
        guard data.profile?.userID == ownerID, let date = ISO8601DateFormatter.apexDateOnly.date(from: day) else { return nil }
        let legacy = data.dailyLogs.first { $0.userID == ownerID && $0.date == day }?.waterL ?? 0
        var preferences = data.hydrationPreferences.map(WatchHydrationPreferences.init(account:)) ?? .default
        let target = hydrationTargetResolution(on: date, now: now)
        preferences.targetMode = target.mode
        preferences.targetLiters = Double(target.targetML) / 1_000
        let snapshot = HydrationCompanionSnapshot.make(
            ownerID: ownerID,
            date: day,
            events: data.hydrationEvents ?? [],
            presets: data.hydrationPresets ?? [],
            preferences: preferences,
            legacyDrinkLiters: legacy,
            revision: HydrationComplicationRefreshPolicy.revision(),
            acknowledgedDeleteIDs: acknowledgedHydrationDeleteIDs(ownerID: ownerID),
            zoneID: clock.zoneID,
            preferencesUpdatedAt: data.hydrationPreferences?.updatedAt
        )
        return (
            water: snapshot,
            supplements: makeWatchSupplementSnapshot(ownerID: ownerID, day: day),
            meals: makeWatchMealSnapshot(ownerID: ownerID, day: day)
        )
    }

    private func makeWatchMealSnapshot(ownerID: UUID, day: String) -> WatchMealSnapshot? {
        guard data.profile?.userID == ownerID else { return nil }
        var journal = watchMealJournal(ownerID: ownerID)
        let language = LanguageState.shared
        // Water republishes on every drink; the meal ranking is rebuilt only when what it reads changed.
        var hasher = Hasher()
        hasher.combine(ownerID)
        hasher.combine(day)
        hasher.combine(language.language.rawValue)
        hasher.combine(journal.acknowledgedIDs)
        hasher.combine(data.settings?.addons["meal_blocks"])
        hasher.combine(data.loggedMeals.map(\.clientIdempotencyKey))
        hasher.combine(data.loggedFoodEntries.count)
        hasher.combine(data.foods.count)
        hasher.combine(data.foodPreferences)
        let fingerprint = hasher.finalize()
        if let cached = watchMealSnapshotCache, cached.fingerprint == fingerprint { return cached.snapshot }
        let revision = journal.nextRevision()
        saveWatchMealJournal(journal, ownerID: ownerID)
        let snapshot = WatchMealCompanion.snapshot(
            ownerID: ownerID, day: day, data: data, language: language.language,
            localize: { language.text($0) }, revision: revision, acknowledgedIDs: journal.acknowledgedIDs
        )
        watchMealSnapshotCache = (fingerprint, snapshot)
        return snapshot
    }

    private func watchMealJournal(ownerID: UUID) -> WatchMealJournal {
        defaults.data(forKey: WatchMealKeys.journal(ownerID: ownerID))
            .flatMap { try? JSONDecoder().decode(WatchMealJournal.self, from: $0) }
            ?? WatchMealJournal()
    }

    private func saveWatchMealJournal(_ journal: WatchMealJournal, ownerID: UUID) {
        guard let encoded = try? JSONEncoder().encode(journal) else { return }
        defaults.set(encoded, forKey: WatchMealKeys.journal(ownerID: ownerID))
    }

    /// Foods added on the Watch join that block's meal once, then the Watch is told so in the next snapshot.
    /// Acknowledged once on the dayline, or when it never can be (a malformed day). Any other failure leaves it
    /// on the Watch, which sends it again on its next contact with the phone.
    func handleWatchMealMutation(_ mutation: WatchMealMutation) async {
        if mutation.answer != nil || mutation.undoes != nil { return await handleWatchAnswer(mutation) }
        // Foods can follow a yes for the same meal. Saved before it they would be the whole meal, and the yes would find it answered.
        await ReminderRouter.shared.inTurn { earlier in
            // However long it takes: the Watch keeps these foods until they are confirmed.
            await earlier?.value
            await self.saveWatchFoods(mutation)
        }
    }

    private func saveWatchFoods(_ mutation: WatchMealMutation) async {
        guard let operation = accountOperationLease(), operation.ownerID == mutation.ownerID,
              verifiedPersistenceOwnerID() == operation.ownerID,
              accountAccessAllowsPrivateWork(for: operation.ownerID) else { return }
        do {
            try await watchMealQueue.enqueue(requireCurrent: {
                try self.requireCurrentAccountOperation(operation)
            }) {
                guard self.accountAccessAllowsPrivateWork(for: operation.ownerID) else { throw CancellationError() }
                if !self.watchMealJournal(ownerID: operation.ownerID).acknowledgedIDs.contains(mutation.id) {
                    try await self.addWatchMeal(mutation, operation: operation)
                    try self.requireCurrentAccountOperation(operation)
                }
                var journal = self.watchMealJournal(ownerID: operation.ownerID)
                journal.acknowledge(mutation.id)
                self.saveWatchMealJournal(journal, ownerID: operation.ownerID)
                self.publishHydrationState()
            }.value
        } catch {
            // Not acknowledged: the Watch keeps the foods and sends them again when it reconnects.
        }
    }

    /// A yes from the Watch may be what started this app, so the account is loaded first, as for a reminder's answer.
    private func handleWatchAnswer(_ mutation: WatchMealMutation) async {
        // The Watch sends each answer twice. One look at the server is enough for both.
        guard watchAnswersInFlight.insert(mutation.id).inserted else { return }
        defer { watchAnswersInFlight.remove(mutation.id) }
        await Self.withBackgroundTime {
            let operation = await ReminderRouter.shared.inTurn { earlier -> AccountOperationLease? in
                await earlier?.wait(atMost: 10)
                guard let operation = try? await self.operationForReminder(ownerID: mutation.ownerID),
                      operation.ownerID == mutation.ownerID else { return nil }
                try? await self.saveWatchAnswer(mutation, operation: operation)
                return operation
            }
            guard let operation else { return }
            self.publishHydrationState()
            // Right after a start another round of sending is on. Without this the app can be stopped before the meal goes out.
            await self.flushPendingChanges(for: operation.ownerID, waitForActiveDrain: true)
        }
    }

    /// Saves a yes, or takes it back, and acknowledges it. A yes that can no longer be saved as it was read is
    /// acknowledged too: the next list asks again. Any other failure leaves it on the Watch, which sends it again.
    func saveWatchAnswer(_ mutation: WatchMealMutation, operation: AccountOperationLease, centre: NudgeCenter = .shared) async throws {
        try await watchMealQueue.enqueue(requireCurrent: { try self.requireCurrentAccountOperation(operation) }) {
            var journal = self.watchMealJournal(ownerID: operation.ownerID)
            guard !journal.acknowledgedIDs.contains(mutation.id) else { return }
            var saved: ReminderTopic.Subject?
            let topic = if let undone = mutation.undoes {
                journal.saved?[undone].map { ReminderTopic(ownerID: mutation.ownerID, subject: $0) }
            } else {
                mutation.answer.flatMap { ReminderTopic($0.offer) }
            }
            if let topic {
                let action = mutation.undoes == nil ? topic.subject.yes : .undo
                do {
                    let receipt = try await self.saveReminderAnswer(
                        topic, with: action, body: "", at: min(mutation.addedAt, .now), operation: operation
                    )
                    if let subject = receipt?.subject, subject != topic.subject { saved = subject }
                } catch let error where error is CancellationError || SyncFailurePolicy.classify(error) == .permanent {
                    try self.requireCurrentAccountOperation(operation)
                    // The Watch said "Logged", and once this meal's time is over nobody asks for it again.
                    await self.sayRefused(topic, action: action, block: mutation.block, centre: centre)
                }
            }
            journal = self.watchMealJournal(ownerID: operation.ownerID)
            // The yes itself may still be on its way. It is over too.
            for id in [mutation.undoes, mutation.id].compactMap(\.self) { journal.acknowledge(id) }
            if let saved { journal.saved = (journal.saved ?? [:]).merging([mutation.id: saved]) { $1 } }
            self.saveWatchMealJournal(journal, ownerID: operation.ownerID)
        }.value
    }

    private func sayRefused(_ topic: ReminderTopic, action: ReminderAction, block kind: String, centre: NudgeCenter) async {
        guard let ownerID = authenticatedOwnerID, topic.ownerID == ownerID else { return }
        await centre.readPermission(ownerID: ownerID)
        guard centre.authorised else { return }
        let block = MealBlocks.normalized(data.settings?.addons["meal_blocks"]).first { $0.kind == kind }
        await centre.post(title: LanguageState.shared.text(block?.label ?? kind.capitalized), body: LanguageState.shared.text(action.refusal), topic: topic)
    }

    /// iOS can stop the app right after the message that started it. This asks for the time an answer needs.
    private static func withBackgroundTime(_ work: () async -> Void) async {
        let app = UIApplication.shared
        var time = UIBackgroundTaskIdentifier.invalid
        time = app.beginBackgroundTask { app.endBackgroundTask(time) }
        await work()
        app.endBackgroundTask(time)
    }

    func addWatchMeal(_ mutation: WatchMealMutation, operation: AccountOperationLease) async throws {
        let ownerID = operation.ownerID
        let ownedEntries = data.loggedFoodEntries.filter { $0.userID == ownerID }
        /* No shortcut on this phone's own copy: it can hold a save the server never got, if the app was
           stopped mid-call. Saving again is safe; the meal's stable operation key makes it a replay. */
        guard ISO8601DateFormatter.apexDateOnly.date(from: mutation.day)?.apexDateKey == mutation.day else { return }
        let items = mutation.items.compactMap {
            WatchMealCompanion.composerItem($0, foods: data.foods, ownedEntries: ownedEntries)
        }
        guard !items.isEmpty, items.count == mutation.items.count else { throw APEXServiceError.incompleteFood }
        let mutationKey = mutation.id.uuidString.lowercased()
        func stableID(_ namespace: String) -> UUID {
            APEXStableID.scopedUUID(namespace: namespace, date: mutationKey, userID: ownerID)
        }
        let block = MealBlocks.normalized(data.settings?.addons["meal_blocks"]).first { $0.kind == mutation.block }
        let finishedAt = WatchMealCompanion.finishedAt(
            mutation,
            blockTime: block?.time ?? "12:00",
            accountClock: data.companionDayClock(supportsAccountDay: true)
        )
        if try await appendToBlockMeal(
            items, mutation: mutation, operationID: stableID("watch-meal-append"),
            fallbackTime: finishedAt, operation: operation
        ) { return }
        // An empty block, or a meal that changed elsewhere and cannot take the foods without overwriting it.
        try await saveStructuredMeal(
            WatchMealCompanion.newMeal(
                items, day: mutation.day, block: mutation.block,
                name: LanguageState.shared.text(block?.label ?? mutation.block.capitalized),
                finishedAt: finishedAt, mealID: stableID("watch-meal"), operationID: stableID("watch-meal-new")
            ),
            operation: operation
        )
    }

    /// Adds the foods to the meal the dayline shows for the block. False when there is none, or when the
    /// server refuses the edit because the meal changed elsewhere.
    private func appendToBlockMeal(
        _ items: [MealComposerItem],
        mutation: WatchMealMutation,
        operationID: UUID,
        fallbackTime: Date,
        operation: AccountOperationLease
    ) async throws -> Bool {
        func blockMeal() -> LoggedMeal? {
            WatchMealCompanion.blockMeal(
                day: mutation.day, block: mutation.block, ownerID: operation.ownerID, meals: data.loggedMeals
            )
        }
        guard var meal = blockMeal() else { return false }
        var snapshot: MealEditSnapshot
        do {
            snapshot = try await mealEditSnapshot(meal, operation: operation)
        } catch APEXServiceError.staleMeal {
            // This phone holds an older copy than the server: read the day again and append to what it holds now.
            try? await refreshDashboard(expectedUserID: operation.ownerID)
            try requireCurrentAccountOperation(operation)
            guard let current = blockMeal() else { return false }
            do {
                snapshot = try await mealEditSnapshot(current, operation: operation)
            } catch APEXServiceError.staleMeal {
                return false
            }
            meal = current
        }
        do {
            try await saveStructuredMeal(
                WatchMealCompanion.appending(
                    items, to: meal, snapshot: snapshot, operationID: operationID, fallbackTime: fallbackTime
                ),
                operation: operation
            )
            return true
        } catch let error where !(error is CancellationError) && SyncFailurePolicy.classify(error) == .permanent {
            return false
        }
    }

    private func beginHydrationMutation(_ mutation: HydrationCompanionMutation) -> Bool {
        let key = hydrationMutationProcessedKey(ownerID: mutation.ownerID)
        let processed = defaults.stringArray(forKey: key) ?? []
        let mutationID = mutation.id.uuidString.lowercased()
        guard !processed.contains(mutationID), !hydrationMutationsInFlight.contains(mutation.id) else {
            return false
        }
        hydrationMutationsInFlight.insert(mutation.id)
        return true
    }

    private func finishHydrationMutation(
        _ mutation: HydrationCompanionMutation,
        markProcessed: Bool
    ) {
        hydrationMutationsInFlight.remove(mutation.id)
        guard markProcessed else { return }
        let key = hydrationMutationProcessedKey(ownerID: mutation.ownerID)
        var processed = defaults.stringArray(forKey: key) ?? []
        let mutationID = mutation.id.uuidString.lowercased()
        if !processed.contains(mutationID) {
            processed.append(mutationID)
            defaults.set(Array(processed.suffix(512)), forKey: key)
        }
        removeHydrationMutationRetry(mutation)
    }

    private func hydrationMutationProcessedKey(ownerID: UUID) -> String {
        "apex.watch.hydration.processed.\(ownerID.uuidString.lowercased())"
    }

    private func hydrationMutationWasProcessed(_ mutation: HydrationCompanionMutation) -> Bool {
        let values = defaults.stringArray(
            forKey: hydrationMutationProcessedKey(ownerID: mutation.ownerID)
        ) ?? []
        return values.contains(mutation.id.uuidString.lowercased())
    }

    private func hydrationMutationRetryKey(ownerID: UUID) -> String {
        "apex.watch.hydration.pending-retry.\(ownerID.uuidString.lowercased())"
    }

    private func pendingHydrationMutationRetries(
        ownerID: UUID
    ) -> [PendingHydrationMutationRetry] {
        guard let encoded = defaults.data(forKey: hydrationMutationRetryKey(ownerID: ownerID)),
              let values = try? JSONDecoder().decode(
                  [PendingHydrationMutationRetry].self,
                  from: encoded
              ) else { return [] }
        return values
    }

    private func saveHydrationMutationRetries(
        _ values: [PendingHydrationMutationRetry],
        ownerID: UUID
    ) {
        let key = hydrationMutationRetryKey(ownerID: ownerID)
        guard !values.isEmpty else {
            defaults.removeObject(forKey: key)
            return
        }
        guard let encoded = try? JSONEncoder().encode(Array(values.suffix(64))) else { return }
        defaults.set(encoded, forKey: key)
    }

    private func enqueueHydrationMutationRetry(_ mutation: HydrationCompanionMutation) {
        guard !hydrationMutationWasProcessed(mutation) else { return }
        var values = pendingHydrationMutationRetries(ownerID: mutation.ownerID)
        guard !values.contains(where: { $0.mutation.id == mutation.id }) else { return }
        values.append(PendingHydrationMutationRetry(mutation: mutation))
        saveHydrationMutationRetries(values, ownerID: mutation.ownerID)
    }

    private func removeHydrationMutationRetry(_ mutation: HydrationCompanionMutation) {
        var values = pendingHydrationMutationRetries(ownerID: mutation.ownerID)
        values.removeAll { $0.mutation.id == mutation.id }
        saveHydrationMutationRetries(values, ownerID: mutation.ownerID)
    }

    private func acknowledgedHydrationDeleteIDs(ownerID: UUID) -> [UUID] {
        (defaults.stringArray(forKey: hydrationDeleteAcknowledgementKey(ownerID: ownerID)) ?? [])
            .compactMap(UUID.init(uuidString:))
    }

    private func recordHydrationDeleteAcknowledgement(eventID: UUID, ownerID: UUID) {
        let key = hydrationDeleteAcknowledgementKey(ownerID: ownerID)
        var acknowledged = defaults.stringArray(forKey: key) ?? []
        let value = eventID.uuidString.lowercased()
        guard !acknowledged.contains(value) else { return }
        acknowledged.append(value)
        defaults.set(Array(acknowledged.suffix(512)), forKey: key)
    }

    private func hydrationDeleteAcknowledgementKey(ownerID: UUID) -> String {
        "apex.watch.hydration.acknowledged-deletes.\(ownerID.uuidString.lowercased())"
    }

    private func hydrationTombstoneRevision(eventID: UUID, ownerID: UUID) -> String? {
        defaults.string(forKey: hydrationTombstoneKey(eventID: eventID, ownerID: ownerID))
    }

    private func recordHydrationTombstone(eventID: UUID, ownerID: UUID, revision: String) {
        let key = hydrationTombstoneKey(eventID: eventID, ownerID: ownerID)
        if let current = defaults.string(forKey: key), revision <= current { return }
        defaults.set(revision, forKey: key)
    }

    private func hydrationTombstoneKey(eventID: UUID, ownerID: UUID) -> String {
        "apex.watch.hydration.tombstone.\(ownerID.uuidString.lowercased()).\(eventID.uuidString.lowercased())"
    }

    private func handleHydrationMutation(_ mutation: HydrationCompanionMutation) async {
        // Kept until this account has access and its own day is loaded: a drink added to an empty day replaces its total.
        guard let operation = accountOperationLease(),
              mutation.ownerID == operation.ownerID,
              accountAccessAllowsPrivateWork(for: operation.ownerID),
              profile?.userID == operation.ownerID else {
            enqueueHydrationMutationRetry(mutation)
            return
        }
        guard mutation.belongs(to: operation.ownerID) else {
            if beginHydrationMutation(mutation) {
                finishHydrationMutation(mutation, markProcessed: true)
            }
            return
        }
        await handleHydrationMutation(mutation, operation: operation)
    }

    private func handleHydrationMutation(
        _ mutation: HydrationCompanionMutation,
        operation: AccountOperationLease
    ) async {
        guard !Task.isCancelled,
              accountAccessAllowsPrivateWork(for: operation.ownerID),
              mutation.belongs(to: operation.ownerID),
              accountOperationIsCurrent(operation) else {
            enqueueHydrationMutationRetry(mutation)
            return
        }
        guard beginHydrationMutation(mutation) else { return }
        var markProcessed = false
        var retryIfInterrupted = true
        defer {
            finishHydrationMutation(mutation, markProcessed: markProcessed)
            if retryIfInterrupted { enqueueHydrationMutationRetry(mutation) }
        }
        let ownerID = operation.ownerID
        switch mutation.action {
        case .upsertEvent:
            guard var event = mutation.event,
                  HydrationMutationOrdering.accepts(
                      event: event,
                      afterTombstoneRevision: hydrationTombstoneRevision(
                          eventID: event.healthKitSampleID ?? event.id,
                          ownerID: ownerID
                      )
                  ) else {
                markProcessed = true
                retryIfInterrupted = false
                return
            }
            // Older Watch builds (466 and earlier) send device-local dates without account-day support.
            // Re-file Watch drinks onto the account clock so both connectivity and Health agree on the day.
            if event.source == .watch,
               let occurredAt = ExternalWorkoutImport.parseTimestamp(event.occurredAt) {
                let accountDay = data.companionDayClock(supportsAccountDay: true).day(at: occurredAt)
                if event.localDate != accountDay {
                    event = HydrationEvent(
                        id: event.id,
                        userID: event.userID,
                        clientIdempotencyKey: event.clientIdempotencyKey,
                        localDate: accountDay,
                        occurredAt: event.occurredAt,
                        amountML: event.amountML,
                        kind: event.kind,
                        paletteToken: event.paletteToken,
                        iconToken: event.iconToken,
                        source: event.source,
                        healthKitSampleID: event.healthKitSampleID,
                        createdAt: event.createdAt,
                        updatedAt: event.updatedAt
                    )
                }
            }
            let existing = (data.hydrationEvents ?? []).first {
                $0.userID == ownerID && $0.clientIdempotencyKey == event.clientIdempotencyKey
            }
            if existing != event {
                upsertHydrationEventLocally(event)
                await persistUpsert(
                    event,
                    table: "hydration_events",
                    onConflict: "user_id,client_idempotency_key",
                    ownerID: ownerID,
                    expectedAccountToken: operation.generation,
                    surfacePermanentFailure: false
                )
                guard !Task.isCancelled, accountOperationIsCurrent(operation) else { return }
            }
            let affectedDays = Set([event.localDate, existing?.localDate ?? event.localDate])
            for day in affectedDays.sorted() {
                guard let date = ISO8601DateFormatter.apexDateOnly.date(from: day) else { continue }
                do {
                    try await mirrorHydrationAggregate(
                        ownerID: ownerID,
                        on: date,
                        movedAwayML: day == event.localDate ? 0 : (existing?.amountML ?? 0),
                        surfacePermanentFailure: false,
                        operation: operation
                    )
                } catch {
                    return
                }
                guard !Task.isCancelled, accountOperationIsCurrent(operation) else { return }
            }
        case .deleteEvent:
            guard let eventID = mutation.eventID else {
                markProcessed = true
                retryIfInterrupted = false
                return
            }
            recordHydrationTombstone(eventID: eventID, ownerID: ownerID, revision: mutation.createdAt)
            if let event = (data.hydrationEvents ?? []).first(where: {
                $0.userID == ownerID && ($0.id == eventID || $0.healthKitSampleID == eventID)
            }), !HydrationMutationOrdering.accepts(
                event: event,
                afterTombstoneRevision: mutation.createdAt
            ) {
                await removeHydrationEvent(event, surfacePermanentFailure: false, operation: operation)
                guard !Task.isCancelled, accountOperationIsCurrent(operation) else { return }
            }
            guard !Task.isCancelled, accountOperationIsCurrent(operation) else { return }
            recordHydrationDeleteAcknowledgement(eventID: eventID, ownerID: ownerID)
        case .updatePreferences:
            // A Watch app of build 485 sends its whole page and does not say what was changed on it.
            guard let preferences = mutation.preferences,
                  mutation.startedFrom != nil || HydrationMutationOrdering.acceptsPreference(
                      incomingRevision: mutation.createdAt,
                      currentRevision: data.hydrationPreferences?.updatedAt
                  ) else {
                markProcessed = true
                retryIfInterrupted = false
                return
            }
            do {
                try await saveHydrationPreferences(
                    preferences, startedFrom: mutation.startedFrom, at: mutation.createdAt, operation: operation
                )
            } catch {
                return
            }
            guard !Task.isCancelled, accountOperationIsCurrent(operation) else { return }
        }
        guard !Task.isCancelled, accountOperationIsCurrent(operation) else { return }
        publishHydrationState()
        markProcessed = true
        retryIfInterrupted = false
    }

    func applyHealthSnapshot(
        _ snapshot: HealthSnapshot,
        operation: AccountOperationLease
    ) async {
        guard accountAccessAllowsPrivateWork(for: operation.ownerID),
              healthImportIsEnabled(operation: operation),
              profile?.userID == operation.ownerID else { return }
        let ownerID = operation.ownerID
        if let resolvedDate = ISO8601DateFormatter.apexDateOnly.date(from: snapshot.date) {
            await mirrorFoodWaterToHealth(on: resolvedDate, operation: operation)
            guard accountOperationIsCurrent(operation) else { return }
        }
        for metric in snapshot.metricRows(ownerID: ownerID, existing: data.healthMetrics) {
            data.healthMetrics.removeAll { $0.id == metric.id && $0.userID == ownerID }
            data.healthMetrics.append(metric)
            await persistUpsert(
                metric,
                table: "health_metrics",
                onConflict: "user_id,date",
                ownerID: ownerID,
                expectedAccountToken: operation.generation,
                surfacePermanentFailure: false
            )
            guard accountOperationIsCurrent(operation) else { return }
        }

        await reconcileHealthHydration(snapshot, operation: operation)
        guard accountOperationIsCurrent(operation) else { return }
        if let anchorData = snapshot.hydrationDeletionAnchorData {
            HealthKitManager.shared.commitDietaryWaterAnchor(anchorData, ownerID: ownerID)
        }

        if snapshot.steps != nil || snapshot.activeEnergyKcal != nil || snapshot.exerciseMinutes != nil {
            let history = WearableActivityRecord.history(
                from: data.settings?.addons["watch_activity_history"]
            )
            if let wearable = WearableActivityRecord.mergingHealthImport(
                date: snapshot.date,
                existing: history.last { $0.date == snapshot.date },
                steps: snapshot.steps,
                activeEnergyKcal: snapshot.activeEnergyKcal,
                exerciseMinutes: snapshot.exerciseMinutes,
                updatedAt: Date().ISO8601Format()
            ) {
                await saveWearableActivity(wearable, importedFromHealth: true, operation: operation)
                guard accountOperationIsCurrent(operation) else { return }
            }
        }

        if snapshot.sleepDurationHours != nil || snapshot.heartRateVariabilityMS != nil {
            guard accountOperationIsCurrent(operation),
                  let before = data.settings,
                  before.userID == ownerID else { return }
            var settings = before
            let updatedAt = Date().ISO8601Format()
            let read: ServerSettingsGate.HealthRead = { addons in
                addons = RecoveryAssessment.addons(
                    addons, storingHealthRead: snapshot.date, sleepHours: snapshot.sleepDurationHours,
                    heartRateVariabilityMS: snapshot.heartRateVariabilityMS,
                    restingHeartRate: snapshot.restingHeartRate, updatedAt: updatedAt
                )
            }
            read(&settings.addons)
            data.settings = settings
            // The screen already shows the read. Sending it waits for the server's copy.
            if serverSettings.sends(read, for: ownerID) {
                await persistUpsert(
                    settings,
                    from: before,
                    table: "settings",
                    onConflict: "user_id",
                    ownerID: ownerID,
                    expectedAccountToken: operation.generation,
                    surfacePermanentFailure: false
                )
                guard accountOperationIsCurrent(operation) else { return }
            }
        }

        await importHealthWorkoutChanges(operation: operation)
    }

    /// Stores a day's wearable record. It never changes the chosen activity level: Apple Health
    /// suggests one, and a hand-picked level stays until the person changes it.
    func saveWearableActivity(
        _ record: WearableActivityRecord,
        importedFromHealth: Bool = false,
        operation: AccountOperationLease
    ) async {
        guard accountOperationIsCurrent(operation),
              let before = data.settings,
              before.userID == operation.ownerID,
              profile?.userID == operation.ownerID else { return }
        var settings = before
        let read: ServerSettingsGate.HealthRead = { addons in
            // The other days stay as they are stored: the website keeps more about a day than this phone reads.
            func date(_ day: JSONValue) -> String { day.objectValue?["date"]?.stringValue ?? "" }
            let others = (addons["watch_activity_history"]?.arrayValue ?? []).filter { date($0) != record.date }
            addons["watch_activity_history"] = .array((others + [record.jsonValue]).sorted { date($0) < date($1) }.suffix(730))
        }
        read(&settings.addons)
        data.settings = settings
        // A record the person typed is sent like any other save. An import waits for the server's copy.
        if !importedFromHealth || serverSettings.sends(read, for: operation.ownerID) {
            await persistUpsert(
                settings,
                from: before,
                table: "settings",
                onConflict: "user_id",
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation,
                surfacePermanentFailure: !importedFromHealth
            )
            guard accountOperationIsCurrent(operation) else { return }
        }
        if record.date == data.accountDay() { publishHydrationState() }
    }

    /// The person's own choice to take the level a day's activity suggests.
    func useSuggestedActivityLevel(on day: String, operation: AccountOperationLease) async {
        guard accountOperationIsCurrent(operation),
              let profile,
              profile.userID == operation.ownerID,
              WearableActivityEngine.shouldAutomaticallyApplyMode(
                profile: profile,
                requested: true,
                hasActivityLogs: data.activityLogs.contains {
                    $0.userID == operation.ownerID && $0.date == day
                }
              ) else { return }
        let suggested = NutritionRecordedActivity.resolve(
            profile: data.weighedProfile(),
            settings: data.settings,
            logs: data.activityLogs,
            date: day
        ).level
        try? await setActivityLevel(suggested, operation: operation)
    }

    func addActivity(
        type: ActivityType,
        date: Date,
        quantity: Double = 1,
        durationMinutes: Int? = nil,
        distanceKM: Double? = nil,
        watchKcal: Double? = nil,
        source: String = "manual",
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, profile.userID == operation.ownerID else { throw CancellationError() }
        let now = Date().ISO8601Format()
        let log = ActivityLog(
            id: UUID(),
            userID: operation.ownerID,
            date: date.apexDateKey,
            typeID: type.id,
            quantity: quantity,
            durationMinutes: durationMinutes,
            distanceKM: distanceKM,
            watchKcal: watchKcal,
            computedKcal: EnergyEngine.blockCalories(
                type: type,
                quantity: quantity,
                durationMinutes: durationMinutes,
                distanceKM: distanceKM,
                watchKcal: watchKcal,
                weightKG: data.weighedProfile()?.weightKG ?? profile.weightKG
            ),
            source: source,
            reconciled: false,
            createdAt: now,
            updatedAt: now
        )
        data.activityLogs.append(log)
        await persistUpsert(
            log,
            table: "activity_logs",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func prefillEventActivitiesIfNeeded(
        for date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, profile.userID == operation.ownerID else { throw CancellationError() }
        let day = date.apexDateKey
        let event = data.events.first {
            $0.userID == operation.ownerID
                && $0.type == "filming_championship"
                && $0.startDate <= day
                && $0.endDate >= day
        }
        guard let event else { return }
        guard data.activityLogs.contains(where: { $0.date == day }) == false else { return }

        let marker = "apex.event-prefill.\(operation.ownerID.uuidString).\(event.id.uuidString).\(day)"
        guard defaults.bool(forKey: marker) == false else { return }
        try requireCurrentAccountOperation(operation)
        defaults.set(true, forKey: marker)

        if let filming = data.activityTypes.first(where: { $0.id == "gimbal-filming" }) {
            try await addActivity(
                type: filming,
                date: date,
                durationMinutes: 8 * 60,
                source: "event_prefill",
                operation: operation
            )
            try requireCurrentAccountOperation(operation)
        }
        if let travel = data.activityTypes.first(where: { $0.id == "travel-day" }) {
            try await addActivity(
                type: travel,
                date: date,
                durationMinutes: 2 * 60,
                source: "event_prefill",
                operation: operation
            )
            try requireCurrentAccountOperation(operation)
        }
    }

    func removeActivity(
        _ log: ActivityLog,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard log.userID == operation.ownerID else { throw CancellationError() }
        data.activityLogs.removeAll { $0.id == log.id && $0.userID == operation.ownerID }
        await persistDelete(
            table: "activity_logs",
            id: log.id,
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func clearActivities(
        on date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let logs = data.activityLogs.filter {
            $0.userID == operation.ownerID && $0.date == date.apexDateKey
        }
        for log in logs {
            try await removeActivity(log, operation: operation)
            try requireCurrentAccountOperation(operation)
        }
    }

    func repeatYesterday(
        onto date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: date) else { return }
        let previous = data.activityLogs.filter {
            $0.userID == operation.ownerID && $0.date == yesterday.apexDateKey
        }
        for log in previous {
            try requireCurrentAccountOperation(operation)
            guard let type = data.activityTypes.first(where: { $0.id == log.typeID }) else { continue }
            try await addActivity(
                type: type,
                date: date,
                quantity: log.quantity,
                durationMinutes: log.durationMinutes,
                distanceKM: log.distanceKM,
                watchKcal: log.watchKcal,
                source: "manual",
                operation: operation
            )
            try requireCurrentAccountOperation(operation)
        }
    }

    func finalizeActivityDay(
        _ date: Date,
        targets: NutritionTargets,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, profile.userID == operation.ownerID else { throw CancellationError() }
        let day = date.apexDateKey
        let activityIDs = data.activityLogs.compactMap { log in
            log.userID == operation.ownerID && log.date == day ? log.id : nil
        }
        for activityID in activityIDs {
            try requireCurrentAccountOperation(operation)
            guard let index = data.activityLogs.firstIndex(where: {
                $0.id == activityID && $0.userID == operation.ownerID
            }) else { continue }
            var reconciled = data.activityLogs[index]
            reconciled.reconciled = true
            reconciled.updatedAt = Date().ISO8601Format()
            data.activityLogs[index] = reconciled
            await persistUpsert(
                reconciled,
                table: "activity_logs",
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }
        let existing = data.dailyLogs.first {
            $0.userID == operation.ownerID && $0.date == day
        }
        let row = DailyLog(
            id: existing?.id ?? UUID(),
            userID: operation.ownerID,
            date: day,
            kcal: existing?.kcal,
            proteinG: existing?.proteinG,
            fatG: existing?.fatG,
            carbsG: existing?.carbsG,
            waterL: existing?.waterL ?? 0,
            estimatedTDEE: targets.tdee,
            computedPAL: targets.pal,
            activityMode: activityIDs.isEmpty ? "quick" : "precise",
            weightKG: existing?.weightKG,
            nutritionSource: existing?.nutritionSource ?? "manual",
            manualKcal: existing?.manualKcal,
            manualProteinG: existing?.manualProteinG,
            manualFatG: existing?.manualFatG,
            manualCarbsG: existing?.manualCarbsG
        )
        await updateDailyLog(
            row, fields: .activity,
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /* A provider almost never publishes water, so it is estimated on the way in.
       Without this a scanned food silently contributes nothing to hydration. */
    func lookupFood(
        barcode: String,
        operation: AccountOperationLease
    ) async throws -> FoodLookupEnvelope {
        try requireCurrentAccountOperation(operation)
        // The server only knows shared products, so the person's own label is looked up here, also without a connection.
        if let own = OwnFood.scanned(barcode, ownerID: operation.ownerID, in: data) {
            return FoodLookupEnvelope(state: "found", source: own.source, food: own, results: [], message: nil)
        }
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            return FoodLookupEnvelope(state: "not_found", source: "sample", food: nil, results: [], message: nil)
        }
        let envelope = try await service.lookupFood(barcode: barcode)
        try requireCurrentAccountOperation(operation)
        let resolved = FoodLookupEnvelope(
            state: envelope.state,
            source: envelope.source,
            food: envelope.food.map(FoodHydration.resolved),
            results: envelope.results?.map(FoodHydration.resolved),
            message: envelope.message
        )
        if let found = resolved.food {
            data.foods.removeAll { $0.id.lowercased() == found.id.lowercased() }
            data.foods.insert(found, at: 0)
            try await saveLocalSnapshot(operation: operation)
        }
        try requireCurrentAccountOperation(operation)
        return resolved
    }

    func searchFoods(
        query: String,
        operation: AccountOperationLease,
        reportOnlineAvailability: ((Bool) -> Void)? = nil
    ) async throws -> [Food] {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        let foods = data.foods
        let preferences = data.foodPreferences
        let local = MealMemory.searchFoods(
            query: query,
            foods: foods,
            preferences: preferences,
            userID: ownerID
        )
        let remote: FoodLookupEnvelope
        do {
            remote = try await foodSearchProvider(query)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try requireCurrentAccountOperation(operation)
            reportOnlineAvailability?(false)
            return FoodNutrientEvidence.overlayBundledNaturalFoodEvidence(local)
        }
        try requireCurrentAccountOperation(operation)
        let providerUnavailable = remote.source == "provider_unavailable"
            || (remote.results?.isEmpty == true && remote.message != nil)
        reportOnlineAvailability?(remote.results != nil && !providerUnavailable)
        let resolved = (remote.results ?? []).map(FoodHydration.resolved)
        let combined = FoodNutrientEvidence.mergeLocalSearchFoods(local, with: resolved)
        return MealMemory.searchFoods(
            query: query,
            foods: combined,
            preferences: preferences,
            userID: ownerID
        )
    }

    func mealEditSnapshot(_ meal: LoggedMeal, operation: AccountOperationLease) async throws -> MealEditSnapshot {
        try requireCurrentAccountOperation(operation)
        guard meal.userID == operation.ownerID else { throw CancellationError() }
        let local = MealEditSnapshot(version: meal.clientIdempotencyKey, entries: data.loggedFoodEntries
            .filter { $0.userID == operation.ownerID && $0.mealID == meal.id }
            .sorted { ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString) })
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() { return local }
        // The server does not have a meal that is still on its way, so the phone's copy counts.
        let unsent = (try? await offlineStore.pendingOperations(for: operation.ownerID)) ?? []
        try requireCurrentAccountOperation(operation)
        if !local.entries.isEmpty, unsent.contains(where: { $0.savedMealID == meal.id }) { return local }
        do {
            let snapshot = try await service.loadMealEditSnapshot(meal.id)
            try requireCurrentAccountOperation(operation)
            guard let snapshot, snapshot.version == meal.clientIdempotencyKey,
                  !snapshot.entries.isEmpty,
                  snapshot.entries.allSatisfy({ $0.userID == operation.ownerID && $0.mealID == meal.id })
            else { throw APEXServiceError.staleMeal }
            return snapshot
        } catch {
            try requireCurrentAccountOperation(operation)
            guard !(error is APEXServiceError), !(error is CancellationError),
                  SyncFailurePolicy.classify(error) == .transient,
                  data.hasCompleteMealHistory == true, !local.entries.isEmpty
            else { throw error }
            return local
        }
    }

    /// Saves a complete meal in one atomic Supabase operation. The same RPC is
    /// used by the web client, so edits, ordering and nutrition totals converge
    /// across both clients instead of creating one row per food.
    func saveStructuredMeal(
        _ draft: MealComposerDraft,
        recordFoodUsage: Bool = true,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, profile.userID == operation.ownerID else { throw CancellationError() }
        let ownerID = operation.ownerID
        let originalIDs = Set(draft.expectedEntryIDs ?? [])
        let validItems = draft.items.map { original in
            guard originalIDs.contains(original.id) else { return original }
            var item = original
            item.id = APEXStableID.scopedUUID(namespace: "meal-edit-entry", date: "\(draft.saveOperationID)/\(original.id)", userID: ownerID)
            return item
        }
        let totals = draft.totals
        guard !validItems.isEmpty, validItems.allSatisfy({ $0.isLoggablePortion }),
              [totals.kcal, totals.proteinG, totals.carbsG, totals.fatG].allSatisfy(FoodQuantity.isRepresentableTotal)
        else { throw APEXServiceError.incompleteFood }
        if draft.replaceMealID != nil && (draft.expectedMealVersion == nil || draft.expectedEntryIDs == nil) {
            throw APEXServiceError.staleMeal
        }

        let key = draft.clientIdempotencyKey
        let loggedAs = MealLogKind.normalized(draft.loggedAs)
        let request = StructuredMealRequest(
            id: draft.id,
            localDate: draft.localDate,
            mealSlot: MealBlocks.storageSlot(draft.mealSlot),
            displayName: draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? draft.mealSlot.capitalized
                : draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            sourcePresetID: draft.sourcePresetID,
            sourcePlannedMealID: draft.sourcePlannedMealID,
            loggedAt: draft.finishedAt.ISO8601Format(),
            clientIdempotencyKey: key,
            loggedAs: loggedAs,
            replaceMealID: draft.replaceMealID,
            expectedMealVersion: draft.expectedMealVersion, expectedEntryIDs: draft.expectedEntryIDs
        )
        let entryRequests = validItems.enumerated().map { index, item in
            StructuredFoodEntryRequest(
                id: item.id,
                foodID: item.foodID,
                sortOrder: index,
                snapshotName: item.name,
                snapshotBrand: item.brand,
                snapshotPreparationState: item.preparationState,
                snapshotNutritionBasis: item.nutritionBasis,
                snapshotKcal100: item.kcal100,
                snapshotProtein100: item.protein100,
                snapshotCarbs100: item.carbs100,
                snapshotFat100: item.fat100,
                snapshotFibre100: item.fibre100,
                snapshotSugar100: item.sugar100,
                snapshotSaturatedFat100: item.saturatedFat100,
                snapshotSalt100: item.salt100,
                snapshotWaterML100: item.waterML100,
                snapshotWaterBasis: item.waterBasis ?? "unknown",
                snapshotWaterSourceID: item.waterSourceID,
                snapshotNutrientEvidence: item.nutrientEvidence,
                quantity: item.quantity,
                unit: item.unit,
                equivalentAmount: item.equivalentAmount
            )
        }
        let localMeal = LoggedMeal(
            id: draft.id,
            userID: ownerID,
            localDate: draft.localDate,
            mealSlot: request.mealSlot,
            displayName: request.displayName,
            sourcePresetID: draft.sourcePresetID,
            sourcePlannedMealID: draft.sourcePlannedMealID,
            loggedAt: request.loggedAt,
            clientIdempotencyKey: key,
            loggedAs: loggedAs,
            totalKcal: totals.kcal.rounded(),
            totalProteinG: totals.proteinG,
            totalCarbsG: totals.carbsG,
            totalFatG: totals.fatG
        )
        let localEntries = validItems.enumerated().map { index, item in
            let nutrients = item.nutrients
            return LoggedFoodEntry(
                id: item.id,
                mealID: draft.id,
                userID: ownerID,
                foodID: item.foodID,
                sortOrder: index,
                snapshotName: item.name,
                snapshotBrand: item.brand,
                snapshotPreparationState: item.preparationState,
                snapshotNutritionBasis: item.nutritionBasis,
                snapshotKcal100: item.kcal100,
                snapshotProtein100: item.protein100,
                snapshotCarbs100: item.carbs100,
                snapshotFat100: item.fat100,
                quantity: item.quantity,
                unit: item.unit,
                equivalentAmount: item.equivalentAmount,
                kcal: nutrients.kcal.rounded(),
                proteinG: nutrients.proteinG,
                carbsG: nutrients.carbsG,
                fatG: nutrients.fatG,
                snapshotFibre100: item.fibre100,
                snapshotSugar100: item.sugar100,
                snapshotSaturatedFat100: item.saturatedFat100,
                snapshotSalt100: item.salt100,
                fibreG: item.fibre100.map { $0 * item.equivalentAmount / 100 },
                sugarG: item.sugar100.map { $0 * item.equivalentAmount / 100 },
                saturatedFatG: item.saturatedFat100.map { $0 * item.equivalentAmount / 100 },
                saltG: item.salt100.map { $0 * item.equivalentAmount / 100 },
                snapshotWaterML100: item.waterML100,
                snapshotWaterBasis: item.waterBasis ?? "unknown",
                snapshotWaterSourceID: item.waterSourceID,
                waterML: item.waterML100.map { $0 * item.equivalentAmount / 100 },
                snapshotNutrientEvidence: item.nutrientEvidence
            )
        }
        let preferenceUpdates = recordFoodUsage
            ? MealMemory.usagePreferenceUpdates(
                current: data.foodPreferences,
                items: validItems,
                userID: ownerID,
                usedAt: request.loggedAt
            )
            : []

        let previousData = data
        func rollbackEditedMeal() async throws {
            try requireCurrentAccountOperation(operation)
            // A failed write may return after an unrelated workout, drink or a
            // newer edit was recorded. Undo only this optimistic meal version.
            guard data.loggedMeals.contains(where: { $0.id == draft.id && $0.clientIdempotencyKey == key }) else { return }
            let mealIDs = Set([draft.id, draft.replaceMealID].compactMap { $0 })
            data.loggedMeals.removeAll { mealIDs.contains($0.id) && $0.userID == ownerID }
            data.loggedMeals.append(contentsOf: previousData.loggedMeals.filter { mealIDs.contains($0.id) && $0.userID == ownerID })
            data.loggedFoodEntries.removeAll { mealIDs.contains($0.mealID) && $0.userID == ownerID }
            data.loggedFoodEntries.append(contentsOf: previousData.loggedFoodEntries.filter { mealIDs.contains($0.mealID) && $0.userID == ownerID })
            for preference in preferenceUpdates where data.foodPreferences.contains(preference) {
                data.foodPreferences.removeAll { $0.id == preference.id && $0.userID == ownerID }
                if let original = previousData.foodPreferences.first(where: { $0.foodID == preference.foodID && $0.userID == ownerID }) {
                    data.foodPreferences.append(original)
                }
            }
            try await recalculateLocalStructuredDay(draft.localDate, operation: operation)
            try await saveLocalSnapshot(operation: operation)
        }
        let payload = StructuredMealRPCPayload(pMeal: request, pEntries: entryRequests)
        let offlineOperation = try OfflineOperation.rpc("log_structured_meal", params: payload)

        let localOnly = isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture()
        if !localOnly {
            try await stageWrite(offlineOperation, for: ownerID)
            try requireCurrentAccountOperation(operation)
        }
        if let replaced = draft.replaceMealID {
            data.loggedMeals.removeAll { $0.id == replaced }
            data.loggedFoodEntries.removeAll { $0.mealID == replaced }
        }
        data.loggedMeals.removeAll { $0.id == draft.id }
        data.loggedMeals.insert(localMeal, at: 0)
        data.loggedFoodEntries.removeAll { $0.mealID == draft.id }
        data.loggedFoodEntries.insert(contentsOf: localEntries, at: 0)
        let updatedFoodIDs = Set(preferenceUpdates.map(\.foodID))
        data.foodPreferences.removeAll {
            $0.userID == operation.ownerID && updatedFoodIDs.contains($0.foodID)
        }
        data.foodPreferences.append(contentsOf: preferenceUpdates)
        // Nothing about an own meal is new to this phone, except a food from the wider search or the cookbook. So no read follows.
        var foods = data.foods
        for item in validItems where item.foodID != nil && !foods.contains(where: { UUID(uuidString: $0.id) == item.foodID }) {
            if let food = item.resolvedFood(in: []) { foods.append(FoodHydration.resolved(food)) }
        }
        if foods.count > data.foods.count { data.foods = foods }
        try await recalculateLocalStructuredDay(draft.localDate, operation: operation)
        try await saveLocalSnapshot(operation: operation)

        try refreshNudges(operation: operation)
        try requireCurrentAccountOperation(operation)
        if localOnly { lastSyncAt = .now; return }

        let pendingCount = try? await offlineStore.pendingOperations(for: ownerID).count
        try requireCurrentAccountOperation(operation)
        pendingSyncCount = pendingCount ?? pendingSyncCount + 1
        await flushPendingChanges(for: ownerID, waitForActiveDrain: draft.replaceMealID != nil, afterSave: true)
        try requireCurrentAccountOperation(operation)
        if let rejection = try? await offlineStore.failedOperations(for: ownerID).first(where: { $0.id == offlineOperation.id }) {
            try requireCurrentAccountOperation(operation)
            try await rollbackEditedMeal()
            throw rejection
        }
        // After the answer about the meal: a change waits only for itself, and a refused one counts no use of its foods.
        let usage = try preferenceUpdates.map {
            try OfflineOperation.upsert($0, table: "food_preferences", onConflict: "user_id,food_id")
        }
        if let first = usage.first {
            try? await stageWrite(first, for: ownerID, dependents: Array(usage.dropFirst()))
            try requireCurrentAccountOperation(operation)
            // No read follows that would send it, and the screen does not wait for it.
            Task { await flushPendingChanges(for: ownerID) }
        }
    }

    /// Logs a usual meal in one step. The saved meal comes back so the person can undo it.
    @discardableResult
    func logUsualMeal(
        _ suggestion: UsualMeal.Suggestion,
        on day: String,
        now: Date = .now,
        operation: AccountOperationLease
    ) async throws -> LoggedMeal? {
        let draft = UsualMeal.draft(suggestion, on: day, now: now, data: data)
        try await saveStructuredMeal(draft, operation: operation)
        await takeBox(suggestion.planned?.box, on: day, as: suggestion.blockKind)
        return data.loggedMeals.first { $0.id == draft.id }
    }

    /// Copies the selected structured meals and legacy planned-meal checks to
    /// another date. The web client follows the same replacement rule: a
    /// copied planned meal replaces that planned meal on the destination day,
    /// while genuinely custom meals remain separate entries.
    func copyNutritionDay(
        from sourceDate: Date,
        to destinationDate: Date,
        mealIDs: Set<UUID>? = nil,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, operation.ownerID == profile.userID else { throw CancellationError() }
        let sourceKey = sourceDate.apexDateKey
        let destinationKey = destinationDate.apexDateKey
        guard sourceKey != destinationKey else { return }

        let sourceMeals = data.loggedMeals
            .filter {
                $0.userID == operation.ownerID
                    && $0.localDate == sourceKey
                    && (mealIDs == nil || mealIDs?.contains($0.id) == true)
            }
            .sorted { $0.loggedAt < $1.loggedAt }
        var destinationMeals = data.loggedMeals.filter {
            $0.userID == operation.ownerID && $0.localDate == destinationKey
        }

        for sourceMeal in sourceMeals {
            try requireCurrentAccountOperation(operation)
            let sourceEntries = try await mealEditSnapshot(sourceMeal, operation: operation).entries
            guard sourceEntries.isEmpty == false else { continue }

            let newMealID = UUID()
            let replacement = sourceMeal.sourcePlannedMealID.flatMap { plannedID in
                destinationMeals.first { $0.sourcePlannedMealID == plannedID }
            }
            let items = sourceEntries.map { entry -> MealComposerItem in
                var item = MealComposerItem(entry: entry)
                item.id = UUID()
                return item
            }
            var draft = MealComposerDraft(
                id: newMealID,
                localDate: destinationKey,
                mealSlot: MealBlocks.kind(for: sourceMeal),
                displayName: sourceMeal.displayName,
                finishedAt: copiedClock(from: sourceMeal.loggedAt, onto: destinationDate),
                sourcePresetID: sourceMeal.sourcePresetID,
                sourcePlannedMealID: sourceMeal.sourcePlannedMealID,
                replaceMealID: replacement?.id,
                loggedAs: sourceMeal.loggedAs,
                items: items
            )
            if let replacement {
                let snapshot = try await mealEditSnapshot(replacement, operation: operation)
                draft.expectedMealVersion = snapshot.version
                draft.expectedEntryIDs = snapshot.entries.map(\.id)
            }
            try await saveStructuredMeal(draft, operation: operation)
            try requireCurrentAccountOperation(operation)
            destinationMeals = data.loggedMeals.filter {
                $0.userID == operation.ownerID && $0.localDate == destinationKey
            }
        }

        let structuredSourcePlannedIDs = Set(sourceMeals.compactMap(\.sourcePlannedMealID))
        let sourceChecks = data.mealLogs.filter { check in
            guard check.userID == operation.ownerID, check.date == sourceKey else { return false }
            if let mealIDs {
                // A structured planned check follows the selected structured
                // meal. Legacy checks without a structured meal are offered
                // only by a full-day paste.
                return structuredSourcePlannedIDs.contains(check.mealID)
                    && sourceMeals.contains { $0.sourcePlannedMealID == check.mealID && mealIDs.contains($0.id) }
            }
            return true
        }
        var destinationChecks = Set(data.mealLogs.filter {
            $0.userID == operation.ownerID && $0.date == destinationKey
        }.map(\.mealID))
        for sourceCheck in sourceChecks where destinationChecks.contains(sourceCheck.mealID) == false {
            try requireCurrentAccountOperation(operation)
            let row = MealLog(
                id: UUID(),
                userID: operation.ownerID,
                date: destinationKey,
                mealID: sourceCheck.mealID,
                checkedAt: Date().ISO8601Format()
            )
            data.mealLogs.append(row)
            await persistUpsert(
                row,
                table: "meal_logs",
                onConflict: "user_id,date,meal_id",
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
            destinationChecks.insert(sourceCheck.mealID)
        }

        try await saveLocalSnapshot(operation: operation)
        try requireCurrentAccountOperation(operation)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// Calendar Clear intentionally removes only meals and snacks. Hydration,
    /// workouts, supplements and activity evidence remain untouched.
    func clearNutritionDay(
        _ date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let key = date.apexDateKey
        let structured = data.loggedMeals.filter {
            $0.userID == operation.ownerID && $0.localDate == key
        }
        let legacyChecks = data.mealLogs.filter {
            $0.userID == operation.ownerID && $0.date == key
        }
        for meal in structured {
            try await deleteLoggedMeal(meal, operation: operation)
            try requireCurrentAccountOperation(operation)
        }
        for check in legacyChecks {
            try requireCurrentAccountOperation(operation)
            data.mealLogs.removeAll {
                $0.id == check.id && $0.userID == operation.ownerID
            }
            await persistDelete(
                table: "meal_logs",
                id: check.id,
                links: ["meal_id": check.mealID],
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }
        try await recalculateLocalStructuredDay(key, operation: operation)
        try await saveLocalSnapshot(operation: operation)
        try requireCurrentAccountOperation(operation)
    }

    /// Moves an actual meal on the metabolic Dayline. The nutrition values do
    /// not change, only the recorded finish time used by timing intelligence.
    func updateLoggedMealFinishedAt(
        _ mealID: UUID,
        to date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let index = data.loggedMeals.firstIndex(where: {
                  $0.id == mealID && $0.userID == operation.ownerID
              }) else { return }
        let meal = data.loggedMeals[index]
        let snapshot = try await mealEditSnapshot(meal, operation: operation)
        let draft = MealComposerDraft(
            id: meal.id,
            localDate: meal.localDate,
            mealSlot: MealBlocks.kind(for: meal),
            displayName: meal.displayName,
            finishedAt: date,
            sourcePresetID: meal.sourcePresetID,
            sourcePlannedMealID: meal.sourcePlannedMealID,
            replaceMealID: meal.id,
            loggedAs: MealLogKind.normalized(meal.loggedAs),
            items: snapshot.entries.map(MealComposerItem.init(entry:)),
            expectedMealVersion: snapshot.version, expectedEntryIDs: snapshot.entries.map(\.id)
        )

        try await saveStructuredMeal(
            MealFinishedAtReplacement.retime(draft, to: date),
            recordFoodUsage: false,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Moves a planned meal moment. This is intentionally account-scoped and
    /// persists the same `meals.time` value consumed by the web client.
    func updatePlannedMealTime(
        _ mealID: UUID,
        to time: String,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let index = data.meals.firstIndex(where: {
            $0.id == mealID && $0.userID == operation.ownerID
        }) else { return }
        var meal = data.meals[index]
        meal.time = time
        data.meals[index] = meal
        await persistUpsert(
            meal,
            table: "meals",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Keeps the start a person typed for a saved meal. No minutes: it no longer fits, or the meal is deleted.
    /// A start the app works out is never stored.
    func keepEatingTime(of meal: LoggedMeal, minutes: Int?, operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        guard let settings = data.settings, settings.userID == operation.ownerID, meal.userID == operation.ownerID else { return }
        let times = EatingTime.readEatingTimes(settings.addons[EatingTime.key]), now = Date.now
        let clock = now.formatted(Date.ISO8601FormatStyle(timeZone: data.accountTimeZone)
            .year().month().day().dateTimeSeparator(.standard).time(includingFractionalSeconds: false))
        let next = EatingTime.savingEatingTime(
            times, meal: meal, entries: data.loggedFoodEntries, at: now.ISO8601Format(), since: clock, minutes: minutes
        )
        guard next != times else { return }
        guard serverSettings.allowsSave(for: operation.ownerID) else {
            // This row may be older than the server's. The next load joins the starts onto the server's row and sends that.
            data.settings?.addons[EatingTime.key] = EatingTime.stored(next)
            try await saveLocalSnapshot(operation: operation)
            return
        }
        try await updateSettings({ $0.addons[EatingTime.key] = EatingTime.stored(next) }, operation: operation)
    }

    /// Reschedules one configured meal block, including on a fresh account
    /// where no legacy `meals` row exists yet. The settings object is shared by
    /// web and native, so the moved moment stays identical on both clients.
    func updateMealBlockTime(
        _ blockID: String,
        to time: String,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        try await updateSettings({ settings in
            var root = settings.addons["meal_blocks"]?.objectValue ?? [:]
            let blocks = MealBlocks.normalized(settings.addons["meal_blocks"]).map { block in
                JSONValue.object([
                    "id": .string(block.id),
                    "kind": .string(block.kind),
                    "time": .string(block.id == blockID ? time : block.time),
                    "enabled": .bool(block.enabled),
                ])
            }
            root["blocks"] = .array(blocks)
            if root["custom_blocks"] == nil { root["custom_blocks"] = .array([]) }
            if root["preset_assignments"] == nil { root["preset_assignments"] = .object([:]) }
            settings.addons["meal_blocks"] = .object(root)
        }, operation: operation)
        try requireCurrentAccountOperation(operation)
    }

    /// Moves the factual finish marker for a completed workout. Meal timing
    /// and recovery guidance consume this same account-scoped timestamp on web
    /// and native, so correcting it never creates a second local-only truth.
    func updateWorkoutCompletedAt(
        _ sessionID: UUID,
        to date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let session = data.workoutSessions.first(where: {
            $0.id == sessionID && $0.userID == ownerID && $0.completed
        }) else { return }
        let copies = StrengthProgress.workoutCopies(of: session, in: data.workoutSessions)
        let original = copies.count > 1 ? StrengthProgress.withoutReplays(copies).first?.id : nil
        let workouts = copies.map { row in
            var workout = row
            workout.completedAt = date.ISO8601Format()
            if let original { workout.notes = WorkoutReceipt.retimedNotes(row, original: original) }
            return workout
        }
        func replaceSessions(_ rows: [WorkoutSession]) {
            for row in rows {
                if let index = data.workoutSessions.firstIndex(where: { $0.id == row.id && $0.userID == ownerID }) {
                    data.workoutSessions[index] = row
                }
            }
        }
        // On screen at once: the row was dragged there and must not jump back while the save is written.
        replaceSessions(workouts)
        if !APEXRuntimeEnvironment.usesLocalUITestFixture() {
            do {
                try await offlineStore.saveDashboard(data, for: ownerID)
                try requireCurrentAccountOperation(operation)
                // Queued, not sent directly: an older copy of this workout may still be waiting, and sent
                // after this one it would put the old time back.
                let writes = try workouts.map { try OfflineOperation.upsert($0, table: "workout_sessions", onConflict: nil) }
                try await offlineStore.enqueue(parent: writes[0], dependents: Array(writes.dropFirst()), for: ownerID)
            } catch {
                // Not saved: back to the time that is stored, unless the account changed meanwhile.
                if accountOperationIsCurrent(operation) { replaceSessions(copies) }
                throw error
            }
            try requireCurrentAccountOperation(operation)
            let count = try? await offlineStore.pendingOperations(for: ownerID).count
            try requireCurrentAccountOperation(operation)
            pendingSyncCount = count ?? pendingSyncCount + workouts.count
            startWorkoutSync(operation)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func copiedClock(from isoTimestamp: String, onto destination: Date) -> Date {
        let source = ISO8601DateFormatter().date(from: isoTimestamp) ?? destination
        let calendar = Calendar.current
        let clock = calendar.dateComponents([.hour, .minute, .second], from: source)
        var destinationParts = calendar.dateComponents([.year, .month, .day], from: destination)
        destinationParts.hour = clock.hour
        destinationParts.minute = clock.minute
        destinationParts.second = clock.second
        return calendar.date(from: destinationParts) ?? destination
    }

    @discardableResult
    func saveMealPreset(
        name: String,
        mealSlot: String,
        items: [MealComposerItem],
        subtitle: String = "",
        existing: MealPreset? = nil,
        operation: AccountOperationLease
    ) async throws -> UUID {
        try requireCurrentAccountOperation(operation)
        guard let profile, profile.userID == operation.ownerID else { throw CancellationError() }
        if let existing, existing.userID != operation.ownerID { throw CancellationError() }
        // Leaving a food out is the person's choice, made before this call, never a silent one here.
        guard items.isEmpty == false, items.allSatisfy(\.fitsPreset) else { throw APEXServiceError.incompleteFood }
        let presetID = existing?.id ?? UUID()
        let preset = MealPresetRequest(
            id: presetID,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            mealSlot: mealSlot,
            sourcePlannedMealID: existing?.sourcePlannedMealID,
            archived: false
        )
        let itemRequests = items.enumerated().compactMap { index, item -> MealPresetItemRequest? in
            guard let foodID = item.foodID else { return nil }
            return MealPresetItemRequest(
                id: UUID(), foodID: foodID, sortOrder: index,
                quantity: item.quantity, unit: item.unit,
                optional: item.optional, locked: item.locked,
                adjustable: item.adjustable,
                minimumAmount: item.minimumAmount,
                maximumAmount: item.maximumAmount,
                stepAmount: item.stepAmount,
                adjustmentRole: item.adjustmentRole
            )
        }
        let expectedVersion = existing?.version ?? 0
        let localPreset = MealPreset(
            id: presetID, userID: operation.ownerID,
            name: preset.name, mealSlot: mealSlot,
            sourcePlannedMealID: existing?.sourcePlannedMealID,
            archived: false, version: expectedVersion + 1
        )
        let localItems = itemRequests.map { value in
            MealPresetItem(
                id: value.id, presetID: presetID, userID: operation.ownerID,
                foodID: value.foodID, sortOrder: value.sortOrder,
                quantity: value.quantity, unit: value.unit,
                optional: value.optional, locked: value.locked,
                adjustable: value.adjustable,
                minimumAmount: value.minimumAmount,
                maximumAmount: value.maximumAmount,
                stepAmount: value.stepAmount,
                adjustmentRole: value.adjustmentRole
            )
        }
        try requireCurrentAccountOperation(operation)
        data.mealPresets.removeAll { $0.id == presetID && $0.userID == operation.ownerID }
        data.mealPresets.append(localPreset)
        data.mealPresetItems.removeAll {
            $0.presetID == presetID && $0.userID == operation.ownerID
        }
        data.mealPresetItems.append(contentsOf: localItems)
        if subtitle.isEmpty == false {
            guard let before = data.settings?.rebound(to: operation.ownerID) else {
                throw APEXServiceError.configurationMissing
            }
            var settings = before
            var subtitles = settings.addons["meal_preset_subtitles"]?.objectValue ?? [:]
            subtitles[presetID.uuidString.lowercased()] = .string(subtitle)
            settings.addons["meal_preset_subtitles"] = .object(subtitles)
            data.settings = settings
            await persistUpsert(
                settings,
                from: before,
                table: "settings",
                onConflict: "user_id",
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }
        try await saveLocalSnapshot(operation: operation)

        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            try requireCurrentAccountOperation(operation)
            lastSyncAt = .now
            return presetID
        }

        let savedID: UUID
        do {
            #if DEBUG
            if debugOfflineDirectWrites { throw URLError(.notConnectedToInternet) }
            #endif
            savedID = try await service.saveMealPreset(
                preset: preset,
                items: itemRequests,
                expectedVersion: expectedVersion,
                ownerID: operation.ownerID
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try requireCurrentAccountOperation(operation)
            let payload = MealPresetRPCPayload(
                pPreset: preset,
                pItems: itemRequests,
                pExpectedVersion: expectedVersion
            )
            let write = try OfflineOperation.rpc("save_meal_preset", params: payload)
            if SyncFailurePolicy.classify(error) == .permanent {
                try await offlineStore.recordFailure(write, reason: error.localizedDescription, for: operation.ownerID)
                try requireCurrentAccountOperation(operation)
                await refreshFailedSyncOperations()
                try requireCurrentAccountOperation(operation)
                if error.localizedDescription == SyncFailurePolicy.presetConflict {
                    throw FailedOfflineOperation(operation: write, reason: SyncFailurePolicy.presetConflictHelp)
                }
                throw error
            }
            try await offlineStore.enqueue(write, for: operation.ownerID)
            try requireCurrentAccountOperation(operation)
            let pendingCount = try? await offlineStore.pendingOperations(for: operation.ownerID).count
            try requireCurrentAccountOperation(operation)
            pendingSyncCount = pendingCount ?? pendingSyncCount + 1
            /* Saved offline and queued. Deliberately silent: this is the app
               working, not an event, and pendingSyncCount already shows it.
               Naming the backend on a user's screen helps nobody. */
            return presetID
        }
        // A failed dashboard read must never queue a second copy of an accepted preset.
        try requireCurrentAccountOperation(operation)
        try? await refreshDashboard(expectedUserID: operation.ownerID)
        try requireCurrentAccountOperation(operation)
        return savedID
    }

    func deleteMealPreset(
        _ preset: MealPreset,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard preset.userID == operation.ownerID else { throw CancellationError() }
        data.mealPresets.removeAll { $0.id == preset.id && $0.userID == operation.ownerID }
        data.mealPresetItems.removeAll {
            $0.presetID == preset.id && $0.userID == operation.ownerID
        }
        try await saveLocalSnapshot(operation: operation)
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            try requireCurrentAccountOperation(operation)
            lastSyncAt = .now
            return
        }
        do {
            #if DEBUG
            if debugOfflineDirectWrites { throw URLError(.notConnectedToInternet) }
            #endif
            try await service.deleteMealPreset(preset.id)
            try requireCurrentAccountOperation(operation)
            try await refreshDashboard(expectedUserID: operation.ownerID)
            try requireCurrentAccountOperation(operation)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try requireCurrentAccountOperation(operation)
            do {
                try await offlineStore.enqueue(
                    .rpc("delete_meal_preset", params: ["p_preset_id": preset.id.uuidString]),
                    for: operation.ownerID
                )
                try requireCurrentAccountOperation(operation)
                let pendingCount = try? await offlineStore.pendingOperations(for: operation.ownerID).count
                try requireCurrentAccountOperation(operation)
                pendingSyncCount = pendingCount ?? pendingSyncCount + 1
            } catch {
                try requireCurrentAccountOperation(operation)
                showAlert(for: error)
            }
        }
    }

    /// Stars or unstars `food` for one meal (a dayline block kind), or for every meal when `block` is nil.
    func setFoodFavourite(
        _ food: Food,
        favourite: Bool,
        in block: String? = nil,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard food.ownerUserID == nil || food.ownerUserID == operation.ownerID else { throw CancellationError() }
        guard let foodID = UUID(uuidString: food.id) else { throw APEXServiceError.incompleteFood }
        // Only explicitly referenced foods enter the account's existing cache.
        // Keep canonical catalogue values when a saved-meal snapshot is older.
        if !data.foods.contains(where: { UUID(uuidString: $0.id) == foodID }) {
            data.foods.append(food)
        }
        let value = foodPreference(for: foodID, ownerID: operation.ownerID).starred(favourite, in: block)
        data.foodPreferences.removeAll {
            $0.userID == operation.ownerID && $0.foodID == foodID
        }
        data.foodPreferences.append(value)
        await persistUpsert(
            value,
            table: "food_preferences",
            onConflict: "user_id,food_id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    private func foodPreference(for foodID: UUID, ownerID: UUID) -> FoodPreference {
        data.foodPreferences.first { $0.userID == ownerID && $0.foodID == foodID } ?? FoodPreference(
            id: UUID(), userID: ownerID, foodID: foodID,
            personalName: nil, aliases: [], favourite: false, usualAmount: nil,
            usualUnit: nil, usageCount: 0, lastUsedAt: nil, hidden: false
        )
    }

    /// Adds or corrects a food the person typed in. It counts at once and is sent when there is a connection.
    func saveOwnFood(_ food: Food, operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        guard food.isOwn(of: operation.ownerID) else { throw CancellationError() }
        let write = try OfflineOperation.upsert(
            OwnFoodRow(food: food, updatedAt: Date.now.ISO8601Format()), table: "foods", onConflict: nil
        )
        try await publishOwnFood(write, operation: operation) {
            data.foods.removeAll { $0.id.lowercased() == food.id.lowercased() }
            data.foods.insert(food, at: 0)
        }
    }

    /// Takes one of the person's own foods out of search and scans. The row itself stays, because saved presets and
    /// meals still on their way point to it.
    func deleteOwnFood(_ food: Food, operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        guard food.isOwn(of: operation.ownerID), let foodID = UUID(uuidString: food.id) else { throw CancellationError() }
        var value = foodPreference(for: foodID, ownerID: operation.ownerID).starred(false, in: nil)
        value.hidden = true
        let write = try OfflineOperation.upsert(value, table: "food_preferences", onConflict: "user_id,food_id")
        try await publishOwnFood(write, operation: operation) {
            data.foodPreferences.removeAll { $0.userID == operation.ownerID && $0.foodID == foodID }
            data.foodPreferences.append(value)
        }
    }

    /// On disk first, then on screen, then on its way: what could not be stored is never shown as saved.
    private func publishOwnFood(
        _ write: OfflineOperation, operation: AccountOperationLease, change: () -> Void
    ) async throws {
        let localOnly = isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture()
        if !localOnly {
            try await stageWrite(write, for: operation.ownerID)
            try requireCurrentAccountOperation(operation)
        }
        change()
        try await saveLocalSnapshot(operation: operation)
        try? refreshNudges(operation: operation)
        guard !localOnly else { return }
        pendingSyncCount += 1
        startWorkoutSync(operation)
    }

    func saveAvatarStartingPoints(_ points: [String: Int], operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, profile.userID == operation.ownerID, profile.avatarStartingPoints == nil,
              ProfileIntegrityPolicy.authorizedProtocol(for: profile) == nil, AvatarStartingPoints.stats(points) != nil
        else { throw CancellationError() }
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            data.profile?.avatarStartingPoints = points
        } else {
            let saved = try await service.setAvatarStartingPoints(points, ownerID: operation.ownerID)
            try requireCurrentAccountOperation(operation)
            guard saved.userID == operation.ownerID, let accepted = saved.avatarStartingPoints else { throw CancellationError() }
            data.profile?.avatarStartingPoints = accepted
            try await saveLocalSnapshot(operation: operation)
        }
    }

    func updateProfile(
        _ transform: (inout Profile) -> Void,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let before = profile, before.userID == operation.ownerID else { throw CancellationError() }
        var profile = before
        transform(&profile)
        profile.updatedAt = Date().ISO8601Format()
        data.profile = profile
        // The training time sets the time of the supplements around it.
        try? refreshNudges(operation: operation)
        await persistUpsert(
            profile,
            from: before,
            table: "profile",
            onConflict: "user_id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func logFood(
        _ food: Food,
        amount: Double,
        unit: String,
        mealSlot: String,
        date: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile, operation.ownerID == profile.userID else { throw CancellationError() }
        guard let portionUnit = FoodUnitKind(rawValue: unit),
              let portion = FoodPortionMath.portion(food, quantity: amount, unit: portionUnit)
        else { throw APEXServiceError.incompleteFood }
        let equivalentAmount = portion.equivalentAmount

        let now = Date().ISO8601Format()
        let mealID = UUID()
        let entryID = UUID()
        let nutrients = food.nutrients(forEquivalentAmount: equivalentAmount)
        let nutrientEvidence = FoodNutrientEvidence.observations(for: food)
        let key = "ios-food-\(mealID.uuidString.lowercased())"
        let mealRequest = StructuredMealRequest(
            id: mealID,
            localDate: date.apexDateKey,
            mealSlot: mealSlot,
            displayName: food.name,
            sourcePresetID: nil,
            sourcePlannedMealID: nil,
            loggedAt: now,
            clientIdempotencyKey: key,
            loggedAs: "custom",
            replaceMealID: nil
        )
        let entryRequest = StructuredFoodEntryRequest(
            id: entryID,
            foodID: UUID(uuidString: food.id),
            sortOrder: 0,
            snapshotName: food.name,
            snapshotBrand: food.brand,
            snapshotPreparationState: food.preparationState,
            snapshotNutritionBasis: food.nutritionBasis,
            snapshotKcal100: food.kcal100 ?? 0,
            snapshotProtein100: food.protein100 ?? 0,
            snapshotCarbs100: food.carbs100 ?? 0,
            snapshotFat100: food.fat100 ?? 0,
            snapshotFibre100: food.fibre100,
            snapshotSugar100: food.sugar100,
            snapshotSaturatedFat100: food.saturatedFat100,
            snapshotSalt100: food.salt100,
            snapshotWaterML100: food.waterML100,
            snapshotWaterBasis: food.waterBasis ?? "unknown",
            snapshotWaterSourceID: food.waterSourceID,
            snapshotNutrientEvidence: nutrientEvidence,
            quantity: amount,
            unit: unit,
            equivalentAmount: equivalentAmount
        )
        let localMeal = LoggedMeal(
            id: mealID,
            userID: operation.ownerID,
            localDate: date.apexDateKey,
            mealSlot: mealSlot,
            displayName: food.name,
            sourcePresetID: nil,
            sourcePlannedMealID: nil,
            loggedAt: now,
            clientIdempotencyKey: key,
            loggedAs: "custom",
            totalKcal: nutrients.kcal.rounded(),
            totalProteinG: nutrients.proteinG,
            totalCarbsG: nutrients.carbsG,
            totalFatG: nutrients.fatG
        )
        let localEntry = LoggedFoodEntry(
            id: entryID,
            mealID: mealID,
            userID: operation.ownerID,
            foodID: UUID(uuidString: food.id),
            sortOrder: 0,
            snapshotName: food.name,
            snapshotBrand: food.brand,
            snapshotPreparationState: food.preparationState,
            snapshotNutritionBasis: food.nutritionBasis,
            snapshotKcal100: food.kcal100 ?? 0,
            snapshotProtein100: food.protein100 ?? 0,
            snapshotCarbs100: food.carbs100 ?? 0,
            snapshotFat100: food.fat100 ?? 0,
            quantity: amount,
            unit: unit,
            equivalentAmount: equivalentAmount,
            kcal: nutrients.kcal.rounded(),
            proteinG: nutrients.proteinG,
            carbsG: nutrients.carbsG,
            fatG: nutrients.fatG,
            snapshotFibre100: food.fibre100,
            snapshotSugar100: food.sugar100,
            snapshotSaturatedFat100: food.saturatedFat100,
            snapshotSalt100: food.salt100,
            fibreG: food.fibre100.map { $0 * equivalentAmount / 100 },
            sugarG: food.sugar100.map { $0 * equivalentAmount / 100 },
            saturatedFatG: food.saturatedFat100.map { $0 * equivalentAmount / 100 },
            saltG: food.salt100.map { $0 * equivalentAmount / 100 },
            snapshotWaterML100: food.waterML100,
            snapshotWaterBasis: food.waterBasis ?? "unknown",
            snapshotWaterSourceID: food.waterSourceID,
            waterML: food.waterML100.map { $0 * equivalentAmount / 100 },
            snapshotNutrientEvidence: nutrientEvidence
        )
        let preferenceUpdates = MealMemory.usagePreferenceUpdates(
            current: data.foodPreferences,
            items: [MealComposerItem(food: food, quantity: amount, unit: unit)],
            userID: operation.ownerID,
            usedAt: now
        )

        try requireCurrentAccountOperation(operation)
        let localOnly = isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture()
        if !localOnly {
            let payload = StructuredMealRPCPayload(pMeal: mealRequest, pEntries: [entryRequest])
            try await stageWrite(.rpc("log_structured_meal", params: payload), for: operation.ownerID)
            try requireCurrentAccountOperation(operation)
        }
        data.loggedMeals.insert(localMeal, at: 0)
        data.loggedFoodEntries.insert(localEntry, at: 0)
        let updatedFoodIDs = Set(preferenceUpdates.map(\.foodID))
        data.foodPreferences.removeAll {
            $0.userID == operation.ownerID && updatedFoodIDs.contains($0.foodID)
        }
        data.foodPreferences.append(contentsOf: preferenceUpdates)
        try await recalculateLocalStructuredDay(date.apexDateKey, operation: operation)
        try await saveLocalSnapshot(operation: operation)

        try refreshNudges(operation: operation)
        try requireCurrentAccountOperation(operation)
        if localOnly { lastSyncAt = .now; return }

        await syncStagedWrites(for: operation.ownerID, expectedAccountToken: operation.generation)
        try requireCurrentAccountOperation(operation)
        if pendingSyncCount == 0 {
            try? await refreshDashboard(expectedUserID: operation.ownerID)
        }
        /* A successful meal RPC refreshes the dashboard before the separate
           preference upsert. Reapply the captured account-owned update so the
           freshly scanned food never vanishes from Recents during that gap. */
        try requireCurrentAccountOperation(operation)
        let refreshedFoodIDs = Set(preferenceUpdates.map(\.foodID))
        data.foodPreferences.removeAll {
            $0.userID == operation.ownerID && refreshedFoodIDs.contains($0.foodID)
        }
        data.foodPreferences.append(contentsOf: preferenceUpdates)
        for preference in preferenceUpdates {
            try requireCurrentAccountOperation(operation)
            await persistUpsert(
                preference,
                table: "food_preferences",
                onConflict: "user_id,food_id",
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }
    }

    func deleteLoggedMeal(
        _ meal: LoggedMeal,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let scope = StructuredMealDeletionScope(
            meal: meal,
            ownerID: operation.ownerID
        ) else { throw CancellationError() }
        let change = try StructuredMealDeletionChange(scope: scope, data: data)
        let usesLocalFixture = isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture()
        let offlineOperation: OfflineOperation?
        if usesLocalFixture {
            offlineOperation = nil
        } else {
            offlineOperation = try OfflineOperation.rpc(
                "delete_structured_meal_checked",
                params: ["p_meal_id": scope.mealID.uuidString, "p_expected_meal_version": meal.clientIdempotencyKey]
            )
        }

        let committedDeletion: DashboardData
        do {
            committedDeletion = try await ConfirmedMealDeletionPersistence
                .persistMergedBeforePublishing(
                    snapshot: { (self.dashboardMutationRevision, self.data) },
                    merge: { try change.deleting(from: $0) },
                    persist: { proposed in
                        try self.requireCurrentAccountOperation(operation)
                        try await self.offlineStore.saveDashboard(
                            proposed,
                            for: operation.ownerID
                        )
                        try self.requireCurrentAccountOperation(operation)
                    }
                )
        } catch {
            let deletionError = error
            guard accountOperationIsCurrent(operation) else {
                throw CancellationError()
            }
            /* A previous merge attempt may already have reached disk before a
               newer dashboard revision was detected. Restore the latest
               observable state without publishing any stale snapshot. */
            do {
                try await persistStableMealDeletionSnapshot(operation: operation)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                /* The observable dashboard is still unchanged and authoritative. */
            }
            try requireCurrentAccountOperation(operation)
            throw deletionError
        }

        /* There is deliberately no suspension between the stable revision
           check above and publishing the merged owner-scoped deletion. */
        data = committedDeletion

        do {
            if let offlineOperation {
                do {
                    try await stageWrite(offlineOperation, for: operation.ownerID)
                } catch {
                    try requireCurrentAccountOperation(operation)
                    throw StructuredMealDeletionError.durabilityUnavailable
                }
                // Before the network, or a "Still logged" note could ring about a meal that is gone.
                try refreshNudges(operation: operation)
                await syncStagedWrites(for: operation.ownerID, expectedAccountToken: operation.generation,
                                       surfacePermanentFailure: false, waitForActiveDrain: true)
                try requireCurrentAccountOperation(operation)
                let rejected = try? await offlineStore.failedOperations(for: operation.ownerID)
                    .contains { $0.id == offlineOperation.id }
                try requireCurrentAccountOperation(operation)
                if rejected == true { throw StructuredMealDeletionError.targetChanged }
            } else {
                lastSyncAt = .now
            }
        } catch {
            let deletionError = error
            guard accountOperationIsCurrent(operation) else {
                throw CancellationError()
            }
            let restored = change.restoring(in: data)
            data = restored
            do {
                try await persistStableMealDeletionSnapshot(operation: operation)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                /* The visible state is restored and the server never accepted
                   the deletion. A later refresh therefore converges safely. */
            }
            try requireCurrentAccountOperation(operation)
            throw deletionError
        }

        try requireCurrentAccountOperation(operation)
        try await reconcileStructuredDayHydration(
            scope.localDate,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
        do {
            try await persistStableMealDeletionSnapshot(operation: operation)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            /* The deletion and hydration convergence are already durable via
               their server or outbox operations; this cache is recoverable. */
        }
        await putBoxBack(after: meal)
        // The block is open again, and so is its reminder.
        try refreshNudges(operation: operation)
        try await keepEatingTime(of: meal, minutes: nil, operation: operation)
    }

    func saveProgressPhoto(
        original: Data,
        thumbnail: Data,
        width: Int,
        height: Int,
        pose: String,
        framing: ProgressPhotoEngine.FramingMode,
        note: String,
        weightKG: Double? = nil,
        date: Date,
        operation: AccountOperationLease
    ) async throws {
        if isDeveloperSandbox { throw CancellationError() }
        try requireCurrentAccountOperation(operation)
        guard let profile,
              profile.userID == operation.ownerID else { throw CancellationError() }
        let row = ProgressPhotoEngine.checkpoint(
            id: UUID(),
            userID: operation.ownerID,
            takenAt: date,
            pose: pose,
            framing: framing,
            width: width,
            height: height,
            referencePhotoID: data.progressPhotos.first(where: { $0.pose == pose })?.id,
            weightKG: weightKG,
            note: note
        )
        if APEXRuntimeEnvironment.usesLocalUITestFixture() == false {
            do {
                try await service.uploadProgressPhoto(row: row, original: original, thumbnail: thumbnail)
            } catch {
                try requireCurrentAccountOperation(operation)
                throw error
            }
        }
        try requireCurrentAccountOperation(operation)
        data.progressPhotos.insert(row, at: 0)
        try await saveLocalSnapshot(operation: operation)
        try requireCurrentAccountOperation(operation)
    }

    /// Progress photos older than the first page and the earlier pages
    /// already loaded, a page at a time.
    func earlierProgressPhotos(
        after earlier: [ProgressPhoto],
        operation: AccountOperationLease
    ) async throws -> (photos: [ProgressPhoto], reachedEnd: Bool) {
        if isDeveloperSandbox { return ([], true) }
        try requireCurrentAccountOperation(operation)
        let page = try await service.loadEarlierProgressPhotos(
            ownerID: operation.ownerID,
            firstPage: data.progressPhotos.filter { $0.userID == operation.ownerID },
            earlier: earlier.filter { $0.userID == operation.ownerID }
        )
        try requireCurrentAccountOperation(operation)
        return (page.photos.filter { $0.userID == operation.ownerID }, page.reachedEnd)
    }

    func signedProgressURL(
        for photo: ProgressPhoto,
        thumbnail: Bool,
        operation: AccountOperationLease
    ) async throws -> URL {
        #if DEBUG
        if APEXRuntimeEnvironment.usesLocalUITestFixture() {
            return try APEXDebugFixture.progressPlaceholder(for: photo, thumbnail: thumbnail)
        }
        #endif
        if isDeveloperSandbox { throw CancellationError() }
        try requireCurrentAccountOperation(operation)
        guard photo.userID == operation.ownerID else { throw CancellationError() }
        let url = try await service.signedProgressURL(
            path: thumbnail ? photo.thumbnailPath : photo.storagePath
        )
        try requireCurrentAccountOperation(operation)
        return url
    }

    #if DEBUG
    private var uiTestWorkoutSaveFailureInjected = false
    #endif

    /// Returns the finished session's id so the caller can show its receipt.
    @discardableResult
    func completeWorkout(
        day: ProgramDay,
        setInputs: [WorkoutSetInput],
        lite: Bool,
        startedAt: Date,
        finishedAt: Date? = Date(),
        qualityScore: Double? = nil,
        warmupOnly: PlayerTimeline.WarmupOnly? = nil,
        wearableLinkRequest: WearableLinkRequest = .automatic,
        completionDate: String? = nil,
        operation: AccountOperationLease
    ) async throws -> UUID? {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard TrainingInduction.workoutOwnerID(in: data, day: day) == ownerID else {
            return nil
        }
        if let finishedAt {
            let elapsed = finishedAt.timeIntervalSince(startedAt)
            guard elapsed.isFinite, elapsed >= 0, elapsed < Double(Int.max) else { return nil }
        }
        if warmupOnly != nil && !setInputs.isEmpty { return nil }
        if warmupOnly == nil && setInputs.isEmpty && wearableLinkRequest == .automatic { return nil }
        let exercises = data.exercises
            .filter {
                $0.userID == ownerID
                    && $0.programDayID == day.id
                    && $0.isLite == lite
            }
            .sorted { $0.sortOrder < $1.sortOrder }
        let normalizedInputs = PlayerTimeline.persistenceOrder(
            setInputs.map { $0.normalizedForPersistence() },
            exercises: exercises
        )
        guard normalizedInputs.allSatisfy({ $0.skipped || ExerciseLogging.isValid($0) }) else {
            return nil
        }
        let now = Date().ISO8601Format()
        let today = data.accountDay()
        let completedDate = completionDate ?? today
        guard WorkoutReceipt.canComplete(on: completedDate, today: today) else { return nil }
        let startedAtISO = startedAt.ISO8601Format()
        // A failed local write or outbox enqueue leaves the draft available.
        // Its retry must persist the same receipt graph, not create another.
        let existingWorkout = data.workoutSessions.first {
            $0.userID == ownerID && $0.programDayID == day.id
                && $0.date == completedDate && $0.isLite == lite
                && $0.startedAt == startedAtISO && $0.completed
        }
        let isDeload = TrainingAdjustmentEngine.isDeload(
            on: completedDate,
            marks: (data.deloadMarks ?? []).filter { $0.userID == ownerID }
        ) || TrainingPlanEngine.isScheduledDeload(data, programID: day.programID, date: completedDate)
        var workout = existingWorkout ?? WorkoutSession(
            id: APEXStableID.scopedUUID(
                namespace: "guided-workout-receipt",
                date: "\(day.id):\(completedDate):\(lite):\(startedAtISO)",
                userID: ownerID
            ), userID: ownerID, date: completedDate,
            programDayID: day.id, isLite: lite, isDeload: isDeload,
            isEventRecovery: warmupOnly != nil, completed: true, qualityScore: 1,
            startedAt: startedAtISO, completedAt: finishedAt?.ISO8601Format(),
            notes: warmupOnly?.notes ?? (wearableLinkRequest == .automatic
                ? "Completed in FITR MAX iOS"
                : "Completed externally from the FITR MAX guided player")
        )
        if let qualityScore, qualityScore.isFinite {
            workout.qualityScore = min(1, max(0, qualityScore))
        }
        let existingLogs = data.workoutLogs.filter { $0.userID == ownerID && $0.sessionID == workout.id }
        let applyDefaultRIR = defaultRIRZeroEnabled
        let logs = normalizedInputs.map { input in
            let oldLog = existingLogs.first {
                $0.exerciseID == input.exerciseID && $0.exerciseName == input.exerciseName
                    && $0.setNumber == input.setNumber
            }
            let movementKey = input.exerciseID?.uuidString ?? input.movementID ?? input.exerciseName
            let log = WorkoutLog(
                id: oldLog?.id ?? APEXStableID.scopedUUID(
                    namespace: "guided-workout-log",
                    date: "\(workout.id):\(movementKey):\(input.setNumber)",
                    userID: ownerID
                ), userID: ownerID, sessionID: workout.id,
                exerciseID: input.exerciseID, exerciseName: input.exerciseName,
                setNumber: input.setNumber, weightKG: input.weightKG,
                reps: input.reps, rir: input.rir,
                rirDefaulted: input.rirDefaulted,
                movementID: input.movementID,
                durationSeconds: input.durationSeconds,
                distanceMeters: input.distanceMeters,
                contacts: input.contacts,
                rounds: input.rounds,
                workSeconds: input.workSeconds,
                recoverySeconds: input.recoverySeconds,
                skipped: input.skipped,
                overrideFlag: oldLog?.overrideFlag ?? false, createdAt: oldLog?.createdAt ?? now
            )
            return ExerciseLogging.savedRIR(log, defaultToZero: applyDefaultRIR,
                                            repUnit: input.repUnit ?? exercises.first { $0.id == input.exerciseID }?.repUnit,
                                            previous: oldLog)
        }
        // Stored joins are already in the snapshot. Queue every newly matched segment together.
        var linkedWearables: [ImportedActivity] = []
        if case let .activity(activityID) = wearableLinkRequest {
            guard let selected = data.importedActivities.first(where: {
                      $0.id == activityID && $0.userID == ownerID
                  }),
                  let linked = WearableWorkoutLinking.explicitLink(selected, to: workout) else {
                return nil
            }
            linkedWearables = [linked]
        }

        var candidate = data
        candidate.workoutSessions.removeAll { $0.userID == ownerID && $0.id == workout.id }
        candidate.workoutSessions.append(workout)
        candidate.workoutLogs.removeAll { $0.userID == ownerID && $0.sessionID == workout.id }
        candidate.workoutLogs.append(contentsOf: logs)
        if wearableLinkRequest == .automatic {
            linkedWearables = WearableWorkoutLinking.automaticLinks(
                sessions: candidate.workoutSessions,
                logs: candidate.workoutLogs,
                activities: candidate.importedActivities,
                exercises: candidate.exercises,
                ownerID: ownerID,
                separations: WearableWorkoutLinking.separations(in: candidate.settings, ownerID: ownerID)
            ).filter { $0.apexWorkoutSessionID == workout.id }
        }
        for linkedWearable in linkedWearables {
            candidate.importedActivities.removeAll { $0.userID == ownerID && $0.id == linkedWearable.id }
            candidate.importedActivities.append(linkedWearable)
        }

        var linkedActivity = data.activityLogs.first {
            $0.userID == ownerID && $0.id == WorkoutReceipt.generatedActivityID(for: workout)
        }
        if linkedActivity == nil, warmupOnly == nil, wearableLinkRequest == .automatic, let finishedAt,
           let profile, profile.userID == ownerID,
           let activityType = data.activityTypes.first(where: { $0.id == "apex-strength" }) {
            // The receipt's own rule: one figure in both places, and no training time claimed for a gap of hours.
            let elapsed = WorkoutInsights.validDurationMinutes(
                startedAt: startedAtISO, completedAt: finishedAt.ISO8601Format())
            let activity = ActivityLog(
                id: WorkoutReceipt.generatedActivityID(for: workout),
                userID: ownerID,
                date: completedDate,
                typeID: activityType.id,
                quantity: 1,
                durationMinutes: elapsed,
                distanceKM: nil,
                watchKcal: nil,
                computedKcal: EnergyEngine.blockCalories(
                    type: activityType,
                    quantity: 1,
                    durationMinutes: elapsed,
                    distanceKM: nil,
                    watchKcal: nil,
                    weightKG: data.weighedProfile()?.weightKG ?? profile.weightKG
                ),
                source: "workout_module",
                reconciled: false,
                createdAt: now,
                updatedAt: now
            )
            candidate.activityLogs.append(activity)
            linkedActivity = activity
        }

        func publishReceipt() {
            // Nutrition or other account edits may happen during storage awaits.
            // Publish only this receipt graph into the current dashboard.
            var current = data
            current.workoutSessions.removeAll { $0.userID == ownerID && $0.id == workout.id }
            current.workoutSessions.append(workout)
            current.workoutLogs.removeAll { $0.userID == ownerID && $0.sessionID == workout.id }
            current.workoutLogs.append(contentsOf: logs)
            for linkedWearable in linkedWearables {
                current.importedActivities.removeAll { $0.userID == ownerID && $0.id == linkedWearable.id }
                current.importedActivities.append(linkedWearable)
            }
            if let linkedActivity {
                current.activityLogs.removeAll { $0.id == linkedActivity.id }
                current.activityLogs.append(linkedActivity)
            }
            data = current
        }

        /* The receipt is part of completing the workout, so it must not wait
           for a chain of remote writes. Preserve one complete local snapshot
           first, durably enqueue its dependency bundle, then let the normal
           offline-aware sync path drain in the background. */
        #if DEBUG
        if APEXRuntimeEnvironment.usesLocalUITestFixture(),
           ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-save-failure"),
           !uiTestWorkoutSaveFailureInjected {
            uiTestWorkoutSaveFailureInjected = true
            throw CocoaError(.fileWriteOutOfSpace)
        }
        #endif
        // Completion may clear the player's only recovery draft, so unlike
        // best-effort background snapshots this write must report failure.
        if !isDeveloperSandbox && !APEXRuntimeEnvironment.usesLocalUITestFixture() {
            try await offlineStore.saveDashboard(candidate, for: ownerID)
        }
        try requireCurrentAccountOperation(operation)
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            try requireCurrentAccountOperation(operation)
            publishReceipt()
            lastSyncAt = .now
            return workout.id
        }
        do {
            try requireCurrentAccountOperation(operation)
            guard TrainingInduction.belongsToAccount(data, userID: ownerID) else {
                throw CancellationError()
            }
            func completionOperation<T: Encodable & Sendable>(
                _ value: T, table: String, recordID: UUID, onConflict: String? = nil
            ) throws -> OfflineOperation {
                // A changed retry gets its own operation, even if the earlier
                // payload is already syncing. Identical retries still coalesce.
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.sortedKeys]
                let payload = try encoder.encode(value).base64EncodedString()
                return try OfflineOperation.upsert(
                    value, table: table, onConflict: onConflict,
                    id: APEXStableID.scopedUUID(
                        namespace: "workout-completion-outbox",
                        date: "\(table):\(recordID):\(payload)", userID: ownerID
                    )
                )
            }
            let parent = try completionOperation(
                workout,
                table: "workout_sessions",
                recordID: workout.id
            )
            var dependents = try logs.map {
                try completionOperation(
                    $0,
                    table: "workout_logs",
                    recordID: $0.id
                )
            }
            if let linkedActivity {
                dependents.append(
                    try completionOperation(
                        linkedActivity,
                        table: "activity_logs",
                        recordID: linkedActivity.id
                    )
                )
            }
            for linkedWearable in linkedWearables {
                dependents.append(
                    try completionOperation(
                        linkedWearable,
                        table: "imported_activities",
                        recordID: linkedWearable.id,
                        onConflict: "user_id,healthkit_workout_id"
                    )
                )
            }
            try await offlineStore.enqueue(
                parent: parent,
                dependents: dependents,
                for: ownerID
            )
            try requireCurrentAccountOperation(operation)
            let storedPendingCount =
                try? await offlineStore.pendingOperations(for: ownerID).count
            try requireCurrentAccountOperation(operation)
            pendingSyncCount =
                storedPendingCount ?? pendingSyncCount + dependents.count + 1
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try requireCurrentAccountOperation(operation)
            throw error
        }

        try requireCurrentAccountOperation(operation)
        publishReceipt()
        startWorkoutSync(operation)
        return workout.id
    }

    /// Sends what is queued. A drain already running takes the new rows on its next pass, so it is never
    /// cancelled: a cancelled drain fails that pass, and the rows then wait for the next trigger.
    private func startWorkoutSync(_ operation: AccountOperationLease) {
        workoutSyncTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.accountOperationIsCurrent(operation) else { return }
            await self.flushPendingChanges(for: operation.ownerID)
        }
    }

    /// Correct measured facts from a finished-session receipt. A correction
    /// keeps the original row identity, so history and progression never split
    /// one performed set into two events.
    @discardableResult
    func updateWorkoutLog(
        id: UUID,
        draft: WorkoutSetInput,
        operation: AccountOperationLease
    ) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let index = data.workoutLogs.firstIndex(where: {
                  $0.id == id && $0.userID == ownerID
              }), let parent = data.workoutSessions.first(where: {
                  $0.id == data.workoutLogs[index].sessionID && $0.userID == ownerID
              }) else {
            return false
        }
        let original = data.workoutLogs[index]
        guard draft != WorkoutReceipt.editInput(original) else { return true }
        let updated = WorkoutReceipt.correctedLog(original, with: draft)
        guard updated != original else { return true }
        var candidate = data
        candidate.workoutLogs[index] = updated
        if APEXRuntimeEnvironment.usesLocalUITestFixture() {
            data = candidate
            return true
        }
        // The receipt may still be waiting for its original completion upload.
        // Persist the parent and edit together before reporting local success.
        try await offlineStore.saveDashboard(candidate, for: ownerID)
        try requireCurrentAccountOperation(operation)
        try await offlineStore.enqueue(
            parent: OfflineOperation.upsert(parent, table: "workout_sessions", onConflict: nil),
            dependents: [OfflineOperation.upsert(updated, table: "workout_logs", onConflict: nil)],
            for: ownerID
        )
        try requireCurrentAccountOperation(operation)
        if let currentIndex = data.workoutLogs.firstIndex(where: { $0.id == id && $0.userID == ownerID }) {
            data.workoutLogs[currentIndex] = updated
        }
        let count = try? await offlineStore.pendingOperations(for: ownerID).count
        try requireCurrentAccountOperation(operation)
        pendingSyncCount = count ?? pendingSyncCount + 2
        startWorkoutSync(operation)
        return true
    }

    /// Record the planned sets of a workout that was saved as done without them, so each can be corrected.
    func addMissingPlannedWorkoutLogs(
        sessionID: UUID,
        operation: AccountOperationLease
    ) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        let waiting = (try? await offlineStore.pendingOperations(for: ownerID)) ?? []
        try requireCurrentAccountOperation(operation)
        if !waiting.isEmpty {
            // Sets still waiting to upload are the real ones: back on the receipt, never written over by the plan.
            data = data.keepingPendingRows(waiting, ownerID: ownerID)
        }
        guard let parent = data.workoutSessions.first(where: {
            $0.id == sessionID && $0.userID == ownerID && $0.completed
        }) else { return false }
        let added = GuidedWorkout.missingPlannedLogs(for: parent, in: data, now: Date().ISO8601Format())
        guard !added.isEmpty else { return true }
        return try await saveAddedWorkoutLogs(added, to: parent, operation: operation, plannedOnly: true)
    }

    /// One more set of an exercise in a finished workout, after the set it is added under.
    @discardableResult
    func addWorkoutSet(after logID: UUID, operation: AccountOperationLease) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let template = data.workoutLogs.first(where: { $0.id == logID && $0.userID == ownerID }),
              let parent = data.workoutSessions.first(where: {
                  $0.id == template.sessionID && $0.userID == ownerID && $0.completed
              }) else { return false }
        let added = WorkoutReceipt.addedSet(after: template, in: data.workoutLogs, now: Date().ISO8601Format())
        return try await saveAddedWorkoutLogs([added], to: parent, operation: operation)
    }

    /// A movement that was not in the plan, added to a finished workout with its first set.
    @discardableResult
    func addWorkoutExercise(
        _ item: ExerciseCatalogItem, sessionID: UUID, operation: AccountOperationLease
    ) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let parent = data.workoutSessions.first(where: {
            $0.id == sessionID && $0.userID == ownerID && $0.completed
        }) else { return false }
        let added = WorkoutReceipt.addedExercise(item, to: parent, in: data.workoutLogs, now: Date())
        return try await saveAddedWorkoutLogs([added], to: parent, operation: operation)
    }

    /// Remove the last set of an exercise in a finished workout.
    @discardableResult
    func removeWorkoutSet(id: UUID, operation: AccountOperationLease) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let log = data.workoutLogs.first(where: { $0.id == id && $0.userID == ownerID }),
              data.workoutSessions.contains(where: {
                  $0.id == log.sessionID && $0.userID == ownerID && $0.completed
              }),
              WorkoutReceipt.removableSet(ofTheExerciseOf: log, in: data.workoutLogs)?.id == id else { return false }
        var candidate = data
        candidate.workoutLogs.removeAll { $0.id == id }
        if APEXRuntimeEnvironment.usesLocalUITestFixture() {
            data = candidate
            return true
        }
        try await offlineStore.saveDashboard(candidate, for: ownerID)
        try requireCurrentAccountOperation(operation)
        // Queued, not sent directly: a save of this same set may still be waiting, and must not land after its removal.
        try await offlineStore.enqueue(OfflineOperation.delete(table: "workout_logs", id: id, links: ["session_id": log.sessionID]), for: ownerID)
        try requireCurrentAccountOperation(operation)
        data.workoutLogs.removeAll { $0.id == id }
        let count = try? await offlineStore.pendingOperations(for: ownerID).count
        try requireCurrentAccountOperation(operation)
        pendingSyncCount = count ?? pendingSyncCount + 1
        startWorkoutSync(operation)
        return true
    }

    private func saveAddedWorkoutLogs(
        _ added: [WorkoutLog], to parent: WorkoutSession, operation: AccountOperationLease,
        plannedOnly: Bool = false
    ) async throws -> Bool {
        let ownerID = operation.ownerID
        let applyDefaultRIR = !plannedOnly && defaultRIRZeroEnabled
        let logs = applyDefaultRIR ? added.map { log in
            let repUnit = data.exercises.first { $0.id == log.exerciseID && $0.userID == ownerID }?.repUnit
            return ExerciseLogging.savedRIR(log, defaultToZero: true, repUnit: repUnit)
        } : added
        var candidate = data
        candidate.workoutLogs.append(contentsOf: logs)
        if APEXRuntimeEnvironment.usesLocalUITestFixture() {
            data = candidate
            return true
        }
        try await offlineStore.saveDashboard(candidate, for: ownerID)
        try requireCurrentAccountOperation(operation)
        try await offlineStore.enqueue(
            parent: OfflineOperation.upsert(parent, table: "workout_sessions", onConflict: nil),
            dependents: try logs.map {
                var write = try OfflineOperation.upsert($0, table: "workout_logs", onConflict: nil)
                if plannedOnly { write.insertOnly = true }
                return write
            },
            for: ownerID
        )
        try requireCurrentAccountOperation(operation)
        let known = Set(data.workoutLogs.map(\.id))
        data.workoutLogs.append(contentsOf: logs.filter { !known.contains($0.id) })
        let count = try? await offlineStore.pendingOperations(for: ownerID).count
        try requireCurrentAccountOperation(operation)
        pendingSyncCount = count ?? pendingSyncCount + logs.count + 1
        startWorkoutSync(operation)
        return true
    }

    /// Move an owned receipt without creating another workout or rewriting
    /// the immutable HealthKit workout linked to it.
    @discardableResult
    func updateCompletedWorkoutTiming(
        id: UUID, date: String, startedAt: Date?, completedAt: Date,
        operation: AccountOperationLease
    ) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let correction = WorkoutReceipt.timingCorrection(
            data: data, sessionID: id, ownerID: ownerID,
            date: date, startedAt: startedAt, completedAt: completedAt
        ) else { return false }
        func applyingCorrection(to source: DashboardData) -> DashboardData {
            var result = source
            let sessions = Dictionary(correction.sessions.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            result.workoutSessions = result.workoutSessions.map {
                $0.userID == ownerID ? sessions[$0.id] ?? $0 : $0
            }
            let logs = Dictionary(correction.logs.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            result.workoutLogs = result.workoutLogs.map { row in
                row.userID == ownerID ? logs[row.id] ?? row : row
            }
            let activities = Dictionary(correction.activities.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            result.activityLogs = result.activityLogs.map { row in
                row.userID == ownerID ? activities[row.id] ?? row : row
            }
            return result
        }
        let candidate = applyingCorrection(to: data)
        if !isDeveloperSandbox && !APEXRuntimeEnvironment.usesLocalUITestFixture() {
            try await offlineStore.saveDashboard(candidate, for: ownerID)
            try requireCurrentAccountOperation(operation)
            let writes = try correction.sessions.map {
                try OfflineOperation.upsert($0, table: "workout_sessions", onConflict: nil)
            } + correction.logs.map {
                try OfflineOperation.upsert($0, table: "workout_logs", onConflict: nil)
            } + correction.activities.map {
                try OfflineOperation.upsert($0, table: "activity_logs", onConflict: nil)
            }
            try await offlineStore.enqueue(parent: writes[0], dependents: Array(writes.dropFirst()), for: ownerID)
            try requireCurrentAccountOperation(operation)
            let count = try? await offlineStore.pendingOperations(for: ownerID).count
            try requireCurrentAccountOperation(operation)
            pendingSyncCount = count ?? pendingSyncCount + writes.count
        }
        try requireCurrentAccountOperation(operation)
        data = applyingCorrection(to: data)
        if !isDeveloperSandbox && !APEXRuntimeEnvironment.usesLocalUITestFixture() {
            startWorkoutSync(operation)
        }
        return true
    }

    /// Remove a completed receipt and all of its measured set rows. A linked
    /// external workout is unlinked first and remains intact in Apple Health;
    /// unrelated activity records are never guessed by date or source.
    @discardableResult
    func deleteCompletedWorkoutSession(
        id: UUID,
        operation: AccountOperationLease
    ) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let plan = WorkoutReceipt.deletionPlan(
                sessions: data.workoutSessions,
                logs: data.workoutLogs,
                activities: data.activityLogs,
                sessionID: id,
                ownerID: ownerID
              ) else {
            return false
        }

        let logIDs = Set(plan.logIDs)
        let sessionIDs = Set(plan.sessionIDs)
        let unlinkedWearables = data.importedActivities.compactMap { activity -> ImportedActivity? in
            guard activity.userID == ownerID,
                  let linkedID = activity.apexWorkoutSessionID, sessionIDs.contains(linkedID),
                  ExternalWorkoutImport.isAPEXBundleIdentifier(
                    activity.sourceBundleIdentifier ?? ""
                  ) == false else { return nil }
            return activity.linkingToAPEXSession(nil)
        }
        let activityLogIDs = Set(plan.activityLogIDs)
        func removingWorkout(from source: DashboardData) -> DashboardData {
            var result = source
            for activity in unlinkedWearables {
                result.importedActivities.removeAll { $0.userID == ownerID && $0.id == activity.id }
                result.importedActivities.append(activity)
            }
            result.workoutLogs.removeAll { $0.userID == ownerID && logIDs.contains($0.id) }
            result.activityLogs.removeAll { $0.userID == ownerID && activityLogIDs.contains($0.id) }
            result.workoutSessions.removeAll { $0.userID == ownerID && sessionIDs.contains($0.id) }
            return result
        }
        let queued = !APEXRuntimeEnvironment.usesLocalUITestFixture()
        if queued {
            // The copy on disk loses the workout first: closed here, the app reopens without it and at worst
            // the server gives it back. Queued first, it could reopen showing a workout already marked for removal.
            try await offlineStore.saveDashboard(removingWorkout(from: data), for: ownerID)
            try requireCurrentAccountOperation(operation)
            // Queued, not sent directly: a save of this workout may still be waiting, and landing after the
            // removal it would bring the workout back. The workout's own row goes last.
            var writes = plan.activityLogIDs.map { OfflineOperation.delete(table: "activity_logs", id: $0) }
            writes += plan.logIDs.map { OfflineOperation.delete(table: "workout_logs", id: $0) }
            writes += try unlinkedWearables.map {
                try OfflineOperation.upsert(
                    UnlinkedImportedActivity(activity: $0), table: "imported_activities",
                    onConflict: "user_id,healthkit_workout_id")
            }
            writes += plan.sessionIDs.map { .delete(table: "workout_sessions", id: $0) }
            try await offlineStore.enqueue(parent: writes[0], dependents: Array(writes.dropFirst()), for: ownerID)
            try requireCurrentAccountOperation(operation)
        }
        data = removingWorkout(from: data)
        recomputeBrain()
        try await saveLocalSnapshot(operation: operation)
        if queued {
            let count = try? await offlineStore.pendingOperations(for: ownerID).count
            try requireCurrentAccountOperation(operation)
            pendingSyncCount = count ?? pendingSyncCount
            startWorkoutSync(operation)
        }
        return true
    }

    /// Hide only APEX's account-owned receipt. The source HKWorkout remains
    /// untouched in Apple Health and can continue contributing to its totals.
    @discardableResult
    func hideExternalWorkoutFromAPEX(
        id: UUID,
        operation: AccountOperationLease
    ) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let index = data.importedActivities.firstIndex(where: {
                  $0.id == id && $0.userID == ownerID && $0.healthKitWorkoutID != nil
              }) else { return false }

        let hidden = data.importedActivities[index].hidingFromAPEX(at: Date().ISO8601Format())
        data.importedActivities[index] = hidden
        try await saveLocalSnapshot(operation: operation)
        await persistUpsert(
            hidden,
            table: "imported_activities",
            onConflict: "user_id,healthkit_workout_id",
            ownerID: ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        return true
    }

    func toggleDeload(
        on day: String,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        if let existing = (data.deloadMarks ?? []).first(where: {
            $0.userID == ownerID && $0.date == day
        }) {
            data.deloadMarks?.removeAll {
                $0.id == existing.id && $0.userID == ownerID
            }
            await persistDelete(
                table: "deload_marks",
                id: existing.id,
                ownerID: ownerID,
                expectedAccountToken: operation.generation
            )
        } else {
            let mark = DeloadMark(id: UUID(), userID: ownerID, date: day)
            if data.deloadMarks == nil { data.deloadMarks = [] }
            data.deloadMarks?.append(mark)
            await persistUpsert(
                mark,
                table: "deload_marks",
                onConflict: "user_id,date",
                ownerID: ownerID,
                expectedAccountToken: operation.generation
            )
        }
        try requireCurrentAccountOperation(operation)
    }

    func exportOrbitData() throws -> URL {
        if isDeveloperSandbox { throw CancellationError() }
        guard let profile else { throw APEXServiceError.configurationMissing }
        return try OrbitPrivateArchive
            .ownerScoped(from: data, userID: profile.userID)
            .writeTemporaryFile()
    }

    func deleteAllOrbitData(operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        guard profile?.userID == operation.ownerID else { throw CancellationError() }
        let ownerID = operation.ownerID

        let posters = data.orbitPosters.filter { $0.userID == ownerID }
        let segments = data.orbitSegments.filter { $0.userID == ownerID }
        let runs = data.orbitRuns.filter { $0.userID == ownerID }
        let campaignSessions = data.orbitCampaignSessions.filter { $0.userID == ownerID }
        let campaigns = data.orbitCampaigns.filter { $0.userID == ownerID }
        let inductions = data.orbitInductions.filter { $0.userID == ownerID }
        let routes = data.orbitRoutes.filter { $0.userID == ownerID }
        let shoes = data.orbitShoes.filter { $0.userID == ownerID }

        // Clear the local owner-scoped view first. Each remote delete then uses
        // the normal protected offline outbox if connectivity disappears.
        data.orbitPosters.removeAll { $0.userID == ownerID }
        data.orbitSegments.removeAll { $0.userID == ownerID }
        data.orbitRuns.removeAll { $0.userID == ownerID }
        data.orbitCampaignSessions.removeAll { $0.userID == ownerID }
        data.orbitCampaigns.removeAll { $0.userID == ownerID }
        data.orbitInductions.removeAll { $0.userID == ownerID }
        data.orbitRoutes.removeAll { $0.userID == ownerID }
        data.orbitShoes.removeAll { $0.userID == ownerID }
        if !isDeveloperSandbox { OrbitLocationManager.shared.cancel() }
        try await saveLocalSnapshot(operation: operation)

        var deletions: [(String, UUID, [String: UUID])] = []
        for row in posters { deletions.append(("orbit_posters", row.id, ["run_id": row.runID])) }
        for row in segments { deletions.append(("orbit_segments", row.id, ["route_id": row.routeID])) }
        for row in runs {
            let links = ["route_id": row.routeID, "campaign_session_id": row.campaignSessionID, "shoe_id": row.shoeID]
            deletions.append(("orbit_runs", row.id, links.compactMapValues { $0 }))
        }
        for row in campaignSessions {
            let links = ["campaign_id": row.campaignID, "completion_run_id": row.completionRunID]
            deletions.append(("orbit_campaign_sessions", row.id, links.compactMapValues { $0 }))
        }
        for row in campaigns { deletions.append(("orbit_campaigns", row.id, ["induction_id": row.inductionID])) }
        deletions += inductions.map { ("orbit_inductions", $0.id, [:]) }
        deletions += routes.map { ("orbit_routes", $0.id, [:]) }
        deletions += shoes.map { ("orbit_shoes", $0.id, [:]) }
        if let (table, id, links) = deletions.first {
            try requireCurrentAccountOperation(operation)
            // Queued together: a refresh or a closed app halfway must not bring the rest back.
            await persistDelete(
                table: table,
                id: id,
                links: links,
                dependents: deletions.dropFirst().map { .delete(table: $0.0, id: $0.1, links: $0.2) },
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
        }
        try requireCurrentAccountOperation(operation)
        alertMessage = "Orbit data deleted for this profile."
    }

    func saveOrbitRun(
        ownerID: UUID,
        mission: String,
        startedAt: Date,
        endedAt: Date,
        samples: [OrbitLocationSample],
        distanceM: Double,
        movingSeconds: TimeInterval,
        pauses: [OrbitPauseInterval] = [],
        manualLapsM: [Double] = [],
        routeID: UUID? = nil,
        campaignSessionID: UUID? = nil,
        shoeID: UUID? = nil,
        operation: AccountOperationLease
    ) async throws -> OrbitRunRecord? {
        try requireCurrentAccountOperation(operation)
        guard let profile,
              ownerID == operation.ownerID,
              profile.userID == operation.ownerID else { throw CancellationError() }
        // A new plan can have replaced the session while the run was recorded. The run is kept without it.
        let campaignSessionID = campaignSessionID.flatMap { id in
            data.orbitCampaignSessions.contains { $0.id == id && $0.userID == operation.ownerID } ? id : nil
        }
        let metrics = OrbitRunMetricsEngine.calculate(
            samples: samples,
            elapsedSeconds: endedAt.timeIntervalSince(startedAt) - pauses.seconds(from: startedAt, through: endedAt),
            movingSeconds: movingSeconds,
            pauses: pauses,
            weightKG: data.weighedProfile()?.weightKG ?? profile.weightKG
        )
        let sampleJSON = metrics.acceptedSamples.map { sample in
            JSONValue.object([
                "lat": .number(sample.latitude),
                "lng": .number(sample.longitude),
                "elevation_m": sample.altitude.isFinite ? .number(sample.altitude) : .null,
                "recorded_at": .number(sample.timestamp.timeIntervalSince1970 * 1_000),
                "accuracy_m": .number(sample.horizontalAccuracy),
                "heart_rate_bpm": .null,
                "cadence_spm": .null
            ])
        }
        let runID = UUID()
        let now = Date().ISO8601Format()
        let run = OrbitRunRecord(
            id: runID, userID: profile.userID,
            clientIdempotencyKey: "ios-run-\(runID.uuidString.lowercased())",
            localDate: startedAt.apexDateKey,
            startedAt: startedAt.ISO8601Format(), endedAt: endedAt.ISO8601Format(),
            mission: mission, routeID: routeID, campaignSessionID: campaignSessionID, shoeID: shoeID,
            samples: sampleJSON,
            pauses: pauses.map(\.json),
            manualLapsM: manualLapsM.map { .number($0) },
            metrics: metrics.json,
            checkIn: [
                "perceived_effort": .null,
                "legs": .null,
                "discomfort": .null,
                "note": .string("")
            ], nutritionAdjustmentAppliedAt: nil,
            status: "completed", createdAt: now, updatedAt: now
        )
        try requireCurrentAccountOperation(operation)
        data.orbitRuns.insert(run, at: 0)
        await persistUpsert(
            run,
            table: "orbit_runs",
            onConflict: "user_id,client_idempotency_key",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        if let campaignSessionID,
           let index = data.orbitCampaignSessions.firstIndex(where: {
               $0.id == campaignSessionID && $0.userID == operation.ownerID
           }) {
            data.orbitCampaignSessions[index].status = "completed"
            data.orbitCampaignSessions[index].completionRunID = runID
            data.orbitCampaignSessions[index].updatedAt = now
            await persistUpsert(
                data.orbitCampaignSessions[index],
                table: "orbit_campaign_sessions",
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }
        try await integrateOrbitRun(run, operation: operation)
        try requireCurrentAccountOperation(operation)
        return run
    }

    func updateOrbitRunCheckIn(
        _ run: OrbitRunRecord,
        perceivedEffort: Int?,
        legs: String?,
        discomfort: String?,
        note: String,
        operation: AccountOperationLease
    ) async throws -> OrbitRunRecord {
        try requireCurrentAccountOperation(operation)
        guard run.userID == operation.ownerID else { throw CancellationError() }
        let updated = OrbitRunRecord(
            id: run.id,
            userID: run.userID,
            clientIdempotencyKey: run.clientIdempotencyKey,
            localDate: run.localDate,
            startedAt: run.startedAt,
            endedAt: run.endedAt,
            mission: run.mission,
            routeID: run.routeID,
            campaignSessionID: run.campaignSessionID,
            shoeID: run.shoeID,
            samples: run.samples,
            pauses: run.pauses,
            manualLapsM: run.manualLapsM,
            metrics: run.metrics,
            checkIn: [
                "perceived_effort": perceivedEffort.map { .number(Double($0)) } ?? .null,
                "legs": legs.map { .string($0) } ?? .null,
                "discomfort": discomfort.map { .string($0) } ?? .null,
                "note": .string(note.trimmingCharacters(in: .whitespacesAndNewlines))
            ],
            nutritionAdjustmentAppliedAt: run.nutritionAdjustmentAppliedAt,
            status: run.status,
            createdAt: run.createdAt,
            updatedAt: Date().ISO8601Format()
        )
        try requireCurrentAccountOperation(operation)
        if let index = data.orbitRuns.firstIndex(where: {
            $0.id == run.id && $0.userID == operation.ownerID
        }) {
            data.orbitRuns[index] = updated
        }
        await persistUpsert(
            updated,
            table: "orbit_runs",
            onConflict: "user_id,client_idempotency_key",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        try await adaptCampaignAfterRun(updated, operation: operation)
        try requireCurrentAccountOperation(operation)
        return updated
    }

    func applyOrbitNutritionAdjustment(
        to run: OrbitRunRecord,
        foodSuggestion: OrbitFoodMemorySuggestion?,
        operation: AccountOperationLease
    ) async throws -> OrbitRunRecord {
        try requireCurrentAccountOperation(operation)
        guard let profile, run.userID == operation.ownerID,
              profile.userID == operation.ownerID,
              run.nutritionAdjustmentAppliedAt == nil
        else { return run }
        let adjustment = OrbitIntegrations.nutritionAdjustment(
            run: run, weightKG: data.weighedProfile()?.weightKG ?? profile.weightKG
        )
        guard adjustment.kcal > 0 else { return run }

        guard let draft = OrbitIntegrations.nutritionMealDraft(run: run, suggestion: foodSuggestion) else {
            try requireCurrentAccountOperation(operation)
            alertMessage = "Choose one of your saved foods before applying this Orbit adjustment."
            return run
        }
        do {
            try await saveStructuredMeal(draft, operation: operation)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try requireCurrentAccountOperation(operation)
            alertMessage = "The Orbit food adjustment was not applied. Please try again."
            return run
        }

        try requireCurrentAccountOperation(operation)
        let updated = OrbitRunRecord(
            id: run.id, userID: run.userID, clientIdempotencyKey: run.clientIdempotencyKey,
            localDate: run.localDate, startedAt: run.startedAt, endedAt: run.endedAt,
            mission: run.mission, routeID: run.routeID, campaignSessionID: run.campaignSessionID,
            shoeID: run.shoeID, samples: run.samples, pauses: run.pauses,
            manualLapsM: run.manualLapsM, metrics: run.metrics, checkIn: run.checkIn,
            nutritionAdjustmentAppliedAt: Date().ISO8601Format(), status: run.status,
            createdAt: run.createdAt, updatedAt: Date().ISO8601Format()
        )
        if let index = data.orbitRuns.firstIndex(where: { $0.id == run.id && $0.userID == operation.ownerID }) {
            data.orbitRuns[index] = updated
        }
        await persistUpsert(
            updated,
            table: "orbit_runs",
            onConflict: "user_id,client_idempotency_key",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        return updated
    }

    func saveOrbitInduction(
        _ induction: OrbitInduction,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard induction.userID == operation.ownerID else { throw CancellationError() }
        if let index = data.orbitInductions.firstIndex(where: {
            $0.id == induction.id && $0.userID == operation.ownerID
        }) {
            data.orbitInductions[index] = induction
        } else {
            data.orbitInductions.insert(induction, at: 0)
        }
        await persistUpsert(
            induction,
            table: "orbit_inductions",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func completeOrbitInduction(
        _ induction: OrbitInduction,
        operation: AccountOperationLease
    ) async throws -> OrbitCampaign {
        try requireCurrentAccountOperation(operation)
        guard induction.userID == operation.ownerID else { throw CancellationError() }
        try await saveOrbitInduction(induction, operation: operation)
        try requireCurrentAccountOperation(operation)
        let generated = OrbitCampaignEngine.createCampaign(
            induction: induction,
            programDays: TrainingInduction.activeProgramDays(in: data, userID: operation.ownerID),
            events: data.events.filter { $0.userID == operation.ownerID }
        )
        guard generated.campaign.userID == operation.ownerID,
              generated.sessions.allSatisfy({ $0.userID == operation.ownerID })
        else { throw CancellationError() }
        let plan = OrbitCampaignEngine.replacePlan(
            data.orbitCampaignSessions.filter { $0.userID == operation.ownerID },
            with: generated.sessions
        )
        let closed = data.orbitCampaigns.compactMap { campaign -> OrbitCampaign? in
            guard campaign.userID == operation.ownerID, campaign.id != generated.campaign.id,
                  campaign.status == "active" else { return nil }
            var closed = campaign
            closed.status = "completed"
            closed.updatedAt = generated.campaign.updatedAt
            return closed
        }
        try await saveCampaignBundle(
            generated.campaign, sessions: plan.planned,
            closing: closed, removing: plan.removed, operation: operation
        )
        return generated.campaign
    }

    func markOrbitCampaignSessionMissed(
        _ session: OrbitCampaignSession,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard session.userID == operation.ownerID,
              let campaign = data.orbitCampaigns.first(where: {
                  $0.id == session.campaignID && $0.userID == operation.ownerID
              }) else { throw CancellationError() }
        let bundle = OrbitCampaignEngine.adaptAfterMissed(
            campaign: campaign,
            sessions: data.orbitCampaignSessions.filter {
                $0.campaignID == campaign.id && $0.userID == operation.ownerID
            },
            missedID: session.id
        )
        try await saveCampaignBundle(
            bundle.campaign,
            sessions: bundle.sessions,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
    }

    func chooseOrbitCampaignVersion(
        _ session: OrbitCampaignSession,
        useOriginal: Bool,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard session.userID == operation.ownerID,
              let campaignIndex = data.orbitCampaigns.firstIndex(where: {
                  $0.id == session.campaignID && $0.userID == operation.ownerID
              }) else { throw CancellationError() }
        var updatedSession = session
        if useOriginal { updatedSession.adapted = updatedSession.original }
        updatedSession.userOverride = true
        if useOriginal { updatedSession.adaptationReason = "User kept the original prescription." }
        updatedSession.updatedAt = Date().ISO8601Format()
        if let index = data.orbitCampaignSessions.firstIndex(where: {
            $0.id == session.id && $0.userID == operation.ownerID
        }) {
            data.orbitCampaignSessions[index] = updatedSession
        }

        var campaign = data.orbitCampaigns[campaignIndex]
        campaign.adaptations = campaign.adaptations.map { value in
            guard case .object(var object) = value,
                  object["session_id"]?.stringValue == session.id.uuidString.lowercased()
            else { return value }
            object["accepted"] = .bool(useOriginal == false)
            return .object(object)
        }
        campaign.updatedAt = Date().ISO8601Format()
        data.orbitCampaigns[campaignIndex] = campaign
        await persistUpsert(
            updatedSession,
            table: "orbit_campaign_sessions",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        await persistUpsert(
            campaign,
            table: "orbit_campaigns",
            onConflict: "user_id,client_idempotency_key",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func saveOrbitRoute(
        _ candidate: OrbitRouteCandidate,
        name: String,
        mission: String,
        surface: String,
        shape: String,
        operation: AccountOperationLease
    ) async throws -> OrbitRouteRecord? {
        try requireCurrentAccountOperation(operation)
        let id = UUID()
        let now = Date().ISO8601Format()
        let points = candidate.points.map { point in
            JSONValue.object([
                "lat": .number(point.lat),
                "lng": .number(point.lng),
                "elevation_m": point.elevationM.map { .number($0) } ?? .null
            ])
        }
        let route = OrbitRouteRecord(
            id: id,
            userID: operation.ownerID,
            clientIdempotencyKey: "ios-route-\(id.uuidString.lowercased())",
            name: name,
            note: candidate.explanation,
            points: points,
            distanceM: candidate.distanceM,
            elevationGainM: candidate.elevationGainM,
            surface: surface,
            terrain: candidate.terrain,
            shape: shape,
            navigationComplexity: candidate.navigationComplexity,
            familiarityPercent: nil,
            favourite: false,
            rating: nil,
            missionTags: [mission.lowercased().replacingOccurrences(of: " ", with: "_")],
            preferredSections: [],
            avoidedSections: [],
            provider: "BRouter and OpenStreetMap",
            attribution: "Route data © OpenStreetMap contributors · routing by BRouter",
            createdAt: now,
            updatedAt: now
        )
        data.orbitRoutes.insert(route, at: 0)
        await persistUpsert(
            route,
            table: "orbit_routes",
            onConflict: "user_id,client_idempotency_key",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        return route
    }

    func updateOrbitRoute(
        _ route: OrbitRouteRecord,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard route.userID == operation.ownerID else { throw CancellationError() }
        var updated = route
        updated.updatedAt = Date().ISO8601Format()
        data.orbitRoutes.removeAll {
            $0.id == updated.id && $0.userID == operation.ownerID
        }
        data.orbitRoutes.insert(updated, at: 0)
        await persistUpsert(
            updated,
            table: "orbit_routes",
            onConflict: "user_id,client_idempotency_key",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func duplicateOrbitRoute(
        _ route: OrbitRouteRecord,
        operation: AccountOperationLease
    ) async throws -> OrbitRouteRecord? {
        try requireCurrentAccountOperation(operation)
        guard route.userID == operation.ownerID else { throw CancellationError() }
        var copy = route
        let id = UUID()
        let now = Date().ISO8601Format()
        copy = OrbitRouteRecord(
            id: id,
            userID: operation.ownerID,
            clientIdempotencyKey: "ios-route-\(id.uuidString.lowercased())",
            name: "\(route.name) \(LanguageState.shared.text("copy"))",
            note: route.note,
            points: route.points,
            distanceM: route.distanceM,
            elevationGainM: route.elevationGainM,
            surface: route.surface,
            terrain: route.terrain,
            shape: route.shape,
            navigationComplexity: route.navigationComplexity,
            familiarityPercent: route.familiarityPercent,
            favourite: false,
            rating: route.rating,
            missionTags: route.missionTags,
            preferredSections: route.preferredSections,
            avoidedSections: route.avoidedSections,
            provider: route.provider,
            attribution: route.attribution,
            createdAt: now,
            updatedAt: now
        )
        data.orbitRoutes.insert(copy, at: 0)
        await persistUpsert(
            copy,
            table: "orbit_routes",
            onConflict: "user_id,client_idempotency_key",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
        return copy
    }

    func saveOrbitShoe(
        id: UUID? = nil,
        name: String,
        brand: String,
        firstUseDate: Date,
        surfaces: [String],
        notes: String,
        archived: Bool = false,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let identifier = id ?? UUID()
        let existing = data.orbitShoes.first {
            $0.id == identifier && $0.userID == operation.ownerID
        }
        if id != nil, existing == nil { throw CancellationError() }
        let now = Date().ISO8601Format()
        let shoe = OrbitShoe(
            id: identifier,
            userID: operation.ownerID,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            brand: brand.trimmingCharacters(in: .whitespacesAndNewlines),
            firstUseDate: firstUseDate.apexDateKey,
            preferredSurfaces: surfaces,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            archived: archived,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )
        data.orbitShoes.removeAll {
            $0.id == identifier && $0.userID == operation.ownerID
        }
        data.orbitShoes.append(shoe)
        await persistUpsert(
            shoe,
            table: "orbit_shoes",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func archiveOrbitShoe(
        _ shoe: OrbitShoe,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard shoe.userID == operation.ownerID else { throw CancellationError() }
        try await saveOrbitShoe(
            id: shoe.id,
            name: shoe.name,
            brand: shoe.brand,
            firstUseDate: ISO8601DateFormatter.apexDateOnly.date(from: shoe.firstUseDate) ?? .now,
            surfaces: shoe.preferredSurfaces,
            notes: shoe.notes,
            archived: true,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
    }

    func saveOrbitSegment(
        route: OrbitRouteRecord,
        name: String,
        startDistanceM: Int,
        endDistanceM: Int,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard route.userID == operation.ownerID,
              endDistanceM > startDistanceM else { throw CancellationError() }
        let now = Date().ISO8601Format()
        let segment = OrbitSegment(
            id: UUID(), userID: operation.ownerID, routeID: route.id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            startDistanceM: max(0, startDistanceM),
            endDistanceM: min(route.distanceM, endDistanceM),
            createdAt: now, updatedAt: now
        )
        data.orbitSegments.append(segment)
        await persistUpsert(
            segment,
            table: "orbit_segments",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func saveOrbitPosterMetadata(
        run: OrbitRunRecord,
        style: String,
        privacyTrimM: Int,
        includeHeartRate: Bool,
        note: String,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard run.userID == operation.ownerID else { throw CancellationError() }
        let poster = OrbitPoster(
            id: UUID(), userID: operation.ownerID, runID: run.id,
            style: style, privacyTrimM: max(0, privacyTrimM),
            includeHeartRate: includeHeartRate,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: Date().ISO8601Format()
        )
        data.orbitPosters.insert(poster, at: 0)
        await persistUpsert(
            poster,
            table: "orbit_posters",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    private func adaptCampaignAfterRun(
        _ run: OrbitRunRecord,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard run.userID == operation.ownerID else { throw CancellationError() }
        guard let campaignSessionID = run.campaignSessionID,
              let completedSession = data.orbitCampaignSessions.first(where: {
                  $0.id == campaignSessionID && $0.userID == operation.ownerID
              }),
              let campaign = data.orbitCampaigns.first(where: {
                  $0.id == completedSession.campaignID && $0.userID == operation.ownerID
              })
        else { return }
        let currentSessions = data.orbitCampaignSessions.filter {
            $0.campaignID == campaign.id && $0.userID == operation.ownerID
        }
        let bundle = OrbitCampaignEngine.adaptAfterRun(
            campaign: campaign,
            sessions: currentSessions,
            run: run
        )
        guard bundle.campaign != campaign || bundle.sessions != currentSessions else { return }
        try await saveCampaignBundle(
            bundle.campaign,
            sessions: bundle.sessions,
            operation: operation
        )
        try requireCurrentAccountOperation(operation)
    }

    private func integrateOrbitRun(
        _ run: OrbitRunRecord,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let profile,
              profile.userID == operation.ownerID,
              run.userID == operation.ownerID else { throw CancellationError() }
        let distanceKM = max(0, (run.metrics["distance_m"]?.numberValue ?? 0) / 1_000)
        let durationMinutes = max(1, Int(((run.metrics["moving_s"]?.numberValue ?? 0) / 60).rounded()))
        let id = APEXStableID.scopedUUID(
            namespace: "activity-log:orbit:\(run.id.uuidString.lowercased())",
            date: run.localDate,
            userID: operation.ownerID
        )
        let activity = ActivityLog(
            id: id, userID: operation.ownerID, date: run.localDate,
            typeID: "jog-run", quantity: 1,
            durationMinutes: durationMinutes, distanceKM: distanceKM,
            watchKcal: nil,
            computedKcal: ((data.weighedProfile()?.weightKG ?? profile.weightKG) * distanceKM).rounded(),
            source: "orbit", reconciled: true,
            createdAt: run.createdAt, updatedAt: run.updatedAt
        )
        data.activityLogs = OrbitIntegrations.reconciledActivityLogs(
            existing: data.activityLogs,
            generated: activity
        )
        await persistUpsert(
            activity,
            table: "activity_logs",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)

        let healthAlreadyRepresentsRun = OrbitIntegrations.healthWorkoutRepresentsRun(
            data.importedActivities,
            ownerID: operation.ownerID,
            localDate: run.localDate,
            durationMinutes: durationMinutes,
            startedAt: run.startedAt
        )
        if healthAlreadyRepresentsRun == false {
            let importedID = APEXStableID.orbitStandInID(runID: run.id, userID: operation.ownerID)
            let imported = ImportedActivity(
                id: importedID, userID: operation.ownerID, date: run.localDate,
                kind: "endurance",
                activity: "APEX Orbit: \(run.mission.replacingOccurrences(of: "_", with: " "))",
                durationMinutes: durationMinutes,
                source: "APEX Orbit"
            )
            data.importedActivities.removeAll { $0.id == importedID }
            data.importedActivities.append(imported)
            await persistUpsert(
                imported,
                table: "imported_activities",
                ownerID: operation.ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }

        try requireCurrentAccountOperation(operation)
        let dayLogs = data.activityLogs.filter {
            $0.userID == operation.ownerID && $0.date == run.localDate
        }
        let targets = EnergyEngine.targets(
            profile: data.weighedProfile() ?? profile,
            logs: dayLogs,
            catalog: data.activityTypes,
            planContext: NutritionGoalPolicy.context(from: data.settings),
            settings: data.settings,
            wearableActiveCalories: WearableActivityRecord.activeCalories(
                on: run.localDate,
                settings: data.settings,
                ownerID: operation.ownerID
            )
        )
        let existing = data.dailyLogs.first {
            $0.userID == operation.ownerID && $0.date == run.localDate
        }
        let daily = DailyLog(
            id: existing?.id ?? APEXStableID.scopedUUID(
                namespace: "daily-log",
                date: run.localDate,
                userID: operation.ownerID
            ),
            userID: operation.ownerID, date: run.localDate,
            kcal: existing?.kcal, proteinG: existing?.proteinG,
            fatG: existing?.fatG, carbsG: existing?.carbsG,
            waterL: existing?.waterL ?? 0,
            estimatedTDEE: targets.tdee, computedPAL: targets.pal,
            activityMode: "precise", weightKG: existing?.weightKG,
            nutritionSource: existing?.nutritionSource ?? "manual",
            manualKcal: existing?.manualKcal, manualProteinG: existing?.manualProteinG,
            manualFatG: existing?.manualFatG, manualCarbsG: existing?.manualCarbsG
        )
        await updateDailyLog(
            daily, fields: .activity,
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    private func saveCampaignBundle(
        _ campaign: OrbitCampaign,
        sessions: [OrbitCampaignSession],
        closing closed: [OrbitCampaign] = [],
        removing removed: [OrbitCampaignSession] = [],
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard campaign.userID == operation.ownerID,
              (sessions + removed).allSatisfy({ $0.userID == operation.ownerID }),
              closed.allSatisfy({ $0.userID == operation.ownerID }) else {
            throw CancellationError()
        }
        let dependents = try sessions.map {
            try OfflineOperation.upsert($0, table: "orbit_campaign_sessions", onConflict: nil)
        } + closed.map {
            try OfflineOperation.upsert($0, table: "orbit_campaigns", onConflict: "user_id,client_idempotency_key")
        } + removed.map {
            OfflineOperation.delete(table: "orbit_campaign_sessions", id: $0.id, links: ["campaign_id": $0.campaignID])
        }
        let campaigns = [campaign] + closed
        let campaignIDs = Set(campaigns.map(\.id))
        data.orbitCampaigns.removeAll { campaignIDs.contains($0.id) }
        data.orbitCampaigns.insert(contentsOf: campaigns, at: 0)
        let ids = Set((sessions + removed).map(\.id))
        data.orbitCampaignSessions.removeAll { ids.contains($0.id) }
        data.orbitCampaignSessions.append(contentsOf: sessions)
        await persistUpsert(
            campaign,
            table: "orbit_campaigns",
            onConflict: "user_id,client_idempotency_key",
            dependents: dependents,
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    // Save a custom session. Saving the same weekday twice replaces that day
    // rather than stacking a second one, matching the web builder.
    @discardableResult
    func installRecoveryPlan(
        target: RecoveryPlanner.Target,
        source: RecoveryPlanner.Source,
        startDate: String,
        operation: AccountOperationLease
    ) async throws -> Int {
        try requireCurrentAccountOperation(operation)
        guard coachClientPolicy.canCreateCustomWorkouts else {
            if accountOperationIsCurrent(operation) {
                alertMessage = LanguageState.shared.text("Ask your coach to add recovery sessions to your plan.")
            }
            return 0
        }
        guard let profile, profile.userID == operation.ownerID else {
            throw CancellationError()
        }
        let ownerID = operation.ownerID
        let result = RecoveryPlanner.build(
            data: data,
            ownerID: ownerID,
            startDate: startDate,
            target: target,
            source: source
        )
        guard !result.days.isEmpty else {
            if accountOperationIsCurrent(operation) {
                alertMessage = LanguageState.shared.text("Build or restore a current Fitness Plan before adding recovery sessions.")
            }
            return 0
        }
        guard result.days.allSatisfy({ $0.userID == ownerID }),
              result.exercises.allSatisfy({ $0.userID == ownerID }) else {
            throw CancellationError()
        }

        let usedDayIDs = Set(data.workoutSessions
            .filter { $0.userID == ownerID }
            .map(\.programDayID))
        let deactivated = RecoveryPlanner.futureRowsToDeactivate(
            data.programDays.filter { $0.userID == ownerID },
            ownerID: ownerID,
            target: target,
            today: startDate,
            protectedDayIDs: usedDayIDs
        )
        for row in deactivated {
            if let index = data.programDays.firstIndex(where: {
                $0.id == row.id && $0.userID == ownerID
            }) {
                data.programDays[index] = row
            }
        }
        data.programDays.append(contentsOf: result.days)
        data.exercises.append(contentsOf: result.exercises)

        for row in deactivated {
            await persistUpsert(
                row,
                table: "program_days",
                ownerID: ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }
        for row in result.days {
            await persistUpsert(
                row,
                table: "program_days",
                ownerID: ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }
        for row in result.exercises {
            await persistUpsert(
                row,
                table: "exercises",
                ownerID: ownerID,
                expectedAccountToken: operation.generation
            )
            try requireCurrentAccountOperation(operation)
        }
        try requireCurrentAccountOperation(operation)
        alertMessage = LanguageState.shared.text("Recovery sessions added to your calendar.")
        return result.days.count
    }

    func saveCustomWorkout(
        name: String,
        weekday: Int,
        estimatedMinutes: Int,
        sessionMode: WorkoutSessionMode,
        picks: [CustomWorkoutBuilder.Pick],
        editingDayID: UUID? = nil,
        confirmedReplacementDayIDs: Set<UUID> = [],
        operation: AccountOperationLease
    ) async throws -> CustomWorkoutLifecycle.SaveOutcome {
        try requireCurrentAccountOperation(operation)
        guard coachClientPolicy.canCreateCustomWorkouts else {
            if accountOperationIsCurrent(operation) {
                alertMessage = LanguageState.shared.text("Coach-sponsored accounts follow the coach plan. An individual subscription keeps custom workouts available.")
            }
            return .denied
        }
        guard let mutationToken = beginCustomWorkoutMutation() else { return .denied }
        defer { finishCustomWorkoutMutation(mutationToken) }
        guard let profile, profile.userID == operation.ownerID else {
            throw CancellationError()
        }
        let userID = operation.ownerID

        let change: CustomWorkoutLifecycle.SaveChange
        do {
            change = try CustomWorkoutLifecycle.prepareSave(
                in: data,
                ownerID: userID,
                request: CustomWorkoutLifecycle.SaveRequest(
                    name: name,
                    weekday: weekday,
                    estimatedMinutes: estimatedMinutes,
                    sessionMode: sessionMode,
                    picks: picks,
                    editingDayID: editingDayID,
                    confirmedReplacementDayIDs: confirmedReplacementDayIDs
                )
            )
        } catch CustomWorkoutLifecycle.Error.replacementConfirmationRequired(let dayIDs) {
            return .replacementConfirmationRequired(dayIDs)
        }

        let remoteBundle: (parent: OfflineOperation, dependents: [OfflineOperation])?
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            remoteBundle = nil
        } else {
            let parent = try OfflineOperation.upsert(
                change.program,
                table: "programs",
                onConflict: nil
            )
            var dependents = try change.deactivatedDays.map {
                try OfflineOperation.upsert($0, table: "program_days", onConflict: nil)
            }
            dependents.append(
                try OfflineOperation.upsert(change.day, table: "program_days", onConflict: nil)
            )
            dependents.append(contentsOf: try change.exercises.map {
                try OfflineOperation.upsert($0, table: "exercises", onConflict: nil)
            })
            dependents.append(contentsOf: change.staleExerciseIDs.map {
                OfflineOperation.delete(table: "exercises", id: $0)
            })
            remoteBundle = (parent, dependents)
        }

        /* Persist a delta merged over the latest observable dashboard. If an
           unrelated same-account mutation lands while disk or outbox I/O is
           suspended, repeat against that newer snapshot instead of publishing
           stale nutrition, hydration, Health or Avatar state. */
        let committed = try await CustomWorkoutLifecycle.persistMutation(
            snapshot: { (self.dashboardMutationRevision, self.data) },
            merge: { change.merging(into: $0) },
            requireCurrent: { try self.requireCurrentAccountOperation(operation) },
            saveDashboard: { proposed in
                try await self.offlineStore.saveDashboard(proposed, for: userID)
            },
            enqueue: {
                if let remoteBundle {
                    try await self.offlineStore.enqueue(
                        parent: remoteBundle.parent,
                        dependents: remoteBundle.dependents,
                        for: userID
                    )
                }
            }
        )
        /* There is deliberately no suspension between the stable revision
           check above and publication here. */
        try requireCurrentAccountOperation(operation)
        data = committed
        let count = try? await offlineStore.pendingOperations(for: userID).count
        if accountOperationIsCurrent(operation), let count {
            pendingSyncCount = count
        }
        Task { @MainActor [weak self] in
            guard let self, self.accountOperationIsCurrent(operation) else { return }
            await self.flushPendingChanges(for: userID)
        }
        return .saved
    }

    @discardableResult
    func archiveCustomWorkout(
        dayID: UUID,
        operation: AccountOperationLease
    ) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        guard coachClientPolicy.canCreateCustomWorkouts else {
            if accountOperationIsCurrent(operation) {
                alertMessage = LanguageState.shared.text("Coach-sponsored accounts follow the coach plan. An individual subscription keeps custom workouts available.")
            }
            return false
        }
        guard let mutationToken = beginCustomWorkoutMutation() else { return false }
        defer { finishCustomWorkoutMutation(mutationToken) }
        let change = try CustomWorkoutLifecycle.prepareArchive(
            dayID: dayID,
            in: data,
            ownerID: operation.ownerID
        )
        let remoteOperation: OfflineOperation?
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            remoteOperation = nil
        } else {
            remoteOperation = try OfflineOperation.upsert(
                change.day,
                table: "program_days",
                onConflict: nil
            )
        }
        let committed = try await CustomWorkoutLifecycle.persistMutation(
            snapshot: { (self.dashboardMutationRevision, self.data) },
            merge: { change.merging(into: $0) },
            requireCurrent: { try self.requireCurrentAccountOperation(operation) },
            saveDashboard: { proposed in
                try await self.offlineStore.saveDashboard(proposed, for: operation.ownerID)
            },
            enqueue: {
                if let remoteOperation {
                    try await self.offlineStore.enqueue(remoteOperation, for: operation.ownerID)
                }
            }
        )
        try requireCurrentAccountOperation(operation)
        data = committed
        let count = try? await offlineStore.pendingOperations(for: operation.ownerID).count
        if accountOperationIsCurrent(operation), let count {
            pendingSyncCount = count
        }
        Task { @MainActor [weak self] in
            guard let self, self.accountOperationIsCurrent(operation) else { return }
            await self.flushPendingChanges(for: operation.ownerID)
        }
        return true
    }

    /*
     * Save a session that was not on the plan. An edit reuses the rows it
     * replaces so the workout never briefly reads as empty, and the parents are
     * written before the stale rows are removed.
     */
    func saveManualWorkout(
        date: String,
        title: String,
        exercises: [ManualWorkout.ExerciseDraft],
        draftID: UUID,
        editing sessionID: UUID? = nil,
        recording recordingID: UUID? = nil,
        operation: AccountOperationLease
    ) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        guard coachClientPolicy.canCreateCustomWorkouts else {
            if accountOperationIsCurrent(operation) {
                alertMessage = LanguageState.shared.text("Coach-sponsored accounts follow the coach plan. An individual subscription keeps custom workouts available.")
            }
            return false
        }
        guard let profile, profile.userID == operation.ownerID else {
            throw CancellationError()
        }
        let userID = operation.ownerID

        let valid = !exercises.isEmpty && exercises.allSatisfy { draft in
            if let treadmill = draft.treadmill {
                return treadmill.durationMinutes > 0 && treadmill.distanceKM > 0
            }
            let descriptor = ExerciseLogging.descriptor(
                movementNamed: draft.name,
                movementID: draft.movementID
            )
            return descriptor.isSupported && !draft.sets.isEmpty && draft.sets.allSatisfy {
                ManualWorkout.hasFacts($0, descriptor: descriptor)
            }
        }
        let now = Date()
        let today = data.accountDay(at: now)
        guard valid, WorkoutReceipt.canComplete(on: date, today: today) else { return false }
        let usable = exercises

        let (program, day) = ManualWorkout.receiptParents(in: data, ownerID: userID)
        let receiptID = sessionID ?? draftID
        let existingSession = data.workoutSessions.first { $0.id == receiptID && $0.userID == userID }
        if sessionID != nil && existingSession == nil { return false }
        if let existingSession, ManualWorkout.title(fromNotes: existingSession.notes) == nil { return false }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = data.accountTimeZone
        let offset = APEXDateMath.calendarDaysBetween(from: today, to: date)
        guard let localFinish = calendar.date(byAdding: .day, value: offset, to: now),
              data.accountDay(at: localFinish) == date else { return false }
        let finish = existingSession?.completedAt ?? formatter.string(from: localFinish)

        let workout = WorkoutSession(
            id: receiptID,
            userID: userID,
            date: date,
            programDayID: existingSession?.programDayID ?? day.id,
            isLite: existingSession?.isLite ?? false,
            isDeload: existingSession?.isDeload ?? false,
            isEventRecovery: existingSession?.isEventRecovery ?? false,
            completed: true,
            qualityScore: 1,
            startedAt: existingSession?.startedAt,
            completedAt: finish,
            notes: ManualWorkout.notes(title: title) + (existingSession?.notes
                .components(separatedBy: "\n").filter { $0.hasPrefix(WorkoutReceipt.timingMetadataPrefix) }
                .map { "\n" + $0 }.joined() ?? "")
        )

        let existingLogs = existingSession
            .map { session in
                data.workoutLogs.filter {
                    $0.userID == userID && $0.sessionID == session.id
                }
            } ?? []
        /* Chronology is the durable identity here: give every exercise its own
           minute so a movement repeated later in the session never collapses
           into its earlier occurrence. */
        let existingTimes = existingLogs.compactMap { formatter.date(from: $0.createdAt)?.timeIntervalSince1970 }
        let base = existingTimes.min() ?? localFinish.timeIntervalSince1970 - Double(max(0, usable.count - 1)) * 60

        let proposed = ManualWorkout.logs(
            userID: userID,
            sessionID: workout.id,
            exercises: usable,
            base: Date(timeIntervalSince1970: base),
            defaultRIRZero: defaultRIRZeroEnabled,
            existing: existingLogs
        )

        let reconciled = ManualWorkout.reconcile(existing: existingLogs, next: proposed)
        // The Watch recording the person kept attached is joined to the quick log: its start, finish and calories are the workout's.
        let recording = recordingID.flatMap { id in data.importedActivities.first { $0.id == id && $0.userID == userID } }
            .flatMap { WearableWorkoutLinking.explicitLink($0, to: workout) }

        func applyingReceipt(to current: DashboardData) -> DashboardData {
            var result = current
            if workout.programDayID == day.id {
                if !result.programs.contains(where: { $0.id == program.id }) { result.programs.append(program) }
                if !result.programDays.contains(where: { $0.id == day.id }) { result.programDays.append(day) }
            }
            result.workoutSessions.removeAll { $0.userID == userID && $0.id == workout.id }
            result.workoutSessions.append(workout)
            result.workoutLogs.removeAll { $0.userID == userID && $0.sessionID == workout.id }
            result.workoutLogs.append(contentsOf: reconciled.logs)
            if let recording, let index = result.importedActivities.firstIndex(where: { $0.id == recording.id }) {
                result.importedActivities[index] = recording
            }
            return result
        }

        if !isDeveloperSandbox && !APEXRuntimeEnvironment.usesLocalUITestFixture() {
            var writes: [OfflineOperation] = []
            if workout.programDayID == day.id {
                writes.append(try .upsert(program, table: "programs", onConflict: nil))
                writes.append(try .upsert(day, table: "program_days", onConflict: nil))
            }
            writes.append(try .upsert(workout, table: "workout_sessions", onConflict: nil))
            writes += try reconciled.logs.map { try .upsert($0, table: "workout_logs", onConflict: nil) }
            writes += reconciled.staleIDs.map { .delete(table: "workout_logs", id: $0) }
            if let recording {
                writes.append(try .upsert(recording, table: "imported_activities", onConflict: "user_id,healthkit_workout_id"))
            }
            try await offlineStore.enqueue(parent: writes[0], dependents: Array(writes.dropFirst()), for: userID)
            try requireCurrentAccountOperation(operation)
            try await offlineStore.saveDashboard(applyingReceipt(to: data), for: userID)
            try requireCurrentAccountOperation(operation)
        }
        data = applyingReceipt(to: data)
        if !isDeveloperSandbox && !APEXRuntimeEnvironment.usesLocalUITestFixture() {
            workoutSyncTask = Task { @MainActor [weak self] in
                guard let self, self.accountOperationIsCurrent(operation) else { return }
                await self.flushPendingChanges(for: userID)
            }
        }
        return true
    }

    // MARK: - Train together

    var trainTogetherClient: SupabaseClient? { isDeveloperSandbox ? nil : service.client }

    /// A code from a link or the welcome screen, kept until the room opens so it
    /// survives signing up and relaunching.
    /// It is kept for the account it was opened in, or for the next one that signs in.
    var pendingTrainTogetherCode: String? {
        didSet { PopUps.keepJoinCode(pendingTrainTogetherCode, for: authenticatedOwnerID, defaults: defaults) }
    }

    /// "Join a workout" asked for the code sheet without a code.
    var trainTogetherJoinRequested = false

    /// "Group workout" asked to open a room whose workout the wheel will choose.
    var trainTogetherStartRequested = false

    /// While any workout screen is open, an access change waits until it closes.
    var openWorkoutScreens = 0
    /// A workout on screen or a run that is not over. Access changes and everything that opens by itself wait for it.
    var isTraining: Bool { openWorkoutScreens > 0 || Self.isRunOpen }
    private static var isRunOpen: Bool {
        let recorder = OrbitLocationManager.shared
        return ![.idle, .finished].contains(recorder.state) && !recorder.isInterrupted
    }

    /// True once no run is being recorded any more, false when the wait was cancelled.
    private static func runHasEnded() async -> Bool {
        guard isRunOpen else { return true }
        do {
            repeat { try await Task.sleep(for: .seconds(5)) } while isRunOpen
            // The run that was just finished is saved first.
            try await Task.sleep(for: .seconds(2))
        } catch { return false }
        return true
    }

    /// The day the last save completed, until the page that shows it has played it.
    var dayMoment: Celebration.Moment? {
        didSet { if dayMoment == nil, oldValue != nil { dayMomentBegan = .now } }
    }
    /// When that page took it to play it.
    @ObservationIgnored private(set) var dayMomentBegan = Date.distantPast

    /// The reminder the person tapped. It waits here until the app is open for the account it belongs to.
    var reminderVisit: ReminderTopic?

    /// The account's data, loaded and allowed, for an answer that may just have started the app in the background.
    /// Newer data comes first, so a meal logged on the website is seen, but a slow network holds it for 8 seconds at most.
    func operationForReminder(ownerID: UUID) async throws -> AccountOperationLease {
        await loadForAnswer()
        guard accountAccessAllowsPrivateWork(for: ownerID), TrainingInduction.belongsToAccount(data, userID: ownerID),
              let operation = accountOperationLease() else { throw CancellationError() }
        return operation
    }

    /// `newest` false: what is on the phone is enough, and the server is not waited for.
    func loadForAnswer(newest: Bool = true) async {
        let loading = Task {
            let started = !bootstrapped
            let start = Task {
                if started { return await bootstrap() }
                // Started before the first unlock, as in onAppBecameActive.
                if route == .welcome, authenticatedOwnerID == nil, !isBusy, service.storedUserID != nil { await startAgain() }
            }
            // At Welcome there is no account on the phone yet that could answer.
            if newest || route == .welcome { await start.value }
            while route == .launching { try? await Task.sleep(for: .milliseconds(100)) }
            if newest, !started, !APEXRuntimeEnvironment.usesLocalUITestFixture() { await refresh(includeAccess: false) }
        }
        await loading.wait(atMost: 8)
        await readPlanMenu()
    }

    /// The account a spoken order is for, or the English sentence that says why there is none.
    func operationForOrder() -> Result<AccountOperationLease, OrderRefusal> {
        let loading = OrderRefusal(reason: "Your account is still loading. Try again in a moment.")
        guard let ownerID = authenticatedOwnerID else {
            return .failure(route == .launching ? loading : OrderRefusal(reason: "You are signed out of FITR MAX."))
        }
        let entitlements = EntitlementStore.shared
        guard accountAccessAllowsPrivateWork(for: ownerID) else {
            return .failure(entitlements.resolution == .resolving ? loading : OrderRefusal(reason: entitlements.recoverySentence))
        }
        switch route {
        case .portal:
            guard TrainingInduction.belongsToAccount(data, userID: ownerID), let operation = accountOperationLease() else { return .failure(loading) }
            return .success(operation)
        case .loadFailed: return .failure(OrderRefusal(reason: "Could not reach FITR MAX. Try again when you are online."))
        case .induction, .consent: return .failure(OrderRefusal(reason: "Your account is not set up yet."))
        default: return .failure(loading)
        }
    }

    /// Puts a joined room's workout into this account as an inactive day, so
    /// the normal player and the normal save run on it. Joining again rewrites
    /// the same rows.
    func installTrainTogetherDay(_ rows: TrainTogether.AnchorRows, operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        let userID = operation.ownerID
        guard rows.day.userID == userID, rows.exercises.allSatisfy({ $0.userID == userID }) else {
            throw CancellationError()
        }
        func merging(into current: DashboardData) -> DashboardData {
            var result = current
            if !result.programs.contains(where: { $0.id == rows.program.id }) { result.programs.append(rows.program) }
            result.programDays.removeAll { $0.id == rows.day.id }
            result.programDays.append(rows.day)
            result.exercises.removeAll { $0.programDayID == rows.day.id }
            result.exercises.append(contentsOf: rows.exercises)
            return result
        }
        guard !isDeveloperSandbox && !APEXRuntimeEnvironment.usesLocalUITestFixture() else {
            data = merging(into: data)
            return
        }
        let writes: [OfflineOperation] = [
            try .upsert(rows.program, table: "programs", onConflict: nil),
            try .upsert(rows.day, table: "program_days", onConflict: nil),
        ] + (try rows.exercises.map { try .upsert($0, table: "exercises", onConflict: nil) })
        let committed = try await CustomWorkoutLifecycle.persistMutation(
            snapshot: { (self.dashboardMutationRevision, self.data) },
            merge: merging(into:),
            requireCurrent: { try self.requireCurrentAccountOperation(operation) },
            saveDashboard: { proposed in try await self.offlineStore.saveDashboard(proposed, for: userID) },
            enqueue: {
                try await self.offlineStore.enqueue(parent: writes[0], dependents: Array(writes.dropFirst()), for: userID)
            }
        )
        try requireCurrentAccountOperation(operation)
        data = committed
        let count = try? await offlineStore.pendingOperations(for: userID).count
        if accountOperationIsCurrent(operation), let count { pendingSyncCount = count }
        Task { @MainActor [weak self] in
            guard let self, self.accountOperationIsCurrent(operation) else { return }
            await self.flushPendingChanges(for: userID)
        }
    }

    /*
     * Install a generated starter plan.
     *
     * This narrows every calendar to the generated days. The established
     * programme is not deleted and returns from Settings, but from the outside
     * it simply vanishes, which is indistinguishable from data loss. The caller
     * is responsible for confirming before this runs.
    */
    func installInductionPlan(
        _ input: TrainingInduction.Input,
        operation: AccountOperationLease
    ) async {
        if isDeveloperSandbox {
            guard accountOperationIsCurrent(operation), var settings = data.settings else { return }
            settings = TrainingInduction.protectingOriginalProgramme(settings, in: data)
            if TrainingInduction.hasRestorableOverlay(in: data) {
                settings = TrainingInduction.invalidatingPlanMetadata(settings,
                    additionalDayIDs: TrainingInduction.legacyGeneratedDayIDs(in: data, userID: operation.ownerID))
            }
            let plan = TrainingInduction.generate(userID: operation.ownerID, input: input,
                existingPrograms: data.programs, generationRevision: TrainingInduction.generationRevision(settings))
            settings = TrainingInduction.markingPendingPlan(settings, plan: plan)
            settings = TrainingInduction.Submission.answered(input).applyingAccountMetadata(to: settings, plan: plan)
            applyInductionPlan(plan, settings: settings)
            return
        }
        guard accountOperationIsCurrent(operation) else { return }
        guard !isBusy else { return }
        isBusy = true
        defer {
            if accountOperationIsCurrent(operation) { isBusy = false }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-first-run"),
           var settings = data.settings,
           settings.userID == operation.ownerID {
            settings = TrainingInduction.protectingOriginalProgramme(settings, in: data)
            if TrainingInduction.hasRestorableOverlay(in: data) {
                settings = TrainingInduction.invalidatingPlanMetadata(
                    settings,
                    additionalDayIDs: TrainingInduction.legacyGeneratedDayIDs(
                        in: data,
                        userID: settings.userID
                    )
                )
                data.settings = settings
            }
            let plan = TrainingInduction.generate(
                userID: settings.userID,
                input: input,
                existingPrograms: data.programs,
                generationRevision: TrainingInduction.generationRevision(settings)
            )
            settings = TrainingInduction.markingPendingPlan(settings, plan: plan)
            settings = TrainingInduction.Submission.answered(input)
                .applyingAccountMetadata(to: settings, plan: plan)
            applyInductionPlan(plan, settings: settings)
            return
        }
        #endif

        guard let userID = await service.currentUserID() else {
            guard accountOperationIsCurrent(operation) else { return }
            alertMessage = "Sign in again to build your plan."
            return
        }
        guard accountOperationIsCurrent(operation), userID == operation.ownerID else { return }
        serverSettings.savesPlan = true
        defer { serverSettings.savesPlan = false }
        do {
            var settings = try await service.createSettingsIfNeeded(userID: userID)
                .rebound(to: userID)
            try requireCurrentAccountOperation(operation)
            var saved = settings
            settings = TrainingInduction.protectingOriginalProgramme(settings, in: data)

            /* Archive the current overlay before saving its replacement. The
               revision is persisted first, so a failed retry reuses the same
               new IDs without overwriting rows referenced by workout history. */
            var current = data
            current.settings = settings
            if TrainingInduction.hasRestorableOverlay(in: current) {
                settings = TrainingInduction.invalidatingPlanMetadata(
                    settings,
                    additionalDayIDs: TrainingInduction.legacyGeneratedDayIDs(
                        in: current,
                        userID: userID
                    )
                )
                try await service.replay(.change(settings, from: saved, table: "settings"))
                try requireCurrentAccountOperation(operation)
                data.settings = settings
                saved = settings
                try await saveLocalSnapshot(operation: operation)
            }
            let plan = TrainingInduction.generate(
                userID: userID,
                input: input,
                existingPrograms: data.programs,
                generationRevision: TrainingInduction.generationRevision(settings)
            )
            settings = TrainingInduction.markingPendingPlan(settings, plan: plan)
            try await service.replay(.change(settings, from: saved, table: "settings"))
            try requireCurrentAccountOperation(operation)
            data.settings = settings
            saved = settings
            try await saveLocalSnapshot(operation: operation)
            try await service.saveInductionPlan(plan)
            try requireCurrentAccountOperation(operation)
            settings = TrainingInduction.Submission.answered(input)
                .applyingAccountMetadata(to: settings, plan: plan)
            try await service.replay(.change(settings, from: saved, table: "settings"))
            try requireCurrentAccountOperation(operation)
            serverSettings.savesPlan = false
            applyInductionPlan(plan, settings: settings)
            // A read that began before the save ended does not know the plan. It must not come last, and one more follows.
            dashboardShownAt = .now
            scheduleRealtimeRefresh(operation: operation)
            try await saveLocalSnapshot(operation: operation)
        } catch is CancellationError {
            return
        } catch {
            guard accountOperationIsCurrent(operation) else { return }
            showAlert(for: error)
        }
    }

    /// Finish the account boundary before the briefing opens Simple Mode.
    /// A settings-only Skip remains profileless; only the durable committed
    /// plan it later installs is sufficient evidence to repair the account.
    /// Deferring this until the final button also keeps the briefing stable
    /// while the portal changes from a settings identity to a full profile.
    func prepareCommittedPlanForPortal(operation: AccountOperationLease) async -> Bool {
        guard accountOperationIsCurrent(operation) else { return false }
        guard !isBusy else { return false }
        guard data.profile == nil else { return data.profile?.userID == operation.ownerID }
        guard let settings = data.settings,
              settings.userID == operation.ownerID,
              let bootstrap = TrainingInduction.missingProfileBootstrap(
                  in: data,
                  authenticatedUserID: settings.userID
              )
        else {
            alertMessage = "Your plan is not fully synced yet. Please try again."
            return false
        }

        isBusy = true
        defer {
            if accountOperationIsCurrent(operation) { isBusy = false }
        }

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-apex-ui-test-first-run") {
            var profile = APEXDebugFixture.dashboard(userID: bootstrap.userID).profile!
            profile.goal = Goal(rawValue: bootstrap.goal) ?? .maintain
            data.profile = profile
            return true
        }
        #endif

        if isDeveloperSandbox {
            var sample = DeveloperSandboxSamples.dashboard(ownerID: bootstrap.userID, name: "Sample").profile!
            sample.goal = Goal(rawValue: bootstrap.goal) ?? .maintain
            data.profile = sample
            return true
        }
        guard let authenticatedUserID = await service.currentUserID(),
              authenticatedUserID == bootstrap.userID,
              authenticatedUserID == operation.ownerID,
              accountOperationIsCurrent(operation)
        else {
            if accountOperationIsCurrent(operation) {
                alertMessage = "Sign in again to open your plan."
            }
            return false
        }
        do {
            try await refreshDashboard(expectedUserID: authenticatedUserID)
            try requireCurrentAccountOperation(operation)
            guard data.profile?.userID == authenticatedUserID else {
                alertMessage = "Your account setup is not complete yet. Please try again."
                return false
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard accountOperationIsCurrent(operation) else { return false }
            showAlert(for: error)
            return false
        }
    }

    private func applyInductionPlan(
        _ plan: TrainingInduction.GeneratedPlan,
        settings: UserSettings
    ) {
        data = TrainingInduction.applyingGeneratedPlan(plan, settings: settings, to: data)
    }

    /// Puts the original programme back and removes only generated overlay rows.
    func restoreOriginalProgramme(operation: AccountOperationLease) async {
        guard accountOperationIsCurrent(operation) else { return }
        guard !isBusy else { return }
        isBusy = true
        defer {
            if accountOperationIsCurrent(operation) { isBusy = false }
        }
        guard let userID = profile?.userID ?? data.settings?.userID,
              userID == operation.ownerID,
              TrainingInduction.canRestoreOriginalProgramme(in: data),
              let restoration = TrainingInduction.restoration(in: data, userID: userID),
              let settings = data.settings,
              let restoredSettings = restoration.dashboard.settings else { return }
        do {
            if !isDeveloperSandbox { try await service.replay(.change(restoredSettings, from: settings, table: "settings")) }
            try requireCurrentAccountOperation(operation)
            data = restoration.dashboard
            data.settings = restoredSettings
            try await saveLocalSnapshot(operation: operation)
        } catch is CancellationError {
            return
        } catch {
            guard accountOperationIsCurrent(operation) else { return }
            showAlert(for: error)
        }
    }

    /// The athlete confirmed a recording outside the guided timer, e.g. after a restart.
    @discardableResult
    func attachWatchRecording(_ recordingID: UUID, to sessionID: UUID,
                              operation: AccountOperationLease) async throws -> Bool {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        guard let workout = data.workoutSessions.first(where: {
            $0.id == sessionID && $0.userID == ownerID && $0.completed
        }), let selected = WearableWorkoutLinking.receiptRecordings(of: workout, in: data)
            .available.first(where: { $0.id == recordingID }),
            let linked = WearableWorkoutLinking.explicitLink(selected, to: workout) else { return false }

        let queued = !isDeveloperSandbox && !APEXRuntimeEnvironment.usesLocalUITestFixture()
        if queued {
            let write = try OfflineOperation.upsert(linked, table: "imported_activities",
                                                    onConflict: "user_id,healthkit_workout_id")
            try await offlineStore.enqueue(parent: write, dependents: [], for: ownerID)
            try requireCurrentAccountOperation(operation)
        }
        guard let index = data.importedActivities.firstIndex(where: {
            $0.id == selected.id && $0.userID == ownerID && $0.apexWorkoutSessionID == nil && $0.isVisibleInAPEX
        }) else { return false }
        data.importedActivities[index] = data.importedActivities[index].linkingToAPEXSession(sessionID)
        recomputeBrain()
        if queued { startWorkoutSync(operation) }
        return true
    }

    /// The person said these Watch recordings are not this workout. The pairs are kept in the account's settings,
    /// so no later import or read on any phone joins them again, and a stored join between them is undone.
    func separateWatchRecordings(
        _ recordingIDs: [UUID],
        from sessionID: UUID,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        let recordings = data.importedActivities.filter { $0.userID == ownerID && recordingIDs.contains($0.id) }
        guard !recordings.isEmpty, let before = data.settings?.rebound(to: ownerID) else { return }
        var settings = before
        var separated = settings.addons[WearableWorkoutLinking.separationsKey]?.objectValue ?? [:]
        for recording in recordings {
            let key = (recording.healthKitWorkoutID ?? recording.id).uuidString.lowercased()
            let sessions = Set((separated[key]?.arrayValue ?? []).compactMap(\.stringValue) + [sessionID.uuidString.lowercased()])
            separated[key] = .array(sessions.sorted().map { .string($0) })
        }
        settings.addons[WearableWorkoutLinking.separationsKey] = .object(separated)
        let unlinked = recordings.filter { $0.apexWorkoutSessionID == sessionID }.map { $0.linkingToAPEXSession(nil) }
        func separating(_ source: DashboardData) -> DashboardData {
            var result = source
            result.settings = settings
            for activity in unlinked {
                if let index = result.importedActivities.firstIndex(where: { $0.id == activity.id }) {
                    result.importedActivities[index] = activity
                }
            }
            return result
        }
        let queued = !unlinked.isEmpty && !isDeveloperSandbox && !APEXRuntimeEnvironment.usesLocalUITestFixture()
        if queued {
            // Queued behind any save that stored the join, so the join cannot land after it is undone.
            let writes = try unlinked.map {
                try OfflineOperation.upsert(UnlinkedImportedActivity(activity: $0), table: "imported_activities",
                                            onConflict: "user_id,healthkit_workout_id")
            }
            try await offlineStore.enqueue(parent: writes[0], dependents: Array(writes.dropFirst()), for: ownerID)
            try requireCurrentAccountOperation(operation)
        }
        data = separating(data)
        recomputeBrain()
        await persistUpsert(settings, from: before, table: "settings", onConflict: "user_id", ownerID: ownerID,
                            expectedAccountToken: operation.generation)
        try requireCurrentAccountOperation(operation)
        if queued { startWorkoutSync(operation) }
    }

    /// Store a rewritten predefined list, keyed so an edit to one meal on one
    /// goal never quietly rewrites the others. An emptied list falls back to
    /// the protocol default.
    func saveMealProtocolOverride(
        key: String,
        lines: [String],
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let before = data.settings?.rebound(to: operation.ownerID) else {
            throw APEXServiceError.configurationMissing
        }
        var settings = before
        var overrides = settings.addons["meal_protocol_overrides"]?.objectValue ?? [:]
        if lines.isEmpty {
            overrides.removeValue(forKey: key)
        } else {
            overrides[key] = .array(lines.map { .string($0) })
        }
        settings.addons["meal_protocol_overrides"] = .object(overrides)
        data.settings = settings
        await persistUpsert(
            settings,
            from: before,
            table: "settings",
            onConflict: "user_id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    private func verifiedPersistenceOwnerID(_ expectedOwnerID: UUID? = nil) -> UUID? {
        guard let ownerID = expectedOwnerID ?? data.profile?.userID ?? data.settings?.userID,
              TrainingInduction.belongsToAccount(data, userID: ownerID) else {
            return nil
        }
        return ownerID
    }

    func recordFitnessEvidence(
        _ evidence: NormalizedFitnessEvidence,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        guard let ownerID = UUID(uuidString: evidence.userID),
              ownerID == operation.ownerID else {
            throw FitnessEvidenceRecordingError.accountMismatch
        }
        guard evidence.confidence == .low,
              evidence.source == .structuredSelfReport
                || evidence.source == .userEnteredExternalResult else {
            throw FitnessEvidenceRecordingError.trustedSourceRequiresIngestion
        }

        if isDeveloperSandbox {
            mergeFitnessEvidenceRecord(localFitnessEvidenceRecord(evidence, ownerID: ownerID))
            return
        }
        let params = RecordUserFitnessEvidenceParameters(evidence)
        let offlineOperation = try OfflineOperation.rpc("record_user_fitness_evidence", params: params)

        #if DEBUG
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            try requireCurrentAccountOperation(operation)
            mergeFitnessEvidenceRecord(localFitnessEvidenceRecord(evidence, ownerID: ownerID))
            try await saveLocalSnapshot(operation: operation)
            return
        }
        #endif

        do {
            #if DEBUG
            if debugOfflineDirectWrites { throw URLError(.notConnectedToInternet) }
            #endif
            let record = try await service.recordUserFitnessEvidence(evidence)
            try requireCurrentAccountOperation(operation)
            guard record.userID == ownerID else {
                throw FitnessEvidenceRecordingError.accountMismatch
            }
            mergeFitnessEvidenceRecord(record)
            try await saveLocalSnapshot(operation: operation)
            try requireCurrentAccountOperation(operation)
            lastSyncAt = .now
        } catch let evidenceError as FitnessEvidenceRecordingError {
            try requireCurrentAccountOperation(operation)
            try? await offlineStore.recordFailure(
                offlineOperation,
                reason: String(describing: evidenceError),
                for: ownerID
            )
            try requireCurrentAccountOperation(operation)
            let failedCount = try? await offlineStore.failedOperations(for: ownerID).count
            try requireCurrentAccountOperation(operation)
            failedSyncCount = failedCount ?? failedSyncCount + 1
            throw evidenceError
        } catch {
            try requireCurrentAccountOperation(operation)
            switch SyncFailurePolicy.classify(error) {
            case .transient, .authenticationRequired:
                try await offlineStore.enqueue(offlineOperation, for: ownerID)
                try requireCurrentAccountOperation(operation)
                mergeFitnessEvidenceRecord(localFitnessEvidenceRecord(evidence, ownerID: ownerID))
                try await saveLocalSnapshot(operation: operation)
                let pendingCount = try? await offlineStore.pendingOperations(for: ownerID).count
                try requireCurrentAccountOperation(operation)
                pendingSyncCount = pendingCount ?? pendingSyncCount + 1
            case .permanent:
                try? await offlineStore.recordFailure(
                    offlineOperation,
                    reason: error.localizedDescription,
                    for: ownerID
                )
                try requireCurrentAccountOperation(operation)
                let failedCount = try? await offlineStore.failedOperations(for: ownerID).count
                try requireCurrentAccountOperation(operation)
                failedSyncCount = failedCount ?? failedSyncCount + 1
                throw error
            }
        }
    }

    func saveBaselineCalibration(
        _ answers: BaselineCalibrationAnswers,
        measuredAt: Date = .now,
        operation: AccountOperationLease
    ) async throws -> OnboardingBaselineBands {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        let importedAt = Date().ISO8601Format()
        let measuredAtString = measuredAt.ISO8601Format()
        guard case .accepted(let evaluation) = BaselineCalibrationAssessment.evaluate(
            userID: ownerID.uuidString,
            measuredAt: measuredAtString,
            importedAt: importedAt,
            answers: answers
        ) else {
            throw BaselineCalibrationSaveError.invalidAssessment
        }
        for draft in evaluation.evidence {
            try requireCurrentAccountOperation(operation)
            guard case .accepted(let evidence) = FitnessEvidenceNormalizer.normalize(
                draft,
                admission: .user,
                referenceNow: importedAt
            ) else {
                throw BaselineCalibrationSaveError.invalidEvidence
            }
            try await recordFitnessEvidence(evidence, operation: operation)
        }
        try requireCurrentAccountOperation(operation)
        return evaluation.bands
    }

    func saveManualCalibrationResult(
        metric: FitnessEvidenceMetric,
        value: Double,
        unit: String,
        declaredSource: String,
        measuredAt: Date,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        let importedAt = Date().ISO8601Format()
        guard case .accepted(let evidence) = BaselineCalibrationAssessment.manualEvidence(
            userID: ownerID.uuidString,
            metric: metric,
            value: value,
            unit: unit,
            declaredSource: declaredSource,
            measuredAt: measuredAt.ISO8601Format(),
            importedAt: importedAt
        ) else {
            throw BaselineCalibrationSaveError.invalidEvidence
        }
        try await recordFitnessEvidence(evidence, operation: operation)
    }

    func saveManualDEXACalibrationResult(
        bodyFatPercentage: Double?,
        restingMetabolicRate: Double?,
        declaredSource: String,
        measuredAt: Date,
        operation: AccountOperationLease
    ) async throws -> [NormalizedFitnessEvidence] {
        try requireCurrentAccountOperation(operation)
        let ownerID = operation.ownerID
        let importedAt = Date().ISO8601Format()
        guard case .accepted(let evidence) = BaselineCalibrationAssessment.manualDEXAEvidence(
            userID: ownerID.uuidString,
            bodyFatPercentage: bodyFatPercentage,
            restingMetabolicRate: restingMetabolicRate,
            declaredSource: declaredSource,
            measuredAt: measuredAt.ISO8601Format(),
            importedAt: importedAt
        ) else {
            throw BaselineCalibrationSaveError.invalidEvidence
        }
        for item in evidence {
            try requireCurrentAccountOperation(operation)
            try await recordFitnessEvidence(item, operation: operation)
        }

        if ProfileIntegrityPolicy.isBodyFatEnergyEligible(
            value: bodyFatPercentage,
            source: .dexa
        ) {
            try await updateProfile({ profile in
                profile.bodyFatPercent = bodyFatPercentage
                profile.bodyFatSource = .dexa
                profile.bodyFatMeasuredAt = measuredAt.ISO8601Format()
            }, operation: operation)
        }

        if let validatedRMR = RestingEnergyPolicy.validated(restingMetabolicRate) {
            try await updateSettings({ settings in
                RestingEnergyPolicy.storeDEXAReportEstimate(
                    validatedRMR,
                    in: &settings.addons
                )
            }, operation: operation)
        }
        try requireCurrentAccountOperation(operation)
        return evidence
    }

    func connectHealthForBaselineCalibration(operation: AccountOperationLease) async -> Bool {
        if isDeveloperSandbox { return false }
        return await connectHealth(operation: operation)
    }

    private func mergeFitnessEvidenceRecord(_ record: FitnessEvidenceRecord) {
        var records = data.fitnessEvidence ?? []
        records.removeAll {
            $0.id == record.id || $0.clientIdempotencyKey == record.clientIdempotencyKey
        }
        records.insert(record, at: 0)
        data.fitnessEvidence = records
    }

    private func localFitnessEvidenceRecord(
        _ evidence: NormalizedFitnessEvidence,
        ownerID: UUID
    ) -> FitnessEvidenceRecord {
        FitnessEvidenceRecord(
            id: UUID(),
            userID: ownerID,
            metric: evidence.metric,
            value: evidence.value,
            unit: evidence.unit,
            source: evidence.source,
            protocol: evidence.protocol,
            device: evidence.device,
            measuredAt: evidence.measuredAt,
            importedAt: evidence.importedAt,
            confidence: evidence.confidence,
            metadata: evidence.metadata,
            supersedesID: evidence.supersedesID.flatMap(UUID.init(uuidString:)),
            clientIdempotencyKey: evidence.clientIdempotencyKey
        )
    }

    /// `before` is a row that all devices of a person share, as it was before this change: only what differs is sent.
    private func persistUpsert<T: Encodable & Sendable>(
        _ value: T,
        from before: T? = nil,
        table: String,
        onConflict: String? = nil,
        dependents: [OfflineOperation] = [],
        ownerID: UUID? = nil,
        expectedAccountToken: UInt64? = nil,
        surfacePermanentFailure: Bool = true,
        insertOnly: Bool = false,
        onStorageFailure: (any Error) -> Void = { _ in }
    ) async {
        if isDeveloperSandbox { return }
        let persistenceOwnerID = verifiedPersistenceOwnerID(ownerID)
        if let expectedAccountToken {
            guard accountGeneration.accepts(expectedAccountToken),
                  verifiedPersistenceOwnerID(ownerID) == persistenceOwnerID,
                  persistenceOwnerID != nil else { return }
        }
        #if DEBUG
        /* The authenticated first-run UI fixture is deliberately local. Once
           its missing profile is repaired, view tasks may save preferences or
           Health-derived defaults; allowing those calls to reach Supabase
           both violates the fixture boundary and covers the recovered screen
           with an irrelevant network alert. */
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            lastSyncAt = .now
            return
        }
        #endif
        if let persistenceOwnerID {
            let snapshot = data
            do {
                var write = try before.map {
                    try OfflineOperation.change(value, from: $0, table: table, surfacePermanentFailure: surfacePermanentFailure)
                } ?? .upsert(
                    value,
                    table: table,
                    onConflict: onConflict,
                    surfacePermanentFailure: surfacePermanentFailure
                )
                // Made up by the app, so a row that another device saved stays.
                if insertOnly { write.insertOnly = true }
                try await stageWrite(write, for: persistenceOwnerID, dependents: dependents)
                guard verifiedPersistenceOwnerID(ownerID) == persistenceOwnerID else { return }
                if let expectedAccountToken, !accountGeneration.accepts(expectedAccountToken) { return }
                try? await offlineStore.saveDashboard(snapshot, for: persistenceOwnerID)
            } catch {
                if let expectedAccountToken {
                    guard accountGeneration.accepts(expectedAccountToken),
                          verifiedPersistenceOwnerID(ownerID) == persistenceOwnerID else { return }
                }
                onStorageFailure(error)
                if surfacePermanentFailure {
                    showAlert(for: error)
                }
                return
            }
        }
        guard let userID = persistenceOwnerID else { return }
        await syncStagedWrites(for: userID, expectedAccountToken: expectedAccountToken,
                               surfacePermanentFailure: surfacePermanentFailure)
    }

    private func persistDelete(
        table: String,
        id: UUID,
        links: [String: UUID]? = nil,
        dependents: [OfflineOperation] = [],
        ownerID: UUID? = nil,
        expectedAccountToken: UInt64? = nil,
        surfacePermanentFailure: Bool = true,
        onStorageFailure: (any Error) -> Void = { _ in }
    ) async {
        if isDeveloperSandbox {
            await sandboxDeleteInFlight?()
            return
        }
        let persistenceOwnerID = verifiedPersistenceOwnerID(ownerID)
        if let expectedAccountToken {
            guard accountGeneration.accepts(expectedAccountToken),
                  verifiedPersistenceOwnerID(ownerID) == persistenceOwnerID,
                  persistenceOwnerID != nil else { return }
        }
        #if DEBUG
        if isDeveloperSandbox || APEXRuntimeEnvironment.usesLocalUITestFixture() {
            lastSyncAt = .now
            return
        }
        #endif
        if let persistenceOwnerID {
            let snapshot = data
            do {
                try await stageWrite(
                    .delete(table: table, id: id, links: links, surfacePermanentFailure: surfacePermanentFailure),
                    for: persistenceOwnerID,
                    dependents: dependents
                )
                guard verifiedPersistenceOwnerID(ownerID) == persistenceOwnerID else { return }
                if let expectedAccountToken, !accountGeneration.accepts(expectedAccountToken) { return }
                try? await offlineStore.saveDashboard(snapshot, for: persistenceOwnerID)
            } catch {
                if let expectedAccountToken {
                    guard accountGeneration.accepts(expectedAccountToken),
                          verifiedPersistenceOwnerID(ownerID) == persistenceOwnerID else { return }
                }
                onStorageFailure(error)
                if surfacePermanentFailure {
                    showAlert(for: error)
                }
                return
            }
        }
        guard let userID = persistenceOwnerID else { return }
        await syncStagedWrites(
            for: userID,
            expectedAccountToken: expectedAccountToken,
            surfacePermanentFailure: surfacePermanentFailure
        )
    }

    // Order disk appends before the first suspension. Only the per-account drain sends these writes.
    private func stageWrite(
        _ write: OfflineOperation, for ownerID: UUID, dependents: [OfflineOperation] = []
    ) async throws {
        let lease = AccountOperationLease(ownerID: ownerID, generation: accountGeneration.token)
        for readID in writesDuringRefresh.keys where writesDuringRefresh[readID]?.owner == ownerID {
            writesDuringRefresh[readID]?.staged.append(write)
            writesDuringRefresh[readID]?.staged.append(contentsOf: dependents)
        }
        let append = outboxWrites.enqueue(requireCurrent: {
            try self.requireCurrentAccountOperation(lease)
        }) {
            try await self.offlineStore.enqueue(parent: write, dependents: dependents, for: ownerID)
        }
        do {
            try await append.value
        } catch {
            let rejected = Set([write.id] + dependents.map(\.id))
            for readID in writesDuringRefresh.keys where writesDuringRefresh[readID]?.owner == ownerID {
                writesDuringRefresh[readID]?.staged.removeAll { rejected.contains($0.id) }
            }
            throw error
        }
    }

    private func syncStagedWrites(
        for ownerID: UUID, expectedAccountToken: UInt64?, surfacePermanentFailure: Bool = true,
        waitForActiveDrain: Bool = false
    ) async {
        let lease = AccountOperationLease(ownerID: ownerID, generation: expectedAccountToken ?? accountGeneration.token)
        guard accountOperationIsCurrent(lease) else { return }
        let failedIDsBefore = Set(failedSyncOperations.map(\.id))
        let count = try? await offlineStore.pendingOperations(for: ownerID).count
        guard accountOperationIsCurrent(lease) else { return }
        pendingSyncCount = count ?? pendingSyncCount + 1
        await flushPendingChanges(for: ownerID, waitForActiveDrain: waitForActiveDrain, afterSave: true)
        guard accountOperationIsCurrent(lease) else { return }
        let newlyFailedUserChange = failedSyncOperations.contains {
            !failedIDsBefore.contains($0.id) && $0.operation.surfacesPermanentFailure
        }
        if surfacePermanentFailure && newlyFailedUserChange && alertMessage == nil {
            alertMessage = "FITR MAX could not sync that change. Please try again after refreshing your account."
        }
    }

    private func persistStableMealDeletionSnapshot(
        operation: AccountOperationLease
    ) async throws {
        if isDeveloperSandbox { return }
        try requireCurrentAccountOperation(operation)
        _ = try await ConfirmedMealDeletionPersistence.persistMergedBeforePublishing(
            snapshot: { (self.dashboardMutationRevision, self.data) },
            merge: { $0 },
            persist: { latest in
                try self.requireCurrentAccountOperation(operation)
                try await self.offlineStore.saveDashboard(
                    latest,
                    for: operation.ownerID
                )
                try self.requireCurrentAccountOperation(operation)
            }
        )
    }

    private func saveLocalSnapshot(operation: AccountOperationLease) async throws {
        if isDeveloperSandbox { return }
        try requireCurrentAccountOperation(operation)
        let snapshot = data
        try? await offlineStore.saveDashboard(snapshot, for: operation.ownerID)
        try requireCurrentAccountOperation(operation)
    }

    private func recalculateLocalStructuredDay(
        _ date: String,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        StructuredNutritionDayProjection.apply(
            date: date,
            ownerID: operation.ownerID,
            to: &data
        )
        try await reconcileStructuredDayHydration(date, operation: operation)
    }

    private func reconcileStructuredDayHydration(
        _ date: String,
        operation: AccountOperationLease
    ) async throws {
        try requireCurrentAccountOperation(operation)
        if let resolvedDate = ISO8601DateFormatter.apexDateOnly.date(from: date) {
            await syncFoodHydrationEvent(
                on: resolvedDate,
                ownerID: operation.ownerID,
                operation: operation
            )
            try requireCurrentAccountOperation(operation)
            sendFoodWaterToHealth(on: resolvedDate, operation: operation)
        }
    }

    private func considerWeeklyCalibration(operation: AccountOperationLease) async throws {
        try requireCurrentAccountOperation(operation)
        guard let before = profile, before.userID == operation.ownerID else { return }
        var profile = before
        guard let calibration = EnergyEngine.weeklyCalibration(profile: profile, data: data) else { return }
        let previous = profile.calibrationK
        profile.calibrationK = calibration.nextK
        profile.calibrationHistory.append(.init(
            appliedAt: Date().ISO8601Format(),
            previousK: previous,
            nextK: calibration.nextK,
            observedTDEE: calibration.observedTDEE,
            predictedTDEE: calibration.predictedTDEE,
            sampleDays: calibration.sampleDays
        ))
        profile.calibrationHistory = Array(profile.calibrationHistory.suffix(52))
        profile.updatedAt = Date().ISO8601Format()
        try requireCurrentAccountOperation(operation)
        data.profile = profile
        await persistUpsert(
            profile,
            from: before,
            table: "profile",
            onConflict: "user_id",
            ownerID: operation.ownerID,
            expectedAccountToken: operation.generation
        )
        try requireCurrentAccountOperation(operation)
    }

    func refreshFailedSyncOperations() async {
        if isDeveloperSandbox { return }
        guard let profile else {
            failedSyncOperations = []
            failedSyncCount = 0
            return
        }
        let ownerID = profile.userID
        let accountToken = accountGeneration.token
        let failures = (try? await offlineStore.failedOperations(for: ownerID)) ?? []
        guard accountGeneration.accepts(accountToken),
              verifiedPersistenceOwnerID(ownerID) == ownerID else { return }
        failedSyncOperations = failures
        failedSyncCount = failures.count
    }

    func resolveSyncIssue(_ id: UUID, retry: Bool) async throws {
        guard let lease = accountOperationLease(), !isDeveloperSandbox,
              failedSyncOperations.contains(where: { $0.id == id }) else { return }
        if syncDrainGate.isActive(for: lease.ownerID) {
            await withCheckedContinuation { syncDrainGate.waitForDrain(for: lease.ownerID, $0) }
            try requireCurrentAccountOperation(lease)
        }
        try await offlineStore.resolveFailure(id, retry: retry, for: lease.ownerID)
        try requireCurrentAccountOperation(lease)
        if retry && !APEXRuntimeEnvironment.usesLocalUITestFixture() {
            await flushPendingChanges(for: lease.ownerID, waitForActiveDrain: true)
            try requireCurrentAccountOperation(lease)
        }
        await refreshFailedSyncOperations()
    }

    /// The way in for AppSession+MealPlan.swift, whose plan goes out with every drain.
    func sendWaitingChanges(for ownerID: UUID) async { await flushPendingChanges(for: ownerID) }

    private func flushPendingChanges(for userID: UUID, waitForActiveDrain: Bool = false, afterSave: Bool = false) async {
        guard syncDrainGate.begin(for: userID) else {
            // begin already requested another pass. Only edits and removals need the refusal before returning.
            if waitForActiveDrain {
                await withCheckedContinuation { syncDrainGate.waitForDrain(for: userID, $0) }
            }
            return
        }
        // In a task of its own: whoever asked may be cancelled (a newer refresh replaces it), and a cancelled
        // drain fails every later pass, leaving the rows that were handed to it unsent.
        let sending = Task { @MainActor in
            repeat {
                await self.drainPendingChanges(for: userID)
            } while self.syncDrainGate.nextPass(for: userID)
        }
        guard afterSave, !waitForActiveDrain else { return await sending.value }
        // The rows are safe on the phone. On a weak line the server can take a minute, so the screen that saved
        // waits three seconds at most, and the sending goes on.
        let (enough, signal) = AsyncStream<Void>.makeStream()
        Task { await sending.value; signal.yield() }
        Task { try? await Task.sleep(for: .seconds(3)); signal.yield() }
        for await _ in enough { break }
    }

    private func drainPendingChanges(for userID: UUID) async {
        if isDeveloperSandbox { return }
        let accountToken = accountGeneration.token
        guard accountAccessAllowsPrivateWork(for: userID),
              accountGeneration.accepts(accountToken),
              verifiedPersistenceOwnerID(userID) == userID else { return }
        let requeuedAuthenticationFailures =
            (try? await offlineStore.requeueAuthenticationFailures(for: userID)) ?? 0
        guard accountGeneration.accepts(accountToken),
              verifiedPersistenceOwnerID(userID) == userID else { return }
        if requeuedAuthenticationFailures > 0 {
            let pendingCount = try? await offlineStore.pendingOperations(for: userID).count
            let failureCount = try? await offlineStore.failedOperations(for: userID).count
            guard accountGeneration.accepts(accountToken),
                  verifiedPersistenceOwnerID(userID) == userID else { return }
            pendingSyncCount = pendingCount ?? pendingSyncCount
            failedSyncCount = failureCount ?? failedSyncCount
        }

        guard let operations = try? await offlineStore.pendingOperations(for: userID) else { return }
        let failuresBefore = Set(((try? await offlineStore.failedOperations(for: userID)) ?? []).map(\.id))
        guard accountGeneration.accepts(accountToken),
              verifiedPersistenceOwnerID(userID) == userID else { return }
        pendingSyncCount = operations.count
        let replayTogether: @Sendable ([OfflineOperation]) async throws -> Void = { [weak self, service] operations in
            guard let self else { throw SyncAccountBoundaryError() }
            try await self.requireCurrentSyncAccount(ownerID: userID, token: accountToken)
            try await service.replay(together: operations, ownerID: userID)
            try await self.requireCurrentSyncAccount(ownerID: userID, token: accountToken)
        }
        #if DEBUG
        let replayOverride = debugReplayOverride
        #else
        let replayOverride: (@Sendable (OfflineOperation) async throws -> Void)? = nil
        #endif
        let report = await OfflineQueueDrainer.drain(
            operations,
            resumeAfterID: syncDrainGate.resumeAfterID[userID],
            replayTogether: replayOverride == nil ? replayTogether : nil,
            replay: { [weak self, service] operation in
                guard let self else { throw SyncAccountBoundaryError() }
                try await self.requireCurrentSyncAccount(ownerID: userID, token: accountToken)
                if let replayOverride {
                    try await replayOverride(operation)
                } else {
                    try await service.replay(operation, ownerID: userID)
                }
                try await self.requireCurrentSyncAccount(ownerID: userID, token: accountToken)
            },
            remove: { [weak self, offlineStore] operation in
                guard let self else { throw SyncAccountBoundaryError() }
                try await self.requireCurrentSyncAccount(ownerID: userID, token: accountToken)
                try await offlineStore.acknowledge(operation, for: userID)
            },
            quarantine: { [weak self, offlineStore] operation, reason in
                guard let self else { throw SyncAccountBoundaryError() }
                try await self.requireCurrentSyncAccount(ownerID: userID, token: accountToken)
                try await offlineStore.quarantine(operation, reason: reason, for: userID)
            },
            refreshAuthentication: { [weak self, service] in
                guard let self else { throw SyncAccountBoundaryError() }
                try await self.requireCurrentSyncAccount(ownerID: userID, token: accountToken)
                try await service.refreshAuthenticationSession()
            },
            classify: { error in
                error is SyncAccountBoundaryError
                    ? .transient
                    : SyncFailurePolicy.classify(error)
            },
            classifyUnderFreshSignIn: { error in
                error is SyncAccountBoundaryError
                    ? .transient
                    : SyncFailurePolicy.classifyUnderFreshSignIn(error)
            }
        )
        guard accountGeneration.accepts(accountToken),
              verifiedPersistenceOwnerID(userID) == userID else { return }
        let pendingCount = try? await offlineStore.pendingOperations(for: userID).count
        let failures = try? await offlineStore.failedOperations(for: userID)
        guard accountGeneration.accepts(accountToken),
              verifiedPersistenceOwnerID(userID) == userID else { return }
        syncDrainGate.resumeAfterID[userID] = report.resumeAfterID
        pendingSyncCount = pendingCount ?? max(
            0,
            operations.count - report.succeeded - report.quarantined
        )
        if let failures {
            failedSyncOperations = failures
            failedSyncCount = failures.count
        }
        let newlyQuarantinedUserChange = (failures ?? []).contains { failure in
            !failuresBefore.contains(failure.id) && failure.operation.surfacesPermanentFailure
        }
        if report.quarantined > 0, newlyQuarantinedUserChange, alertMessage == nil {
            alertMessage = "FITR MAX could not sync that change. Please try again after refreshing your account."
        }
        if report.succeeded > 0 { lastSyncAt = .now }
        await sendMealPlan(AccountOperationLease(ownerID: userID, generation: accountToken))
    }

    private func bindHealthBackgroundMonitoring(operation: AccountOperationLease) {
        if isDeveloperSandbox { return }
        guard accountAccessAllowsPrivateWork(for: operation.ownerID),
              healthImportIsEnabled(operation: operation) else { return }
        HealthKitManager.shared.waterClock = data.companionDayClock(supportsAccountDay: true)
        HealthKitManager.shared.startBackgroundMonitoring(
            ownerID: operation.ownerID
        ) { [weak self, operation] snapshot in
            await self?.applyHealthSnapshot(snapshot, operation: operation)
        }
    }

    private func retryPendingHydrationMutations(operation: AccountOperationLease) async {
        guard !Task.isCancelled,
              accountAccessAllowsPrivateWork(for: operation.ownerID),
              accountOperationIsCurrent(operation) else { return }
        let pending = pendingHydrationMutationRetries(ownerID: operation.ownerID)
            .filter { !hydrationMutationWasProcessed($0.mutation) }
        saveHydrationMutationRetries(pending, ownerID: operation.ownerID)
        // One that was cut off stays in the list for the next start. Adding the same drink twice changes nothing.
        for candidate in pending {
            guard !Task.isCancelled,
                  accountAccessAllowsPrivateWork(for: operation.ownerID),
                  accountOperationIsCurrent(operation),
                  candidate.mutation.ownerID == operation.ownerID else { return }
            await handleHydrationMutation(candidate.mutation, operation: operation)
        }
    }

    private func startRealtimeSync(operation: AccountOperationLease) async {
        if isDeveloperSandbox { return }
        if let accessServiceSuspensionTask {
            await accessServiceSuspensionTask.value
            self.accessServiceSuspensionTask = nil
        }
        guard accountAccessAllowsPrivateWork(for: operation.ownerID),
              accountOperationIsCurrent(operation) else { return }
        liveSyncWaiting = false
        await retryPendingHydrationMutations(operation: operation)
        guard accountOperationIsCurrent(operation) else { return }
        bindHealthBackgroundMonitoring(operation: operation)
        do {
            try await service.startRealtime { [weak self, operation] signal in
                Task { @MainActor [weak self] in
                    self?.heardLive(signal, operation: operation)
                }
            }
            guard accountOperationIsCurrent(operation) else { return }
        } catch {
            // Foreground refresh and the offline outbox remain available if
            // Realtime is temporarily unavailable.
            guard accountOperationIsCurrent(operation) else { return }
            liveSyncWaiting = true
            tryLiveAgainLater(operation: operation)
        }
    }

    /// One try at a time and only on screen. The return to the app is a try of its own.
    private func tryLiveAgainLater(operation: AccountOperationLease) {
        guard !isOffScreen, liveRetryTask == nil else { return }
        let wait = liveRetryWaits[min(liveRetries, liveRetryWaits.count - 1)]
        liveRetries += 1
        liveRetryTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            liveRetryTask = nil
            await resumeLive(operation: operation)
        }
    }

    private func endLiveRetries() {
        liveRetryTask?.cancel()
        (liveRetryTask, liveRetries) = (nil, 0)
    }

    /// Starts what still waits: live updates themselves, or the read of something heard.
    private func resumeLive(operation: AccountOperationLease) async {
        let isJoining = await service.isJoiningLive
        guard accountOperationIsCurrent(operation) else { return }
        // A read needs no channel.
        readLiveNewsSoon(operation: operation)
        guard liveSyncWaiting else { return }
        // Stopping the library while it joins again would only make it slower.
        if isJoining { tryLiveAgainLater(operation: operation) } else { await startRealtimeSync(operation: operation) }
    }

    private func heardLive(_ signal: LiveSignal, operation: AccountOperationLease) {
        guard accountOperationIsCurrent(operation) else { return }
        switch signal {
        case let .refused(reason):
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "live").error("refused: \(reason, privacy: .public)")
            fallthrough
        case .ended:
            liveSyncWaiting = true
            tryLiveAgainLater(operation: operation)
        case .listening:
            liveSyncWaiting = false
            endLiveRetries()
            // Nobody repeats what changed before the channel stood, not even what changed since the read of this start or return.
            scheduleRealtimeRefresh(operation: operation)
        case let .change(change):
            liveChanges[change.place] = change
            readLiveNewsSoon(operation: operation)
        }
    }

    /// Not at once: the server can speak of an own save before it has answered it. And what was heard during a read is compared
    /// with what the read found. It can be too old even for something saved on this phone.
    private func weighLiveChanges() {
        let heard = liveChanges.values
        liveChanges = [:]
        guard !heard.isEmpty, let operation = accountOperationLease() else { return }
        let plan = mealPlanMemory?.record?.row
        if heard.contains(where: { $0.isNews(for: operation.ownerID, in: data, plan: plan) }) { scheduleRealtimeRefresh(operation: operation) }
    }

    private func scheduleRealtimeRefresh(operation: AccountOperationLease) {
        guard accountOperationIsCurrent(operation) else { return }
        liveNewsAt = .now
        readLiveNewsSoon(operation: operation)
    }

    /// One read at a time. Whatever is heard while it runs makes one more afterwards, and never stops it.
    private func readLiveNewsSoon(operation: AccountOperationLease) {
        // The return to the app reads everything, so a phone in the pocket does nothing.
        guard !isOffScreen, realtimeDebounceTask == nil else { return }
        realtimeDebounceTask = Task { [weak self] in
            while let wait = self?.nextLiveRead(operation: operation) {
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled else { return }
                let isRead = await self?.readLiveNews(operation: operation)
                guard !Task.isCancelled else { return }
                if isRead == false { break }
            }
            self?.realtimeDebounceTask = nil
        }
    }

    /// Nothing moves under someone who trains, a read that is under way comes first, and a training plan is saved in several writes.
    private var holdsLiveRead: Bool { isTraining || isRefreshing || serverSettings.savesPlan }

    /// Nil when nothing is left to weigh or to read. Only a read that came to its end counts.
    private func nextLiveRead(operation: AccountOperationLease) -> Duration? {
        guard accountOperationIsCurrent(operation), !isOffScreen else { return nil }
        if liveChanges.isEmpty {
            guard let liveNewsAt else { return nil }
            if let dashboardShownAt, dashboardShownAt > liveNewsAt { return nil }
        }
        if holdsLiveRead { return .seconds(3) }
        guard let dashboardReadAt else { return .milliseconds(900) }
        // Several changes in a row are one read, and two devices that answer each other cannot keep this one busy.
        return max(.milliseconds(900), .seconds(5) - dashboardReadAt.duration(to: .now))
    }

    /// False when the read failed. What was heard stays noted, and another try follows.
    private func readLiveNews(operation: AccountOperationLease) async -> Bool {
        // Much can have changed during the wait. The next round looks again.
        guard accountOperationIsCurrent(operation) else { return true }
        if !isRefreshing { weighLiveChanges() }
        guard nextLiveRead(operation: operation) != nil, !holdsLiveRead else { return true }
        let news = liveNewsAt
        await flushPendingChanges(for: operation.ownerID)
        guard accountOperationIsCurrent(operation), !holdsLiveRead else { return true }
        isReadingLive = true
        defer { isReadingLive = false }
        do {
            try await refreshDashboard(expectedUserID: operation.ownerID)
            liveRetries = 0
            // What was logged on another device needs no reminder here.
            try refreshNudges(operation: operation)
            return true
        } catch {
            guard accountOperationIsCurrent(operation) else { return false }
            // Something newer was heard meanwhile, so the connection is there.
            if liveNewsAt != news { return true }
            tryLiveAgainLater(operation: operation)
            return false
        }
    }

    func refreshExternalWorkouts(operation: AccountOperationLease) async {
        if isDeveloperSandbox { return }
        guard healthImportIsEnabled(operation: operation) else { return }
        await importHealthWorkoutChanges(operation: operation)
    }

    private func importHealthWorkoutChanges(
        operation: AccountOperationLease
    ) async {
        if isDeveloperSandbox { return }
        #if DEBUG
        // A unit test brings its own server and Health rows. The Health service of a busy simulator can stay silent.
        if debugReplayOverride != nil { return }
        #endif
        guard healthImportIsEnabled(operation: operation) else { return }
        let ownerID = operation.ownerID
        guard let changes = try? await HealthKitManager.shared.workoutChanges(ownerID: ownerID) else {
            return
        }
        guard accountOperationIsCurrent(operation) else { return }

        let persistedWorkoutSessions =
            (try? await service.loadWorkoutSessionIdentities(ownerID: ownerID)) ?? []
        guard accountOperationIsCurrent(operation) else { return }
        let currentWorkoutSessions = data.workoutSessions.compactMap { session -> ExternalWorkoutImport.APEXSessionIdentity? in
            guard session.userID == ownerID,
                  let value = session.startedAt ?? session.completedAt,
                  let startedAt = ExternalWorkoutImport.parseTimestamp(value) else { return nil }
            return .init(id: session.id, startedAt: startedAt)
        }
        var workoutSessionsByID = Dictionary(
            persistedWorkoutSessions.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }
        )
        // A just-completed offline session may not be visible remotely yet.
        // Prefer the in-memory identity until its queued write reaches the server.
        for session in currentWorkoutSessions {
            workoutSessionsByID[session.id] = session
        }
        let workoutSessions = workoutSessionsByID.values.sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt > $1.startedAt }
            return $0.id.uuidString > $1.id.uuidString
        }
        let orbitSessions = data.orbitRuns.compactMap { run -> ExternalWorkoutImport.APEXSessionIdentity? in
            guard run.userID == ownerID,
                  let startedAt = ExternalWorkoutImport.parseTimestamp(run.startedAt) else { return nil }
            return .init(id: run.id, startedAt: startedAt)
        }
        let legacyLogIDs = Set(data.activityLogs.compactMap { log in
            log.userID == ownerID && log.source == "workout_module" && log.reconciled
                ? log.id
                : nil
        })
        let reconciled = ExternalWorkoutImport.reconcile(
            changeSet: changes,
            existing: data.importedActivities,
            apexSessions: workoutSessions + orbitSessions,
            ownerID: ownerID,
            legacyActivityLogIDs: legacyLogIDs
        )

        for rowID in reconciled.importedActivityIDsToDelete {
            let parent = data.importedActivities.first { $0.id == rowID && $0.userID == ownerID }?.apexWorkoutSessionID
            data.importedActivities.removeAll { $0.id == rowID && $0.userID == ownerID }
            await persistDelete(
                table: "imported_activities",
                id: rowID,
                links: parent.map { ["apex_workout_session_id": $0] },
                ownerID: ownerID,
                expectedAccountToken: operation.generation,
                surfacePermanentFailure: false
            )
            guard accountOperationIsCurrent(operation) else { return }
        }
        for logID in reconciled.activityLogIDsToDelete {
            data.activityLogs.removeAll { $0.id == logID && $0.userID == ownerID }
            await persistDelete(
                table: "activity_logs",
                id: logID,
                ownerID: ownerID,
                expectedAccountToken: operation.generation,
                surfacePermanentFailure: false
            )
            guard accountOperationIsCurrent(operation) else { return }
        }
        var persistenceRows = reconciled.upserts
        for row in persistenceRows {
            data.importedActivities.removeAll { $0.id == row.id && $0.userID == ownerID }
            data.importedActivities.append(row)
        }
        let automaticLinks = WearableWorkoutLinking.automaticLinks(
            sessions: data.workoutSessions,
            logs: data.workoutLogs,
            activities: data.importedActivities,
            exercises: data.exercises,
            ownerID: ownerID,
            separations: WearableWorkoutLinking.separations(in: data.settings, ownerID: ownerID)
        )
        for linked in automaticLinks {
            data.importedActivities.removeAll { $0.id == linked.id && $0.userID == ownerID }
            data.importedActivities.append(linked)
            persistenceRows.removeAll { $0.id == linked.id }
            persistenceRows.append(linked)
        }
        for batch in ExternalWorkoutImport.persistenceBatches(persistenceRows) {
            await persistUpsert(
                batch,
                table: "imported_activities",
                onConflict: "user_id,healthkit_workout_id",
                ownerID: ownerID,
                expectedAccountToken: operation.generation,
                surfacePermanentFailure: false
            )
            guard accountOperationIsCurrent(operation) else { return }
        }

        if let anchorData = changes.anchorData {
            guard accountOperationIsCurrent(operation) else { return }
            HealthKitManager.shared.commitWorkoutAnchor(anchorData, ownerID: ownerID)
        }
    }
}
