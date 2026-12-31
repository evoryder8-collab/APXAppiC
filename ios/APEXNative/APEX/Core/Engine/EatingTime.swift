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

    /// A start the person typed: how long the meal took, and the average minutes it was measured against (0 teaches nothing).
    /// `since`: when this start was first typed, on the person's own clock. What it teaches counts from that day on, also
    /// after a correction weeks later, so the days in between never fall back to the average pace.
    /// `at`: when it last changed, in UTC. Of two devices' copies the later one stands.
    /// No minutes: the start with this `at` was taken back, or its meal was moved or deleted.
    struct Typed: Equatable, Sendable {
        var at: String
        let since: String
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

    private static func inOrder(_ times: Times, of moment: KeyPath<Typed, String>) -> [(key: String, value: Typed)] {
        times.sorted { ($0.value[keyPath: moment], $0.key) < ($1.value[keyPath: moment], $1.key) }
    }

    private static func teaching(_ times: Times) -> [Typed] {
        inOrder(times, of: \.since).map(\.value).filter { $0.base > 0 && $0.minutes > 0 }
    }

    /// Rounded as it is stored.
    private static func typedBase(_ meal: Meal) -> Double {
        meal.drink ? 0 : (eatingBase(meal) * 10).rounded() / 10
    }

    /// The pace known on this day. What is learned later never moves the scores of the days before.
    static func paceOn(_ times: Times, day: String) -> Double {
        learnedPace(teaching(times).filter { $0.since.prefix(10) <= day })
    }

    /// When what this start teaches began to count. A start that was taken back begins anew.
    private static func firstTyped(_ previous: Typed?, now: String) -> String {
        if let previous, previous.minutes > 0 { previous.since } else { now }
    }

    /// The minutes the app expects for such a meal once this start is saved for the meal with this id.
    static func nextMinutes(_ times: Times, id: String, meal: Meal, minutes: Int) -> Int {
        let typed = Typed(at: "", since: firstTyped(times[id], now: "9"), base: typedBase(meal), minutes: minutes)
        return eatingMinutes(meal, pace: learnedPace(teaching(times.merging([id: typed]) { $1 })))
    }

    /// What the drink rule reads of a food, per 100 g or ml.
    struct Food: Sendable {
        let name: String, basis: String, protein: Double, carbs: Double, sugar: Double?, salt: Double?

        /// Sold by the millilitre and still eaten with a spoon: soup is salted, porridge is starch, yoghurt has only its name.
        /// A drink taken for food costs nobody a point, food taken for a drink does, so what is unclear counts as food.
        fileprivate var spooned: Bool {
            (salt ?? 0) >= 0.4 || carbs - (sugar ?? 0) >= 4
                || name.range(of: FoodHydration.yoghurt, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// Only things to drink. A powder with this much protein is stirred into one.
    static func isDrink(_ foods: [Food]) -> Bool {
        !foods.isEmpty && foods.allSatisfy { $0.protein >= 60 || ($0.basis == "per_100ml" && !$0.spooned) }
    }

    private static func eaten(_ meal: LoggedMeal, _ entries: [LoggedFoodEntry]) -> Meal {
        Meal(kind: MealBlocks.kind(for: meal), kcal: meal.totalKcal, drink: isDrink(
            entries.filter { $0.mealID == meal.id }.map {
                Food(name: $0.snapshotName, basis: $0.snapshotNutritionBasis, protein: $0.snapshotProtein100,
                     carbs: $0.snapshotCarbs100, sugar: $0.snapshotSugar100, salt: $0.snapshotSalt100)
            }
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

    /// "2026-07-25T…". Not a regular expression: the meal page reads up to 200 starts at every turn of the wheel.
    private static func isMoment(_ text: String) -> Bool {
        text.utf8.count > 10 && zip(text.utf8, "0000-00-00T".utf8).allSatisfy { $1 == UInt8(ascii: "0") ? (48 ... 57).contains($0) : $0 == $1 }
    }

    static func readEatingTimes(_ stored: JSONValue?) -> Times {
        (stored?.objectValue ?? [:]).reduce(into: [:]) { times, entry in
            guard let time = entry.value.objectValue, let at = time["at"]?.stringValue, isMoment(at),
                  let since = time["since"]?.stringValue, isMoment(since),
                  let base = time["base"]?.numberValue, base >= 0,
                  let minutes = time["minutes"]?.numberValue.flatMap(Int.init(exactly:)), (0...longestMeal).contains(minutes)
            else { return }
            times[entry.key.lowercased()] = Typed(at: at, since: since, base: base, minutes: minutes)
        }
    }

    static func stored(_ times: Times) -> JSONValue {
        .object(times.mapValues {
            .object(["at": .string($0.at), "since": .string($0.since), "base": .number($0.base), "minutes": .number(Double($0.minutes))])
        })
    }

    // shortcut: the newest 200, so the settings row stays small; the days before the oldest one count with the average pace.
    private static func newest(_ times: Times) -> Times {
        Dictionary(uniqueKeysWithValues: inOrder(times, of: \.at).suffix(200).map { ($0.key, $0.value) })
    }

    /// Two devices' typed starts. Of one meal the later one stands, and a start is gone once either device took it back.
    static func joinEatingTimes(_ one: JSONValue?, _ other: JSONValue?) -> Times {
        newest(readEatingTimes(one).merging(readEatingTimes(other)) {
            $1.at > $0.at || ($1.at == $0.at && $1.minutes == 0) ? $1 : $0
        })
    }

    /// The add-ons with the typed starts another copy holds and they lack, nil when they lack none. An iPhone writes the whole
    /// settings row, so a copy loaded earlier can go over a start typed on another device.
    static func keepingEatingTimes(_ addons: [String: JSONValue], held: JSONValue?) -> [String: JSONValue]? {
        let joined = joinEatingTimes(addons[key], held)
        guard joined != readEatingTimes(addons[key]) else { return nil }
        return addons.merging([key: stored(joined)]) { $1 }
    }

    /// The typed starts after a meal is saved. `minutes` is nil when a typed start no longer fits the finish or the meal is
    /// deleted. `at` and `since`: now, in UTC and on the person's own clock.
    /// A start that is taken back keeps its `at`: one typed on another device since then is newer and stands.
    static func savingEatingTime(
        _ times: Times, meal: LoggedMeal, entries: [LoggedFoodEntry], at: String, since: String, minutes: Int?
    ) -> Times {
        let id = meal.id.uuidString.lowercased(), previous = times[id]
        guard minutes != nil || (previous?.minutes ?? 0) > 0 else { return times }
        var typed = Typed(at: previous?.at ?? at, since: firstTyped(previous, now: since),
                          base: minutes == nil ? 0 : typedBase(eaten(meal, entries)), minutes: minutes ?? 0)
        if minutes != nil, typed != previous { typed.at = at }
        return newest(times.merging([id: typed]) { $1 })
    }
}
