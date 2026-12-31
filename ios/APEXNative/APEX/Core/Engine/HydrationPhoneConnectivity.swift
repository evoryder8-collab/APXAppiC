import Foundation
@preconcurrency import WatchConnectivity

@MainActor
final class HydrationPhoneConnectivity: NSObject, WCSessionDelegate {
    var mutationHandler: ((HydrationCompanionMutation) async -> Void)?
    var supplementMutationHandler: ((WatchSupplementMutation) async -> Void)?
    var mealMutationHandler: ((WatchMealMutation) async -> Void)?
    var cookAnswerHandler: ((WatchCookAnswer) async -> Void)?
    var companionRefreshHandler: (() -> Void)?
    /// The Watch app was opened and asks for today. That can be what started this app, with no account loaded yet.
    var requestHandler: (() async -> Void)?
    private let session: WCSession?
    // Unupdated Watches only understand their device's date.
    private(set) var supportsAccountDay = false
    private let defaults = UserDefaults.standard
    /// In pixels. The Watch app has no photos: all of them would be 6.6 MB, without those of the dishes, and a dish needs a few.
    private nonisolated static let widestWatch = 422
    /// The photos the Watch was sent for the dish on the stove.
    private var sentPhotos: Set<String> = []
    /// The water on the watch face has the first call on the transfers that wake a closed Watch app, fifty a day.
    private static let transfersForWater = 20
    private static let visibleSignatureKey =
        "ch.apexperformance.APEX.watch.complication.visible-signature.v1"

    override init() {
        if WCSession.isSupported() {
            session = .default
        } else {
            session = nil
        }
        super.init()
        session?.delegate = self
        session?.activate()
    }

    func publish(
        _ snapshot: HydrationCompanionSnapshot,
        supplements: WatchSupplementSnapshot,
        meals: WatchMealSnapshot?,
        nextSteps: [NextStepDay]
    ) {
        guard let session, let data = try? snapshot.encoded(),
              supplements.ownerID == snapshot.ownerID,
              let supplementData = try? JSONEncoder().encode(supplements) else { return }
        // Both features share the one latest application context. Publishing a
        // checklist must never replace hydration or consume complication quota.
        var payload = session.applicationContext
        payload.removeValue(forKey: HydrationCompanionKeys.disconnected)
        payload.removeValue(forKey: HydrationCompanionKeys.disconnectedRevision)
        payload[HydrationCompanionKeys.snapshot] = data
        payload[WatchSupplementKeys.snapshot] = supplementData
        if let meals, meals.ownerID == snapshot.ownerID, let mealData = try? meals.encoded() {
            payload[WatchMealKeys.snapshot] = mealData
        } else {
            payload.removeValue(forKey: WatchMealKeys.snapshot)
        }
        payload[WatchNextStep.key] = WatchNextStep.encoded(nextSteps.filter { $0.ownerID == snapshot.ownerID })
        try? session.updateApplicationContext(payload)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
#if os(iOS)
        let visibleSignature = HydrationComplicationRefreshPolicy.visibleSignature(
            ownerID: snapshot.ownerID,
            localDate: snapshot.localDate,
            totalML: snapshot.totalML,
            targetML: snapshot.targetML,
            composition: snapshot.composition
        )
        if HydrationComplicationRefreshPolicy.shouldRequestImmediateTransfer(
            complicationEnabled: session.isComplicationEnabled,
            remainingTransfers: session.remainingComplicationUserInfoTransfers,
            previousVisibleSignature: defaults.string(forKey: Self.visibleSignatureKey),
            newVisibleSignature: visibleSignature
        ) {
            // Meals and steps stay out of the watch face's small transfer budget; the face never shows them.
            session.transferCurrentComplicationUserInfo(
                payload.filter { $0.key != WatchMealKeys.snapshot && $0.key != WatchNextStep.key }
            )
            defaults.set(visibleSignature, forKey: Self.visibleSignatureKey)
        }
#endif
    }

    /// What is on at the stove, or that nothing is. It stays in the package, so a Watch that was away gets it with the next one.
    func publish(_ sign: CookSign?, ownerID: UUID, isRungByPhone: Bool) {
        guard let session, session.activationState == .activated else { return }
        var payload = session.applicationContext
        let held = (payload[WatchCook.news] as? Data).flatMap(WatchCookNews.decode)
        let news = WatchCookNews.next(after: held, ownerID: ownerID, sign: sign, isRungByPhone: isRungByPhone, heard: WatchCook.heard())
        if news != held, let data = try? news.encoded() {
            payload[WatchCook.news] = data
            try? session.updateApplicationContext(payload)
            if session.isReachable {
                session.sendMessage([WatchCook.news: data], replyHandler: nil, errorHandler: nil)
            } else if session.isComplicationEnabled, session.remainingComplicationUserInfoTransfers > Self.transfersForWater {
                session.transferCurrentComplicationUserInfo([WatchCook.news: data])
            }
        }
        guard session.isWatchAppInstalled else { return }
        let photos = Set(sign?.calls.compactMap(\.photo) ?? [])
        // The Watch drops its photos once nothing is on.
        if sign == nil { sentPhotos = [] }
        for photo in photos.subtracting(sentPhotos) {
            sentPhotos.insert(photo)
            Task {
                guard let file = await Task.detached(operation: { CookPhoto.jpeg(photo, for: UUID(), pixels: Self.widestWatch) }).value else { return }
                session.transferFile(file, metadata: [WatchCook.photo: photo])
            }
        }
    }

    func publishDisconnected() {
        guard let session else { return }
        let payload: [String: Any] = [
            HydrationCompanionKeys.disconnected: true,
            HydrationCompanionKeys.disconnectedRevision:
                HydrationComplicationRefreshPolicy.revision(),
        ]
        try? session.updateApplicationContext(payload)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func send(_ command: WatchWorkoutCommand) {
        guard let session, let data = try? command.encoded() else { return }
        let payload: [String: Any] = [HydrationCompanionKeys.workoutCommand: data]
        session.transferUserInfo(payload)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard error == nil, activationState == .activated else { return }
        let supported = session.receivedApplicationContext[HydrationCompanionKeys.supportsAccountDay] as? Bool == true
        Task { @MainActor [weak self] in
            self?.supportsAccountDay = supported
            self?.companionRefreshHandler?()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let supported = context[HydrationCompanionKeys.supportsAccountDay] as? Bool == true
        Task { @MainActor [weak self] in
            self?.supportsAccountDay = supported
            self?.companionRefreshHandler?()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor [weak self] in self?.companionRefreshHandler?() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(userInfo)
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
        guard error != nil, let photo = fileTransfer.file.metadata?[WatchCook.photo] as? String else { return }
        Task { @MainActor [weak self] in self?.sentPhotos.remove(photo) }
    }

    nonisolated private func receive(_ payload: [String: Any]) {
        let mutation = (payload[HydrationCompanionKeys.mutation] as? Data)
            .flatMap { try? HydrationCompanionMutation.decode($0) }
        let supplementMutation = (payload[WatchSupplementKeys.mutation] as? Data)
            .flatMap { try? JSONDecoder().decode(WatchSupplementMutation.self, from: $0) }
        let mealMutation = (payload[WatchMealKeys.mutation] as? Data)
            .flatMap { try? JSONDecoder().decode(WatchMealMutation.self, from: $0) }
        let cookAnswer = (payload[WatchCook.answer] as? Data)
            .flatMap { try? JSONDecoder().decode(WatchCookAnswer.self, from: $0) }
        let supportsDay = payload[HydrationCompanionKeys.supportsAccountDay] as? Bool == true
        let requestsSnapshot = payload[WatchSupplementKeys.request] as? Bool == true
        Task { @MainActor [weak self] in
            if requestsSnapshot {
                self?.supportsAccountDay = supportsDay
                await self?.requestHandler?()
            }
            if let mutation { await self?.mutationHandler?(mutation) }
            if let supplementMutation { await self?.supplementMutationHandler?(supplementMutation) }
            if let mealMutation { await self?.mealMutationHandler?(mealMutation) }
            if let cookAnswer { await self?.cookAnswerHandler?(cookAnswer) }
        }
    }
}
