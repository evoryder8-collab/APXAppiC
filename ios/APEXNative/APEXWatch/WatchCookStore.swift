import UIKit
import UserNotifications
import WatchKit

/// What is on at the stove, for the account the phone last connected, and the tap on the wrist when it needs somebody.
///
/// A notification of this Watch rings with the app closed and the wrist down, stays on the Watch, and needs no entitlement. An extended
/// runtime session cannot do that: only its alarm kind can be set ahead, one at a time, and it can be set and taken back only while the
/// app is open, so an answer on the phone would leave it ringing. An open app taps by itself, because watchOS holds a notification of the
/// Watch back for some seconds to see whether the phone brings the same one.
@MainActor
final class WatchCookStore: NSObject, ObservableObject {
    @Published private(set) var state = WatchCookState()
    /// Without permission only an open app can tap.
    @Published private(set) var mayRing = true
    /// Grows with every photo, so that a page that waits for one looks again.
    @Published private(set) var photoCount = 0
    private var ownerID: UUID?
    private let defaults: UserDefaults
    private let connectivity: WatchHydrationConnectivity
    private let haptics: () -> Bool
    private var planning: Task<Void, Never>?
    /// The calls this app has tapped for while it was open.
    private var rung: Set<String> = []

    private enum Answer: String { case yes, no }

    init(defaults: UserDefaults, connectivity: WatchHydrationConnectivity, ownerID: UUID?, haptics: @escaping () -> Bool) {
        self.defaults = defaults
        self.connectivity = connectivity
        self.haptics = haptics
        super.init()
        #if DEBUG
        if let preview = WatchCookState.preview {
            state = preview
            plan()
            return
        }
        #endif
        if let ownerID { follow(ownerID) }
    }

    /// The account the phone connected, or none. The clocks of another one stop ringing here, its answers wait for its return.
    func follow(_ ownerID: UUID?) {
        #if DEBUG
        if WatchCookState.preview != nil { return }
        #endif
        guard ownerID != self.ownerID else { return }
        self.ownerID = ownerID
        state = ownerID.flatMap { defaults.data(forKey: WatchCook.state(ownerID: $0)) }
            .flatMap { try? JSONDecoder().decode(WatchCookState.self, from: $0) }
            .flatMap { $0.news?.ownerID == ownerID ? $0 : nil } ?? WatchCookState()
        plan()
    }

    /// The caller has checked that the news belong to the connected account.
    func accept(_ news: WatchCookNews) {
        follow(news.ownerID)
        guard state.accept(news) else { return }
        if news.sign == nil { WatchCookPhotos.clear() }
        persist()
        plan()
        replayPending()
    }

    func replayPending() { state.pending.forEach(connectivity.send) }

    func answer(_ callID: CookSign.Call.ID, isDone: Bool) {
        guard let answer = state.answer(callID, isDone: isDone) else { return }
        persist()
        connectivity.send(answer)
        plan()
        if haptics() { WKInterfaceDevice.current().play(.success) }
    }

    func photoArrived() {
        photoCount += 1
        plan()
    }

    /// The open app at the moment of a call. Its notification is no longer needed.
    func ring(_ ring: WatchCookRing) {
        guard state.news?.isRungByPhone != true, rung.insert(ring.id).inserted else { return }
        WKInterfaceDevice.current().play(.notification)
        Task.detached { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [ring.id]) }
    }

    /// Asked while the app is open and something is on, the first time it is needed.
    func askToRing() async {
        #if DEBUG
        if WatchCookState.preview != nil { return }
        #endif
        guard state.news?.isRungByPhone != true, !state.calls.isEmpty else { return }
        mayRing = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        plan()
    }

    func finishPlanning() async { await planning?.value }

    private func persist() {
        guard let ownerID, state.news?.ownerID == ownerID, let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: WatchCook.state(ownerID: ownerID))
    }

    // MARK: Notifications

    /// Everything that rings follows from what is on now: nothing old stays, nothing is there twice. One after another, because watchOS
    /// can take long to answer, and each with the state at its turn.
    private func plan() {
        let earlier = planning
        planning = Task {
            await earlier?.value
            let now = Date.now
            await Self.set(state.news?.isRungByPhone == true ? [] : state.rings(after: now).filter { !rung.contains($0.id) }, open: state.calls)
        }
    }

    /// Away from the main thread: watchOS answers a removal on the thread that asks, and on a busy Watch that can take a minute.
    private nonisolated static func set(_ rings: [WatchCookRing], open: [CookSign.Call]) async {
        let centre = UNUserNotificationCenter.current(), wanted = Dictionary(uniqueKeysWithValues: rings.map { ($0.id, says($0)) })
        let pending = await centre.pendingNotificationRequests().filter { $0.identifier.hasPrefix(WatchCookRing.prefix) }
        let kept = Set(pending.filter { $0.content.userInfo["says"] as? String == wanted[$0.identifier] }.map(\.identifier))
        centre.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { !kept.contains($0) })
        // One that has rung stays on the Watch until its call is answered, here or on the phone.
        let openIDs = Set(open.map(\.id))
        centre.removeDeliveredNotifications(withIdentifiers: await centre.deliveredNotifications().map(\.request).filter {
            $0.identifier.hasPrefix(WatchCookRing.prefix) && !openIDs.contains($0.content.userInfo["call"] as? String ?? "")
        }.map(\.identifier))
        if !open.isEmpty { centre.setNotificationCategories(Set(open.map(category))) }
        for ring in rings where !kept.contains(ring.id) {
            let wait = ring.at.timeIntervalSinceNow
            guard wait > 0 else { continue }
            try? await centre.add(UNNotificationRequest(identifier: ring.id, content: content(ring),
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
        }
    }

    /// Everything a person sees of it. Where this is the same, the one that waits already stays.
    private nonisolated static func says(_ ring: WatchCookRing) -> String {
        let call = ring.call, hasPhoto = call.photo.map { FileManager.default.fileExists(atPath: WatchCookPhotos.file($0).path) } ?? false
        return [call.title, call.food, ring.isLate ? call.late : call.look, call.yes, call.no ?? "", "\(hasPhoto)"].joined(separator: "|")
    }

    private nonisolated static func content(_ ring: WatchCookRing) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent(), call = ring.call
        content.title = call.title
        content.subtitle = call.food
        content.body = ring.isLate ? call.late : call.look
        content.sound = .default
        content.categoryIdentifier = category(call).identifier
        content.threadIdentifier = WatchCookRing.prefix
        // watchOS takes the file away with the notification, so it gets a copy.
        if let photo = call.photo.flatMap(WatchCookPhotos.copy), let attachment = try? UNNotificationAttachment(identifier: "photo", url: photo) {
            content.attachments = [attachment]
        }
        content.userInfo = ["call": call.id, "says": says(ring)]
        return content
    }

    /// The buttons carry the words of the call. The first one is what a double tap answers.
    private nonisolated static func category(_ call: CookSign.Call) -> UNNotificationCategory {
        UNNotificationCategory(
            identifier: "\(WatchCookRing.prefix)\(call.yes)|\(call.no ?? "")",
            actions: [UNNotificationAction(identifier: Answer.yes.rawValue, title: call.yes)]
                + (call.no.map { [UNNotificationAction(identifier: Answer.no.rawValue, title: $0)] } ?? []),
            intentIdentifiers: []
        )
    }
}

extension WatchCookStore: UNUserNotificationCenterDelegate {
    /// The open app shows the call itself, and its tap may have come already. With the wrist down only the system can tap.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let id = notification.request.identifier
        return await MainActor.run {
            guard id.hasPrefix(WatchCookRing.prefix) else { return [] }
            guard WKApplication.shared().applicationState == .active else { return [.banner, .list, .sound] }
            if let ring = state.calls.flatMap({ [WatchCookRing(call: $0, isLate: false), WatchCookRing(call: $0, isLate: true)] }).first(where: { $0.id == id }) {
                self.ring(ring)
            }
            return []
        }
    }

    /// The answer may be what started the app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let call = response.notification.request.content.userInfo["call"] as? String,
              let answer = Answer(rawValue: response.actionIdentifier) else { return }
        await self.answer(call, isDone: answer == .yes)
        await connectivity.finishReceiving()
        await replayPending()
        await finishPlanning()
    }
}

/// The photos of the calls. The phone sends them with the dish, and they go when the stove is off.
enum WatchCookPhotos {
    private static let folder = URL.cachesDirectory.appending(path: "cook")

    static func file(_ name: String) -> URL { folder.appending(path: name.replacing("/", with: "-") + ".jpg") }

    static func image(_ name: String) -> UIImage? {
        #if DEBUG
        // APEX_WATCH_PREVIEW_PHOTO is a photo on the Mac.
        if let preview = ProcessInfo.processInfo.environment["APEX_WATCH_PREVIEW_PHOTO"] { return UIImage(contentsOfFile: preview) }
        #endif
        return UIImage(contentsOfFile: file(name).path)
    }

    static func keep(_ sent: URL, as name: String) -> Bool {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? files.removeItem(at: file(name))
        return (try? files.moveItem(at: sent, to: file(name))) != nil
    }

    static func copy(_ name: String) -> URL? {
        let copy = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
        return (try? FileManager.default.copyItem(at: file(name), to: copy)) == nil ? nil : copy
    }

    static func clear() { try? FileManager.default.removeItem(at: folder) }
}
