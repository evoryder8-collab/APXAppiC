import Foundation

/*
 * Cook along on the Watch. The phone says what is on at the stove, the Watch counts by itself and sends the answers back.
 *
 * An answer names the call it was given to: the card, the place on it and its time. "Not yet" moves a call, so an answer that comes
 * after somebody answered on the phone names a call that is no longer there and changes nothing. A tap that was taken back brings its
 * call back, so the phone also knows each answer it has heard. The Watch keeps an answer until the phone has heard it, or its call is gone.
 */
enum WatchCook {
    static let news = "fitr.cook.news.v1"
    static let answer = "fitr.cook.answer.v1"
    /// The name of a photo that travels as a file.
    static let photo = "fitr.cook.photo.v1"
    private static let heardKey = "fitr.cook.heard.v1"

    /// The answers this phone has heard, the newest last. More than a dinner has.
    static func heard(in defaults: UserDefaults = .standard) -> [UUID] {
        (defaults.stringArray(forKey: heardKey) ?? []).compactMap(UUID.init(uuidString:))
    }

    static func hear(_ answer: WatchCookAnswer, in defaults: UserDefaults = .standard) {
        defaults.set((heard(in: defaults) + [answer.id]).suffix(20).map(\.uuidString), forKey: heardKey)
    }

    static func state(ownerID: UUID) -> String {
        "fitr.watch.cook.state.v1.\(ownerID.uuidString.lowercased())"
    }
}

/// From the phone.
struct WatchCookNews: Codable, Equatable, Sendable {
    let ownerID: UUID
    /// Milliseconds on the phone's clock. The same news is sent more than once, and an older one can arrive last.
    let revision: Int
    /// Nil when nothing is on.
    let sign: CookSign?
    /// An alarm of the phone reaches the wrist by itself, so this Watch stays quiet.
    let isRungByPhone: Bool
    /// The answers of the Watch that are in `sign` already, or were taken back since.
    let heard: [UUID]

    /// What goes out now: the news the Watch was sent last, or newer ones once something changed.
    static func next(after held: WatchCookNews?, ownerID: UUID, sign: CookSign?, isRungByPhone: Bool, heard: [UUID] = [], now: Date = .now) -> WatchCookNews {
        if let held, (held.ownerID, held.sign, held.isRungByPhone, held.heard) == (ownerID, sign, isRungByPhone, heard) { return held }
        let clock = Int(now.timeIntervalSince1970 * 1000)
        return WatchCookNews(ownerID: ownerID, revision: max(clock, (held?.revision ?? 0) + 1), sign: sign, isRungByPhone: isRungByPhone, heard: heard)
    }

    /// Compressed like the meals, for the same small package.
    func encoded() throws -> Data { try (JSONEncoder().encode(self) as NSData).compressed(using: .lzfse) as Data }

    /// Nil for news of a version this app does not know.
    static func decode(_ data: Data) -> WatchCookNews? {
        (try? (data as NSData).decompressed(using: .lzfse) as Data).flatMap { try? JSONDecoder().decode(WatchCookNews.self, from: $0) }
    }
}

/// From the Watch.
struct WatchCookAnswer: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    let ownerID: UUID
    let card: Int
    let call: Int
    /// The time of the call it was given to.
    let calledAt: Date
    let isDone: Bool
    /// The tap. The phone counts from it, however late it hears of it.
    let at: Date

    /// Half a minute, because both sides count the moved time themselves. A call moves by two minutes at least.
    func isMeant(card: Int, call: Int, at: Date) -> Bool {
        card == self.card && call == self.call && abs(at.timeIntervalSince(calledAt)) < 30
    }

    /// The calls as `CookRun.answer` will leave them. Nil when the call is not among them.
    func applied(to calls: [CookSign.Call]) -> [CookSign.Call]? {
        guard let asked = calls.first(where: { isMeant(card: $0.card, call: $0.call, at: $0.at) }) else { return nil }
        let late = max(0, at.timeIntervalSince(asked.at))
        // What only leads to the next card moves nothing, and it has no second answer.
        let shift = !isDone ? late + Double(asked.more * 60) : asked.no == nil ? 0 : late
        return calls.compactMap { each in
            guard each.card == asked.card else { return each }
            if isDone, each.call == asked.call { return nil }
            var moved = each
            moved.from += shift
            moved.at += shift
            return moved
        }.sorted { ($0.at, $0.card, $0.call) < ($1.at, $1.card, $1.call) }
    }
}

/// What the page of the Watch shows.
enum WatchCookFace: Equatable {
    /// Nobody is needed. The soonest first, never empty.
    case clocks([CookSign.Call])
    /// This one needs the person now. The clocks that still run come after it.
    case call(CookSign.Call, isLate: Bool)
    /// Someone cooks, and right now nothing is on a clock.
    case quiet
}

/// A tap on the wrist: at the call, and once more when nobody came for a minute.
struct WatchCookRing: Equatable, Identifiable, Sendable {
    static let prefix = "fitr.cook."

    let call: CookSign.Call
    let isLate: Bool

    var id: String { Self.prefix + call.id + (isLate ? ".late" : "") }
    var at: Date { isLate ? call.at + 60 : call.at }
}

/// One account's stove on this Watch.
struct WatchCookState: Codable, Equatable, Sendable {
    private(set) var news: WatchCookNews?
    /// Given here, and not yet seen in the phone's news.
    private(set) var pending: [WatchCookAnswer] = []

    /// The same as on the phone: nobody stands at the stove for so long.
    private static let forgotten: TimeInterval = 12 * 60 * 60
    /// Without a clock the page says so for a while and then makes room.
    private static let quiet: TimeInterval = 15 * 60
    /// The phone usually answers in less. Before that nobody needs to know that it has not.
    static let patience: TimeInterval = 5

    /// What is on, with the answers given here. The soonest first.
    var calls: [CookSign.Call] { pending.reduce(news?.sign?.calls ?? []) { $1.applied(to: $0) ?? $0 } }

    /// The last sign of life from the stove.
    private var touched: Date { max(Date(timeIntervalSince1970: Double(news?.revision ?? 0) / 1000), pending.last?.at ?? .distantPast) }

    /// Returns whether it was newer. An answer the phone has taken in, or that no longer has a call, is done.
    @discardableResult
    mutating func accept(_ incoming: WatchCookNews) -> Bool {
        guard incoming.sign.map({ $0.owner == incoming.ownerID }) ?? true else { return false }
        if let news { guard news.ownerID == incoming.ownerID, incoming.revision > news.revision else { return false } }
        news = incoming
        // One after another: the second "Not yet" belongs to the call the first one moved.
        var calls = incoming.sign?.calls ?? []
        pending = pending.filter { answer in
            guard !incoming.heard.contains(answer.id), let next = answer.applied(to: calls) else { return false }
            calls = next
            return true
        }
        return true
    }

    /// Nil when this call is not open any more, as after a second tap.
    mutating func answer(_ callID: CookSign.Call.ID, isDone: Bool, now: Date = .now) -> WatchCookAnswer? {
        guard let news, let call = calls.first(where: { $0.id == callID }) else { return nil }
        let answer = WatchCookAnswer(ownerID: news.ownerID, card: call.card, call: call.call, calledAt: call.at, isDone: isDone, at: now)
        pending.append(answer)
        return answer
    }

    /// Nil when nothing is on.
    func face(at now: Date) -> WatchCookFace? {
        guard var sign = news?.sign, now.timeIntervalSince(touched) < Self.forgotten else { return nil }
        sign.calls = calls
        if let call = sign.callNow(now) { return .call(call, isLate: call.isLate(now)) }
        if !sign.calls.isEmpty { return .clocks(sign.calls) }
        return now.timeIntervalSince(touched) < Self.quiet ? .quiet : nil
    }

    func isWaitingForPhone(at now: Date) -> Bool { pending.contains { now.timeIntervalSince($0.at) >= Self.patience } }

    /// Every moment the page looks different, with one in the past to begin from.
    var moments: [Date] {
        ([.distantPast, touched] + calls.flatMap { [$0.at, $0.at + 60] } + pending.map { $0.at + Self.patience }).sorted()
    }

    /// Every moment that needs the person from now on, the soonest first.
    func rings(after now: Date) -> [WatchCookRing] {
        guard now.timeIntervalSince(touched) < Self.forgotten else { return [] }
        return calls.flatMap { [WatchCookRing(call: $0, isLate: false), WatchCookRing(call: $0, isLate: true)] }
            .filter { $0.at > now }.sorted { $0.at < $1.at }
    }
}
