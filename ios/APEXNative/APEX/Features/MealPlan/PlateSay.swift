import Foundation

/// For whom the plate is weighed.
enum PlateEats: CaseIterable, Sendable { case myself, guest, both }

/// Turns what the engine worked out into the sentences a person reads. The website says the same in src/components/plan/say.ts.
@MainActor
struct PlateSay {
    let words: Cookbook.Words
    var language = LanguageState.shared

    static let more = ["%d more this simple", "%d more this quick", "%d more like this", "%d more to enjoy cooking"]

    // MARK: - Names

    func dish(_ dish: Cookbook.Dish, recipes: [MealPlan.Recipe] = []) -> String {
        words.dish(dish.id) ?? recipes.first { dish.id.hasSuffix($0.id) }?.name ?? dish.own ?? dish.id
    }

    /// How the kitchen itself calls it, when that says something new.
    func native(_ dish: Cookbook.Dish) -> String? {
        guard let name = dish.latin ?? dish.own, let shown = words.dishes[dish.id],
              name.compare(shown, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame else { return nil }
        return name.prefix(1).uppercased(with: language.language.locale) + name.dropFirst()
    }

    /// Who should be careful with what is on the plate now, after every swap. Nothing asks for that beforehand, so the plate says it.
    func cautions(_ serving: PlateServing) -> [String] {
        serving.book.cautions(of: serving.foods.map(\.food)).compactMap { words.cautions?[$0] }
    }

    /// Only German writes the names of things with a capital inside a sentence.
    func inside(_ name: String) -> String {
        if language.language == .german || language.language == .swissGerman { return name }
        if language.language == .english, let first = name.split(separator: " ").first, Self.properNames.contains(String(first)) { return name }
        return name.prefix(1).lowercased(with: language.language.locale) + name.dropFirst()
    }

    // shortcut: the same names as the private list in Guide.swift, use that one as soon as it is open to other files.
    private static let properNames: Set<String> = [
        "Asian", "Brazil", "Brussels", "Chinese", "Danish", "Finnish", "Greek", "Italian", "Japanese", "Korean", "Monterey", "North", "Oaxaca",
        "Savoy", "Spanish", "Swedish", "Swiss", "Thai", "Vietnamese", "Worcestershire",
    ]

    /// "Change chicken, rice or salad"
    func change(_ plate: SimplePlate.Choice) -> String {
        let parts = [plate.protein, plate.side, plate.green].compactMap { words.simple?.parts["\($0):\(plate.stop)"] ?? words.simple?.parts[$0] }
        // German begins with the food, every other sentence with "Change".
        let isFirst = [.german, .swissGerman, .japanese].contains(language.language)
        return language.format("Change %@", parts.map { isFirst ? $0 : inside($0) }.formatted(.list(type: .or).locale(language.language.locale)))
    }

    func list(_ names: [String]) -> String { names.formatted(.list(type: .and).locale(language.language.locale)) }

    /// Breaks a line only between the facts, never inside of one.
    private func listed(_ parts: [String?], breaking: Bool = false) -> String {
        parts.compactMap { breaking ? $0 : $0?.unbroken }.joined(separator: language.language == .japanese ? "、" : ", ")
    }

    // MARK: - Amounts

    /// Half a gram counts for salt and spices. The engine weighs a pinch below that in tenths, so nothing on a plate has 0 g.
    func grams(_ grams: Double) -> String {
        let parts: Double = grams < 0.5 ? 10 : grams < 9.75 ? 2 : 1, shown = (grams * parts).rounded() / parts
        return shown == shown.rounded() ? language.format("%d g", Int(shown)).unbroken : language.format("%@ g", language.decimal(String(shown))).unbroken
    }

    /// A drink from a scan is logged in millilitres.
    func amount(_ item: MealComposerItem) -> String {
        item.unit == "ml" ? language.format("%d ml", max(1, Int(item.equivalentAmount.rounded()))).unbroken : grams(item.equivalentAmount)
    }

    /// Minutes as people say them: a pot of four hours is not 251 minutes.
    func time(_ minutes: Int) -> String {
        if minutes < 60 { return language.format("%d min", minutes) }
        if minutes >= 20 * 60 { return language.count(max(1, Int((Double(minutes) / 1440).rounded())), one: "1 day", many: "%d days") }
        let step = minutes < 180 ? 5 : 30, whole = (minutes + step - 1) / step * step
        return whole % 60 == 0 ? language.format("%d h", whole / 60) : language.format("%d h %d min", whole / 60, whole % 60)
    }

    private func ready(_ minutes: Int) -> String {
        minutes < 20 * 60 ? language.format("ready in %@", time(minutes))
            : language.count(max(1, Int((Double(minutes) / 1440).rounded())), one: "ready in a day", many: "ready in %d days")
    }

    /// "8 min of work, ready in 35 min, 42 g protein, 585 kcal"
    func facts(_ dish: Cookbook.Dish, _ totals: PlanPlate.Totals?) -> String { listed(effort(dish) + worth(totals)) }

    /// The same where it does not fit in one line: what it asks for, and what it brings.
    func factLines(_ dish: Cookbook.Dish, _ totals: PlanPlate.Totals?) -> [String] {
        [listed(effort(dish)), listed(worth(totals))].filter { !$0.isEmpty }
    }

    private func effort(_ dish: Cookbook.Dish) -> [String?] {
        // A recipe of the person's own does not say how long it takes.
        guard dish.work > 0 else { return [] }
        return [
            dish.serves > 1 ? language.format("%@ for %d portions", time(dish.work), dish.serves) : language.format("%@ of work", time(dish.work)),
            dish.wait > dish.work + 10 ? ready(dish.wait) : nil,
        ]
    }

    private func worth(_ totals: PlanPlate.Totals?) -> [String?] {
        guard let totals else { return [] }
        return [language.format("%d g protein", Int(totals.protein.rounded())), language.format("%d kcal", Int(totals.kcal.rounded()))]
    }

    /// A sentence for every unit, because each language puts number and unit in its own order: Japanese says its spoons first and
    /// counts no pinch.
    private static let units: [String: (one: String, many: String)] = [
        "egg": ("%@ egg", "%@ eggs"), "slice": ("%@ slice", "%@ slices"), "tin": ("%@ tin", "%@ tins"), "ball": ("%@ ball", "%@ balls"),
        "tablespoon": ("%@ tablespoon", "%@ tablespoons"), "teaspoon": ("%@ teaspoon", "%@ teaspoons"), "pinch": ("a pinch", "%@ pinches"),
        "sheet": ("%@ sheet", "%@ sheets"), "tortilla": ("%@ tortilla", "%@ tortillas"), "pouch": ("%@ pouch", "%@ pouches"),
        "clove": ("%@ clove", "%@ cloves"),
    ]

    /// What Japanese counts as long things. Everywhere else both sentences are the same.
    static let long: Set<String> = [
        "asparagus", "banana", "carrot", "carrot_c", "celery", "chicken_fillet_raw", "chikuwa", "chile", "courgette", "courgette_raw", "cucumber",
        "eggplant_raw", "fish_finger", "gherkin", "kani", "king_oyster", "leek", "lemongrass", "merguez_raw", "okra_raw", "palm_heart", "parsnip",
        "parsnip_raw", "plantain_green_raw", "plantain_ripe_raw", "poblano", "prawn_big_raw", "sausage_italian_raw", "sausage_light",
        "sausage_light_raw", "spring_onion", "sweet_potato", "sweet_potato_raw", "wienerli",
    ]

    /// "2 eggs", "½ tin", "about 3". Nil for a food that a kitchen can only weigh.
    func measure(_ key: String, _ food: Cookbook.Ingredient, _ grams: Double) -> String? {
        PlanPlate.measure(food, grams).map { count, unit in
            let whole = Int(count), part = [0.25: "¼", 0.5: "½", 0.75: "¾"][count - Double(whole)] ?? "", number = (whole == 0 ? "" : String(whole)) + part
            guard let unit = Self.units[unit] else { return language.format(Self.long.contains(key) ? "about %1$@" : "about %@", number) }
            return language.format(count > 1 ? unit.many : unit.one, number)
        }
    }

    /// "2 eggs, 156 kcal": what a kitchen has instead of a scale, and how the food is weighed.
    func about(_ key: String, _ food: Cookbook.Ingredient, _ grams: Double) -> String {
        listed([
            measure(key, food, grams), food.cooked.map { language.format("%d g cooked", Int((grams * $0 / 5).rounded() * 5)) },
            food.state == "raw" && food.kind != .veg ? language.text("weighed raw") : nil,
            language.format("%d kcal", Int((food.kcal * grams / 100).rounded())),
        ])
    }

    /// "Olive oil 5 g, salt 1.5 g"
    func tastes(_ foods: [(name: String, grams: Double)]) -> String { listed(foods.map { $0.name + " " + grams($0.grams) }, breaking: true) }

    /// "100 g have 4 g protein, 63 kcal"
    func label(kcal: Double, protein: Double) -> String {
        language.format("100 g have %@", listed([language.format("%d g protein", Int(protein.rounded())), language.format("%d kcal", Int(kcal.rounded()))]))
    }

    /// "2,150 kcal, 150 g protein, 240 g carbs, 70 g fat"
    func numbers(_ goal: MealPlan.DayGoal) -> String {
        listed([
            language.format("%d kcal", Int(goal.kcal.rounded())), language.format("%d g protein", Int(goal.protein.rounded())),
            language.format("%d g carbs", Int(goal.carbs.rounded())), language.format("%d g fat", Int(goal.fat.rounded())),
        ])
    }

    // MARK: - Sentences

    /// How the plate stands towards the goal. `isFitted` is right after "Fit the rest".
    func verdict(_ plate: PlateServing, _ eats: PlateEats, isFitted: Bool) -> String {
        let (goal, sum) = (plate.goal, plate.totals), isRight = plate.hit == .onGoal
        func each(_ mine: String, _ theirs: String, _ both: String) -> String { language.text(eats == .myself ? mine : eats == .guest ? theirs : both) }
        if isFitted { return language.text(isRight ? "Back on the goal. What you set stayed." : "As close as it gets with what you set.") }
        if !plate.hand.isEmpty {
            if isRight { return each("Still on your goal.", "Still on their goal.", "Still on both goals.") }
            return language.text(sum.protein < goal.protein * 0.9 ? "Now it is short on protein."
                : sum.kcal > goal.kcal ? "Now it is more than this meal needs." : "Now it is less than this meal needs.")
        }
        if plate.way == .original { return language.text("The recipe as it is, in the right size.") + " " + (apart(plate) ?? each("It fits your goal too.", "It fits their goal too.", "It fits both goals too.")) }
        switch plate.hit {
        case .onGoal: return each("Right on your goal.", "Right on their goal.", "Right on both goals.")
        case .close: return language.text("As close as this dish gets.")
        case .cannot: return language.text("This dish cannot quite match the goal. Balance it later today, or take another one.")
        }
    }

    /// The first thing in which the plain recipe misses the goal by more than a tenth.
    private func apart(_ plate: PlateServing) -> String? {
        guard plate.hit != .onGoal else { return nil }
        let (goal, sum) = (plate.goal, plate.totals)
        let ways: [(away: Double, goal: Double, line: String)] = [
            (goal.protein - sum.protein, goal.protein, "%d g less protein than the goal."), (sum.fat - goal.fat, goal.fat, "%d g more fat than the goal."),
            (sum.carbs - goal.carbs, goal.carbs, "%d g more carbs than the goal."), (goal.carbs - sum.carbs, goal.carbs, "%d g less carbs than the goal."),
            (goal.fat - sum.fat, goal.fat, "%d g less fat than the goal."),
        ]
        return ways.first { $0.away > $0.goal * 0.1 }.map { language.format($0.line, Int($0.away.rounded())) }
    }

    /// What the food next to the dish is there for.
    func brings(_ food: Cookbook.Ingredient) -> String {
        language.text(food.protein * 4 > food.kcal * 0.25 ? "Brings the protein that is still missing."
            : food.fat * 9 > food.kcal * 0.6 ? "Brings the healthy fat that is still missing." : "Brings the carbs that are still missing.")
    }

    /// "Couscous: cover with boiling water, lid on, 5 min".
    func step(_ step: Cookbook.Step, _ name: (String) -> String) -> String {
        let here = step.foods.map(name), does = words.actions[step.action] ?? step.action
        let isWater = step.action == "add_water"
        // In German these begin with a noun, which keeps its capital.
        let isNoun = [.german, .swissGerman].contains(language.language) && ["fill", "add_water", "pour_over_pot", "pour_over_cup"].contains(step.action)
        return listed([
            // A label says "Chickpeas, cooked". At the stove "chickpeas" is enough.
            here.isEmpty ? does : language.format("%1$@: %2$@", list(here.enumerated().map { index, label in
                let name = label.prefix { !",(、（".contains($0) }.trimmingCharacters(in: .whitespaces)
                return index == 0 ? name : inside(name)
            }), isNoun ? does : does.prefix(1).lowercased(with: language.language.locale) + does.dropFirst()),
            step.minutes.map { (isWater ? language.format("%d ml", $0) : time($0)).unbroken },
            step.degrees.map { "\($0) °C".unbroken },
        ], breaking: true)
    }

    // MARK: - Meals

    func meal(_ meal: String, for eats: PlateEats) -> String {
        let name = language.text(MealBlocks.label(for: meal))
        return switch eats {
        case .myself: name
        case .guest: language.format("%@ for someone else", name)
        case .both: language.format("%@ for both of you", name)
        }
    }

    func add(_ count: Int, to meal: String) -> String {
        language.format(["breakfast": "Add all %d foods to breakfast", "lunch": "Add all %d foods to lunch", "dinner": "Add all %d foods to dinner",
                         "snack": "Add all %d foods to your snack"][meal] ?? "Add all %d foods to your evening meal", count)
    }

    func addPart(to meal: String) -> String {
        language.text(["breakfast": "Add your part to breakfast", "lunch": "Add your part to lunch", "dinner": "Add your part to dinner",
                       "snack": "Add your part to your snack"][meal] ?? "Add your part to your evening meal")
    }
}
