import Foundation

/// One short hint beside the thing it is about. At most one a day, and never the same one on another day.
enum Tip: String, Sendable {
    case usualMeal = "usual-meal"
    case waterButton = "water-button"
    case mealTime = "meal-time"
    case mealReminder = "meal-reminder"
    case favourite

    /// The page of the guide with the whole story behind the hint.
    var topic: String? {
        switch self {
        case .usualMeal: "usual_meal"
        case .waterButton: "water_buttons"
        case .mealReminder: "meal_reminders"
        case .favourite: "favourites"
        case .mealTime: nil
        }
    }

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

    /// Closed or followed: this hint never comes again, also when another one had taken the day, and today brings no new one.
    static func close(_ tip: Tip, on day: String, ownerID: UUID, defaults: UserDefaults = .standard) {
        let memory = memory(ownerID, defaults)
        var stored: [String: Any] = ["day": day, "shown": memory.shown.filter { $0 != tip.rawValue } + [tip.rawValue]]
        if memory.day == day, let open = memory.open, open != tip.rawValue { stored["open"] = open }
        defaults.set(stored, forKey: key(ownerID))
    }

    private static func memory(_ ownerID: UUID, _ defaults: UserDefaults) -> (day: String, open: String?, shown: [String]) {
        let stored = defaults.dictionary(forKey: key(ownerID))
        return (stored?["day"] as? String ?? "", stored?["open"] as? String, stored?["shown"] as? [String] ?? [])
    }

    private static func key(_ ownerID: UUID) -> String { "apex.tips.v1.\(ownerID.uuidString.lowercased())" }
}

// MARK: - When a hint helps

extension Tip {
    /// The amount of plain water the person typed on three days of the last two weeks and has no button for.
    /// A button starts at 10 ml: the server refuses a smaller one.
    static func waterButtonML(on day: String, ownerID: UUID, data: DashboardData) -> Int? {
        guard let presets = data.hydrationPresets else { return nil }
        let since = APEXDateMath.adding(days: -13, to: day)
        // A button that was switched off counts too: the person decided against it.
        let buttons = Set(presets.filter { $0.userID == ownerID }.map(\.amountML))
        var days: [Int: Set<String>] = [:]
        for drink in data.hydrationEvents ?? [] where drink.userID == ownerID && drink.source == .iPhone && drink.kind == .water
            && (since...day).contains(drink.localDate) && drink.amountML >= 10 && !buttons.contains(drink.amountML) {
            days[drink.amountML, default: []].insert(drink.localDate)
        }
        return days.filter { $0.value.count >= 3 }
            .max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
    }

    /// The time the person really eats this meal at, as "08:30", when that is 45 minutes or more from its planned time.
    static func mealTime(of block: MealBlocks.Block, on day: String, ownerID: UUID, data: DashboardData) -> String? {
        let times = eaten(block, before: day, ownerID: ownerID, data: data).sorted()
        guard times.count >= 5, let planned = DayClock.minutes(block.time) else { return nil }
        let middle = times[times.count / 2]
        guard times.allSatisfy({ abs($0 - middle) <= 30 }), abs(middle - planned) >= 45 else { return nil }
        let minute = min((middle + 2) / 5 * 5, 1_435)
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    /// The person eats this meal at its planned time and has one the lock screen can log.
    static func mealReminder(of block: MealBlocks.Block, on day: String, ownerID: UUID, data: DashboardData) -> Bool {
        guard let planned = DayClock.minutes(block.time) else { return false }
        return eaten(block, before: day, ownerID: ownerID, data: data).filter { abs($0 - planned) < 45 }.count >= 5
            && MealReminders.usualMeal(kind: block.kind, on: day, ownerID: ownerID, data: data) != nil
    }

    /// The minute this meal was eaten at on each of the last seven days, today left out. A meal saved long after its time
    /// carries the planned one, which says nothing about the person. Such a time is the planned one of today, or the same
    /// to the second on two days.
    private static func eaten(_ block: MealBlocks.Block, before day: String, ownerID: UUID, data: DashboardData) -> [Int] {
        let since = APEXDateMath.adding(days: -7, to: day)
        var first: [String: Int] = [:]
        for meal in data.loggedMeals where meal.userID == ownerID && meal.localDate >= since && meal.localDate < day
            && MealBlocks.kind(for: meal) == block.kind {
            guard let instant = MealTimingEngine.instant(meal.loggedAt), data.accountDay(at: instant) == meal.localDate else { continue }
            let clock = data.accountCalendar.dateComponents([.hour, .minute, .second], from: instant)
            let second = (clock.hour ?? 0) * 3_600 + (clock.minute ?? 0) * 60 + (clock.second ?? 0)
            first[meal.localDate] = min(first[meal.localDate] ?? second, second)
        }
        let planned = DayClock.minutes(block.time).map { $0 * 60 }
        return Dictionary(grouping: first.values) { $0 }.filter { $0.value.count == 1 && $0.key != planned }.keys.map { $0 / 60 }
    }
}
