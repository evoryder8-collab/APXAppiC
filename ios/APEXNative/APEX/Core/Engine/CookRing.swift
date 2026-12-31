import CryptoKit
import UIKit

/// One ring for a call at the stove. An alarm and a notification know nothing but this.
struct CookRing: Codable, Equatable, Sendable {
    /// Made of all the rest, so a ring with other words or another time is another one.
    let id: UUID
    let call: CookSign.Call
    let owner: UUID
    /// The second and last time, in the words that save the food.
    let isLate: Bool
    let at: Date

    init(_ call: CookSign.Call, owner: UUID, isLate: Bool, at: Date) {
        (self.call, self.owner, self.isLate, self.at) = (call, owner, isLate, at)
        let all = [
            owner.uuidString, call.id, call.food, call.title, call.look, call.late, call.yes, call.no ?? "", call.photo ?? "", "\(isLate)",
            "\(Int((at.timeIntervalSince1970 * 1000).rounded()))",
        ].joined(separator: "\n")
        let hash = Array(SHA256.hash(data: Data(all.utf8)))
        id = hash.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    /// For an alarm. iOS cuts it after two lines, so what to do comes before what it is about, and of the late words the half that
    /// saves the food is enough: "Off the heat first". The card on the lock screen has the rest.
    var words: String {
        let what = isLate ? String(call.late.split(separator: /[.,。]| แล้ว/).first ?? "") : call.title
        let all = [call.food, what].filter { !$0.isEmpty }.joined(separator: ": ")
        return Self.isWhole(all) ? all : what
    }

    /// Measured on iOS 26 on the narrowest iPhone.
    private static func isWhole(_ words: String) -> Bool {
        let font = UIFont.systemFont(ofSize: 31, weight: .medium)
        let size = (words as NSString).boundingRect(
            with: CGSize(width: 290, height: CGFloat.infinity), options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil
        )
        return size.height < 3 * font.lineHeight - 1
    }

    /// Whoever is called hears one bell at a time and has a moment to answer it.
    static let apart: TimeInterval = 20
    private static let later: TimeInterval = 60
    /// iOS takes a moment to set one.
    private static let soon: TimeInterval = 2

    /// Everything that rings for this sign: each call once, and once more a minute later. `planned` is the plan before this one. What
    /// has rung by now stays as it was and never comes again. What can burn gets its second, and what keeps warm moves aside. A second
    /// ring never makes a first one wait.
    static func plan(_ sign: CookSign, after planned: [CookRing], now: Date) -> [CookRing] {
        var rings: [CookRing] = []
        func ring(_ call: CookSign.Call, isLate: Bool, from: Date) {
            if let rung = planned.first(where: { $0.call.id == call.id && $0.owner == sign.owner && $0.isLate == isLate && $0.at <= now }) {
                return rings.append(rung)
            }
            var at = max(from, now.addingTimeInterval(soon))
            for other in rings.map(\.at).sorted() where abs(other.timeIntervalSince(at)) < apart { at = other.addingTimeInterval(apart) }
            rings.append(CookRing(call, owner: sign.owner, isLate: isLate, at: at))
        }
        for call in sign.calls.sorted(by: { ($0.rank, $0.at) < ($1.rank, $1.at) }) { ring(call, isLate: false, from: call.at) }
        for first in rings { ring(first.call, isLate: true, from: first.at.addingTimeInterval(later)) }
        return rings
    }
}
