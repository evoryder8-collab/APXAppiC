import Foundation

/// Names, days and amounts of a plan in the language of the app.
@MainActor
struct MealPlanNames {
    let plan: MealPlan?
    let words: Cookbook.Words
    var foods: [Food] = []

    init(_ plan: MealPlan?, _ words: Cookbook.Words, foods: [Food] = []) { (self.plan, self.words, self.foods) = (plan, words, foods) }

    private var language: LanguageState { .shared }

    func dish(_ id: String) -> String {
        words.dishes[id] ?? plan?.recipes.first { "own:\($0.id)".lowercased() == id.lowercased() }?.name
            ?? language.text(id.hasPrefix("own:") ? "Your recipe" : "A dish from a newer app")
    }

    func food(_ key: String) -> String {
        words.foods[key] ?? foods.first { $0.id.lowercased() == key.lowercased() }?.name ?? language.text("A food you added")
    }

    /// The foods of a meal the person always has.
    func usual(_ meal: UsualMeal.Suggestion) -> String {
        meal.items.foodNames(in: foods, language: language.language).formatted(.list(type: .and).locale(language.language.locale))
    }

    /// "Chickpeas, tofu", the way a list reads in this language.
    func list(_ keys: [String]) -> String {
        keys.map(food).formatted(.list(type: .and).locale(language.language.locale))
    }

    var recipes: String { (plan?.recipes ?? []).map(\.name).formatted(.list(type: .and).locale(language.language.locale)) }

    static func weekday(_ day: String) -> String {
        guard let date = APEXDateMath.date(from: day) else { return day }
        return date.formatted(Date.FormatStyle(locale: LanguageState.shared.language.locale, calendar: APEXDateMath.calendar, timeZone: .gmt).weekday(.wide))
    }

    /// "Today", "Tomorrow", or the weekday as it stands at the start of a line.
    static func day(_ day: String, today: String) -> String {
        let language = LanguageState.shared
        if day == today { return language.text("Today") }
        if day == PlanNumbers.addDays(today, 1) { return language.text("Tomorrow") }
        let name = weekday(day)
        return String(name.prefix(1)).uppercased(with: language.language.locale) + name.dropFirst()
    }

    /// "Thu", for a row of days.
    static func short(_ day: String, today: String) -> String {
        guard day != today, let date = APEXDateMath.date(from: day) else { return LanguageState.shared.text("Today") }
        return date.formatted(Date.FormatStyle(locale: LanguageState.shared.language.locale, calendar: APEXDateMath.calendar, timeZone: .gmt).weekday(.abbreviated))
    }

    /// "2,150" as the person's language writes it.
    static func number(_ value: Double) -> String { Int(value.rounded()).formatted(.number.locale(LanguageState.shared.language.locale)) }

    /// "½ tin" or "2 eggs", and grams where a kitchen has to weigh.
    func amount(_ food: String, _ grams: Double, _ book: Cookbook) -> String {
        let say = PlateSay(words: words)
        return book.foods[food].flatMap { say.measure(food, $0, grams)?.unbroken } ?? say.grams(grams)
    }

    /// "Chickpeas, ½ tin"
    func pack(_ open: PlanShopping.OpenPack, _ book: Cookbook) -> String { "\(food(open.food)), \(amount(open.food, open.grams, book))" }

    /// What tomorrow's dish needs this evening.
    func tonight(_ ahead: MealPlanFlow.Ahead) -> String {
        switch ahead.what {
        case .soak: language.format("For tomorrow, put this into water tonight: %@.", list(ahead.foods))
        case .marinate: language.format("For tomorrow, marinate this tonight: %@.", list(ahead.foods))
        case .start: language.format("Start this tonight, it needs the night: %@.", dish(ahead.dish))
        }
    }

    /// What goes into the basket: "2 tins", "2 × 450 g", "600 g".
    func basket(_ item: PlanShopping.Item, _ book: Cookbook) -> String {
        let food = book.foods[item.food]
        guard let packs = item.packs, let pack = food?.pack, food?.unitGrams != pack.grams else {
            // The kitchen uses three quarters of a pepper, the shop sells a whole one.
            guard let unit = food?.unit, ["piece", "clove"].contains(unit), let piece = food?.unitGrams else { return amount(item.food, item.buy, book) }
            return amount(item.food, (item.buy / piece - 1e-9).rounded(.up) * piece, book)
        }
        let one = PlateSay(words: words).grams(pack.grams)
        return packs > 1 ? "\(Int(packs)) × \(one)".unbroken : one
    }
}
