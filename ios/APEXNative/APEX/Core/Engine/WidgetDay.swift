import Foundation

/// What the home screen and the lock screen show while the app is closed: today and tomorrow, with the words ready in
/// the language of the app. The app writes it, the widgets only read it.
struct WidgetDay: Codable, Equatable, Sendable {
    struct Water: Codable, Equatable, Sendable {
        let drunkML: Int
        let targetML: Int
        let title: String
        let drunk: String
        let target: String
        let yes: String
        let offer: Data

        var share: Double { targetML > 0 ? min(1, Double(drunkML) / Double(targetML)) : 0 }
    }

    struct Day: Codable, Equatable, Sendable {
        let from: Date
        let until: Date
        /// Empty when the person switched the Next card off. A water step has no offer of its own: it is the glass below.
        let moments: [NextStepDay.Moment]
        let water: Water
    }

    /// What became of the last tap on a widget, until it makes room for the next step.
    struct Answer: Codable, Equatable, Sendable {
        /// Pressing again gives the same answer, which saves nothing twice.
        let topic: Data
        let isWater: Bool
        let isSaved: Bool
        let words: String
        let undo: Data?
        let undoWord: String
        let until: Date
    }

    struct Face: Equatable, Sendable {
        let moment: NextStepDay.Moment?
        let water: Water
        let answer: Answer?

        /// Water has its own page in the widgets, and so does a day on which the card has nothing to say.
        var step: NextStepDay.Moment? { moment.flatMap { [.water, .nothing].contains($0.kind) ? nil : $0 } }

        /// No step, and no answer about anything but a glass that was saved.
        var isOnlyWater: Bool { step == nil && answer.map { $0.isWater && $0.isSaved } ?? true }
    }

    let days: [Day]
    var answer: Answer?

    /// Nil from the midnight on that the app has not prepared any more.
    func face(at now: Date) -> Face? {
        days.first { $0.from <= now && now < $0.until }.map { day in
            Face(moment: day.moments.last { $0.from <= now }, water: day.water,
                 answer: answer.flatMap { now < $0.until ? $0 : nil })
        }
    }

    /// The moments after this one at which the face changes by itself.
    func changes(after now: Date) -> [Date] {
        let dates = days.flatMap { day in [day.from, day.until] + day.moments.map(\.from) } + [answer?.until].compactMap { $0 }
        return Set(dates.filter { $0 > now }).sorted()
    }

    static let group = "group.ch.apexperformance.APEX"

    /// Nil when the app is not signed for the group. It then runs without widgets.
    static let file = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
        .appendingPathComponent("widget-day.json")

    static func read(from file: URL?) -> WidgetDay? {
        file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(WidgetDay.self, from: $0) }
    }

    func write(to file: URL) throws {
        try JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
