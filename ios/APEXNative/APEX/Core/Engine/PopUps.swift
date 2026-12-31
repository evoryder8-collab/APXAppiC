import Foundation

/// Everything that opens by itself, the most important first.
/// Errors, access, unsaved work, confirmations and safety texts are not here: they are never held back.
enum PopUp: Int, CaseIterable, Comparable, Sendable {
    case cook, reveal, reminderVisit, joinWorkout, healthLink, healthAccess

    /// Nobody asked for it, so it leaves the first two minutes to the person.
    var waitsAfterOpening: Bool { self == .healthAccess }

    static func < (lhs: PopUp, rhs: PopUp) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum PopUps {
    struct Moment: Equatable, Sendable {
        /// A workout, a run, something open, something being typed.
        var isBusy: Bool
        var secondsOpen: TimeInterval
        /// Without its first permission Apple Health gives nothing at all.
        var healthWasNeverAsked = false
    }

    static let quietSeconds: TimeInterval = 120

    /// The one that may open now. `showing` keeps its turn for as long as it waits for an answer.
    static func next(_ waiting: Set<PopUp>, showing: PopUp? = nil, at moment: Moment) -> PopUp? {
        if let showing, waiting.contains(showing) { return showing }
        guard !moment.isBusy else { return nil }
        return waiting.sorted().first {
            !$0.waitsAfterOpening || moment.secondsOpen >= quietSeconds || moment.healthWasNeverAsked
        }
    }

    /// The moment of a completed day comes once, so nothing opens before it or over it. The receipt stays in front of it
    /// for `stay` seconds, then it plays that long. While its card is out of sight it may never come, and holds nobody back.
    static func holdsForTheDay(waits: Bool, waitedFor: TimeInterval, beganAgo: TimeInterval, stay: TimeInterval) -> Bool {
        waits ? waitedFor < stay + 2 : beganAgo < stay
    }

    // MARK: - The plan nobody has looked at yet

    /// How many sessions a week were asked for (0 without a plan), nil when no reveal waits. The saved plan holds
    /// only the number it really has, and the page explains the difference.
    static func reveal(ownerID: UUID, defaults: UserDefaults = .standard) -> Int? {
        defaults.object(forKey: revealKey(ownerID)) as? Int
    }

    static func keepReveal(_ askedSessions: Int?, ownerID: UUID, defaults: UserDefaults = .standard) {
        defaults.set(askedSessions, forKey: revealKey(ownerID))
    }

    /// Deleting the account removes every key that names it.
    private static func revealKey(_ ownerID: UUID) -> String { "apex.plan-reveal.v1.\(ownerID.uuidString.lowercased())" }

    // MARK: - A workout code from a link or typed before signing in

    /// A code belongs to the account that was signed in when it came. One from before a sign-in goes to the next account.
    static func joinCode(for ownerID: UUID?, defaults: UserDefaults = .standard) -> String? {
        if let ownerID, let unowned = defaults.string(forKey: joinKey(nil)) {
            defaults.set(unowned, forKey: joinKey(ownerID))
            defaults.removeObject(forKey: joinKey(nil))
        }
        return defaults.string(forKey: joinKey(ownerID))
    }

    static func keepJoinCode(_ code: String?, for ownerID: UUID?, defaults: UserDefaults = .standard) {
        defaults.set(code, forKey: joinKey(ownerID))
    }

    /// The key without an account is the one every earlier build wrote.
    private static func joinKey(_ ownerID: UUID?) -> String {
        "fitr.train-together.pending-code" + (ownerID.map { "." + $0.uuidString.lowercased() } ?? "")
    }
}
