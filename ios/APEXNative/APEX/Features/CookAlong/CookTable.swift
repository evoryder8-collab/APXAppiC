import Foundation

/// Everything the cooking page shows of one dinner, worked out once: its cards, their photos and their words.
@MainActor
struct CookTable {
    let dinner: CookDinner
    let dish: Cookbook.Dish
    let page: CookPage
    let photos: [CookPhotos.OfCard]
    let book: Cookbook
    let words: Cookbook.Words
    let names: MealPlanNames

    /// Nil for a dish without steps.
    init?(_ dinner: CookDinner, _ book: Cookbook, _ words: Cookbook.Words, _ session: AppSession) {
        var dinner = dinner
        let pot = dinner.meal.pot, foods = session.planFoods
        // From a search or a scan, so the cookbook does not have them. The first tap takes them to the stove.
        dinner.meal.others = dinner.meal.others ?? foods.filter { food in pot.foods.contains { $0.food == food.id.lowercased() } }
        let book = dinner.meal.knowing(book), words = dinner.meal.naming(words)
        guard let page = CookStove.page(dinner.meal, book), !page.cards.isEmpty, let recipe = book.dishes.first(where: { $0.id == pot.dish }) else { return nil }
        let dish = PlanTools.inKitchen(recipe, dinner.meal.appliances, book)
        (self.dinner, self.dish, self.page, self.book, self.words) = (dinner, dish, page, book, words)
        photos = CookPhotos.shared?.of(page, dish, book) ?? page.cards.map { _ in .init(card: [], done: nil) }
        names = MealPlanNames(session.mealPlan?.plan, words, foods: foods)
    }

    var name: String { names.dish(dish.id) }
    var light: PlateLight { PlateLight(book.kitchens.first { $0.id == dish.kitchen }) }
    /// The cards of the day before come first and have no number.
    var ahead: Int { page.cards.prefix { $0.ahead }.count }
    var needsTaps: Bool { page.cards.contains { $0.start?.calls.isEmpty == false } }
    /// What somebody has to cook through by themselves, because no step here does.
    var warnings: [String] {
        page.uncooked.isEmpty ? [] : [say("uncooked").replacingOccurrences(of: "{foods}", with: names.list(page.uncooked))]
    }

    func say(_ key: String) -> String { words.cook[key] ?? "" }
    func say(_ key: String, _ number: Int) -> String { say(key).replacingOccurrences(of: "{n}", with: String(number)) }

    /// An oven that is on already only gets hotter or cooler.
    func title(_ part: CookPage.Part) -> String {
        part.action == "oven_on" && part.minutes == nil ? say("oven_change") : words.actions[part.action] ?? part.action
    }

    /// What the person sets by hand: the degrees, and the minutes of a machine or of what stands by itself. Never those of a pan
    /// somebody stands at: there the food decides.
    func settings(_ card: CookPage.Card) -> [(symbol: String, text: String)] {
        card.parts.flatMap { part -> [(String, String)] in
            let sets = card.start.map { $0.calls.isEmpty && ["microwave", "stand", "kettle"].contains($0.place) } == true
                && !part.action.hasSuffix("_on") && !part.action.hasSuffix("_overnight")
            return [part.degrees.map { ("thermometer.medium", "\($0) °C".unbroken) },
                    sets ? part.minutes.map { ("timer", PlateSay(words: words).time($0).unbroken) } : nil].compactMap(\.self)
        }
    }

    /// What a card says before its button.
    func lines(_ start: CookPage.Start?) -> [String] {
        guard let start else { return [] }
        let isCalled = !start.calls.isEmpty
        return [start.bubbles && isCalled ? "bubbles" : nil, start.stay ? "stay" : isCalled ? "leave" : nil, isCalled ? nil : start.look.map { "look_\($0)" }]
            .compactMap { $0.map { say($0) } }
    }

    /// What comes when it is ready.
    func after(_ start: CookPage.Start?) -> String? {
        guard let start, start.drains || start.over else { return nil }
        return say(start.drains ? "drains" : start.place == "oven" ? "over_oven" : "over")
    }

    /// "It's in the pan"
    func tap(_ start: CookPage.Start) -> String { say(start.bubbles ? "tap_bubbles" : "tap_\(start.place)") }

    /// Every call that is still to come or waits for an answer, in words, the soonest first.
    func calls(_ run: CookRun) -> [(open: CookRun.OpenCall, said: CookSign.Call)] {
        run.openCalls(page).map { ($0, CookSign.Call($0, page, photos, dinner.meal.pot, book, words)) }
    }

    /// What was on last, in the words of the answer: "It's off".
    func isOver(_ start: CookPage.Start) -> String {
        start.calls.last { $0.what != .next }.map { say("yes_\($0.what)") } ?? tap(start)
    }
}
