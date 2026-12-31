import Foundation

/// How long a meal took. The person types the finish; the start is worked out from it, shown with "about" and never stored.
/// src/lib/eatingTime.ts is the same rule for the website, under the same names, and tests/fixtures/eating-time.json holds
/// both to the same answers.
enum EatingTime {
    struct Meal: Sendable {
        /// A block's kind: breakfast, lunch, dinner, snack or post_workout.
        let kind: String
        let kcal: Double
        let drink: Bool
    }

    /// A start the person typed: how long the meal took, the average minutes it was measured against (0 teaches nothing),
    /// and when it was typed, on the person's own clock. No minutes: taken back.
    struct Typed: Equatable, Sendable {
        let at: String
        let base: Double
        let minutes: Int
    }

    /// By meal id, in lower case.
    typealias Times = [String: Typed]

    static let key = "eating_times"
    /// Minutes.
    static let longestMeal = 240

    /// The minutes an average eater takes.
    static func eatingBase(_ meal: Meal) -> Double {
        if meal.drink { return 5 }
        guard meal.kcal > 0 else { return ["breakfast": 10, "lunch": 15, "dinner": 25][meal.kind] ?? 5 }
        return (5 + meal.kcal / 60) * (meal.kind == "dinner" ? 1.25 : 1)
    }

    /// The minutes a person with this pace takes.
    static func eatingMinutes(_ meal: Meal, pace: Double) -> Int {
        meal.drink ? 5 : Int(min(60, max(5, eatingBase(meal) * pace)).rounded())
    }

    /// 1 is average, 2 takes twice as long. The first typed starts teach the most, and one odd meal cannot take over.
    static func learnedPace(_ typed: [Typed]) -> Double {
        typed.enumerated().reduce(1) { pace, next in
            let seen = min(2.5, max(0.5, Double(next.element.minutes) / next.element.base))
            return pace + (seen - pace) / Double(min(next.offset + 2, 5))
        }
    }

    private static func inOrder(_ times: Times) -> [(key: String, value: Typed)] {
        times.sorted { ($0.value.at, $0.key) < ($1.value.at, $1.key) }
    }

    private static func teaching(_ times: Times) -> [Typed] {
        inOrder(times).map(\.value).filter { $0.base > 0 && $0.minutes > 0 }
    }

    /// Rounded as it is stored.
    private static func typedBase(_ meal: Meal) -> Double {
        meal.drink ? 0 : (eatingBase(meal) * 10).rounded() / 10
    }

    /// The pace known on this day. What is learned later never moves the scores of the days before.
    static func paceOn(_ times: Times, day: String) -> Double {
        learnedPace(teaching(times).filter { $0.at.prefix(10) <= day })
    }

    /// The minutes the app expects for such a meal once this typed start is saved.
    static func nextMinutes(_ times: Times, meal: Meal, minutes: Int) -> Int {
        eatingMinutes(meal, pace: learnedPace(teaching(times) + [Typed(at: "", base: typedBase(meal), minutes: minutes)]))
    }

    /// Only things to drink. A powder with this much protein is stirred into one.
    static func isDrink(_ foods: [(basis: String, protein: Double)]) -> Bool {
        !foods.isEmpty && foods.allSatisfy { $0.basis == "per_100ml" || $0.protein >= 60 }
    }

    private static func eaten(_ meal: LoggedMeal, _ entries: [LoggedFoodEntry]) -> Meal {
        Meal(kind: MealBlocks.kind(for: meal), kcal: meal.totalKcal, drink: isDrink(
            entries.filter { $0.mealID == meal.id }.map { ($0.snapshotNutritionBasis, $0.snapshotProtein100) }
        ))
    }

    /// How long this meal took: what the person typed, or else the guess.
    static func mealMinutes(_ meal: LoggedMeal, entries: [LoggedFoodEntry], times: Times) -> Int {
        if let typed = times[meal.id.uuidString.lowercased()], typed.minutes > 0 { return typed.minutes }
        return eatingMinutes(eaten(meal, entries), pace: paceOn(times, day: meal.localDate))
    }

    /// How long a meal with these two times took. Nil when the start does not lie before the finish.
    static func minutesEating(from started: Date, to finished: Date) -> Int? {
        func minute(_ date: Date) -> Int { Int((date.timeIntervalSinceReferenceDate / 60).rounded(.down)) }
        let minutes = ((minute(finished) - minute(started)) % 1_440 + 1_440) % 1_440
        return (1...longestMeal).contains(minutes) ? minutes : nil
    }

    // MARK: - Kept in the account's settings

    static func readEatingTimes(_ stored: JSONValue?) -> Times {
        (stored?.objectValue ?? [:]).reduce(into: [:]) { times, entry in
            guard let time = entry.value.objectValue, let at = time["at"]?.stringValue,
                  at.wholeMatch(of: /\d{4}-\d\d-\d\dT.*/) != nil,
                  let base = time["base"]?.numberValue, base >= 0,
                  let minutes = time["minutes"]?.numberValue.flatMap(Int.init(exactly:)), (0...longestMeal).contains(minutes)
            else { return }
            times[entry.key.lowercased()] = Typed(at: at, base: base, minutes: minutes)
        }
    }

    static func stored(_ times: Times) -> JSONValue {
        .object(times.mapValues { .object(["at": .string($0.at), "base": .number($0.base), "minutes": .number(Double($0.minutes))]) })
    }

    // shortcut: the newest 200, so the settings row stays small; the days before the oldest one count with the average pace.
    private static func newest(_ times: Times) -> Times {
        Dictionary(uniqueKeysWithValues: inOrder(times).suffix(200).map { ($0.key, $0.value) })
    }

    /// Two devices' typed starts. Of one meal the later one stands.
    static func joinEatingTimes(_ one: JSONValue?, _ other: JSONValue?) -> Times {
        newest(readEatingTimes(one).merging(readEatingTimes(other)) { $1.at > $0.at ? $1 : $0 })
    }

    /// The add-ons with the typed starts another copy holds and they lack, nil when they lack none. An iPhone writes the whole
    /// settings row, so a copy loaded earlier can go over a start typed on another device.
    static func keepingEatingTimes(_ addons: [String: JSONValue], held: JSONValue?) -> [String: JSONValue]? {
        let joined = joinEatingTimes(addons[key], held)
        guard joined != readEatingTimes(addons[key]) else { return nil }
        return addons.merging([key: stored(joined)]) { $1 }
    }

    /// The typed starts after a meal is saved. `minutes` is nil when a typed start no longer fits the finish.
    static func savingEatingTime(_ times: Times, meal: LoggedMeal, entries: [LoggedFoodEntry], at: String, minutes: Int?) -> Times {
        let id = meal.id.uuidString.lowercased(), previous = times[id]
        guard minutes != nil || (previous?.minutes ?? 0) > 0 else { return times }
        var next = times
        next[id] = minutes.map {
            Typed(at: $0 == previous?.minutes ? previous?.at ?? at : at, base: typedBase(eaten(meal, entries)), minutes: $0)
        } ?? Typed(at: at, base: 0, minutes: 0)
        return newest(next)
    }
}
