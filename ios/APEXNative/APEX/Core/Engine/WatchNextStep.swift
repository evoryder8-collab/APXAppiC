import Foundation

/// The Next card on the Watch: the phone's steps with the phone's words, less what this Watch has answered since.
enum WatchNextStep {
    /// The steps' place in the package. A package without it, from an older phone or for the watch face, says nothing about them.
    static let key = "fitr.next-step.v1"

    static func state(ownerID: UUID) -> String {
        "fitr.watch.next-step.state.\(ownerID.uuidString.lowercased()).v1"
    }

    /// Compressed like the meals, for the same small package. No days means there is no card.
    static func encoded(_ days: [NextStepDay]) -> Data {
        (try? (JSONEncoder().encode(days) as NSData).compressed(using: .lzfse) as Data) ?? Data()
    }

    static func decode(_ data: Data) -> [NextStepDay] {
        (try? (data as NSData).decompressed(using: .lzfse) as Data)
            .flatMap { try? JSONDecoder().decode([NextStepDay].self, from: $0) } ?? []
    }

    /// The phone sends each package more than once, and an older one can arrive last.
    static func isNewer(_ incoming: [NextStepDay], than held: [NextStepDay]) -> Bool {
        guard let new = incoming.first?.moments.first?.from, let old = held.first?.moments.first?.from else { return incoming != held }
        return new > old
    }

    /// The step for the time on the wrist, or the next one nobody has answered since the list was made. Water is never
    /// announced ahead, as on the phone: how far behind the person is shows only when its time comes.
    static func current(
        in days: [NextStepDay], at now: Date, isAnswered: (NextStepDay.Moment, String) -> Bool
    ) -> (day: String, moment: NextStepDay.Moment)? {
        guard let day = days.first(where: { now < $0.until }), !day.moments.isEmpty else { return nil }
        // A list made this second can be ahead of the Watch's clock.
        let begun = day.moments.lastIndex { $0.from <= now } ?? 0
        for (index, moment) in day.moments.enumerated().dropFirst(begun) where !isAnswered(moment, day.day) {
            guard index > begun else { return (day.day, moment) }
            guard moment.kind != .water else { continue }
            var coming = moment
            coming.isDue = false
            coming.eyebrow = moment.early ?? moment.eyebrow
            return (day.day, coming)
        }
        return nil
    }

    /// Whether this Watch has what the step asks for, confirmed or still on its way. A supplement hidden here is not asked about.
    static func isAnswered(
        _ moment: NextStepDay.Moment, on day: String, meals: WatchMealState, supplements: WatchSupplementState, drank: Bool
    ) -> Bool {
        switch moment.kind {
        case .meal: return moment.block.map { meals.isAnswered(day: day, block: $0) } ?? false
        case .supplements:
            let shown = Set(supplements.visibleItems.map(\.id)), ids = moment.supplementIDs ?? []
            return !shown.isSuperset(of: ids) || ids.allSatisfy { supplements.isTaken(itemID: $0, day: day) }
        case .water: return drank
        case .workout, .done, .nothing: return false
        }
    }
}
