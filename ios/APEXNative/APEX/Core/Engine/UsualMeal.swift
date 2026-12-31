import Foundation

/// What a person usually eats in one block of the day, complete enough to be logged with one tap.
/// Meals are told apart by the foods in them: most are simply named after their block.
enum UsualMeal {
    enum Basis: Equatable, Sendable {
        /// These foods were eaten together in this block on this many days of the last four weeks.
        case usual(days: Int)
        /// Nothing repeats yet. This is the block's newest meal, eaten on this day.
        case last(day: String)
        /// What the person's plan has for this block today, with its grams.
        case plan(MealPlan.Dish)
    }

    struct Suggestion: Identifiable, Equatable, Sendable {
        /// The logged meal the foods and amounts come from. A planned dish has an id of its own.
        let id: UUID
        let blockKind: String
        /// The name that meal was logged under, "Breakfast" for most, or the name of the planned dish.
        let name: String
        let items: [MealComposerItem]
        let basis: Basis
        /// Where the box of a planned dish stands: `fridge`, `freezer`, or `pot` until it is cooked.
        var place: String?

        var kcal: Double { items.reduce(0) { $0 + $1.nutrients.kcal } }

        var planned: MealPlan.Dish? { if case .plan(let dish) = basis { dish } else { nil } }

        var offer: ReminderTopic.Offer {
            ReminderTopic.Offer(foods: items.map { $0.foodID?.uuidString ?? $0.name }.sorted(), kcal: Int(kcal.rounded()), planned: planned)
        }

        /// Why this meal is offered on `day`, the same words on the Next card and on the meal page.
        @MainActor
        func reason(on day: String, language: LanguageState) -> String {
            if planned != nil { return language.text(place == "freezer" ? "From the freezer" : place == "fridge" ? "From the fridge" : "From your plan") }
            guard case .last(let eaten) = basis, let date = APEXDateMath.date(from: eaten) else { return language.text("Your usual") }
            if eaten == APEXDateMath.adding(days: -1, to: day) { return language.text("Same as yesterday") }
            return language.format("Last time, %@", date.formatted(
                Date.FormatStyle(locale: language.language.locale, calendar: APEXDateMath.calendar, timeZone: .gmt).weekday(.wide)
            ))
        }
    }

    static let memoryDays = 28
    /// A single meal is only worth repeating while the person still remembers it.
    static let lastMealDays = 7
    /// Days until a meal counts half, so a new breakfast replaces an old habit within a week.
    private static let halfLife = 5.0
    /// Eaten in place of the planned meal on this many days of the last week, the same foods are what the person wants.
    private static let newHabitDays = 3

    /// The meals worth offering for a block on `day`, the most likely first. A meal that repeats always comes
    /// before one that was eaten once, and a food without calories is never offered. The meal of the plan comes before
    /// both, except for a habit that is newer than the plan. Once the block has a meal, the planned one is done.
    static func suggestions(
        block kind: String,
        on day: String,
        ownerID: UUID,
        data: DashboardData,
        plan: PlanMenu? = nil,
        limit: Int = 3
    ) -> [Suggestion] {
        let planned = plan?.has(kind, on: day) == true && !MealBlocks.answered(on: day, ownerID: ownerID, data: data).contains(kind)
            ? plan?.meal(kind, on: day, ownerID: ownerID, data: data) : nil
        let from = APEXDateMath.adding(days: -memoryDays, to: day)
        var history = data.loggedMeals.filter {
            $0.userID == ownerID && $0.localDate >= from && $0.localDate < day && MealBlocks.kind(for: $0) == kind
        }
        guard !history.isEmpty else { return planned.map { [$0] } ?? [] }
        var habitsFrom = max(plan?.began ?? day, APEXDateMath.adding(days: -lastMealDays, to: day))
        if MealMemory.normalizeMode(data.settings?.addons["meal_memory_mode"]) == .weekly {
            let sameWeekday = history.filter { APEXDateMath.calendarDaysBetween(from: $0.localDate, to: day) % 7 == 0 }
            if !sameWeekday.isEmpty { (history, habitsFrom) = (sameWeekday, plan?.began ?? day) }
        }

        let mealIDs = Set(history.map(\.id))
        let foodByID = Dictionary(data.foods.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let deleted = Set(data.foodPreferences.filter { $0.userID == ownerID && $0.hidden }.map(\.foodID))
        var entriesByMeal: [UUID: [LoggedFoodEntry]] = [:]
        for entry in data.loggedFoodEntries where entry.userID == ownerID && mealIDs.contains(entry.mealID) {
            entriesByMeal[entry.mealID, default: []].append(entry)
        }

        struct Habit { var newest: LoggedMeal; var days: Set<String>; var weight: Double; var insteadOfPlan = 0 }
        var habits: [Set<String>: Habit] = [:]
        for meal in history.sorted(by: isNewer) {
            guard let entries = entriesByMeal[meal.id],
                  !entries.contains(where: {
                      MealMemory.isPlannedPrescription($0, foodByID: foodByID) || $0.foodID.map(deleted.contains) == true
                  }) else { continue }
            let age = APEXDateMath.calendarDaysBetween(from: meal.localDate, to: day)
            let foods = Set(entries.map { $0.foodID?.uuidString.lowercased() ?? MealMemory.food(from: $0).id })
            var habit = habits[foods] ?? Habit(newest: meal, days: [], weight: 0)
            if habit.days.insert(meal.localDate).inserted {
                habit.weight += pow(0.5, Double(age) / halfLife)
                // On a day of a break nothing was planned that this could stand in for.
                if meal.localDate >= habitsFrom, let plan, plan.has(kind, on: meal.localDate), plan.foods(kind, on: meal.localDate) != foods {
                    habit.insteadOfPlan += 1
                }
            }
            habits[foods] = habit
        }

        func suggestion(_ habit: Habit) -> Suggestion? {
            let repeats = habit.days.count > 1
            guard repeats || APEXDateMath.calendarDaysBetween(from: habit.newest.localDate, to: day) <= lastMealDays else { return nil }
            let items = (entriesByMeal[habit.newest.id] ?? [])
                .sorted { $0.sortOrder < $1.sortOrder }
                .map { MealComposerItem(repeating: $0, foods: foodByID) }
            guard items.allSatisfy(\.isLoggablePortion), items.contains(where: { $0.nutrients.kcal > 0 }) else { return nil }
            return Suggestion(
                id: habit.newest.id, blockKind: kind, name: habit.newest.displayName, items: items,
                basis: repeats ? .usual(days: habit.days.count) : .last(day: habit.newest.localDate)
            )
        }
        let ranked = habits.values.sorted {
            let (left, right) = ($0.days.count > 1, $1.days.count > 1)
            if left != right { return left }
            return $0.weight == $1.weight ? isNewer($0.newest, $1.newest) : $0.weight > $1.weight
        }
        let isNew = { (habit: Habit) in habit.insteadOfPlan >= newHabitDays }
        var offered: [Suggestion] = []
        func offer(_ next: Suggestion?) {
            if let next, offered.count < limit, planned == nil || !offered.contains(where: { $0.items.hasSameFoods(as: next.items) }) { offered.append(next) }
        }
        for habit in ranked where isNew(habit) && offered.count < limit { offer(suggestion(habit)) }
        offer(planned)
        for habit in ranked where !isNew(habit) && offered.count < limit { offer(suggestion(habit)) }
        return offered
    }

    /// Exactly the meal a person read, or none. A planned one keeps the grams it was read with: the plan can have moved
    /// since, because something else was eaten.
    static func offered(
        _ offer: ReminderTopic.Offer, block kind: String, on day: String, ownerID: UUID, data: DashboardData, plan: PlanMenu?
    ) -> Suggestion? {
        if let dish = offer.planned { return plan?.meal(dish, as: kind, on: day, ownerID: ownerID, data: data) }
        return suggestions(block: kind, on: day, ownerID: ownerID, data: data, limit: .max).first { $0.offer == offer }
    }

    /// A new meal with the suggestion's foods. It is finished now, or at the block's own time when that is
    /// more than three hours away, as on the Watch.
    static func draft(
        _ suggestion: Suggestion,
        on day: String,
        now: Date,
        data: DashboardData
    ) -> MealComposerDraft {
        MealComposerDraft(
            id: UUID(), localDate: day, mealSlot: suggestion.blockKind, displayName: suggestion.name,
            finishedAt: MealBlocks.finishTime(of: suggestion.blockKind, on: day, now: now, data: data),
            sourcePresetID: nil, sourcePlannedMealID: nil, replaceMealID: nil, loggedAs: "custom",
            items: suggestion.items
        )
    }

    // MARK: - What the hints ask

    /// These foods stood ready as a meal the person repeats. Amounts may differ.
    static func offers(_ items: [MealComposerItem], in suggestions: [Suggestion]) -> Bool {
        suggestions.contains {
            guard case .usual = $0.basis else { return false }
            return $0.items.hasSameFoods(as: items)
        }
    }

    /// The newest meal of this block, today included, when it was put together food by food although its row stood ready.
    static func builtByHand(block kind: String, ownerID: UUID, data: DashboardData, defaults: UserDefaults = .standard) -> UUID? {
        let newest = data.loggedMeals.filter { $0.userID == ownerID && MealBlocks.kind(for: $0) == kind }.max { isNewer($1, $0) }
        return newest.map(\.id).flatMap { $0.uuidString == defaults.string(forKey: builtByHandKey(ownerID)) ? $0 : nil }
    }

    static func rememberBuiltByHand(_ meal: UUID, ownerID: UUID, defaults: UserDefaults = .standard) {
        defaults.set(meal.uuidString, forKey: builtByHandKey(ownerID))
    }

    private static func builtByHandKey(_ ownerID: UUID) -> String {
        "apex.usual-meal.by-hand.v1.\(ownerID.uuidString.lowercased())"
    }

    /// The foods eaten in this block on each of the three days before `day`, by their lowercase id.
    static func dailyFoods(block kind: String, before day: String, ownerID: UUID, data: DashboardData) -> Set<String> {
        let days = (1...3).map { ago in
            let date = APEXDateMath.adding(days: -ago, to: day)
            let meals = Set(data.loggedMeals.filter {
                $0.userID == ownerID && $0.localDate == date && MealBlocks.kind(for: $0) == kind
            }.map(\.id))
            return Set(data.loggedFoodEntries.filter { meals.contains($0.mealID) }.compactMap { $0.foodID?.uuidString.lowercased() })
        }
        return days.dropFirst().reduce(days[0]) { $0.intersection($1) }
    }

    private static func isNewer(_ left: LoggedMeal, _ right: LoggedMeal) -> Bool {
        if left.localDate != right.localDate { return left.localDate > right.localDate }
        return left.loggedAt == right.loggedAt
            ? left.id.uuidString > right.id.uuidString
            : left.loggedAt > right.loggedAt
    }
}

extension [MealComposerItem] {
    func hasSameFoods(as other: [MealComposerItem]) -> Bool {
        func foods(_ items: [MealComposerItem]) -> Set<String> { Set(items.map { $0.foodID?.uuidString ?? $0.name }) }
        return foods(self) == foods(other)
    }

    /// The foods in the person's language, or under the name the person gave them.
    func foodNames(in foods: [Food], language: AppLanguage) -> [String] {
        let ids = Set(compactMap(\.foodID))
        let known = Dictionary(
            foods.compactMap { food in UUID(uuidString: food.id).flatMap { ids.contains($0) ? ($0, food) : nil } },
            uniquingKeysWith: { first, _ in first }
        )
        return map { item in
            guard item.personalLabel.isEmpty else { return item.personalLabel }
            return item.foodID.flatMap { known[$0]?.localizedName(language) } ?? item.name
        }
    }
}
