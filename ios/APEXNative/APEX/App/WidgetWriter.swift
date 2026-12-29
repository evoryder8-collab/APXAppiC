import UIKit
import WidgetKit

/// Keeps the file of the widgets. Only the app's own session has one, and only where the app is signed for the group.
@MainActor
final class WidgetWriter {
    private let file: URL
    private let reload: () -> Void
    private var written: WidgetDay?
    private var waiting: Task<Void, Never>?
    /// What became of the last tap, kept while the day around it is written anew.
    var answer: WidgetDay.Answer?

    init?(file: URL? = WidgetDay.file, reload: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }) {
        guard let file else { return nil }
        self.file = file
        self.reload = reload
    }

    /// One save changes the data several times in a row. The widgets need only the last one.
    func soon(_ make: @escaping @MainActor () -> WidgetDay?) {
        guard waiting == nil else { return }
        waiting = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            waiting = nil
            if let day = make() { write(day) }
        }
    }

    /// Without a day of its own only the answer is new, on the day that is there already. An account that has ended has
    /// no day there, and gets none.
    func write(_ day: WidgetDay?) {
        guard var day = day ?? current else {
            answer = nil
            return
        }
        day.answer = answer.flatMap { $0.until > .now ? $0 : nil }
        guard day != current, (try? day.write(to: file)) != nil else { return }
        written = day
        reload()
    }

    /// The glass that is on offer for that day.
    func glass(on day: String) -> ReminderTopic? {
        current?.days.lazy.compactMap { try? JSONDecoder().decode(ReminderTopic.self, from: $0.water.offer) }
            .first { if case .water(day, _, _) = $0.subject { true } else { false } }
    }

    private var current: WidgetDay? {
        if written == nil { written = WidgetDay.read(from: file) }
        return written
    }

    func clear() {
        waiting?.cancel()
        (waiting, written, answer) = (nil, nil, nil)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.removeItem(at: file)
        reload()
    }
}

extension AppSession {
    /// Shows the day as it is now, a moment later.
    func updateWidgets() { widgets?.soon { [weak self] in self?.widgetDay() } }

    /// Today and tomorrow, so the morning is right before the app was opened. Nil without an account that may be shown.
    func widgetDay(now: Date = .now, language: LanguageState = .shared) -> WidgetDay? {
        guard let ownerID = data.profile?.userID, accountAccessAllowsPrivateWork(for: ownerID),
              TrainingInduction.belongsToAccount(data, userID: ownerID) else { return nil }
        let calendar = data.accountCalendar, today = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
              let end = calendar.date(byAdding: .day, value: 2, to: today) else { return nil }
        return WidgetDay(days: [(today, tomorrow, now), (tomorrow, end, tomorrow)].map { from, until, at in
            WidgetDay.Day(from: from, until: until, moments: widgetMoments(at: at, from: from, language: language),
                          water: widgetWater(at: at, ownerID: ownerID, language: language))
        })
    }

    private func widgetMoments(at now: Date, from: Date, language: LanguageState) -> [NextStepDay.Moment] {
        (nextStepDay(now: now, language: language)?.moments ?? []).enumerated().map { index, moment in
            // The first one began "now", and that is a different time at every writing. How much water it would be "by now"
            // grows with every minute, and the widget would stand still at an old number.
            NextStepDay.Moment(
                from: index == 0 ? from : moment.from, kind: moment.kind, isDue: moment.isDue, eyebrow: moment.eyebrow,
                title: moment.title, detail: moment.kind == .water ? nil : moment.detail, yes: moment.kind == .water ? nil : moment.yes,
                offer: moment.kind == .water ? nil : moment.offer
            )
        }
    }

    private func widgetWater(at now: Date, ownerID: UUID, language: LanguageState) -> WidgetDay.Water {
        let day = data.accountDay(at: now), date = data.accountCalendarDate(at: now), glass = glassML
        let drunk = hydrationIntakeML(on: date), target = hydrationTargetResolution(on: date).targetML
        // The glass keeps its id until it is drunk: whoever presses the old button once more adds nothing.
        var topic = ReminderTopic(ownerID: ownerID, subject: .water(day: day, amountML: glass, id: UUID()))
        if let offered = widgets?.glass(on: day), offered.ownerID == ownerID, case .water(_, glass, let id) = offered.subject,
           !(data.hydrationEvents ?? []).contains(where: { $0.id == id }) { topic = offered }
        return WidgetDay.Water(
            drunkML: drunk, targetML: target, title: language.text("Water"),
            drunk: language.format("%.2f L", Double(drunk) / 1_000).unbroken,
            target: language.format("of %.2f L", Double(target) / 1_000).unbroken,
            yes: "+ " + language.format("%d ml", glass).unbroken,
            offer: encoded(topic)
        )
    }
}

// MARK: A tap on a widget

extension AppSession {
    /// Everything of this account that is shown outside the app.
    func clearOutside() {
        guard !isDeveloperSandbox else { return }
        widgets?.clear()
        WorkoutLockScreen.shared.show(nil)
    }

    /// Saves through the same door as a reminder. The widget is the only one that can tell what became of the tap, so the
    /// file says it before this returns.
    func answerWidget(_ topic: ReminderTopic, undo: Bool, after earlier: Task<Void, Never>? = nil) async {
        await earlier?.wait(atMost: 10)
        let language = LanguageState.shared
        let isWater = switch topic.subject { case .water, .savedWater: true; default: false }
        func say(_ words: String, isSaved: Bool, for seconds: Double, undo: ReminderTopic.Subject? = nil) {
            widgets?.answer = WidgetDay.Answer(
                topic: encoded(topic), isWater: isWater, isSaved: isSaved, words: words,
                undo: undo.map { encoded(ReminderTopic(ownerID: topic.ownerID, subject: $0)) }, undoWord: language.text("Undo"),
                until: .now.addingTimeInterval(seconds)
            )
        }
        do {
            let operation = try await operationForReminder(ownerID: topic.ownerID)
            // A glass that a full phone cannot take back, and a change the server refuses for good, only leave a message.
            let message = alertMessage
            alertMessage = nil
            defer { if alertMessage == nil { alertMessage = message } }
            let receipt = try await saveReminderAnswer(topic, with: undo ? .undo : topic.subject.yes, body: supplementNames(topic), operation: operation)
            guard alertMessage == nil else { throw CancellationError() }
            let isRepeat = receipt?.subject == topic.subject
            // Pressed twice: the first receipt still stands there, and only that one has an undo.
            if !(isRepeat && widgets?.answer?.isSaved == true && widgets?.answer?.topic == encoded(topic)) {
                widgets?.answer = nil
                if let receipt {
                    say(receipt.body, isSaved: true, for: UIAccessibility.isVoiceOverRunning ? 20 : 10, undo: isRepeat ? nil : receipt.subject)
                }
            }
        } catch {
            say(language.text(undo ? "Still logged. Open FITR MAX to change it." : "Not saved yet. Open FITR MAX to finish."),
                isSaved: false, for: 600)
            reminderVisit = topic
        }
        widgets?.write(widgetDay())
    }

    private func encoded(_ topic: ReminderTopic) -> Data {
        // Always the same bytes for the same topic, because two of them are compared.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(topic)) ?? Data()
    }

    private func supplementNames(_ topic: ReminderTopic) -> String {
        guard case .supplements(_, _, let ids) = topic.subject else { return "" }
        return LanguageState.shared.list(data.supplements.filter { ids.contains($0.id) }.map { LanguageState.shared.text($0.name) })
    }
}
