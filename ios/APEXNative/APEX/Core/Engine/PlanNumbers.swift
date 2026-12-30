import Foundation

/// Arithmetic that gives the same answer as src/lib/cookbook/numbers.ts: a half rounds up, days are plain dates, chance
/// comes from the seed.
enum PlanNumbers {
    static func round(_ value: Double) -> Double { (value + 0.5).rounded(.down) }

    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(high, max(low, value)) }

    /// Text in the order of its UTF-16 units, as JavaScript sorts it.
    static func inOrder(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

    static func addDays(_ day: String, _ count: Int) -> String { APEXDateMath.adding(days: count, to: day) }

    static func daysBetween(_ from: String, _ to: String) -> Int { APEXDateMath.calendarDaysBetween(from: from, to: to) }

    static func minuteOfDay(_ clock: String) -> Int {
        (Int(clock.prefix(2)) ?? 0) * 60 + (Int(clock.dropFirst(3).prefix(2)) ?? 0)
    }

    /// Park and Miller's generator: whole numbers only, so every machine draws the same row.
    final class Dice {
        private var state: Int

        init(seed: Int) { state = Int(seed.magnitude % 2_147_483_646) + 1 }

        func roll(_ sides: Int) -> Int {
            state = state * 16807 % 2_147_483_647
            return state % sides
        }
    }
}
