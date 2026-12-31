import Foundation

/// What is on at the stove, with its words ready in the language of the app, for places that have no cookbook: an alarm, the lock
/// screen, the Watch. Each of them counts by itself, so it is right while the app sleeps.
struct CookSign: Codable, Hashable, Sendable {
    struct Call: Codable, Hashable, Identifiable, Sendable {
        let card: Int
        let call: Int
        /// When this stretch began, and when it calls.
        var from: Date
        var at: Date
        /// The lowest first: what can burn comes before what keeps warm.
        let rank: Int
        /// What it is about, what to do, how it should look.
        let food: String
        let title: String
        let look: String
        /// Instead of `look` once nobody came for a minute: what saves the food.
        let late: String
        let yes: String
        let no: String?
        /// A photo of the app, "cook-photos/check-pork".
        let photo: String?
        /// The minutes "Not yet" adds, for whoever shows them before the app has answered.
        var more = 2

        /// "Not yet" moves a call, and then it is a new one.
        var id: String { Self.id(card, call, Int((at.timeIntervalSince1970 * 1000).rounded())) }
        static func id(_ card: Int, _ call: Int, _ at: Int) -> String { "\(card).\(call).\(at / 1000)" }
        func isLate(_ now: Date) -> Bool { now.timeIntervalSince(at) >= 60 }
    }

    let owner: UUID
    let dish: String
    /// The soonest first.
    var calls: [Call]

    /// The one that needs the person now. Only one at a time.
    func callNow(_ now: Date) -> Call? { calls.filter { $0.at <= now }.min { ($0.rank, $0.at) < ($1.rank, $1.at) } }
}
