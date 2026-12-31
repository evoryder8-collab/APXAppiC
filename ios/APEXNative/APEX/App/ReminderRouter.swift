import Foundation
@preconcurrency import UserNotifications

/// The app's one notification delegate. It reads what the person answered and hands it to the session, which may still
/// be starting.
@MainActor
final class ReminderRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderRouter()
    private weak var session: AppSession?
    private var answering: Task<Void, Never>?
    private var orders: [StepOrder: Task<StepAnswer, Never>] = [:]

    /// Before the app has finished launching, or iOS drops the answer that launched it.
    func start(for session: AppSession) {
        self.session = session
        UNUserNotificationCenter.current().delegate = self
        // Nothing can be open yet, so what stands there is from an app that was closed or that crashed.
        WorkoutLockScreen.shared.clear()
        session.widgets = WidgetWriter()
        WidgetAnswer.save = { topic, undo in
            guard let topic = ReminderTopic(topic) else { return }
            await self.inTurn { [session = self.session] in await session?.answerWidget(topic, undo: undo, after: $0) }
        }
        CookAnswer.tell = { call, owner, isDone in await CookStove.shared.answer(call, of: owner, isDone: isDone) }
        CookStove.shared.wake()
    }

    /// With the app open a reminder goes to the notification list and never over what the person is doing. A call from the stove does,
    /// unless its own page shows it already.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler present: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        guard CookCalls.call(in: notification.request.content.userInfo) != nil else { return present(.list) }
        nonisolated(unsafe) let present = present
        Task { @MainActor in present(CookStove.shared.isPageSeen ? [.list, .sound] : [.banner, .list, .sound]) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler finished: @escaping () -> Void
    ) {
        let content = response.notification.request.content
        let topic = ReminderTopic(userInfo: content.userInfo), action = ReminderAction(rawValue: response.actionIdentifier)
        let title = content.title, body = content.body
        let call = CookCalls.call(in: content.userInfo), cooked = CookCalls.Answer(rawValue: response.actionIdentifier)
        nonisolated(unsafe) let finished = finished
        Task { @MainActor in
            if let call {
                if let cooked { await CookStove.shared.answer(call.id, of: call.owner, isDone: cooked == .yes) }
                else { self.session?.openStovePage() }
            }
            if let topic { await self.answer(topic, with: action, title: title, body: body) }
            finished()
        }
    }

    private func answer(_ topic: ReminderTopic, with action: ReminderAction?, title: String, body: String) async {
        await inTurn { [session] in await session?.answerReminder(topic, with: action, title: title, body: body, after: $0) }
    }

    /// The one queue for every yes from outside: notifications, widgets, orders and the Watch. Two at once would both find
    /// the meal missing. Each waits for the earlier one itself, because a notification sets its warning before that.
    func inTurn<Answer: Sendable>(_ answer: @escaping @MainActor (_ earlier: Task<Void, Never>?) async -> Answer) async -> Answer {
        let earlier = answering
        let mine = Task { await answer(earlier) }
        answering = Task { _ = await mine.value }
        return await mine.value
    }

    func carryOut(_ order: StepOrder) async -> StepAnswer {
        await inTurn(order) { [session] in
            await session?.answer(order, language: .phone)
                ?? StepAnswer(words: LanguageState.phone.text("That could not be saved. Please try again."))
        }
    }

    /// An order that comes again while it is still being carried out is a double press and gets the first one's answer.
    func inTurn(_ order: StepOrder, _ answer: @escaping @MainActor () async -> StepAnswer) async -> StepAnswer {
        if let same = orders[order] { return await same.value }
        let mine = Task {
            defer { orders[order] = nil }
            return await inTurn { earlier in
                await earlier?.wait(atMost: 10)
                return await answer()
            }
        }
        orders[order] = mine
        return await mine.value
    }
}

extension AppSession {
    /// "Log it", "Taken", "Done", "Later" and "Undo" work without opening the app. Everything else opens the reminder's own place.
    /// Two answers at once would both find the meal missing, so each waits until the earlier one is on the phone.
    func answerReminder(
        _ topic: ReminderTopic, with action: ReminderAction?, title: String, body: String, after earlier: Task<Void, Never>? = nil
    ) async {
        switch action {
        case .change, nil:
            await earlier?.wait(atMost: 10)
            reminderVisit = topic
        case .later: await NudgeCenter.shared.remindAgain(title: title, body: body, topic: topic)
        case let action?: await answerInBackground(topic, with: action, title: title, body: body, after: earlier)
        }
    }

    /// The person walks away believing it is done, so silence is only allowed when it is. The warning is set first and
    /// arrives by itself if iOS stops the app halfway.
    private func answerInBackground(
        _ topic: ReminderTopic, with action: ReminderAction, title: String, body: String, after earlier: Task<Void, Never>?
    ) async {
        let centre = NudgeCenter.shared
        let warning = LanguageState.shared.text(action.refusal)
        await centre.post(title: title, body: warning, topic: topic, after: 25)
        await earlier?.wait(atMost: 10)
        do {
            let operation = try await operationForReminder(ownerID: topic.ownerID)
            let receipt = try await saveReminderAnswer(topic, with: action, body: body, operation: operation)
            centre.withdrawNote(about: topic)
            guard let receipt else { return }
            await centre.post(title: title, body: receipt.body, topic: ReminderTopic(ownerID: topic.ownerID, subject: receipt.subject))
        } catch {
            await centre.post(title: title, body: warning, topic: topic)
            reminderVisit = topic
        }
    }

    /// Saves the answer and returns what to tell the person, with the subject the note then has. Nothing after "Undo".
    func saveReminderAnswer(
        _ topic: ReminderTopic, with action: ReminderAction, body: String, at answered: Date = .now, operation: AccountOperationLease
    ) async throws -> (body: String, subject: ReminderTopic.Subject)? {
        guard operation.ownerID == topic.ownerID, accountOperationIsCurrent(operation) else { throw CancellationError() }
        let language = LanguageState.shared
        func date(_ day: String) throws -> Date {
            guard let date = ISO8601DateFormatter.apexDateOnly.date(from: day) else { throw CancellationError() }
            return date
        }
        switch (action, topic.subject) {
        case (.log, .meal(let day, let kind, let usual?)):
            // The website or another device may have logged this meal since.
            guard !MealBlocks.answered(on: day, ownerID: operation.ownerID, data: data).contains(kind) else {
                return (language.text("Already logged. Nothing was added."), topic.subject)
            }
            // Exactly the meal the person read, or none.
            guard let suggestion = UsualMeal.offered(usual, block: kind, on: day, ownerID: operation.ownerID, data: data, plan: planMenu),
                let meal = try await logUsualMeal(suggestion, on: day, now: answered, operation: operation)
            else { throw CancellationError() }
            return (language.format("Logged, %d kcal", usual.kcal), .savedMeal(
                day: day, kind: kind, id: meal.id, version: meal.clientIdempotencyKey
            ))
        case (.taken, .supplements(let day, let slot, let ids)):
            let ticked = try await setSupplements(ids, taken: true, on: day, operation: operation)
            guard !ticked.isEmpty else { return (language.text("Already logged. Nothing was added."), topic.subject) }
            return (language.format("Taken: %@", body), .takenSupplements(day: day, slot: slot, ids: ticked))
        case (.done, .boxes(let day, let thaw, let freeze)):
            // Answered the next morning it still speaks of last night, and a box counts from the day it left the freezer.
            let moved = min(day, data.accountDay(at: answered))
            try await changeBoxes { plan in
                // Eaten, thrown away or moved since, on any device: then it stays as it is.
                func still(_ boxes: [MealPlan.BoxRef], in place: String) -> [MealPrep.BoxAt] {
                    boxes.compactMap { MealPrep.find($0, in: plan) }.filter { $0.box.gone == nil && $0.box.place == place }
                }
                return MealPrep.moved(MealPrep.moved(plan, still(thaw, in: "freezer"), to: "fridge", today: moved), still(freeze, in: "fridge"), to: "freezer", today: moved)
            }
            return nil
        case (.log, .plannedMeal(let day, let kind, let id)):
            guard !MealBlocks.answered(on: day, ownerID: operation.ownerID, data: data).contains(kind) else {
                return (language.text("Already logged. Nothing was added."), topic.subject)
            }
            guard let planned = plannedMeals(on: day).first(where: { $0.id == id }) else { throw CancellationError() }
            try await togglePlannedMeal(planned, on: date(day), operation: operation, now: answered)
            return (language.format("Logged, %d kcal", planned.kcal), .savedPlannedMeal(day: day, kind: kind, id: id))
        case (.log, .water(let day, let amountML, let id)):
            guard !(data.hydrationEvents ?? []).contains(where: { $0.id == id }) else {
                return (language.text("Already logged. Nothing was added."), topic.subject)
            }
            try await logHydration(
                amountML: amountML, paletteToken: waterGlass?.paletteToken ?? "aqua", iconToken: waterGlass?.iconToken ?? "drop.fill",
                on: date(day), eventID: id, operation: operation
            )
            return (language.format("%d ml", amountML), .savedWater(day: day, id: id))
        case (.undo, .savedPlannedMeal(let day, _, let id)):
            let meal = data.loggedMeals.first { $0.userID == operation.ownerID && $0.localDate == day && $0.sourcePlannedMealID == id }
            // The switch of a planned meal would log it again if it was taken back elsewhere.
            guard meal != nil || data.mealLogs.contains(where: { $0.userID == operation.ownerID && $0.date == day && $0.mealID == id })
            else { return nil }
            // Changed since, on any device. Undo would take away what the person added later. The website adds the block to the key.
            guard meal?.clientIdempotencyKey.hasPrefix(Self.plannedMealKey(id, on: day, ownerID: operation.ownerID)) != false,
                  let planned = plannedMeals(on: day).first(where: { $0.id == id }) else { throw CancellationError() }
            try await togglePlannedMeal(planned, on: date(day), operation: operation)
            return nil
        case (.undo, .savedWater(let day, let id)):
            if let drink = data.hydrationEvents?.first(where: { $0.id == id }) {
                try await deleteHydrationEvent(drink, on: date(day), operation: operation)
            }
            return nil
        case (.undo, .savedMeal(_, _, let id, let version)):
            if let meal = data.loggedMeals.first(where: { $0.id == id && $0.userID == operation.ownerID }) {
                // Changed since, on any device. Undo would take away what the person added later.
                guard meal.clientIdempotencyKey == version else { throw CancellationError() }
                try await deleteLoggedMeal(meal, operation: operation)
            }
            return nil
        case (.undo, .takenSupplements(let day, _, let ids)):
            try await setSupplements(ids, taken: false, on: day, operation: operation)
            return nil
        default: throw CancellationError()
        }
    }

    /// Meal and supplement reminders ring only after iOS agreed. False: it did not, and nothing was switched on.
    func setMealReminders(_ on: Bool, operation: AccountOperationLease) async throws -> Bool {
        let centre = NudgeCenter.shared
        if on, !isDeveloperSandbox {
            guard await centre.requestPermission(ownerID: operation.ownerID) else { return false }
            guard accountOperationIsCurrent(operation) else { throw CancellationError() }
        }
        centre.setMealReminders(agreed: on, ownerID: operation.ownerID)
        try await updateSettings({ $0.notificationsOn = on }, operation: operation)
        return true
    }
}

extension Task where Failure == Never {
    /// Waits until the work is done, but not longer than this. Nil when it takes longer. The work itself goes on.
    @discardableResult func wait(atMost seconds: Double) async -> Success? {
        let (first, signal) = AsyncStream<Success?>.makeStream()
        Task<Void, Never> { signal.yield(await value) }
        Task<Void, Never> { try? await Task<Never, Never>.sleep(for: .seconds(seconds)); signal.yield(nil) }
        for await result in first { return result }
        return nil
    }
}
