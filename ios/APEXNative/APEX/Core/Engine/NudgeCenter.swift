import Foundation
@preconcurrency import UserNotifications

struct NudgeNotificationPermission: Equatable, Sendable {
    let authorised: Bool
    let canAsk: Bool
}

@MainActor
protocol NudgeNotificationScheduling: AnyObject {
    func readPermission() async -> NudgeNotificationPermission
    func requestPermission() async -> Bool
    func pendingNotificationIdentifiers() async -> [String]
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>)
    func add(_ request: UNNotificationRequest) async throws
}

/// The buttons a reminder can carry.
enum ReminderAction: String, Sendable {
    case log, change, taken, done, later, undo

    /// An English sentence of the tables, for an answer that could not be saved.
    var refusal: String {
        self == .undo ? "Still logged. Open FITR MAX to change it." : "Not saved yet. Open FITR MAX to finish."
    }
}

/// Every call that changes something runs on a queue of its own, in order. iOS answers a removal on the thread that
/// asks, and on a busy phone that can take a minute. On the main thread the whole app would stand still. A question about
/// the permission changes nothing and never stands in that line: someone has just tapped a switch and waits for it.
final class SystemNudgeNotificationScheduler: NudgeNotificationScheduling {
    static let shared = SystemNudgeNotificationScheduler()
    private let queue: DispatchQueue

    init(queue: DispatchQueue = DispatchQueue(label: "ch.apexperformance.reminders", qos: .userInitiated)) { self.queue = queue }

    func readPermission() async -> NudgeNotificationPermission {
        let status = await withCheckedContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async {
                UNUserNotificationCenter.current().getNotificationSettings { answer.resume(returning: $0.authorizationStatus) }
            }
        }
        return NudgeNotificationPermission(
            authorised: [.authorized, .provisional, .ephemeral].contains(status),
            canAsk: status == .notDetermined
        )
    }

    func requestPermission() async -> Bool {
        await withCheckedContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                    answer.resume(returning: granted)
                }
            }
        }
    }

    func pendingNotificationIdentifiers() async -> [String] {
        await withCheckedContinuation { answer in
            queue.async {
                UNUserNotificationCenter.current().getPendingNotificationRequests {
                    answer.resume(returning: $0.map(\.identifier))
                }
            }
        }
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        queue.async {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
        }
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        queue.async {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    /// iOS only takes all of them at once, and the reminders and the stove each know only their own.
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        queue.async {
            let center = UNUserNotificationCenter.current(), isRead = DispatchSemaphore(value: 0), names = Set(categories.map(\.identifier))
            nonisolated(unsafe) var others: Set<UNNotificationCategory> = []
            center.getNotificationCategories { all in
                others = all.filter { !names.contains($0.identifier) }
                isRead.signal()
            }
            isRead.wait()
            center.setNotificationCategories(categories.union(others))
        }
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Void, any Error>) in
            queue.async {
                UNUserNotificationCenter.current().add(request) { error in
                    if let error { answer.resume(throwing: error) } else { answer.resume() }
                }
            }
        }
    }
}

/// Decides what today deserves a reminder about, and delivers it two ways:
/// a local notification in the evening, and a bell inside the app. Whoever asks
/// for them also gets one at each of their own meal and supplement times.
///
/// There is no server here, so the evening notification is rescheduled from
/// live data every time the app is opened or something is logged. If the day
/// no longer warrants it, the pending request is cancelled rather than left to
/// fire on stale information, which is the failure people actually notice:
/// being told they are short on protein an hour after they hit the target.
@Observable
@MainActor
final class NudgeCenter {

    static let shared = NudgeCenter()

    private var reminderCalendar = Calendar(identifier: .gregorian)
    private(set) var pending: [DailyNudges.Nudge] = []
    private var activeOwnerID: UUID?
    private var schedulingGeneration: UInt64 = 0
    private var accountCleanupGeneration: UInt64 = 0
    private let notificationScheduler: any NudgeNotificationScheduling
    private let defaults: UserDefaults

    /* The scheduling half of a refresh, held so a newer refresh can cancel it.
       Being on the main actor stops two refreshes running at once, but not from
       interleaving: each suspends at its first await and the other resumes.
       Two of them racing could re-add a reminder the newer one had just
       cleared, which is the exact failure this type exists to avoid, telling
       someone they are short on protein an hour after they hit the target.
       Cancelling means the most recent view of the day is the one that wins. */
    private var scheduling: Task<Void, Never>?
    private var accountCleanup: Task<Void, Never>?
    private(set) var authorised = false
    /// The person switched meal and supplement reminders on on this phone. The account's switch alone may have been
    /// set in a browser, and no phone rings because of that.
    private(set) var mealRemindersAgreed = false

    /// Nudges the user has already opened, so the bell stops claiming they are new.
    private var readIDs: Set<String> {
        get {
            guard let activeOwnerID else { return [] }
            return Set(defaults.stringArray(forKey: Self.readKey(for: activeOwnerID)) ?? [])
        }
        set {
            guard let activeOwnerID else { return }
            defaults.set(Array(newValue), forKey: Self.readKey(for: activeOwnerID))
        }
    }
    private static let identifierPrefix = "apex.nudge."
    private static let onlyCookingKey = "apex.nudge.only-cooking"

    init(
        notificationScheduler: any NudgeNotificationScheduling = SystemNudgeNotificationScheduler.shared,
        defaults: UserDefaults = .standard
    ) {
        self.notificationScheduler = notificationScheduler
        self.defaults = defaults
    }

    /// Establish the account which owns the bell's visible state and local
    /// notifications. AppSession calls this only after its dashboard identity
    /// is verified.
    func activate(ownerID: UUID) {
        guard activeOwnerID != ownerID else { return }
        let previousOwnerID = activeOwnerID
        invalidateScheduling()
        invalidateAccountCleanup()
        activeOwnerID = ownerID
        mealRemindersAgreed = defaults.bool(forKey: Self.agreementKey(for: ownerID))
        pending = []
        if let previousOwnerID {
            removeKnownScheduledNotifications(for: previousOwnerID)
        }
        reconcileScheduledAsynchronously(activeOwnerID: ownerID)
    }

    /// Synchronously removes account-owned UI state and every known reminder
    /// at logout or before an account switch. An asynchronous inventory pass
    /// follows to catch legacy identifiers.
    func clearAccountBoundary() {
        let previousOwnerID = activeOwnerID
        invalidateScheduling()
        invalidateAccountCleanup()
        activeOwnerID = nil
        mealRemindersAgreed = false
        pending = []
        if let previousOwnerID {
            removeKnownScheduledNotifications(for: previousOwnerID)
        }
        reconcileScheduledAsynchronously(activeOwnerID: nil)
    }

    static func notificationIdentifier(ownerID: UUID, kind: DailyNudges.Kind) -> String {
        notificationIdentifier(ownerID: ownerID, name: kind.rawValue)
    }

    /// `name` is a slot's key, the same with ".later" for the second time, or a note's name.
    static func notificationIdentifier(ownerID: UUID, name: String) -> String {
        identifierPrefix + ownerID.uuidString.lowercased() + "." + name
    }

    func setMealReminders(agreed: Bool, ownerID: UUID) {
        guard activeOwnerID == ownerID else { return }
        defaults.set(agreed, forKey: Self.agreementKey(for: ownerID))
        mealRemindersAgreed = agreed
    }

    var unreadCount: Int { pending.filter { !readIDs.contains($0.id) }.count }

    func isRead(_ nudge: DailyNudges.Nudge) -> Bool { readIDs.contains(nudge.id) }

    func markRead(_ nudge: DailyNudges.Nudge) { readIDs.insert(nudge.id) }

    func markAllRead(ownerID: UUID) {
        guard activeOwnerID == ownerID else { return }
        readIDs.formUnion(pending.map(\.id))
    }

    /// Turn on evening delivery from an explicit tap, and schedule immediately
    /// so the first reminder is not lost to the gap before the next refresh.
    func enableEveningDelivery(ownerID: UUID) async {
        /* The sheet supplies the owner captured at tap time. Never recover the
           owner here from mutable singleton state: a queued Account-A tap may
           not start until Account B is already active. */
        guard activeOwnerID == ownerID else { return }
        let generation = schedulingGeneration
        guard await requestPermission(ownerID: ownerID) else { return }
        guard schedulingIsCurrent(ownerID: ownerID, generation: generation) else { return }
        await schedule(eveningRequests(pending, ownerID: ownerID), ownerID: ownerID, generation: generation)
    }

    /// Whether the system prompt has never been shown, so the sheet knows to
    /// offer it rather than silently doing nothing.
    private(set) var canAskForPermission = false

    /// Nobody answered the question about reminders on this phone, neither in the app nor in the one iOS asks.
    func remindersWereNeverAsked(ownerID: UUID) -> Bool {
        guard activeOwnerID == ownerID, defaults.object(forKey: Self.agreementKey(for: ownerID)) == nil else { return false }
        #if DEBUG
        // A test phone was asked long ago.
        if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-never-asked") { return true }
        #endif
        return canAskForPermission
    }

    /// Read the current state without prompting for anything.
    func readPermission(ownerID: UUID) async {
        guard activeOwnerID == ownerID else { return }
        let generation = accountCleanupGeneration
        let permission = await notificationScheduler.readPermission()
        guard accountCleanupIsCurrent(
            activeOwnerID: ownerID,
            generation: generation
        ) else { return }
        let isForCooking = permission.authorised && defaults.bool(forKey: Self.onlyCookingKey)
        authorised = permission.authorised && !isForCooking
        canAskForPermission = permission.canAsk || isForCooking
    }

    /// The person let the stove call. That was no yes to reminders, which are still asked for as if iOS had said nothing.
    static func allowedForCooking(in defaults: UserDefaults) { defaults.set(true, forKey: onlyCookingKey) }

    /// Ask, only ever from an explicit tap.
    ///
    /// Prompting on first launch, before the app has done anything for anyone,
    /// is how an app earns a permanent no. The bell works either way; the
    /// system prompt only buys the evening delivery.
    @discardableResult
    func requestPermission(ownerID: UUID) async -> Bool {
        activate(ownerID: ownerID)
        let granted = await notificationScheduler.requestPermission()
        // Only the account counts: a sync may renew the reminders while the question is open.
        guard activeOwnerID == ownerID else { return false }
        authorised = granted
        canAskForPermission = false
        defaults.removeObject(forKey: Self.onlyCookingKey)
        return authorised
    }

    /// Show the day's reminders and re-register the evening one, and those for the open meal and supplement `slots`.
    /// The caller never waits for iOS to do the second part: that can take a minute on a busy phone, and a saved meal
    /// would keep its window open that long.
    @discardableResult
    func refresh(
        _ nudges: [DailyNudges.Nudge], slots: [MealReminders.Slot] = [], data: DashboardData = .empty, plan: PlanMenu? = nil,
        now: Date = .now, timeZone: TimeZone = .current
    ) -> Task<Void, Never>? {
        /* Set without suspending, so what the bell shows is always the
           newest answer even if the scheduling below is overtaken. */
        reminderCalendar.timeZone = timeZone
        pending = nudges

        guard let ownerID = activeOwnerID else { return nil }
        let slots = mealRemindersAgreed ? slots : slots.filter(\.isAboutBoxes)
        // Creatine rings once, at the person's own time where the supplements have reminders. The bell still shows it.
        let nudges = slots.allSatisfy(\.isAboutBoxes) ? nudges : nudges.filter { $0.kind != .creatineMissed }
        // Withdrawn at once. If the phone is locked before iOS answers, a reminder for a target already met would ring.
        removeKnownScheduledNotifications(for: ownerID, except: Set(nudges.map(\.kind)))
        let due = dueReminders(slots, ownerID: ownerID, now: now)
        withdrawAnswered(open: slots, due: Set(due.map(\.identifier)), ownerID: ownerID, now: now)
        // The overtaken one ends first, so its clean-up cannot take away the reminder set here.
        let overtaken = scheduling
        invalidateScheduling()
        let generation = schedulingGeneration
        let work = Task { @MainActor [weak self, nudges, ownerID, generation] in
            await overtaken?.value
            guard let self, !Task.isCancelled else { return }
            guard !nudges.isEmpty || !due.isEmpty else {
                await self.schedule([], ownerID: ownerID, generation: generation)
                return
            }
            /* Only ever schedules against permission the user has already
               given. Nothing here can raise the system prompt, so opening the
               app never costs the user a dialog they did not ask for. */
            await self.readPermission(ownerID: ownerID)
            guard self.schedulingIsCurrent(ownerID: ownerID, generation: generation), self.authorised else { return }
            var requests = self.eveningRequests(nudges, ownerID: ownerID, now: now)
            if !due.isEmpty {
                self.registerCategories()
                let usual = await MealReminders.usualMeals(
                    for: due.map(\.slot), ownerID: ownerID, data: data, plan: plan, language: LanguageState.shared.language
                )
                for each in due { requests.append(await self.request(each, usual: usual[each.slot.key], data: data, plan: plan, ownerID: ownerID)) }
            }
            await self.schedule(requests, ownerID: ownerID, generation: generation)
        }
        scheduling = work
        return work
    }

    // MARK: - Delivery

    private func eveningRequests(_ nudges: [DailyNudges.Nudge], ownerID: UUID, now: Date = .now) -> [UNNotificationRequest] {
        nudges.compactMap { nudge in
            // Registered for the nudge's own evening, and not at all once it has passed.
            guard var components = DailyNudges.eveningTrigger(for: nudge.date, now: now, calendar: reminderCalendar) else { return nil }
            components.timeZone = reminderCalendar.timeZone
            let content = UNMutableNotificationContent()
            /* Composed here rather than stored on the nudge, so the reminder
               arrives in the language the app is set to. */
            content.title = NudgeCopy.title(nudge, LanguageState.shared)
            content.body = NudgeCopy.body(nudge, LanguageState.shared)
            content.sound = .default
            content.userInfo = ReminderTopic(ownerID: ownerID, subject: .evening(nudge.kind)).userInfo

            return UNNotificationRequest(
                identifier: Self.notificationIdentifier(ownerID: ownerID, kind: nudge.kind),
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )
        }
    }

    /// Hands the requests to iOS. A request replaces the one with its name, so nothing is taken away first: the app can
    /// be suspended at any point here, right after a meal was saved, and the later reminders would be gone.
    private func schedule(_ requests: [UNNotificationRequest], ownerID: UUID, generation: UInt64) async {
        guard schedulingIsCurrent(ownerID: ownerID, generation: generation) else { return }
        await clearScheduled(
            for: ownerID, generation: generation,
            except: Set(requests.map(\.identifier)).union(registered(for: ownerID))
        )
        for request in requests {
            guard schedulingIsCurrent(ownerID: ownerID, generation: generation) else { return }
            try? await notificationScheduler.add(request)
            guard schedulingIsCurrent(ownerID: ownerID, generation: generation) else {
                notificationScheduler.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                return
            }
        }
    }

    private func clearScheduled(for ownerID: UUID, generation: UInt64, except kept: Set<String>) async {
        let existing = await notificationScheduler.pendingNotificationIdentifiers()
        guard schedulingIsCurrent(ownerID: ownerID, generation: generation) else { return }
        let prefix = Self.identifierPrefix + ownerID.uuidString.lowercased() + "."
        let stale = existing.filter { $0.hasPrefix(prefix) && !kept.contains($0) }
        notificationScheduler.removePendingNotificationRequests(withIdentifiers: stale)
    }

    /// Account boundaries cannot wait for an asynchronous notification-centre
    /// inventory: the old process may terminate or a due reminder may fire
    /// before that query returns. Remove every currently supported identifier
    /// immediately; reconciliation still follows for legacy and future IDs.
    /// One that already rang leaves the lock screen as well.
    private func removeKnownScheduledNotifications(for ownerID: UUID, except kept: Set<DailyNudges.Kind>? = nil) {
        var identifiers = [
            DailyNudges.Kind.proteinShort,
            DailyNudges.Kind.creatineMissed
        ].filter { kept?.contains($0) != true }.map { Self.notificationIdentifier(ownerID: ownerID, kind: $0) }
        if kept == nil {
            identifiers += registered(for: ownerID)
            defaults.removeObject(forKey: Self.registeredKey(for: ownerID))
        }
        notificationScheduler.removePendingNotificationRequests(withIdentifiers: identifiers)
        notificationScheduler.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func invalidateScheduling() {
        schedulingGeneration &+= 1
        scheduling?.cancel()
    }

    private func invalidateAccountCleanup() {
        accountCleanupGeneration &+= 1
        accountCleanup?.cancel()
        accountCleanup = nil
    }

    private func schedulingIsCurrent(ownerID: UUID, generation: UInt64) -> Bool {
        !Task.isCancelled && activeOwnerID == ownerID && schedulingGeneration == generation
    }

    private func reconcileScheduledAsynchronously(activeOwnerID ownerID: UUID?) {
        let generation = accountCleanupGeneration
        accountCleanup = Task { @MainActor [weak self] in
            await self?.reconcileScheduledNotifications(
                activeOwnerID: ownerID,
                generation: generation
            )
        }
    }

    private func reconcileScheduledNotifications(
        activeOwnerID expectedOwnerID: UUID?,
        generation: UInt64
    ) async {
        let existing = await notificationScheduler.pendingNotificationIdentifiers()
        guard accountCleanupIsCurrent(
            activeOwnerID: expectedOwnerID,
            generation: generation
        ) else { return }
        // What another account was shown before the app was last closed can still be on the lock screen.
        let activeKey = expectedOwnerID.map(Self.registeredKey)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.registeredPrefix) && key != activeKey {
            notificationScheduler.removeDeliveredNotifications(withIdentifiers: defaults.stringArray(forKey: key) ?? [])
            defaults.removeObject(forKey: key)
        }
        let activePrefix = expectedOwnerID.map {
            Self.identifierPrefix + $0.uuidString.lowercased() + "."
        }
        let stale = existing.filter { identifier in
            guard identifier.hasPrefix(Self.identifierPrefix) else { return false }
            guard let activePrefix else { return true }
            return identifier.hasPrefix(activePrefix) == false
        }
        guard stale.isEmpty == false else { return }
        notificationScheduler.removePendingNotificationRequests(withIdentifiers: stale)
    }

    private func accountCleanupIsCurrent(
        activeOwnerID expectedOwnerID: UUID?,
        generation: UInt64
    ) -> Bool {
        !Task.isCancelled
            && activeOwnerID == expectedOwnerID
            && accountCleanupGeneration == generation
    }

    private static func readKey(for ownerID: UUID) -> String {
        "apex.nudges.read." + ownerID.uuidString.lowercased()
    }

    private static func agreementKey(for ownerID: UUID) -> String {
        "apex.nudges.meals-agreed." + ownerID.uuidString.lowercased()
    }

    private static let registeredPrefix = "apex.nudges.registered."

    private static func registeredKey(for ownerID: UUID) -> String {
        registeredPrefix + ownerID.uuidString.lowercased()
    }

    private static func laterKey(for ownerID: UUID) -> String {
        "apex.nudges.later." + ownerID.uuidString.lowercased()
    }
}

// MARK: - Meals and supplements

extension NudgeCenter {
    private struct Due {
        let slot: MealReminders.Slot
        let identifier: String
        let trigger: UNNotificationTrigger
        /// The second and last time, an hour after "Later".
        let again: Bool
    }

    private static let mealCategory = "apex.meal"
    private static let emptyMealCategory = "apex.meal.open"
    private static let stackCategory = "apex.stack"
    private static let stackAgainCategory = "apex.stack.again"
    private static let boxesCategory = "apex.boxes"
    private static let boxesAgainCategory = "apex.boxes.again"
    private static let cookCategory = "apex.boxes.cook"
    private static let mealReceiptCategory = "apex.receipt.meal"
    private static let stackReceiptCategory = "apex.receipt.stack"
    private static let waterReceiptCategory = "apex.receipt.water"

    /// The reminders for meals and supplements iOS was given, kept across launches so they can be withdrawn without
    /// asking iOS first which ones it has.
    private func registered(for ownerID: UUID) -> Set<String> {
        Set(defaults.stringArray(forKey: Self.registeredKey(for: ownerID)) ?? [])
    }

    private func setRegistered(_ identifiers: Set<String>, for ownerID: UUID) {
        defaults.set(identifiers.sorted(), forKey: Self.registeredKey(for: ownerID))
    }

    /// When a slot that was put off rings again. It stays here after that: "Later" works once.
    private func later(for ownerID: UUID) -> [String: Date] {
        defaults.dictionary(forKey: Self.laterKey(for: ownerID)) as? [String: Date] ?? [:]
    }

    private func dueReminders(_ slots: [MealReminders.Slot], ownerID: UUID, now: Date) -> [Due] {
        let later = later(for: ownerID)
        return slots.compactMap { slot in
            if let again = later[slot.key] {
                guard again > now else { return nil }
                return Due(
                    slot: slot, identifier: Self.notificationIdentifier(ownerID: ownerID, name: slot.key + ".later"),
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: again.timeIntervalSince(now), repeats: false),
                    again: true
                )
            }
            guard var components = DailyNudges.trigger(for: slot.day, minute: slot.minute, now: now, calendar: reminderCalendar)
            else { return nil }
            components.timeZone = reminderCalendar.timeZone
            return Due(
                slot: slot, identifier: Self.notificationIdentifier(ownerID: ownerID, name: slot.key),
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false), again: false
            )
        }
    }

    /// A reminder about something logged since goes at once, on the lock screen too. One that rang and still waits for
    /// an answer stays there. A note stays for as long as it is true.
    private func withdrawAnswered(open slots: [MealReminders.Slot], due: Set<String>, ownerID: UUID, now: Date) {
        let known = registered(for: ownerID), keys = Set(slots.map(\.key))
        let today = now.formatted(Date.ISO8601FormatStyle(timeZone: reminderCalendar.timeZone).year().month().day())
        let yesterday = APEXDateMath.adding(days: -1, to: today)
        let notes = known.filter { identifier in
            let name = identifier.dropFirst(Self.notificationIdentifier(ownerID: ownerID, name: "").count)
            let isWarning = name.hasPrefix(ReminderTopic.warning)
            guard isWarning || name.hasPrefix(ReminderTopic.receipt) else { return false }
            // Last night's reminder can be answered after midnight, when its slot is no longer among the open ones.
            if name.contains(".\(yesterday).") { return true }
            let isOpen = keys.contains(String(name.drop { $0 != "." }.dropFirst()))
            return isWarning ? isOpen : !isOpen && name.contains(".\(today).")
        }
        let open = Set(slots.flatMap { slot in
            [slot.key, slot.key + ".later"].map { Self.notificationIdentifier(ownerID: ownerID, name: $0) }
        })
        let silenced = known.subtracting(due).subtracting(notes)
        if !silenced.isEmpty { notificationScheduler.removePendingNotificationRequests(withIdentifiers: silenced.sorted()) }
        let answered = known.subtracting(open).subtracting(notes)
        if !answered.isEmpty { notificationScheduler.removeDeliveredNotifications(withIdentifiers: answered.sorted()) }
        setRegistered(known.intersection(open).union(due).union(notes), for: ownerID)

        defaults.set(later(for: ownerID).filter { keys.contains($0.key) }, forKey: Self.laterKey(for: ownerID))
    }

    private func request(
        _ due: Due, usual: MealReminders.Usual?, data: DashboardData, plan: PlanMenu?, ownerID: UUID
    ) async -> UNNotificationRequest {
        let slot = due.slot, language = LanguageState.shared
        let subject: ReminderTopic.Subject, category: String
        var planned: Meal?, photo: String?
        switch slot.subject {
        case .meal(let kind):
            planned = MealBlocks.planned(kind, ownerID: ownerID, data: data)
            subject = .meal(day: slot.day, kind: kind, usual: usual?.offer)
            category = usual == nil ? Self.emptyMealCategory : Self.mealCategory
        case .supplements(let ids):
            subject = .supplements(day: slot.day, slot: slot.key, ids: ids)
            category = due.again ? Self.stackAgainCategory : Self.stackCategory
        case .boxes(let thaw, let freeze, _):
            subject = .boxes(day: slot.day, thaw: thaw, freeze: freeze)
            category = Self.category(moves: !thaw.isEmpty || !freeze.isEmpty, again: due.again)
            photo = plan.flatMap { menu in
                (thaw + freeze).first.flatMap { MealPrep.find($0, in: menu.plan) }.flatMap { menu.book.findDish($0.batch.dish, menu.plan.recipes)?.photo }
            }
        }
        let content = content(
            title: MealReminderCopy.title(slot, plan: plan, language),
            body: MealReminderCopy.body(slot, usual: usual, planned: planned, supplements: data.supplements, plan: plan, language),
            category: category, topic: ReminderTopic(ownerID: ownerID, subject: subject)
        )
        if let photo, let file = await Task.detached(operation: { CookPhoto.jpeg("meal-photos/\(photo)", for: UUID()) }).value,
           let picture = try? UNNotificationAttachment(identifier: due.identifier, url: file) { content.attachments = [picture] }
        return UNNotificationRequest(identifier: due.identifier, content: content, trigger: due.trigger)
    }

    /// Without a box to move there is nothing to call done.
    private static func category(moves: Bool, again: Bool) -> String {
        moves ? again ? boxesAgainCategory : boxesCategory : again ? emptyMealCategory : cookCategory
    }

    /// Quiet: it shows on the lock screen and makes no sound.
    private func content(title: String, body: String, category: String, topic: ReminderTopic) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        content.userInfo = topic.userInfo
        return content
    }

    /// Before every use, because the buttons follow the language the app is set to.
    private func registerCategories() {
        let language = LanguageState.shared
        func button(_ action: ReminderAction, _ title: String, opensTheApp: Bool = false) -> UNNotificationAction {
            UNNotificationAction(identifier: action.rawValue, title: language.text(title), options: opensTheApp ? .foreground : [])
        }
        func category(_ identifier: String, _ actions: [UNNotificationAction], hidden: String) -> UNNotificationCategory {
            UNNotificationCategory(
                identifier: identifier, actions: actions, intentIdentifiers: [],
                hiddenPreviewsBodyPlaceholder: language.text(hidden), options: []
            )
        }
        let taken = button(.taken, "Taken"), undo = button(.undo, "Undo"), done = button(.done, "Done"), inAnHour = button(.later, "In an hour")
        notificationScheduler.setNotificationCategories([
            category(Self.mealCategory, [button(.log, "Log it"), button(.change, "Change", opensTheApp: true)], hidden: "Meal reminder"),
            category(Self.emptyMealCategory, [], hidden: "Meal reminder"),
            category(Self.stackCategory, [taken, button(.later, "Later")], hidden: "Supplement reminder"),
            category(Self.stackAgainCategory, [taken], hidden: "Supplement reminder"),
            category(Self.boxesCategory, [done, inAnHour], hidden: "Your boxes"),
            category(Self.boxesAgainCategory, [done], hidden: "Your boxes"),
            category(Self.cookCategory, [inAnHour], hidden: "Your boxes"),
            category(Self.mealReceiptCategory, [undo], hidden: "Meal reminder"),
            category(Self.stackReceiptCategory, [undo], hidden: "Supplement reminder"),
            category(Self.waterReceiptCategory, [undo], hidden: "Water"),
        ])
    }

    /// "Later": the same words again in one hour, and that time without the button.
    func remindAgain(title: String, body: String, topic: ReminderTopic, now: Date = .now) async {
        let slot: String, category: String
        switch topic.subject {
        case .supplements(_, let key, _): (slot, category) = (key, Self.stackAgainCategory)
        case .boxes(let day, let thaw, let freeze):
            slot = MealReminders.Slot(day: day, minute: 0, subject: .boxes(thaw: [], freeze: [], again: nil)).key
            category = Self.category(moves: !thaw.isEmpty || !freeze.isEmpty, again: true)
        default: return
        }
        let ownerID = topic.ownerID, hour: TimeInterval = 3_600
        let identifier = Self.notificationIdentifier(ownerID: ownerID, name: slot + ".later")
        defaults.set(
            later(for: ownerID).merging([slot: now.addingTimeInterval(hour)]) { first, _ in first },
            forKey: Self.laterKey(for: ownerID)
        )
        setRegistered(registered(for: ownerID).union([identifier]), for: ownerID)
        registerCategories()
        try? await notificationScheduler.add(UNNotificationRequest(
            identifier: identifier,
            content: content(title: title, body: body, category: category, topic: topic),
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: hour, repeats: false)
        ))
    }

    /// Tells the person what became of an answer given without opening the app. A warning waits in case the app is stopped
    /// halfway, and goes as soon as the meal is stored.
    func post(title: String, body: String, topic: ReminderTopic, after delay: TimeInterval? = nil) async {
        let category: String, quiet: Bool
        switch topic.subject {
        case .savedMeal, .savedPlannedMeal: (category, quiet) = (Self.mealReceiptCategory, true)
        case .takenSupplements: (category, quiet) = (Self.stackReceiptCategory, true)
        case .savedWater: (category, quiet) = (Self.waterReceiptCategory, true)
        case .supplements, .boxes, .water: (category, quiet) = ("", false)
        case .meal, .plannedMeal, .evening, .workout: (category, quiet) = (Self.emptyMealCategory, false)
        }
        let identifier = Self.notificationIdentifier(ownerID: topic.ownerID, name: topic.noteName)
        setRegistered(registered(for: topic.ownerID).union([identifier]), for: topic.ownerID)
        registerCategories()
        let content = content(title: title, body: body, category: category, topic: topic)
        content.interruptionLevel = quiet ? .passive : .active
        try? await notificationScheduler.add(UNNotificationRequest(
            identifier: identifier, content: content,
            trigger: delay.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        ))
        // What is shown at once does not replace the waiting one of the same name. That would ring later and be wrong.
        if delay == nil { notificationScheduler.removePendingNotificationRequests(withIdentifiers: [identifier]) }
    }

    func withdrawNote(about topic: ReminderTopic) {
        let identifier = Self.notificationIdentifier(ownerID: topic.ownerID, name: topic.noteName)
        notificationScheduler.removePendingNotificationRequests(withIdentifiers: [identifier])
        notificationScheduler.removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}
