import Foundation

/// Where someone stands while cooking along: what the strip of photos says about every card, and where the page goes on by itself.
/// What was tapped is in the run and what could happen in `CookPage`, so nothing in here is kept.
extension CookRun {
    enum Stand: Equatable, Sendable {
        case open
        /// Behind the person, or off the heat.
        case done
        /// Until its next call, with the part of this stretch that is over.
        case on(minutes: Int, part: Double)
        case calls
    }

    /// `place` is the card the person looks at. One that needs no tap is done as soon as they are past it.
    func stand(_ page: CookPage, _ card: Int, at place: Int, _ now: Int) -> Stand {
        guard clocks[card] != nil else {
            let needsTap = page.cards[card].start?.calls.isEmpty == false
            return card < place && !needsTap && !isWaiting(page, card) ? .done : .open
        }
        guard let next = openCalls(page).first(where: { $0.card == card }) else { return .done }
        if next.at <= now { return .calls }
        return .on(minutes: Self.minutes(until: next.at, now), part: max(0, Double(now - next.from) / Double(max(1, next.at - next.from))))
    }

    /// A minute that has begun counts, so that nothing says "0 min" and stays silent.
    static func minutes(until at: Int, _ now: Int) -> Int { max(1, (at - now + 59_999) / 60_000) }

    /// The call that opens this card has not been answered yet.
    func isWaiting(_ page: CookPage, _ card: Int) -> Bool {
        guard clocks[card] == nil, let before = page.cards[card].waits, let call = Self.opening(page, card) else { return false }
        return clocks[before]?.answered.contains(call) != true
    }

    /// The card for whoever opens the page again.
    func place(_ page: CookPage) -> Int { clocks.keys.max().map { next(page, after: $0) ?? $0 } ?? 0 }

    /// Where the page goes once something was tapped, here or on the lock screen. Nil leaves it where it is.
    func next(_ page: CookPage, since old: CookRun, at place: Int) -> Int? {
        // Taken back: that card has its button again.
        if let card = old.clocks.keys.first(where: { clocks[$0] == nil }) { return card }
        if let card = clocks.keys.filter({ old.clocks[$0] == nil }).max() { return next(page, after: card) }
        let still = openCalls(page)
        guard let call = old.openCalls(page).first(where: { was in !still.contains { ($0.card, $0.call) == (was.card, was.call) } }),
              call.what.what != .turn else { return nil }
        // What the answer opened. Whoever cuts something at another card meanwhile stays there.
        let opened = page.cards.indices.first { page.cards[$0].waits == call.card && clocks[$0] == nil && Self.opening(page, $0) == call.call }
        return opened ?? (place == call.card ? next(page, after: place) : nil)
    }

    /// The next card, unless it waits for a call. The end once nothing is on any more.
    private func next(_ page: CookPage, after card: Int) -> Int? {
        guard let next = page.cards.indices.first(where: { $0 > card && clocks[$0] == nil }) else {
            return openCalls(page).isEmpty ? page.cards.count : nil
        }
        return isWaiting(page, next) ? nil : next
    }

    /// Which call of the card it waits for opens this one: the one that names it, or else the end of that card.
    private static func opening(_ page: CookPage, _ card: Int) -> Int? {
        guard let before = page.cards[card].waits, let calls = page.cards[before].start?.calls else { return nil }
        return calls.firstIndex { $0.card == card } ?? calls.lastIndex { $0.what != .turn && $0.what != .next } ?? calls.lastIndex { $0.what == .next }
    }
}
