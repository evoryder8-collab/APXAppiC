import Foundation

/// One short hint beside the thing it is about. At most one a day, and never the same one on another day.
enum Tip: String, Sendable {
    case usualMeal = "usual-meal"
    case waterButton = "water-button"
    case mealTime = "meal-time"
    case mealReminder = "meal-reminder"
    case favourite

    /// True on the day this hint took, until it is closed, and before that while the day is still free.
    static func mayShow(_ tip: Tip, on day: String, ownerID: UUID, defaults: UserDefaults = .standard) -> Bool {
        let memory = memory(ownerID, defaults)
        return memory.day == day ? memory.open == tip.rawValue : !memory.shown.contains(tip.rawValue)
    }

    /// Called when the hint is on screen. It takes the day.
    static func show(_ tip: Tip, on day: String, ownerID: UUID, defaults: UserDefaults = .standard) {
        let memory = memory(ownerID, defaults)
        guard memory.day != day, !memory.shown.contains(tip.rawValue) else { return }
        defaults.set(["day": day, "open": tip.rawValue, "shown": memory.shown + [tip.rawValue]] as [String: Any],
                     forKey: key(ownerID))
    }

    /// Closed or followed: today stays without another one.
    static func close(ownerID: UUID, defaults: UserDefaults = .standard) {
        let memory = memory(ownerID, defaults)
        defaults.set(["day": memory.day, "shown": memory.shown] as [String: Any], forKey: key(ownerID))
    }

    private static func memory(_ ownerID: UUID, _ defaults: UserDefaults) -> (day: String, open: String?, shown: [String]) {
        let stored = defaults.dictionary(forKey: key(ownerID))
        return (stored?["day"] as? String ?? "", stored?["open"] as? String, stored?["shown"] as? [String] ?? [])
    }

    private static func key(_ ownerID: UUID) -> String { "apex.tips.v1.\(ownerID.uuidString.lowercased())" }
}
