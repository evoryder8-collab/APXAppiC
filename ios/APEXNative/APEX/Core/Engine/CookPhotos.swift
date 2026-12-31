import Foundation

/// Which photo shows which food in which state: shared/cookbook/cook-photos.json. The same as src/lib/cookbook/cookPhotos.ts.
struct CookPhotos: Decodable, Sendable {
    /// Files without their ending, with their folder: up to three for the card, and how the food looks when the clock calls.
    struct OfCard: Equatable, Sendable {
        let card: [String]
        let done: String?
    }

    /// Actions with one photo for every food, and those with one for the largest.
    private let each: [String: String]
    private let main: [String: String]
    private let dust: Set<String>
    private let dough: Set<String>
    private let aside: Set<String>
    private let tools: [String: String]
    private let checks: [String: [String: String]]
    /// By group and food: "cut/tomato".
    private let photos: [String: String]

    static let shared: CookPhotos? = Cookbook.read("cook-photos")

    private enum Keys: CodingKey { case each, main, dust, dough, aside, tools, checks, photos }

    init(from decoder: Decoder) throws {
        let file = try decoder.container(keyedBy: Keys.self)
        each = try file.decode([String: String].self, forKey: .each)
        main = try file.decode([String: String].self, forKey: .main)
        dust = try file.decode(Set<String>.self, forKey: .dust)
        dough = try file.decode(Set<String>.self, forKey: .dough)
        aside = try file.decode(Set<String>.self, forKey: .aside)
        tools = try file.decode([String: String].self, forKey: .tools)
        checks = try file.decode([String: [String: String]].self, forKey: .checks)
        photos = try file.decode([String: [String]].self, forKey: .photos).reduce(into: [:]) { all, photo in
            for key in photo.value { all[key] = photo.key }
        }
    }

    private static let forms = [
        "cut": "cut", "slice": "slice", "chop": "chop", "shred": "shred", "grate": "grate", "shape": "shape", "mash": "mash", "hollow": "hollow",
        "halve": "halve", "crush": "chop", "knead": "shape", "roll_out": "shape", "fill": "fill"
    ]

    /// The photos of every card. A wrong food is worse than none: whoever is not sure shows the tool.
    func of(_ page: CookPage, _ dish: Cookbook.Dish, _ book: Cookbook) -> [OfCard] {
        var pan = Pan(table: self, foods: book.foods)
        for food in page.cards.flatMap(\.parts).flatMap(\.foods) { if let grams = food.grams { pan.grams[food.food] = grams } }
        let isOwn = dish.instead == nil && dish.off?.isEmpty != false && dish.foods.allSatisfy { pan.grams[$0.food] != nil }
        return page.cards.enumerated().map { at, card in
            let action = card.parts.last?.action ?? "", all = card.parts.flatMap { pan.shown($0.action, $0.foods.map(\.food)) }
            var own: [String] = []
            for photo in all where !own.contains(photo) { own.append(photo) }
            // Wraps are filled on a plate, a gratin in a dish.
            let isBaked = page.cards[at...].contains { $0.start?.place == "oven" }
            let tool = tools[!isBaked && ["fill", "layer"].contains(action) ? "top" : action] ?? "do-top"
            var done: String?
            if let start = card.start, !start.calls.isEmpty, let look = start.look, let last = card.parts.last { done = pan.done(look, last) }
            pan.pass(card)
            if isOwn, let photo = dish.photo, at == page.cards.count - 1, ["side", "top", "dress", "layer"].contains(action) {
                return OfCard(card: ["meal-photos/\(photo)"], done: done.map(Self.path))
            }
            return OfCard(card: (own.isEmpty ? [tool] : Array(own.prefix(3))).map(Self.path), done: done.map(Self.path))
        }
    }

    private static func path(_ photo: String) -> String { "\(photo.hasPrefix("tool-") ? "meal" : "cook")-photos/\(photo)" }

    /// What is known about the foods up to one card.
    private struct Pan {
        let table: CookPhotos
        let foods: [String: Cookbook.Ingredient]
        var grams: [String: Double] = [:]
        private var form: [String: String] = [:]
        private var heated: Set<String> = []

        init(table: CookPhotos, foods: [String: Cookbook.Ingredient]) { (self.table, self.foods) = (table, foods) }

        private func mass(_ food: String) -> Double { (grams[food] ?? 0) * (foods[food]?.state == "dry" ? 2.5 : 1) }
        private func largest(_ named: [String]) -> [String] {
            named.sorted { mass($0) != mass($1) ? mass($0) > mass($1) : PlanNumbers.inOrder($0, $1) }
        }
        private func isPantry(_ food: String) -> Bool {
            table.aside.contains(food) || (food != "garlic" && [.taste, .fat].contains(foods[food]?.kind))
        }
        private func isFlesh(_ food: String) -> Bool {
            foods[food]?.state == "raw" && foods[food]?.tags.contains { ["meat", "fish", "crustacean", "mollusc"].contains($0) } == true
        }

        private func photo(_ group: String, _ food: String, _ state: String? = nil) -> String? {
            table.photos["\(group)/\(food)" + (state.map { ":\($0)" } ?? "")]
        }

        func shown(_ action: String, _ named: [String]) -> [String] {
            if let alone = table.each[action] { return largest(named).compactMap { photo(alone, $0, heated.contains($0) ? "done" : nil) } }
            let solid = named.filter { !isPantry($0) }
            let first = ["fry_egg", "scramble"].contains(action) && named.contains("egg") ? "egg" : largest(solid.isEmpty ? named : solid).first
            guard let group = table.main[action], let food = first else { return [] }
            // Meat in the pot is never left out of the picture, and a pie does not look like what is in it.
            if !isFlesh(food), named.contains(where: isFlesh) { return [] }
            if group == "oven" {
                if named.contains(where: table.dough.contains) { return [] }
                if form[food] != "fill", mass(food) < 0.7 * solid.reduce(0, { $0 + mass($1) }) { return [] }
            }
            // Turned in flour, or on the heat before: such a food looks different, so nothing else will do.
            if ["whisk", "coat"].contains(group), named.contains(where: table.dust.contains) { return [photo(group, food, "flour")].compactMap(\.self) }
            if ["mash", "coat", "whisk"].contains(group), heated.contains(food) { return [photo(group, food, "done")].compactMap(\.self) }
            return [photo(group, food, form[food]) ?? photo(group, food)].compactMap(\.self)
        }

        /// How it looks when the clock calls.
        func done(_ look: String, _ part: CookPage.Part) -> String? {
            let named = part.foods.map(\.food), checks = table.checks[look] ?? [:]
            // Chicken that only simmers on in the pot is not named, and still it is the one to look at.
            for food in largest(named) + (look == "no_pink" ? largest(Array(grams.keys)) : []) {
                if let photo = checks["\(food):\(form[food] ?? "")"] ?? checks[food] { return photo }
            }
            return shown(part.action, named).first
        }

        mutating func pass(_ card: CookPage.Card) {
            for part in card.parts {
                let isHeated = card.start != nil && !part.action.hasSuffix("_on") && (card.start?.place != "stand" || part.action.hasPrefix("pour_over"))
                for (food, _) in part.foods {
                    if let into = CookPhotos.forms[part.action] { form[food] = into }
                    if isHeated { heated.insert(food) }
                }
            }
        }
    }
}
