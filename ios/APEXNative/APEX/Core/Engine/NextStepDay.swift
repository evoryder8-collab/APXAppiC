import Foundation

/// What the Next card says from now until the account's midnight if nothing is logged, with its words ready, for places
/// that show it without the app.
struct NextStepDay: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case meal, supplements, workout, water, done
        /// The card has nothing to say.
        case nothing
    }

    struct Moment: Codable, Equatable, Sendable {
        let from: Date
        let kind: Kind
        /// False for a step that is still to come.
        var isDue: Bool
        var eyebrow: String
        let title: String
        let detail: String?
        /// The words of the button and the answer it gives. Nil for a step that needs the iPhone.
        let yes: String?
        let offer: Data?
        /// The eyebrow while the step is still to come. The Watch reaches a later step early when one is answered there.
        var early: String?
        /// What the step is about, for the Watch: the meal block, the supplements, the glass.
        var block: String?
        var supplementIDs: [UUID]?
        var amountML: Int?
    }

    let ownerID: UUID
    let day: String
    let until: Date
    let moments: [Moment]

    func moment(at now: Date) -> Moment? {
        now < until ? moments.last { $0.from <= now } : nil
    }
}
