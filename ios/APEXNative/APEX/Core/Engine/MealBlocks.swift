import Foundation

/*
 * The meal blocks a day always has.
 *
 * A port of the defaults in src/lib/mealBlocks.ts. The web guarantees these
 * exist: whatever a person has configured is merged over a fixed set, so a day
 * always has its slots to fill even before anything is logged and even before
 * a schedule has been saved. The native Dayline had no such floor, so a fresh
 * day arrived with nothing on it at all.
 */
enum MealBlocks {
    /// A Dayline moment is not a database meal category. Match the web contract.
    static func storageSlot(_ kind: String) -> String {
        kind == "post_workout" ? "snack" : kind
    }

    static func storageKey(_ key: String, kind: String) -> String {
        guard kind == "post_workout", !key.isEmpty,
              !key.contains("apex-meal-block=") else { return key }
        return key + "|apex-meal-block=post_workout"
    }

    static func kind(for meal: LoggedMeal) -> String {
        if let marked = MealMemory.markedBlock(meal), defaults.contains(where: { $0.kind == marked }) { return marked }
        if meal.mealSlot == "post_workout" { return "post_workout" }
        return isRecovery(meal.displayName) ? "post_workout" : meal.mealSlot
    }

    /// The block a planned meal belongs to: the one its logged copy is shown in.
    static func kind(for meal: Meal) -> String {
        isRecovery(meal.name) ? "post_workout" : plannedSlot(meal)
    }

    /// The slot a planned meal is saved under.
    static func plannedSlot(_ meal: Meal) -> String {
        let lower = meal.name.lowercased()
        if lower.contains("snack") || lower.contains("shake") { return "snack" }
        let hour = Int(meal.time.split(separator: ":").first ?? "0") ?? 0
        if hour < 11 { return "breakfast" }
        if hour < 16 { return "lunch" }
        return "dinner"
    }

    /// The blocks with a meal on this day. A planned meal ticked on the website leaves only the tick.
    static func answered(on day: String, ownerID: UUID, data: DashboardData) -> Set<String> {
        let ticked = Set(data.mealLogs.lazy.filter { $0.userID == ownerID && $0.date == day }.map(\.mealID))
        return Set(data.loggedMeals.lazy.filter { $0.userID == ownerID && $0.localDate == day }.map { kind(for: $0) })
            .union(data.meals.lazy.filter { ticked.contains($0.id) }.map { kind(for: $0) })
    }

    /// The enabled blocks the app may ask about, on the Next card and in a reminder. Not everyone has a snack or an
    /// evening meal: those count only for a person who plans them or ate one lately.
    static func asked(on day: String, ownerID: UUID, data: DashboardData, plan: PlanMenu? = nil) -> [Block] {
        let since = APEXDateMath.adding(days: -UsualMeal.lastMealDays, to: day)
        let lately = Set(data.loggedMeals.lazy
            .filter { $0.userID == ownerID && $0.localDate >= since && $0.localDate <= day }
            .map { kind(for: $0) })
        return enabled(data.settings?.addons["meal_blocks"]).filter {
            !["snack", "post_workout"].contains($0.kind) || lately.contains($0.kind)
                || planned($0.kind, ownerID: ownerID, data: data) != nil || plan?.has($0.kind, on: day) == true
        }
    }

    /// The meal the person's plan has for a block. It is offered before a habit.
    static func planned(_ kind: String, ownerID: UUID, data: DashboardData) -> Meal? {
        data.meals.filter { $0.userID == ownerID && self.kind(for: $0) == kind }.min { $0.time < $1.time }
    }

    private static func isRecovery(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["post-workout", "post workout", "after training", "recovery", "după antrenament", "หลังฝึก"]
            .contains(where: name.contains)
    }

    struct Block: Identifiable, Hashable, Sendable {
        let id: String
        let kind: String
        var time: String
        var enabled: Bool

        var label: String { MealBlocks.label(for: kind) }
    }

    static func label(for kind: String) -> String {
        switch kind {
        case "breakfast": "Breakfast"
        case "lunch": "Lunch"
        case "dinner": "Dinner"
        case "snack": "Snack"
        case "post_workout": "Evening recovery"
        default: kind.capitalized
        }
    }

    static let defaults: [Block] = [
        Block(id: "breakfast", kind: "breakfast", time: "07:00", enabled: true),
        Block(id: "lunch", kind: "lunch", time: "13:00", enabled: true),
        Block(id: "dinner", kind: "dinner", time: "19:00", enabled: true),
        Block(id: "snack", kind: "snack", time: "16:00", enabled: true),
        Block(id: "post_workout", kind: "post_workout", time: "21:00", enabled: true),
    ]

    /// The meal's name over the foods in it, in the person's language.
    @MainActor
    static func intakeHeading(_ kind: String, language: LanguageState) -> String {
        "\(language.shortText("Actual intake")) · \(language.text(label(for: kind)))"
            .uppercased(with: language.language.locale)
    }

    private static func validClock(_ value: String?, fallback: String) -> String {
        guard let value, value.count == 5, value.dropFirst(2).first == ":" else { return fallback }
        let parts = value.split(separator: ":")
        guard parts.count == 2, let hours = Int(parts[0]), let minutes = Int(parts[1]),
              (0..<24).contains(hours), (0..<60).contains(minutes)
        else { return fallback }
        return value
    }

    /// Stored settings merged over the defaults, so the set is always complete.
    static func normalized(_ value: JSONValue?) -> [Block] {
        let supplied = Dictionary(
            (value?.objectValue?["blocks"]?.arrayValue ?? [])
                .compactMap { item -> (String, [String: JSONValue])? in
                    guard let row = item.objectValue, let id = row["id"]?.stringValue else { return nil }
                    return (id, row)
                },
            uniquingKeysWith: { first, _ in first }
        )
        var blocks = defaults.map { fallback -> Block in
            let stored = supplied[fallback.id]
            return Block(
                id: fallback.id,
                kind: fallback.kind,
                time: validClock(stored?["time"]?.stringValue, fallback: fallback.time),
                enabled: stored?["enabled"]?.boolValue ?? fallback.enabled
            )
        }
        /* A day with every block switched off has nothing to log against, so
           the first one comes back on. */
        if !blocks.contains(where: \.enabled) { blocks[0].enabled = true }
        return blocks
    }

    private static func guideWeight(_ kind: String) -> Double {
        switch kind {
        case "breakfast": 0.25
        case "lunch", "dinner": 0.30
        case "post_workout", "post-workout": 0.15
        default: 0.10
        }
    }

    /// The share of the day's macros one meal's guide carries. The weights
    /// are divided by the enabled blocks' total, so hitting every meal guide
    /// lands on the day's target whichever blocks are switched on. Without
    /// dinner, the evening meal is the dinner and weighs as much.
    static func guideShare(for slot: String, enabled blocks: [Block]) -> Double {
        guideShare(for: slot, among: blocks.map(\.kind))
    }

    static func guideShare(for slot: String, among kinds: [String]) -> Double {
        let hasDinner = kinds.contains("dinner")
        func weight(_ kind: String) -> Double {
            guideWeight(!hasDinner && ["post_workout", "post-workout"].contains(kind) ? "dinner" : kind)
        }
        let total = kinds.reduce(0) { $0 + weight($1) }
        return total > 0 ? weight(slot) / total : weight(slot)
    }

    static func enabled(_ value: JSONValue?) -> [Block] {
        normalized(value).filter(\.enabled).sorted { $0.time < $1.time }
    }

    // MARK: - When a meal was finished

    /// The time a new meal opens with: now when that is near the block's own time on the meal's day, otherwise the
    /// block's own time, as on the Watch. A meal without a block is eaten now, or at noon of another day.
    static func finishTime(of kind: String, on day: String, now: Date, data: DashboardData) -> Date {
        let time = time(of: kind, data: data)
        if time == nil, data.accountDay(at: now) == day { return now }
        return WatchMealCompanion.finishedAt(
            addedAt: now, day: day, blockTime: time ?? "12:00", calendar: data.accountCalendar
        )
    }

    /// The moment behind a clock time picked for a meal of `day`. A late meal can end after midnight, so the
    /// following night counts too once it has passed.
    static func finishTime(of kind: String, on day: String, picked: Date, now: Date, data: DashboardData) -> Date {
        let calendar = data.accountCalendar
        let clock = calendar.dateComponents([.hour, .minute], from: picked)
        let zone = CompanionDayClock(zoneID: calendar.timeZone.identifier)
        func moment(_ day: String) -> Date? { zone.time(on: day, hour: clock.hour ?? 12, minute: clock.minute ?? 0) }
        guard let sameDay = moment(day) else { return picked }
        let own = (time(of: kind, data: data) ?? "12:00").split(separator: ":").compactMap { Int($0) }
        guard let next = moment(APEXDateMath.adding(days: 1, to: day)), next <= now,
              let usual = zone.time(on: day, hour: own[0], minute: own[1]),
              abs(next.timeIntervalSince(usual)) < abs(sameDay.timeIntervalSince(usual))
        else { return sameDay }
        return next
    }

    private static func time(of kind: String, data: DashboardData) -> String? {
        normalized(data.settings?.addons["meal_blocks"]).first { $0.kind == kind }?.time
    }

    /// One meal's share of the day's calories, and of its protein, carbs and fat in grams, the guide the meal composer
    /// and the Watch show. Nil until the day's targets can be trusted.
    static func macroGuide(
        for slot: String, day: String, data: DashboardData
    ) -> (kcal: Double, protein: Double, carbs: Double, fat: Double)? {
        guard let targets = data.nutritionTargets(on: day), targets.isPublishable else { return nil }
        let share = guideShare(for: slot, enabled: enabled(data.settings?.addons["meal_blocks"]))
        return (Double(targets.targetCalories) * share, Double(targets.proteinG) * share, Double(targets.carbsG) * share, Double(targets.fatG) * share)
    }
}
