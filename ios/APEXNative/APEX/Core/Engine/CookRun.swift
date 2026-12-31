import Foundation

/// What happens at the stove while someone cooks along: which clocks run, who calls and when, and what an answer does. The page says
/// what could happen (CookPage), this holds what did. The page, the alarms, the lock screen and the Watch ask the same functions, and
/// the website does the same in cookRun.ts. Every time is a moment in milliseconds, so a closed app and an empty battery lose nothing.
struct CookRun: Codable, Equatable, Sendable {
    struct Clock: Codable, Equatable, Sendable {
        /// The tap "It's in the pan".
        var from: Int
        /// By how much the calls that are still open come later than the page says.
        var shift = 0
        /// The calls that were answered, by their place in `start.calls`.
        var answered: [Int] = []
    }

    struct OpenCall: Equatable, Sendable {
        let card: Int
        let call: Int
        /// When this stretch began, for a bar that fills up.
        let from: Int
        let at: Int
        let what: CookPage.Call
        /// What can burn comes before what keeps warm.
        let rank: Int
    }

    /// By card.
    private(set) var clocks: [Int: Clock] = [:]

    private static let minute = 60_000
    /// Whoever did not answer for so long hears it once more, in words that save the food.
    static let late = minute
    /// What burns first when nobody comes.
    private static let places = ["pan", "grill", "oven", "air_fryer", "toaster", "pot"]

    /// Every call that is still to come or waits for an answer, the soonest first.
    func openCalls(_ page: CookPage) -> [OpenCall] {
        clocks.flatMap { card, clock in
            let calls = Self.calls(page, card), begin = clock.from + clock.shift
            return calls.enumerated().filter { isOpen(clock, $0.offset, $0.element) }.map { at, what in
                let before = calls[..<at].last { $0.what != .next && $0.after < what.after }
                return OpenCall(card: card, call: at, from: begin + (before?.after ?? 0) * Self.minute, at: begin + what.after * Self.minute, what: what,
                                rank: what.what == .next ? Self.places.count + 1 : Self.places.firstIndex(of: page.cards[card].start?.place ?? "") ?? Self.places.count)
            }
        }.sorted { ($0.at, $0.card, $0.call) < ($1.at, $1.card, $1.call) }
    }

    /// The one that needs the person now. Only one at a time.
    func callNow(_ page: CookPage, _ now: Int) -> OpenCall? {
        openCalls(page).filter { $0.at <= now }.min { ($0.rank, $0.at, $0.card, $0.call) < ($1.rank, $1.at, $1.card, $1.call) }
    }

    /// "It's in the pan". A second tap changes nothing.
    mutating func start(_ card: Int, _ now: Int) {
        if clocks[card] == nil { clocks[card] = Clock(from: now) }
    }

    /// `isDone` is the first answer, the other one is "Not yet": see `CookPage.learnMore`. Whoever sees it earlier may answer earlier.
    /// One that came from the Watch a moment ago changes nothing.
    mutating func answer(_ page: CookPage, card: Int, call: Int, isDone: Bool, _ now: Int) {
        guard let open = openCalls(page).first(where: { $0.card == card && $0.call == call }), var clock = clocks[card],
              let start = page.cards[card].start else { return }
        let late = max(0, now - open.at)
        if isDone {
            clock.answered.append(call)
            // The other side gets its whole time, however late it was turned.
            if open.what.what == .turn { clock.shift += late }
        } else {
            clock.shift += late + start.more * Self.minute
        }
        clocks[card] = clock
    }

    /// Nothing here needs the person any more.
    func isOff(_ page: CookPage, _ card: Int) -> Bool {
        guard let clock = clocks[card] else { return false }
        return !Self.calls(page, card).enumerated().contains { isOpen(clock, $0.offset, $0.element) }
    }

    /// Where that card has a clock of its own, starting it is the answer.
    private func isOpen(_ clock: Clock, _ at: Int, _ call: CookPage.Call) -> Bool {
        !clock.answered.contains(at) && !(call.what == .next && call.card.map { clocks[$0] != nil } == true)
    }

    private static func calls(_ page: CookPage, _ card: Int) -> [CookPage.Call] {
        page.cards.indices.contains(card) ? page.cards[card].start?.calls ?? [] : []
    }
}
