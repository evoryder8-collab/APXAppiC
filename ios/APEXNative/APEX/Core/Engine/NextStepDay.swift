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
        let isDue: Bool
        let eyebrow: String
        let title: String
        let detail: String?
        /// The words of the button and the answer it gives. Nil for a step that needs the iPhone.
        let yes: String?
        let offer: Data?
    }

    let ownerID: UUID
    let day: String
    let until: Date
    let moments: [Moment]

    func moment(at now: Date) -> Moment? {
        now < until ? moments.last { $0.from <= now } : nil
    }
}
