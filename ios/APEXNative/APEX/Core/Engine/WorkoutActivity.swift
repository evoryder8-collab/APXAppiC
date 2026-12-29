import ActivityKit
import Foundation

/// The running workout on the lock screen, with its words ready in the language of the app.
struct WorkoutActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "Rest", "Warm-up", "Paused". Nil while a set is being done.
        var heading: String?
        /// The exercise being done, and during a rest the one that comes next.
        var exercise: String
        /// "SET 2 OF 4"
        var detail: String?
        /// Runs by itself, so the number stays right while the app sleeps.
        var countdown: ClosedRange<Date>?
        /// The seconds a paused countdown stands at.
        var standing: Int?
        var isPaused = false
        /// What the heading says once the countdown has run out.
        var over: String?

        /// The player tells its state every few seconds, and its clock is only exact to a fraction of one.
        func looksLike(_ other: Self) -> Bool {
            var a = self, b = other
            (a.countdown, b.countdown) = (nil, nil)
            return a == b && Self.near(countdown?.lowerBound, other.countdown?.lowerBound)
                && Self.near(countdown?.upperBound, other.countdown?.upperBound)
        }

        private static func near(_ a: Date?, _ b: Date?) -> Bool {
            guard let a, let b else { return a == nil && b == nil }
            return abs(a.timeIntervalSince(b)) < 0.3
        }
    }
}
