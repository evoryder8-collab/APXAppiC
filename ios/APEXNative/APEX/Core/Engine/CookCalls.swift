import AudioToolbox
import AVFoundation
import Foundation
@preconcurrency import UserNotifications

/// Lets the iPhone call: with an alarm, where that is not allowed with a notification, and on the open page with a bell of its own.
/// It is only told what is on. What rings after that is made new from it, so nothing old stays and nothing rings twice.
@MainActor
final class CookCalls {
    /// What the person has to know, as an English sentence of the tables.
    enum Note: String, Sendable {
        case why = "Allow this, and your iPhone calls you when the food needs you."
        case silent = "On silent, your iPhone only vibrates, and a Focus such as Do Not Disturb holds my calls back. Turn the sound on and the Focus off while you cook."
        case refused = "Your iPhone may not call you yet. Keep this page open, or allow it in Settings."
    }

    nonisolated static let prefix = CookRing.prefix
    private static let ledger = "apex.cook-along.rings", saidSilent = "apex.cook-along.said-silent"

    private let alarms: (any CookAlarms)?
    private let notices: any NudgeNotificationScheduling
    private let bell: any CookBell
    private let defaults: UserDefaults
    /// The page is open and on the screen.
    private let isPageSeen: @MainActor () -> Bool
    private var watching: Task<Void, Never>?
    /// The call the bell rings for.
    private var belled: String?

    init(alarms: (any CookAlarms)? = systemCookAlarms(), notices: any NudgeNotificationScheduling = SystemNudgeNotificationScheduler.shared,
         bell: any CookBell = SystemCookBell(), defaults: UserDefaults = .standard, isPageSeen: @escaping @MainActor () -> Bool) {
        (self.alarms, self.notices, self.bell, self.defaults, self.isPageSeen) = (alarms, notices, bell, defaults, isPageSeen)
    }

    /// What was planned last, also by an app that was closed since.
    private(set) var planned: [CookRing] {
        get { defaults.data(forKey: Self.ledger).flatMap { try? JSONDecoder().decode([CookRing].self, from: $0) } ?? [] }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.ledger) }
            else { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.ledger) }
        }
    }

    // MARK: - Permission

    /// Only from the tap "It's in the pan". Alarms first, because they are heard on silent, then notifications.
    func ask(_ say: (Note?) -> Void) async {
        if let alarms {
            let permission = await alarms.permission()
            // iOS shows the sentence why, NSAlarmKitUsageDescription.
            if permission.authorised { return say(nil) }
            if permission.canAsk, await alarms.requestPermission() { return say(nil) }
        }
        var permission = await notices.readPermission()
        if permission.canAsk {
            say(.why)
            permission = NudgeNotificationPermission(authorised: await notices.requestPermission(), canAsk: false)
            if permission.authorised { NudgeCenter.allowedForCooking(in: defaults) }
        }
        guard permission.authorised else { return say(.refused) }
        say(defaults.bool(forKey: Self.saidSilent) ? nil : .silent)
        defaults.set(true, forKey: Self.saidSilent)
    }

    func mayCall() async -> Bool {
        if let alarms, await alarms.permission().authorised { return true }
        return await notices.readPermission().authorised
    }

    // MARK: - Ringing

    /// Nil when nothing is on. The one before has ended when this is called again. `isAnew` after the clock of the phone was moved:
    /// what waits was set by the old one. True when alarms ring for all of it.
    @discardableResult
    func set(_ sign: CookSign?, isAnew: Bool = false, now: Date = .now) async -> Bool {
        watching?.cancel()
        let before = planned, rings = sign.map { CookRing.plan($0, after: before, now: now) } ?? []
        planned = rings
        if let belled, !rings.contains(where: { $0.call.id == belled }) {
            self.belled = nil
            bell.stop()
        }
        // What rings right now goes on.
        let kept = Set(rings.filter { !isAnew || $0.at <= now }.map(\.id))
        var left = rings.filter { $0.at > now }, isAllowed = false
        if let alarms {
            let standing = await alarms.standing()
            isAllowed = await alarms.permission().authorised
            for id in standing where !kept.contains(id) { await alarms.remove(id) }
            if isAllowed {
                var refused: [CookRing] = []
                for ring in left where isAnew || !standing.contains(ring.id) {
                    // iOS may have no room for one more alarm. Then a notification calls.
                    do { try await alarms.set(ring) } catch { refused.append(ring) }
                }
                left = refused
            }
        }
        await setNotices(left, gone: before.filter { old in !rings.contains { $0.call.id == old.call.id } }, isAnew: isAnew)
        watch(rings, now: now)
        return isAllowed && left.isEmpty
    }

    private func setNotices(_ rings: [CookRing], gone: [CookRing], isAnew: Bool) async {
        var pending = await notices.pendingNotificationIdentifiers().filter { $0.hasPrefix(Self.prefix) }
        let wanted = isAnew ? [] : Set(rings.map(\.name)), stale = pending.filter { !wanted.contains($0) }
        if !stale.isEmpty { notices.removePendingNotificationRequests(withIdentifiers: stale) }
        if !gone.isEmpty { notices.removeDeliveredNotifications(withIdentifiers: gone.map(\.name)) }
        pending.removeAll(where: stale.contains)
        guard rings.contains(where: { !pending.contains($0.name) }), await notices.readPermission().authorised else { return }
        notices.setNotificationCategories(Set(rings.map { Self.category($0.call) }))
        for ring in rings where !pending.contains(ring.name) { try? await notices.add(Self.request(ring)) }
    }

    /// Someone answered this call somewhere. It is quiet at once, before anybody has read the cookbook.
    func hush(_ call: String) async {
        if belled == call { bell.stop() }
        let rings = planned.filter { $0.call.id == call }, names = rings.map(\.name)
        notices.removePendingNotificationRequests(withIdentifiers: names)
        notices.removeDeliveredNotifications(withIdentifiers: names)
        for ring in rings { await alarms?.remove(ring.id) }
    }

    // MARK: - The open page

    /// While the page is on the screen it shows the call itself, so the alarm would only cover the food. A second before, the bell
    /// begins, and only when that can be heard is the alarm taken away. Whatever goes wrong here, the alarm still rings.
    private func watch(_ rings: [CookRing], now: Date) {
        guard let next = rings.filter({ $0.at > now }).min(by: { $0.at < $1.at }) else { return }
        watching = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.at.timeIntervalSinceNow - 1)))
            guard !Task.isCancelled, let self else { return }
            // A phone that slept meanwhile has rung its alarm already.
            if isPageSeen(), next.at.timeIntervalSinceNow > -1, await bell.ring() {
                guard !Task.isCancelled else { return bell.stop() }
                belled = next.call.id
                planned = planned.map { $0.id == next.id ? CookRing($0.call, owner: $0.owner, isLate: $0.isLate, at: .now) : $0 }
                await alarms?.remove(next.id)
                notices.removePendingNotificationRequests(withIdentifiers: [next.name])
            }
            if !Task.isCancelled { watch(planned, now: max(.now, next.at)) }
        }
    }

    // MARK: - The notification

    static func request(_ ring: CookRing) -> UNNotificationRequest {
        let call = ring.call, content = UNMutableNotificationContent()
        content.title = call.title
        // Through a Focus. Without the entitlement for it iOS takes it for an ordinary one, so the note names the Focus.
        content.interruptionLevel = .timeSensitive
        content.subtitle = call.food
        content.body = ring.isLate ? call.late : call.look
        content.sound = .default
        content.categoryIdentifier = category(call).identifier
        content.threadIdentifier = prefix
        content.userInfo = [prefix: [ring.owner.uuidString, call.id]]
        content.attachments = [call.photo.flatMap { CookPhoto.jpeg($0, for: ring.id) }].compactMap {
            $0.flatMap { try? UNNotificationAttachment(identifier: ring.id.uuidString, url: $0) }
        }
        return UNNotificationRequest(
            identifier: ring.name, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, ring.at.timeIntervalSinceNow), repeats: false)
        )
    }

    /// iOS keeps the buttons apart from the notification, one set for each pair of answers.
    static func category(_ call: CookSign.Call) -> UNNotificationCategory {
        let answers = [(Answer.yes, call.yes)] + (call.no.map { [(.no, $0)] } ?? [])
        return UNNotificationCategory(
            identifier: prefix + answers.map(\.1).joined(separator: "|"),
            actions: answers.map { UNNotificationAction(identifier: $0.0.rawValue, title: $0.1) }, intentIdentifiers: [],
            // What to do is no secret, and whoever has oil on the fingers cannot unlock the phone to read it.
            options: [.hiddenPreviewsShowTitle, .hiddenPreviewsShowSubtitle]
        )
    }

    enum Answer: String { case yes, no }

    /// Whose call a notification is about, and which one.
    nonisolated static func call(in userInfo: [AnyHashable: Any]) -> (owner: UUID, id: String)? {
        guard let both = userInfo[prefix] as? [String], both.count == 2, let owner = UUID(uuidString: both[0]) else { return nil }
        return (owner, both[1])
    }
}

// MARK: - The bell of the open page

@MainActor
protocol CookBell: AnyObject {
    /// False when nobody could hear it.
    func ring() async -> Bool
    func stop()
}

/// Through silent mode, as the alarm it stands in for: someone in the next room has to hear it. A real glockenspiel, see
/// docs/moment-sounds.md.
@MainActor
final class SystemCookBell: CookBell {
    // iOS can take a moment to open the sound, so nothing here runs on the main thread. Both are touched on `queue` only.
    nonisolated private static let queue = DispatchQueue(label: "cook-bell", qos: .userInitiated)
    nonisolated(unsafe) private static var player: AVAudioPlayer?

    func ring() async -> Bool {
        await withCheckedContinuation { heard in Self.queue.async { heard.resume(returning: Self.play()) } }
    }

    func stop() { Self.queue.async(execute: Self.end) }

    nonisolated private static func play() -> Bool {
        let session = AVAudioSession.sharedInstance()
        guard session.outputVolume > 0, let file = Trophy.week([]).chime,
              let bell = try? AVAudioPlayer(contentsOf: file), (try? session.setCategory(.playback, options: .duckOthers)) != nil,
              (try? session.setActive(true)) != nil else { return false }
        bell.numberOfLoops = 11
        player?.stop()
        player = bell
        guard bell.play() else { end(); return false }
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        queue.asyncAfter(deadline: .now() + bell.duration * 12) { if player === bell { end() } }
        return true
    }

    nonisolated private static func end() {
        guard let bell = player else { return }
        player = nil
        bell.stop()
        // Music that was playing comes back to its volume.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
