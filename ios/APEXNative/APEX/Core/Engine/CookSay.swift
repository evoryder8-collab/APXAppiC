import Foundation

/// A call in words. The website says the same in cookSay.ts.
extension CookSign.Call {
    init(_ open: CookRun.OpenCall, _ page: CookPage, _ photos: [CookPhotos.OfCard], _ pot: MealPlan.Dish, _ book: Cookbook, _ words: Cookbook.Words) {
        let what = open.what.what, isNext = what == .next, about = isNext ? open.what.card ?? open.card : open.card
        func heaviest(_ foods: [String]) -> String? {
            let grams = foods.map { food in pot.foods.first { $0.food == food }?.grams ?? 0 }
            return grams.max().flatMap { most in grams.firstIndex(of: most) }.map { foods[$0] }
        }
        // Chicken that only simmers on is not named on the card, and still it is the one to cut open. And the fish flakes, not the potato below it.
        let asked = what == .check ? "meat" : (what == .off || what == .out) && page.cards[open.card].start?.look == "flakes" ? "fish" : nil
        let named = asked.map { tag in pot.foods.map(\.food).filter { book.foods[$0]?.state == "raw" && book.foods[$0]?.tags.contains(tag) == true } } ?? []
        let parts = page.cards[about].parts, food = heaviest(named) ?? heaviest(parts.flatMap(\.foods).map(\.food)), cook = words.cook
        let done = what == .turn || isNext || !photos.indices.contains(open.card) ? nil : photos[open.card].done
        card = open.card
        call = open.call
        from = Date(timeIntervalSince1970: Double(open.from) / 1000)
        at = Date(timeIntervalSince1970: Double(open.at) / 1000)
        rank = open.rank
        // A food the person added has only an id here.
        self.food = food.flatMap { words.foods[$0] }.map(Self.shortName) ?? ""
        title = cook["call_\(what)"] ?? ""
        look = isNext ? words.actions[parts[0].action] ?? "" : cook[what == .turn ? "turn_look" : "look_\(page.cards[open.card].start?.look ?? "")"] ?? ""
        late = cook["late_\(what)"] ?? ""
        yes = cook["yes_\(what)"] ?? ""
        no = isNext ? nil : cook["no_\(what)"]
        photo = done ?? (photos.indices.contains(about) ? photos[about].card.first : nil)
        more = page.cards[open.card].start?.more ?? 2
    }

    /// "Rice, dry" is no longer dry in the pot.
    static func shortName(_ name: String) -> String {
        String(name.prefix { !",(（、".contains($0) }).trimmingCharacters(in: .whitespaces)
    }
}
