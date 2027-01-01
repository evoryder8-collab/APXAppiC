import Foundation
import HealthKit
import UserNotifications
import WatchKit
import WidgetKit

struct WatchHydrationEntry: Identifiable {
    let sample: HKQuantitySample
    let milliliters: Double
    let sourceName: String
    let canDelete: Bool
    let kind: HydrationKind
    let paletteToken: String
    let iconToken: String

    var id: UUID { sample.uuid }
    var date: Date { sample.startDate }
}

private struct WatchHydrationHealthChanges: Sendable {
    let deletedSampleIDs: Set<UUID>
    let queryAnchorData: Data?
}

private final class WatchHealthObserverCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var callback: (() -> Void)?

    init(_ callback: @escaping () -> Void) {
        self.callback = callback
    }

    func call() {
        lock.lock()
        let callback = callback
        self.callback = nil
        lock.unlock()
        callback?()
    }
}

/// None of these runs on the main thread: watchOS answers a removal on the thread that asks,
/// and on a busy Watch that can take a minute.
private enum ReminderCentre {
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func permission() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func pending() async -> [UNNotificationRequest] {
        await UNUserNotificationCenter.current().pendingNotificationRequests()
    }

    static func remove(_ identifiers: [String]) async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    static func add(_ request: UNNotificationRequest) async throws {
        try await UNUserNotificationCenter.current().add(request)
    }
}

@MainActor
final class WatchHydrationStore: ObservableObject {
    /// One for the app, there from its start: a tap on a notification or news of the phone can start it without a window.
    static let shared = WatchHydrationStore()

    @Published private(set) var liters = 0.0
    @Published private(set) var isAuthorized = false
    @Published private(set) var isSaving = false
    @Published private(set) var entries: [WatchHydrationEntry] = []
    @Published private(set) var presets: [HydrationPreset] = []
    @Published private(set) var composition: [HydrationCompositionBand] = []
    @Published private(set) var activeOwnerID: UUID?
    @Published private(set) var preferences: WatchHydrationPreferences
    @Published private(set) var dayClock = CompanionDayClock(zoneID: nil)
    @Published private(set) var supplements = WatchSupplementState()
    /// The Next card for today and tomorrow, as the phone last sent it.
    @Published private(set) var nextSteps: [NextStepDay] = []
    private var supplementOwnerID: UUID?
    /// Meals share this store's connection and account, nothing else.
    private(set) lazy var meals = WatchMealStore(
        defaults: defaults, connectivity: connectivity, ownerID: activeOwnerID ?? supplementOwnerID,
        haptics: { [weak self] in self?.preferences.confirmationHaptics ?? true }
    )
    private(set) lazy var cook = WatchCookStore(
        defaults: defaults, connectivity: connectivity, ownerID: activeOwnerID ?? supplementOwnerID,
        haptics: { [weak self] in self?.preferences.confirmationHaptics ?? true }
    )
    @Published var message: String?

    private let healthStore = HKHealthStore()
    private let defaults: UserDefaults
    private let widgetDefaults = UserDefaults(suiteName: HydrationWidgetStorage.suiteName)
    private let connectivity: WatchHydrationConnectivity
    /// One after another, each with the day as it is at its turn. An overtaken one could set a reminder nobody needs any more.
    private let reminderQueue = HydrationMutationQueue()
    #if DEBUG
    private let isSupplementUITestFixture: Bool
    #endif
    private var observerQuery: HKObserverQuery?
    private var latestWidgetLocalDate: String?
    private var latestWidgetRevision: String?
    private var acceptedCompanionRevision: String?
    private var pendingPreferenceOwnerID: UUID?
    private var pendingPreferenceRevision: String?
    private var healthAnchor: [HydrationHealthSampleAnchor]?
    private var healthQueryAnchorData: Data?
    private var pendingMutations: [HydrationPendingMutation] = []
    private var deferredDeletes: [HydrationDeferredDelete] = []
    private var healthMutationsInFlight: Set<UUID> = []
    private var canonicalSampleIDs: Set<UUID> = []
    private var healthOverlay: [HydrationPendingMutation] = []
    private var stateGeneration = 0
    private static let preferencesKey = "ch.apexperformance.APEX.watch.hydration.preferences.v1"
    private static let pendingMutationsKey =
        "ch.apexperformance.APEX.watch.hydration.pending-mutations.v1"
    private static let deferredDeletesKey =
        "ch.apexperformance.APEX.watch.hydration.deferred-deletes.v1"
    private static let acceptedCompanionRevisionKey =
        "ch.apexperformance.APEX.watch.hydration.accepted-companion-revision.v1"
    private static let pendingPreferenceOwnerKey =
        "ch.apexperformance.APEX.watch.hydration.pending-preference-owner.v1"
    private static let pendingPreferenceRevisionKey =
        "ch.apexperformance.APEX.watch.hydration.pending-preference-revision.v1"
    private static let reminderIdentifierPrefix = "ch.apexperformance.APEX.hydration.reminder."
    private static let reminderLedgerKey = "ch.apexperformance.APEX.watch.hydration.reminder.ledger.v1"

    init(defaults: UserDefaults = .standard) {
        #if DEBUG
        let usesFixture = ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-supplements")
        isSupplementUITestFixture = usesFixture
        self.defaults = usesFixture
            ? UserDefaults(suiteName: "fitr.watch.ui-test.supplements")! : defaults
        connectivity = WatchHydrationConnectivity(isEnabled: !usesFixture)
        if usesFixture {
            let ownerID = UUID(uuidString: "D9A4729D-E301-4CED-A027-81AD3F7B94AB")!
            activeOwnerID = ownerID
            supplementOwnerID = ownerID
            isAuthorized = true
            liters = 1.25
            preferences = .default
            _ = supplements.accept(WatchSupplementSnapshot(
                ownerID: ownerID, day: dayClock.day(), revision: 1,
                items: [
                    WatchSupplementItem(id: UUID(uuidString: "CC6E0410-5DB5-48EA-9B40-062D695070FE")!,
                        name: "Creatine", dose: "5 g"),
                    WatchSupplementItem(id: UUID(uuidString: "7FC41E55-90E1-4AE5-BB1A-324F874EA889")!,
                        name: "Magnesium", dose: "200 mg elemental magnesium · 2 capsules with your evening meal"),
                ], checkedIDs: [], acknowledgedIDs: []
            ), ownerID: ownerID)
            return
        }
        #else
        self.defaults = defaults
        connectivity = WatchHydrationConnectivity()
        #endif
        acceptedCompanionRevision = defaults.string(forKey: Self.acceptedCompanionRevisionKey)
        if let ownerValue = defaults.string(forKey: Self.pendingPreferenceOwnerKey),
           let ownerID = UUID(uuidString: ownerValue),
           let revision = defaults.string(forKey: Self.pendingPreferenceRevisionKey) {
            pendingPreferenceOwnerID = ownerID
            pendingPreferenceRevision = revision
        }
        if let data = defaults.data(forKey: Self.pendingMutationsKey),
           let restored = try? JSONDecoder().decode([HydrationPendingMutation].self, from: data) {
            pendingMutations = restored
        }
        if let data = defaults.data(forKey: Self.deferredDeletesKey),
           let restored = try? JSONDecoder().decode([HydrationDeferredDelete].self, from: data) {
            deferredDeletes = restored
        }
        if let data = defaults.data(forKey: Self.preferencesKey),
           let restored = try? JSONDecoder().decode(WatchHydrationPreferences.self, from: data) {
            preferences = restored
        } else {
            preferences = .default
        }
        if let data = widgetDefaults?.data(forKey: HydrationWidgetStorage.stateKey),
           let stored = try? HydrationWidgetState.decode(data),
           let state = HydrationComplicationDayRollover.state(stored, for: CompanionDayClock(zoneID: stored.zoneID).day()) {
            dayClock = CompanionDayClock(zoneID: state.zoneID)
            let widgetHealthState = widgetDefaults?
                .data(forKey: HydrationWidgetStorage.healthStateKey)
                .flatMap { try? HydrationWidgetHealthState.decode($0) }
                .flatMap { $0.matches(state) ? $0 : nil }
            let resolved = HydrationWidgetStateResolver.resolve(
                canonical: state,
                healthState: widgetHealthState
            )
            activeOwnerID = state.ownerID
            liters = Double(resolved.totalML) / 1_000
            composition = resolved.composition
            preferences.targetLiters = Double(state.targetML) / 1_000
            latestWidgetLocalDate = state.localDate
            latestWidgetRevision = state.revision
            healthAnchor = resolved.healthAnchor
            healthQueryAnchorData = resolved.healthQueryAnchorData
            canonicalSampleIDs = Set(state.canonicalSampleIDs ?? [])
            healthOverlay = resolved.healthOverlay
        }
        if let ownerID = activeOwnerID ?? defaults.string(forKey: WatchSupplementKeys.activeOwner)
            .flatMap(UUID.init(uuidString:)) {
            restoreSupplements(ownerID: ownerID)
        }
        connectivity.supplementSnapshotHandler = { [weak self] snapshot in
            self?.applySupplementSnapshot(snapshot)
        }
        connectivity.readyHandler = { [weak self] in
            self?.synchronizeSupplements()
            self?.meals.replayPending()
            self?.cook.replayPending()
        }
        connectivity.mealSnapshotHandler = { [weak self] snapshot in
            // Like the checklist: only for the account the hydration snapshot just connected.
            guard let self, self.activeOwnerID == snapshot.ownerID else { return }
            self.meals.accept(snapshot)
        }
        connectivity.nextStepsHandler = { [weak self] days in
            guard let self, let ownerID = self.activeOwnerID, days.allSatisfy({ $0.ownerID == ownerID }),
                  WatchNextStep.isNewer(days, than: self.nextSteps) else { return }
            self.nextSteps = days
            self.defaults.set(WatchNextStep.encoded(days), forKey: WatchNextStep.state(ownerID: ownerID))
        }
        connectivity.cookNewsHandler = { [weak self] news in
            guard let self, self.activeOwnerID == news.ownerID else { return }
            self.cook.accept(news)
        }
        connectivity.cookPhotoHandler = { [weak self] in self?.cook.photoArrived() }
        connectivity.snapshotHandler = { [weak self] snapshot in
            self?.apply(snapshot)
        }
        connectivity.disconnectHandler = { [weak self] revision in
            self?.disconnectAccount(revision: revision)
        }
        connectivity.workoutCommandHandler = { [weak self] command in
            Task { @MainActor [weak self] in
                guard self != nil else { return }
                await WatchWorkoutSessionController.shared.receive(command)
            }
        }
        WatchWorkoutSessionController.shared.updateActiveOwner(
            activeOwnerID,
            revision: latestWidgetRevision
        )
    }

    /// For a closed app that news of the phone has started: it can be stopped again once this returns.
    func finishReceiving() async {
        await connectivity.finishReceiving()
        await cook.finishPlanning()
    }

    func takesGoalOfToday() -> Bool {
        WatchHydrationGoal.take(day: dayClock.day(), ownerID: activeOwnerID, defaults: defaults)
    }

    func toggleSupplement(_ itemID: UUID, ownerID: UUID) {
        let day = dayClock.day()
        setSupplements([itemID], taken: !supplements.isTaken(itemID: itemID, day: day), day: day, ownerID: ownerID)
    }

    /// Returns the ones that changed.
    @discardableResult
    func setSupplements(_ itemIDs: [UUID], taken: Bool, day: String, ownerID: UUID, haptic: WKHapticType = .click) -> [UUID] {
        guard supplementOwnerID == ownerID, supplements.snapshot?.ownerID == ownerID else { return [] }
        let changed = itemIDs.filter { supplements.isTaken(itemID: $0, day: day) != taken }
            .compactMap { supplements.setTaken(itemID: $0, taken: taken, day: day) }
        guard !changed.isEmpty else { return [] }
        persistSupplements()
        changed.forEach(connectivity.send)
        if preferences.confirmationHaptics { WKInterfaceDevice.current().play(haptic) }
        return changed.map(\.itemID)
    }

    /// The step to show now. Nil when the phone has no card, or everything it asked for is answered.
    func nextStep(at now: Date) -> (day: String, moment: NextStepDay.Moment)? {
        WatchNextStep.current(in: nextSteps, at: now) { moment, day in
            WatchNextStep.isAnswered(moment, on: day, meals: meals.state, supplements: supplements, drank: pendingMutations.contains {
                $0.action == .upsert && $0.localDate == day && $0.ownerID == activeOwnerID
            })
        }
    }

    func setSupplementsVisible(_ isVisible: Bool, ownerID: UUID) {
        guard supplementOwnerID == ownerID, supplements.snapshot?.ownerID == ownerID else { return }
        supplements.preferences.isVisible = isVisible
        persistSupplements()
    }

    func setSupplementVisibility(_ itemID: UUID, isVisible: Bool, ownerID: UUID) {
        guard supplementOwnerID == ownerID, supplements.snapshot?.ownerID == ownerID else { return }
        if isVisible {
            supplements.preferences.hiddenIDs.remove(itemID)
        } else {
            supplements.preferences.hiddenIDs.insert(itemID)
        }
        persistSupplements()
    }

    private func restoreSupplements(ownerID: UUID) {
        guard supplementOwnerID != ownerID else { return }
        supplementOwnerID = ownerID
        nextSteps = defaults.data(forKey: WatchNextStep.state(ownerID: ownerID)).map(WatchNextStep.decode) ?? []
        supplements = defaults.data(forKey: WatchSupplementKeys.state(ownerID: ownerID))
            .flatMap { try? JSONDecoder().decode(WatchSupplementState.self, from: $0) }
            .flatMap { $0.snapshot?.ownerID == ownerID ? $0 : nil } ?? WatchSupplementState()
        defaults.set(ownerID.uuidString, forKey: WatchSupplementKeys.activeOwner)
    }

    private func persistSupplements() {
        guard let supplementOwnerID, supplements.snapshot?.ownerID == supplementOwnerID,
              let data = try? JSONEncoder().encode(supplements) else { return }
        defaults.set(data, forKey: WatchSupplementKeys.state(ownerID: supplementOwnerID))
    }

    private func applySupplementSnapshot(_ snapshot: WatchSupplementSnapshot) {
        // The hydration snapshot in the same transport payload establishes the
        // current account first. Old messages cannot reconnect another owner.
        guard activeOwnerID == snapshot.ownerID else { return }
        restoreSupplements(ownerID: snapshot.ownerID)
        guard supplements.accept(snapshot, ownerID: snapshot.ownerID) else { return }
        persistSupplements()
        replayPendingSupplements()
    }

    private func synchronizeSupplements() {
        connectivity.requestLatest()
        replayPendingSupplements()
    }

    private func replayPendingSupplements() {
        guard let supplementOwnerID, supplements.snapshot?.ownerID == supplementOwnerID else { return }
        for mutation in supplements.pending where mutation.ownerID == supplementOwnerID {
            connectivity.send(mutation)
        }
    }

    var targetLiters: Double { preferences.targetLiters }

    var progress: Double {
        WatchHydrationFillState(liters: liters, targetLiters: targetLiters).progress
    }

    func updatePreferences(_ value: WatchHydrationPreferences, startedFrom start: WatchHydrationPreferences) async throws {
        #if DEBUG
        if isSupplementUITestFixture {
            preferences = value
            return
        }
        #endif
        ensureCurrentDay(dayClock.day())
        absorbWidgetHealthStateIfCurrent()
        let remindersWereEnabled = preferences.remindersEnabled
        var validated = value
        if value.effectiveTargetMode == .custom {
            validated.targetLiters = try WatchHydrationPreferences.validatedTargetLiters(value.targetLiters)
        }
        validated.reminderIntervalMinutes = [60, 90, 120].contains(value.reminderIntervalMinutes)
            ? value.reminderIntervalMinutes
            : 90
        validated.quietHoursStartMinutes = min(1_439, max(0, value.quietHoursStartMinutes))
        validated.quietHoursEndMinutes = min(1_439, max(0, value.quietHoursEndMinutes))

        let data = try JSONEncoder().encode(validated)
        defaults.set(data, forKey: Self.preferencesKey)
        preferences = validated
        persistWidgetState()
        // Sent before anything waits. Until the phone has the change, the Watch takes no other settings from it.
        if let activeOwnerID {
            let change = HydrationCompanionMutation.updating(validated, startedFrom: start, ownerID: activeOwnerID)
            pendingPreferenceOwnerID = activeOwnerID
            // The phone answers with this time, and with more than this page when it knew a change of its own.
            pendingPreferenceRevision = change.createdAt
            persistPendingPreferenceRevision()
            connectivity.send(change)
        }
        requestComplicationReload()

        if validated.remindersEnabled, !remindersWereEnabled {
            let granted = await ReminderCentre.requestPermission()
            if !granted {
                message = String(localized: "Watch notifications are off. Enable FITR MAX in Notification settings.")
            }
        }
        synchronizeReminderSchedule()
    }

    func start() async {
        #if DEBUG
        if isSupplementUITestFixture { return }
        #endif
        refreshComplicationGalleryIfNeeded()
        synchronizeSupplements()
        guard HKHealthStore.isHealthDataAvailable(),
              let waterType = HKObjectType.quantityType(forIdentifier: .dietaryWater)
        else {
            message = String(localized: "Apple Health is unavailable.")
            return
        }

        do {
            try await healthStore.requestAuthorization(toShare: [waterType], read: [waterType])
            await refreshAuthorizationStatus(waterType)
            if !isAuthorized { message = permissionMessage }
            await refresh(retryComplicationIfStale: true)
            beginObserving(waterType)
        } catch {
            await refreshAuthorizationStatus(waterType)
            message = permissionMessage
        }
    }

    func reconnect() async {
        await start()
    }

    private func refreshComplicationGalleryIfNeeded() {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty else { return }
        let key = "ch.apexperformance.APEX.watch.complication-gallery-build"
        guard defaults.string(forKey: key) != build else { return }
        // Refresh preconfigured choices after installing/updating the app,
        // including its renamed gallery entries. This is independent of
        // Health authorization and does not reload timelines on every log.
        WidgetCenter.shared.invalidateConfigurationRecommendations()
        defaults.set(build, forKey: key)
    }

    func add(
        milliliters: Double,
        kind: HydrationKind = .water,
        paletteToken: String = "aqua",
        iconToken: String = "drop.fill",
        saved: @MainActor (UUID) -> Void = { _ in }
    ) async {
        #if DEBUG
        if isSupplementUITestFixture { return }
        #endif
        guard milliliters > 0,
              let waterType = HKObjectType.quantityType(forIdentifier: .dietaryWater)
        else { return }
        guard let activeOwnerID else {
            message = String(localized: "Open FITR MAX on iPhone once to connect this Watch.")
            return
        }
        let localDate = dayClock.day()
        ensureCurrentDay(localDate)
        absorbWidgetHealthStateIfCurrent()
        let operationScope = HydrationWatchOperationScope(
            ownerID: activeOwnerID,
            localDate: localDate,
            generation: stateGeneration
        )

        isSaving = true
        defer { isSaving = false }

        await refreshAuthorizationStatus(waterType)
        if !isAuthorized {
            await reconnect()
            guard isAuthorized else {
                message = permissionMessage
                return
            }
        }

        let quantity = HKQuantity(unit: .literUnit(with: .milli), doubleValue: milliliters)
        let identifier = UUID()
        let sample = HKQuantitySample(
            type: waterType,
            quantity: quantity,
            start: Date(),
            end: Date(),
            metadata: [
                HKMetadataKeyExternalUUID: identifier.uuidString,
                HKMetadataKeySyncIdentifier: "apex.hydration.watch.\(identifier.uuidString.lowercased())",
                HKMetadataKeySyncVersion: 1,
                HydrationMetadata.eventID: identifier.uuidString.lowercased(),
                HydrationMetadata.ownerID: activeOwnerID.uuidString.lowercased(),
                HydrationMetadata.zoneID: dayClock.calendar.timeZone.identifier,
                HydrationMetadata.kind: kind.rawValue,
                HydrationMetadata.palette: paletteToken,
                HydrationMetadata.icon: iconToken,
            ]
        )
        healthMutationsInFlight.insert(sample.uuid)

        do {
            try await healthStore.save(sample)
            guard operationScope.matches(
                ownerID: self.activeOwnerID,
                localDate: dayClock.day(),
                generation: stateGeneration
            ) else {
                healthMutationsInFlight.remove(sample.uuid)
                try? await healthStore.delete(sample)
                return
            }
            let now = Date().ISO8601Format()
            let event = HydrationEvent(
                id: sample.uuid,
                userID: activeOwnerID,
                clientIdempotencyKey: "healthkit:\(sample.uuid.uuidString.lowercased())",
                localDate: localDate,
                occurredAt: sample.startDate.ISO8601Format(),
                amountML: Int(milliliters.rounded()),
                kind: kind,
                paletteToken: paletteToken,
                iconToken: iconToken,
                source: .watch,
                healthKitSampleID: sample.uuid,
                createdAt: now,
                updatedAt: now
            )
            connectivity.send(.upserting(event))
            healthMutationsInFlight.remove(sample.uuid)
            recordPendingMutation(HydrationPendingMutation(
                ownerID: activeOwnerID,
                localDate: localDate,
                action: .upsert,
                sample: HydrationHealthSampleAnchor(
                    id: sample.uuid,
                    milliliters: Int(milliliters.rounded()),
                    kind: kind,
                    paletteToken: paletteToken,
                    iconToken: iconToken
                )
            ))
            applyLocalHydrationDelta(
                Int(milliliters.rounded()),
                kind: kind,
                paletteToken: paletteToken,
                iconToken: iconToken
            )
            saved(sample.uuid)
            await refresh()
            if preferences.confirmationHaptics {
                WKInterfaceDevice.current().play(.success)
            }
            message = "+\(Int(milliliters)) \(Locale.current.millilitre)"
            try? await Task.sleep(for: .seconds(1.2))
            message = nil
        } catch {
            healthMutationsInFlight.remove(sample.uuid)
            await refreshAuthorizationStatus(waterType)
            message = isAuthorized ? failureMessage : permissionMessage
        }
    }

    func delete(_ entry: WatchHydrationEntry) async {
        #if DEBUG
        if isSupplementUITestFixture { return }
        #endif
        guard entry.canDelete else {
            message = String(localized: "Only water added by FITR MAX on this Watch can be removed here.")
            return
        }
        guard let activeOwnerID else {
            message = String(localized: "Open FITR MAX on iPhone once to connect this Watch.")
            return
        }
        let localDate = dayClock.day()
        ensureCurrentDay(localDate)
        absorbWidgetHealthStateIfCurrent()
        let operationScope = HydrationWatchOperationScope(
            ownerID: activeOwnerID,
            localDate: localDate,
            generation: stateGeneration
        )
        healthMutationsInFlight.insert(entry.id)
        do {
            try await healthStore.delete(entry.sample)
            healthMutationsInFlight.remove(entry.id)
            recordDeferredDelete(HydrationDeferredDelete(
                ownerID: activeOwnerID,
                eventID: entry.id,
                localDate: localDate
            ))
            guard operationScope.matches(
                ownerID: self.activeOwnerID,
                localDate: dayClock.day(),
                generation: stateGeneration
            ) else {
                /* The delete already committed under the captured owner. Keep
                   its companion ledger consistent without touching new state. */
                connectivity.send(.deleting(eventID: entry.id, ownerID: activeOwnerID))
                return
            }
            connectivity.send(.deleting(eventID: entry.id, ownerID: activeOwnerID))
            recordPendingMutation(HydrationPendingMutation(
                ownerID: activeOwnerID,
                localDate: localDate,
                action: .delete,
                sample: HydrationHealthSampleAnchor(
                    id: entry.id,
                    milliliters: Int(entry.milliliters.rounded()),
                    kind: entry.kind,
                    paletteToken: entry.paletteToken,
                    iconToken: entry.iconToken
                )
            ))
            applyLocalHydrationDelta(
                -Int(entry.milliliters.rounded()),
                kind: entry.kind,
                paletteToken: entry.paletteToken,
                iconToken: entry.iconToken
            )
            await refresh()
            if preferences.confirmationHaptics {
                WKInterfaceDevice.current().play(.click)
            }
            message = String(localized: "Entry removed")
        } catch {
            healthMutationsInFlight.remove(entry.id)
            message = failureMessage
        }
    }

    func refresh(retryComplicationIfStale: Bool = false) async {
        #if DEBUG
        if isSupplementUITestFixture { return }
        #endif
        if retryComplicationIfStale { synchronizeSupplements() }
        guard let waterType = HKObjectType.quantityType(forIdentifier: .dietaryWater) else { return }
        // On every way out, also when Health does not answer or nobody is signed in.
        defer { withdrawSettledReminder() }
        guard let activeOwnerID else {
            liters = 0
            entries = []
            composition = []
            message = String(localized: "Open FITR MAX on iPhone once to connect this Watch.")
            return
        }
        defer {
            requestComplicationReload(
                retryIfUnrendered: retryComplicationIfStale
            )
        }
        let localDate = dayClock.day()
        ensureCurrentDay(localDate)
        absorbWidgetHealthStateIfCurrent()
        let operationScope = HydrationWatchOperationScope(
            ownerID: activeOwnerID,
            localDate: localDate,
            generation: stateGeneration
        )
        let start = dayClock.calendar.startOfDay(for: Date())
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date(), options: .strictStartDate)

        do {
            let samples: [HKQuantitySample] = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<[HKQuantitySample], Error>) in
                let query = HKSampleQuery(
                    sampleType: waterType,
                    predicate: predicate,
                    limit: HKObjectQueryNoLimit,
                    sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]
                ) { _, rawSamples, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    continuation.resume(returning: rawSamples as? [HKQuantitySample] ?? [])
                }
                healthStore.execute(query)
            }
            guard operationScope.matches(
                ownerID: self.activeOwnerID,
                localDate: dayClock.day(),
                generation: stateGeneration
            ) else { return }
            let previousHealthQueryAnchorData = healthQueryAnchorData
            let healthChanges = try await anchoredHealthChanges(
                waterType: waterType,
                predicate: predicate,
                anchorData: previousHealthQueryAnchorData
            )
            guard operationScope.matches(
                ownerID: self.activeOwnerID,
                localDate: dayClock.day(),
                generation: stateGeneration
            ) else { return }
            healthQueryAnchorData = healthChanges.queryAnchorData
                ?? previousHealthQueryAnchorData
            let accountSamples = samples.filter(watchSampleBelongsToActiveOwner)
            entries = accountSamples.map { sample in
                let bundle = sample.sourceRevision.source.bundleIdentifier
                let syncIdentifier = sample.metadata?[HKMetadataKeySyncIdentifier] as? String
                let isFood = sample.metadata?["ch.apexperformance.APEX.hydration.kind"] as? String == "food"
                let canDelete = WatchHydrationAuthorship.canDelete(
                    sourceBundleIdentifier: bundle,
                    syncIdentifier: syncIdentifier
                )
                let sourceName: String
                if isFood {
                    sourceName = String(localized: "FITR MAX food")
                } else if canDelete {
                    sourceName = "FITR MAX Watch"
                } else if bundle == "ch.apexperformance.APEX" {
                    sourceName = "FITR MAX iPhone"
                } else {
                    sourceName = sample.sourceRevision.source.name
                }
                return WatchHydrationEntry(
                    sample: sample,
                    milliliters: sample.quantity.doubleValue(for: .literUnit(with: .milli)),
                    sourceName: sourceName,
                    canDelete: canDelete,
                    kind: (sample.metadata?[HydrationMetadata.kind] as? String)
                        .flatMap(HydrationKind.init(rawValue:))
                        ?? (canDelete ? .water : .external),
                    paletteToken: sample.metadata?[HydrationMetadata.palette] as? String
                        ?? (canDelete ? "aqua" : "external"),
                    iconToken: sample.metadata?[HydrationMetadata.icon] as? String
                        ?? (canDelete ? "drop.fill" : "heart.fill")
                )
            }
            let currentHealthAnchor = entries.map {
                HydrationHealthSampleAnchor(
                    id: $0.id,
                    milliliters: Int($0.milliliters.rounded()),
                    kind: $0.kind,
                    paletteToken: $0.paletteToken,
                    iconToken: $0.iconToken
                )
            }
            let previousHealthAnchor = healthAnchor
            let comparisonAnchor = previousHealthAnchor?.filter {
                !healthMutationsInFlight.contains($0.id)
            }
            let comparisonCurrent = currentHealthAnchor.filter {
                !healthMutationsInFlight.contains($0.id)
            }
            let previousTotalML = Int((liters * 1_000).rounded())
            let previousComposition = composition
            let previousHealthOverlay = healthOverlay
            let overlayUpdate = HydrationHealthReconciler.updatedHealthOverlay(
                previousHealthOverlay,
                ownerID: activeOwnerID,
                localDate: localDate,
                canonicalSampleIDs: canonicalSampleIDs,
                anchor: comparisonAnchor,
                current: comparisonCurrent,
                deletedSampleIDs: healthChanges.deletedSampleIDs
            )
            let reconciled = HydrationHealthReconciler.replacingOverlay(
                previousHealthOverlay,
                with: overlayUpdate.mutations,
                inTotalML: previousTotalML,
                composition: previousComposition
            )
            healthOverlay = overlayUpdate.mutations
            let protectedAnchor = previousHealthAnchor?.filter {
                healthMutationsInFlight.contains($0.id)
            } ?? []
            healthAnchor = overlayUpdate.nextAnchor + protectedAnchor
            liters = Double(reconciled.totalML) / 1_000
            composition = reconciled.composition
            let visibleStateChanged = reconciled.totalML != previousTotalML
                || reconciled.composition != previousComposition
            if visibleStateChanged {
                persistWidgetState(absorbSidecar: false)
            } else if healthAnchor != previousHealthAnchor
                || healthOverlay != previousHealthOverlay
                || healthQueryAnchorData != previousHealthQueryAnchorData {
                persistWidgetState(
                    revision: latestWidgetRevision,
                    absorbSidecar: false
                )
            }
            synchronizeReminderSchedule()
        } catch {
            if !(error is CancellationError) {
                message = String(localized: "Using the last water total.")
            }
        }
    }

    private func beginObserving(_ waterType: HKQuantityType) {
        guard observerQuery == nil else { return }
        let query = HKObserverQuery(sampleType: waterType, predicate: nil) { [weak self] _, completion, error in
            guard error == nil else { completion(); return }
            let observerCompletion = WatchHealthObserverCompletion(completion)
            Task { @MainActor in
                await HydrationObserverDelivery.process(
                    operation: { [weak self] in
                        await self?.refresh()
                        // watchOS may stop the app after the answer, so the reminder has to stand.
                        _ = await self?.reminderQueue.enqueue { 0 }.value
                    },
                    completion: { observerCompletion.call() }
                )
            }
        }
        observerQuery = query
        healthStore.execute(query)
    }

    private func anchoredHealthChanges(
        waterType: HKQuantityType,
        predicate: NSPredicate,
        anchorData: Data?
    ) async throws -> WatchHydrationHealthChanges {
        let anchor = anchorData.flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0)
        }
        return try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<WatchHydrationHealthChanges, Error>) in
            let query = HKAnchoredObjectQuery(
                type: waterType,
                predicate: predicate,
                anchor: anchor,
                limit: HKObjectQueryNoLimit
            ) { _, _, deletedObjects, newAnchor, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let encodedAnchor = newAnchor.flatMap {
                    try? NSKeyedArchiver.archivedData(
                        withRootObject: $0,
                        requiringSecureCoding: true
                    )
                }
                continuation.resume(returning: WatchHydrationHealthChanges(
                    deletedSampleIDs: Set((deletedObjects ?? []).map(\.uuid)),
                    queryAnchorData: encodedAnchor
                ))
            }
            healthStore.execute(query)
        }
    }

    private func apply(_ snapshot: HydrationCompanionSnapshot) {
        let incomingClock = CompanionDayClock(zoneID: snapshot.zoneID)
        guard snapshot.localDate == incomingClock.day() else { return }
        let protectsPendingPreference = pendingPreferenceOwnerID == snapshot.ownerID
            && pendingPreferenceRevision != nil
        if protectsPendingPreference,
           !HydrationPendingPreferencePolicy.acknowledges(
               pending: preferences,
               incoming: snapshot.preferences
           ),
           !HydrationPendingPreferencePolicy.phoneChangedLater(
               pendingRevision: pendingPreferenceRevision,
               phoneRevision: snapshot.preferencesUpdatedAt
           ) {
            return
        }
        guard HydrationComplicationRefreshPolicy.shouldAcceptCompanionRevision(
            acceptedCompanionRevision: acceptedCompanionRevision,
            localWidgetRevision: protectsPendingPreference
                ? pendingPreferenceRevision
                : latestWidgetRevision,
            incomingRevision: snapshot.revision,
            protectsLocalWidgetRevision: protectsPendingPreference
        ) else { return }
        if protectsPendingPreference || pendingPreferenceOwnerID != snapshot.ownerID {
            clearPendingPreferenceRevision()
        }
        absorbWidgetHealthStateIfCurrent()
        if activeOwnerID != snapshot.ownerID || latestWidgetLocalDate != snapshot.localDate || dayClock != incomingClock {
            dayClock = incomingClock
            stateGeneration &+= 1
            healthAnchor = nil
            healthQueryAnchorData = nil
            healthOverlay = []
        }
        let snapshotEventIDs = snapshot.events.reduce(into: Set<UUID>()) { result, event in
            result.insert(event.id)
            if let healthKitSampleID = event.healthKitSampleID {
                result.insert(healthKitSampleID)
            }
        }
        let deferredDeleteUpdate = HydrationDeferredDeleteReconciler.reconcile(
            deferredDeletes,
            snapshotOwnerID: snapshot.ownerID,
            snapshotLocalDate: snapshot.localDate,
            snapshotEventIDs: snapshotEventIDs,
            acknowledgedDeleteIDs: Set(snapshot.acknowledgedDeleteIDs ?? [])
        )
        deferredDeletes = deferredDeleteUpdate.remaining
        persistDeferredDeletes()
        for deletion in deferredDeleteUpdate.toReplay {
            connectivity.send(.deleting(
                eventID: deletion.eventID,
                ownerID: deletion.ownerID
            ))
        }
        let acknowledgedDeleteIDs = Set(snapshot.acknowledgedDeleteIDs ?? [])
        pendingMutations.removeAll {
            $0.action == .delete && acknowledgedDeleteIDs.contains($0.sample.id)
        }
        pendingMutations = HydrationHealthReconciler.unacknowledged(
            pendingMutations,
            snapshotOwnerID: snapshot.ownerID,
            snapshotLocalDate: snapshot.localDate,
            snapshotEventIDs: snapshotEventIDs
        )
        persistPendingMutations()
        canonicalSampleIDs = snapshotEventIDs
        healthOverlay = HydrationHealthReconciler.unacknowledged(
            healthOverlay,
            snapshotOwnerID: snapshot.ownerID,
            snapshotLocalDate: snapshot.localDate,
            snapshotEventIDs: snapshotEventIDs
        )
        let healthOverlaid = HydrationHealthReconciler.applying(
            healthOverlay,
            toTotalML: snapshot.totalML,
            composition: snapshot.composition
        )
        let overlaid = HydrationHealthReconciler.applying(
            pendingMutations,
            toTotalML: healthOverlaid.totalML,
            composition: healthOverlaid.composition
        )
        activeOwnerID = snapshot.ownerID
        restoreSupplements(ownerID: snapshot.ownerID)
        meals.follow(snapshot.ownerID)
        cook.follow(snapshot.ownerID)
        cook.replayPending()
        WatchWorkoutSessionController.shared.updateActiveOwner(
            snapshot.ownerID,
            revision: snapshot.revision
        )
        presets = snapshot.presets
        composition = overlaid.composition
        liters = Double(overlaid.totalML) / 1_000
        preferences = snapshot.preferences
        if let data = try? JSONEncoder().encode(snapshot.preferences) {
            defaults.set(data, forKey: Self.preferencesKey)
        }
        latestWidgetLocalDate = snapshot.localDate
        latestWidgetRevision = snapshot.revision
        acceptedCompanionRevision = snapshot.revision
        defaults.set(snapshot.revision, forKey: Self.acceptedCompanionRevisionKey)
        persistWidgetState(revision: snapshot.revision, absorbSidecar: false)
        requestComplicationReload()
        if isAuthorized {
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        } else {
            withdrawSettledReminder()
        }
    }

    private func disconnectAccount(revision: String) {
        guard HydrationComplicationRefreshPolicy.shouldAcceptCompanionRevision(
            acceptedCompanionRevision: acceptedCompanionRevision,
            localWidgetRevision: latestWidgetRevision,
            incomingRevision: revision
        ) else { return }
        let disconnectedOwnerID = activeOwnerID
        stateGeneration &+= 1
        activeOwnerID = nil
        dayClock = CompanionDayClock(zoneID: nil)
        supplementOwnerID = nil
        supplements = WatchSupplementState()
        nextSteps = []
        if let disconnectedOwnerID { defaults.removeObject(forKey: WatchNextStep.state(ownerID: disconnectedOwnerID)) }
        meals.disconnect()
        cook.follow(nil)
        defaults.removeObject(forKey: WatchSupplementKeys.activeOwner)
        WatchWorkoutSessionController.shared.disconnect(
            ownerID: disconnectedOwnerID,
            revision: revision
        )
        liters = 0
        entries = []
        presets = []
        composition = []
        preferences = .default
        healthAnchor = nil
        healthQueryAnchorData = nil
        canonicalSampleIDs = []
        healthOverlay = []
        pendingMutations = []
        persistPendingMutations()
        clearPendingPreferenceRevision()
        latestWidgetLocalDate = dayClock.day()
        latestWidgetRevision = revision
        acceptedCompanionRevision = revision
        defaults.set(revision, forKey: Self.acceptedCompanionRevisionKey)
        defaults.removeObject(forKey: Self.preferencesKey)
        widgetDefaults?.removeObject(forKey: HydrationWidgetStorage.stateKey)
        widgetDefaults?.removeObject(forKey: HydrationWidgetStorage.healthStateKey)
        widgetDefaults?.set(
            "disconnected|\(revision)",
            forKey: HydrationWidgetStorage.requestedVisibleSignatureKey
        )
        WidgetCenter.shared.reloadTimelines(ofKind: "ch.apexperformance.APEX.water")
        removeHydrationReminders()
    }

    private func watchSampleBelongsToActiveOwner(_ sample: HKQuantitySample) -> Bool {
        guard let activeOwnerID else { return false }
        let explicitOwnerID = (sample.metadata?[HydrationMetadata.ownerID] as? String)
            .flatMap(UUID.init(uuidString:))
        if explicitOwnerID != nil {
            return HydrationHealthSampleOwnershipPolicy.belongs(
                explicitOwnerID: explicitOwnerID,
                sharedClaimOwnerID: nil,
                activeOwnerID: activeOwnerID
            )
        }

        let sharedKey = HydrationWidgetStorage.healthSampleOwnerClaimKey(for: sample.uuid)
        let legacyKey = "apex.hk.hydration.claim.\(sample.uuid.uuidString.lowercased())"
        var sharedClaimOwnerID = widgetDefaults?.string(forKey: sharedKey)
            .flatMap(UUID.init(uuidString:))
        if sharedClaimOwnerID == nil,
           let legacyClaimOwnerID = defaults.string(forKey: legacyKey).flatMap(UUID.init(uuidString:)) {
            widgetDefaults?.set(legacyClaimOwnerID.uuidString.lowercased(), forKey: sharedKey)
            sharedClaimOwnerID = legacyClaimOwnerID
        }
        if sharedClaimOwnerID == nil, widgetDefaults != nil {
            widgetDefaults?.set(activeOwnerID.uuidString.lowercased(), forKey: sharedKey)
            sharedClaimOwnerID = activeOwnerID
        }
        return HydrationHealthSampleOwnershipPolicy.belongs(
            explicitOwnerID: nil,
            sharedClaimOwnerID: sharedClaimOwnerID,
            activeOwnerID: activeOwnerID
        )
    }

    private func persistWidgetState(
        revision explicitRevision: String? = nil,
        absorbSidecar: Bool = true
    ) {
        if absorbSidecar {
            absorbWidgetHealthStateIfCurrent()
        }
        guard let activeOwnerID else { return }
        let revision = explicitRevision ?? HydrationComplicationRefreshPolicy.revision()
        let state = HydrationWidgetState(
            ownerID: activeOwnerID,
            localDate: HydrationWatchScopePolicy.persistenceLocalDate(
                storedLocalDate: latestWidgetLocalDate,
                currentLocalDate: dayClock.day()
            ),
            totalML: Int((liters * 1_000).rounded()),
            targetML: Int((preferences.targetLiters * 1_000).rounded()),
            composition: composition,
            revision: revision,
            healthAnchor: healthAnchor,
            healthQueryAnchorData: healthQueryAnchorData,
            canonicalSampleIDs: canonicalSampleIDs.sorted { $0.uuidString < $1.uuidString },
            healthOverlay: healthOverlay,
            zoneID: dayClock.zoneID
        )
        if let data = try? state.encoded() {
            widgetDefaults?.set(data, forKey: HydrationWidgetStorage.stateKey)
        }
        latestWidgetLocalDate = state.localDate
        latestWidgetRevision = state.revision
    }

    private func requestComplicationReload(retryIfUnrendered: Bool = false) {
        guard let activeOwnerID,
              let localDate = latestWidgetLocalDate,
              let widgetDefaults
        else { return }
        let signature = HydrationComplicationRefreshPolicy.visibleSignature(
            ownerID: activeOwnerID,
            localDate: localDate,
            totalML: Int((liters * 1_000).rounded()),
            targetML: Int((preferences.targetLiters * 1_000).rounded()),
            composition: composition
        )
        guard HydrationComplicationRefreshPolicy.shouldReloadTimeline(
            renderedVisibleSignature: widgetDefaults.string(
                forKey: HydrationWidgetStorage.renderedVisibleSignatureKey
            ),
            requestedVisibleSignature: widgetDefaults.string(
                forKey: HydrationWidgetStorage.requestedVisibleSignatureKey
            ),
            newVisibleSignature: signature,
            retryUnrenderedRequest: retryIfUnrendered
        ) else { return }
        widgetDefaults.set(
            signature,
            forKey: HydrationWidgetStorage.requestedVisibleSignatureKey
        )
        WidgetCenter.shared.reloadTimelines(ofKind: "ch.apexperformance.APEX.water")
    }

    private func rebaseForNewDay(_ localDate: String) {
        stateGeneration &+= 1
        liters = 0
        entries = []
        composition = []
        healthAnchor = []
        healthQueryAnchorData = nil
        canonicalSampleIDs = []
        healthOverlay = []
        pendingMutations = []
        persistPendingMutations()
        latestWidgetLocalDate = localDate
        persistWidgetState(absorbSidecar: false)
        requestComplicationReload()
    }

    private func ensureCurrentDay(_ localDate: String) {
        guard activeOwnerID != nil,
              HydrationWatchScopePolicy.shouldRebase(
                  storedLocalDate: latestWidgetLocalDate,
                  currentLocalDate: localDate
              )
        else { return }
        rebaseForNewDay(localDate)
    }

    private func absorbWidgetHealthStateIfCurrent() {
        guard let activeOwnerID,
              let canonicalData = widgetDefaults?.data(forKey: HydrationWidgetStorage.stateKey),
              let canonical = try? HydrationWidgetState.decode(canonicalData),
              canonical.ownerID == activeOwnerID,
              canonical.localDate == latestWidgetLocalDate,
              canonical.revision == latestWidgetRevision,
              let healthData = widgetDefaults?.data(forKey: HydrationWidgetStorage.healthStateKey),
              let healthState = try? HydrationWidgetHealthState.decode(healthData),
              healthState.matches(canonical)
        else { return }

        let resolved = HydrationWidgetStateResolver.resolve(
            canonical: canonical,
            healthState: healthState
        )
        liters = Double(resolved.totalML) / 1_000
        composition = resolved.composition
        healthAnchor = resolved.healthAnchor
        healthQueryAnchorData = resolved.healthQueryAnchorData
        healthOverlay = resolved.healthOverlay
    }

    private func recordPendingMutation(_ mutation: HydrationPendingMutation) {
        pendingMutations.removeAll { $0.sample.id == mutation.sample.id }
        pendingMutations.append(mutation)
        if var anchor = healthAnchor {
            anchor.removeAll { $0.id == mutation.sample.id }
            if mutation.action == .upsert {
                anchor.append(mutation.sample)
            }
            healthAnchor = anchor
        }
        persistPendingMutations()
    }

    private func persistPendingMutations() {
        if pendingMutations.isEmpty {
            defaults.removeObject(forKey: Self.pendingMutationsKey)
        } else if let data = try? JSONEncoder().encode(pendingMutations) {
            defaults.set(data, forKey: Self.pendingMutationsKey)
        }
    }

    private func persistPendingPreferenceRevision() {
        guard let pendingPreferenceOwnerID, let pendingPreferenceRevision else {
            defaults.removeObject(forKey: Self.pendingPreferenceOwnerKey)
            defaults.removeObject(forKey: Self.pendingPreferenceRevisionKey)
            return
        }
        defaults.set(
            pendingPreferenceOwnerID.uuidString.lowercased(),
            forKey: Self.pendingPreferenceOwnerKey
        )
        defaults.set(pendingPreferenceRevision, forKey: Self.pendingPreferenceRevisionKey)
    }

    private func clearPendingPreferenceRevision() {
        pendingPreferenceOwnerID = nil
        pendingPreferenceRevision = nil
        persistPendingPreferenceRevision()
    }

    private func recordDeferredDelete(_ deletion: HydrationDeferredDelete) {
        deferredDeletes.removeAll {
            $0.ownerID == deletion.ownerID && $0.eventID == deletion.eventID
        }
        deferredDeletes.append(deletion)
        persistDeferredDeletes()
    }

    private func persistDeferredDeletes() {
        if deferredDeletes.isEmpty {
            defaults.removeObject(forKey: Self.deferredDeletesKey)
        } else if let data = try? JSONEncoder().encode(deferredDeletes) {
            defaults.set(data, forKey: Self.deferredDeletesKey)
        }
    }

    private func applyLocalHydrationDelta(
        _ deltaML: Int,
        kind: HydrationKind,
        paletteToken: String,
        iconToken: String
    ) {
        guard deltaML != 0 else { return }
        liters = max(0, liters + (Double(deltaML) / 1_000))

        let matchingAmount = composition
            .filter {
                $0.kind == kind
                    && $0.paletteToken == paletteToken
                    && $0.iconToken == iconToken
            }
            .reduce(0) { $0 + $1.milliliters }
        var adjusted = composition.filter {
            $0.kind != kind
                || $0.paletteToken != paletteToken
                || $0.iconToken != iconToken
        }
        let updatedAmount = max(0, matchingAmount + deltaML)
        if updatedAmount > 0 {
            adjusted.append(HydrationCompositionBand(
                kind: kind,
                paletteToken: paletteToken,
                iconToken: iconToken,
                milliliters: updatedAmount
            ))
        }
        composition = Self.sortedComposition(adjusted)
        persistWidgetState(absorbSidecar: false)
        requestComplicationReload()
    }

    private static func compositionBands(from entries: [WatchHydrationEntry]) -> [HydrationCompositionBand] {
        struct Key: Hashable {
            let kind: HydrationKind
            let palette: String
            let icon: String
        }
        var totals: [Key: Int] = [:]
        for entry in entries {
            let key = Key(kind: entry.kind, palette: entry.paletteToken, icon: entry.iconToken)
            totals[key, default: 0] += Int(entry.milliliters.rounded())
        }
        return sortedComposition(totals.map {
            HydrationCompositionBand(
                kind: $0.key.kind,
                paletteToken: $0.key.palette,
                iconToken: $0.key.icon,
                milliliters: $0.value
            )
        })
    }

    private static func sortedComposition(
        _ bands: [HydrationCompositionBand]
    ) -> [HydrationCompositionBand] {
        let order: [HydrationKind: Int] = [
            .water: 0, .coffee: 1, .tea: 2, .juice: 3, .shake: 4,
            .other: 5, .external: 6, .food: 7, .legacy: 8,
        ]
        return bands.sorted {
            let lhs = (order[$0.kind] ?? 99, $0.paletteToken, $0.iconToken)
            let rhs = (order[$1.kind] ?? 99, $1.paletteToken, $1.iconToken)
            return lhs < rhs
        }
    }

    /// Nobody waits for it, so no drink and no saved setting does either.
    private func synchronizeReminderSchedule() {
        _ = reminderQueue.enqueue { [weak self] in
            await self?.planNextReminder()
            return 0
        }
    }

    /// Until Health has been read the last drink is unknown, so a reminder may only go. A new one could ring right after a drink.
    private func withdrawSettledReminder() {
        guard !preferences.remindersEnabled || liters >= preferences.targetLiters else { return }
        synchronizeReminderSchedule()
    }

    private func planNextReminder() async {
        let now = Date()
        let pending = await ReminderCentre.pending()
        let existing = pending.filter { $0.identifier.hasPrefix(Self.reminderIdentifierPrefix) }

        guard preferences.remindersEnabled,
              let reminderDate = reminderLedger.nextReminderDate(
                now: now,
                liters: liters,
                lastDrinkAt: entries.first?.date,
                preferences: preferences,
                accountZone: dayClock.calendar.timeZone
              )
        else {
            await ReminderCentre.remove(existing.map(\.identifier))
            planReminder(nil)
            return
        }

        let signature = reminderSignature(date: reminderDate)
        if existing.contains(where: { $0.content.userInfo["signature"] as? String == signature }) {
            planReminder(reminderDate)
            return
        }
        await ReminderCentre.remove(existing.map(\.identifier))
        planReminder(nil)

        let status = await ReminderCentre.permission()
        guard [.authorized, .provisional].contains(status) else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "A gentle hydration check")
        content.body = String(
            localized: "You are behind your current hydration pace. A few sips can close the gap."
        )
        content.sound = .default
        content.userInfo = ["signature": signature, "kind": "hydration"]

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: reminderDate
        )
        let request = UNNotificationRequest(
            identifier: Self.reminderIdentifierPrefix + reminderDayKey(reminderDate)
                + ".\(reminderLedger.shownCount(on: reminderDate) + 1)",
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
        // watchOS can answer so late that the minute has passed. It would never ring, but count as one of the day's three.
        guard reminderDate > Date() else { return }
        do {
            try await ReminderCentre.add(request)
            planReminder(reminderDate)
        } catch {
            message = String(localized: "Hydration reminder could not be scheduled.")
        }
    }

    private func removeHydrationReminders() {
        _ = reminderQueue.enqueue { [weak self] in
            await ReminderCentre.remove(
                ReminderCentre.pending().map(\.identifier).filter { $0.hasPrefix(Self.reminderIdentifierPrefix) }
            )
            self?.planReminder(nil)
            return 0
        }
    }

    private func reminderSignature(date: Date) -> String {
        let milliliters = Int((liters * 1_000).rounded())
        let lastEntry = Int((entries.first?.date.timeIntervalSince1970 ?? 0).rounded())
        return "\(milliliters)|\(lastEntry)|\(Int(date.timeIntervalSince1970.rounded()))|\(preferences.targetLiters)"
    }

    private func reminderDayKey(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }

    private var reminderLedger: WatchHydrationReminderLedger {
        defaults.data(forKey: Self.reminderLedgerKey)
            .flatMap { try? JSONDecoder().decode(WatchHydrationReminderLedger.self, from: $0) }
            ?? WatchHydrationReminderLedger()
    }

    private func planReminder(_ date: Date?) {
        var ledger = reminderLedger
        ledger.plan(date, now: Date())
        defaults.set(try? JSONEncoder().encode(ledger), forKey: Self.reminderLedgerKey)
    }

    private var permissionMessage: String {
        String(localized: "Water is off. Allow it on iPhone: Health > profile > Apps and Services > FITR MAX.")
    }

    /// HealthKit's own sentence is for developers and follows no table of the Watch.
    private var failureMessage: String {
        String(localized: "That did not work. Try again.")
    }

    /// Health answers this one on the thread that asks, and can take a minute when it is busy.
    private func refreshAuthorizationStatus(_ waterType: HKQuantityType) async {
        isAuthorized = await Task.detached { [healthStore] in
            healthStore.authorizationStatus(for: waterType) == .sharingAuthorized
        }.value
    }
}
