import Foundation

/// The cookbook that ships with the app: foods, dishes and kitchens, the same for everyone. Source: shared/cookbook.
struct Cookbook: Sendable {
    struct Ingredient: Decodable, Sendable {
        struct Pack: Decodable, Sendable { let grams: Double; let days: Int }

        /// The shared row on the server.
        let id: UUID
        let state: String
        let kind: Kind
        // Per 100 g in the state it is weighed in.
        let kcal: Double
        let protein: Double
        let carbs: Double
        let fat: Double
        let salt: Double
        let fibre: Double
        let sugar: Double?
        let saturated: Double?
        let step: Double
        let max: Double
        let unit: String?
        let unitGrams: Double?
        /// Comes in whole pieces: an egg, a slice.
        let whole: Bool?
        /// Cooked grams from one gram.
        let cooked: Double?
        let tags: [String]
        let animal: Bool?
        /// Only stands beside a dish without animal food.
        let plain: Bool?
        /// Bread or cooked rice that lies next to the food anyway.
        let free: Bool?
        let family: String?
        /// One thing with nothing added, see "Pure" in docs/MEAL-PLAN.md.
        let pure: Bool?
        /// What the shop sells, and how many days it keeps once open.
        let pack: Pack?
        let source: String
    }

    enum Kind: String, Decodable, Sendable { case protein, starch, pulse, fat, veg, taste, other }

    struct Dish: Decodable, Identifiable, Sendable {
        let id: String
        let kitchen: String
        let stop: Int
        let score: Int
        /// Minutes with hands on, and until it is ready.
        let work: Int
        let wait: Int
        let serves: Int
        let meal: String
        /// One portion.
        let foods: [MealPlan.Portion]
        let contains: [String]
        let diet: String?
        let rennet: Bool?
        let broadBeans: Bool?
        let alcohol: Bool?
        /// What it feels like: soup, fresh, grill, hearty; for breakfast and snacks sweet or savoury.
        let mood: String?
        let needs: [String]?
        /// Meant to be eaten raw: ceviche, sashimi, tartare.
        let raw: Bool?
        /// Something soaks or rests overnight, so it starts the evening before.
        let ahead: Bool?
        let photo: String?
        let own: String?
        let latin: String?
        let place: String?
        let source: String?
        let note: String?
    }

    /// `[action, foods, minutes?, degrees?]` in the file. The words of an action stand in names/<lang>.json.
    struct Step: Decodable, Sendable {
        let action: String
        let foods: [String]
        let minutes: Int?
        let degrees: Int?

        init(from decoder: Decoder) throws {
            var parts = try decoder.unkeyedContainer()
            action = try parts.decode(String.self)
            foods = try parts.decode([String].self)
            minutes = parts.isAtEnd ? nil : try parts.decodeIfPresent(Int.self)
            degrees = parts.isAtEnd ? nil : try parts.decode(Int.self)
        }
    }

    struct Kitchen: Decodable, Identifiable, Sendable {
        let id: String
        let region: String
        let light: [String]
        let sides: [String]
    }

    /// The words of one language.
    struct Words: Decodable, Sendable {
        let foods: [String: String]
        let dishes: [String: String]
        let how: [String: String]
        let kitchens: [String: String]
        let regions: [String: String]
        let tips: [String: [String]]
        let actions: [String: String]
        /// Singular, then plural.
        let units: [String: [String]]
    }

    let foods: [String: Ingredient]
    let dishes: [Dish]
    let kitchens: [Kitchen]
    /// By dish id, in cooking order.
    let steps: [String: [Step]]

    /// Read once, on first use. Warm it off the main actor before a screen needs it.
    static let shared = load()

    static func words(_ language: AppLanguage) -> Words? {
        read("names/\(language.rawValue)") ?? read("names/en")
    }

    private static func load() -> Cookbook? {
        guard let foods: [String: Ingredient] = read("foods"), let dishes: [Dish] = read("dishes"),
              let kitchens: [Kitchen] = read("kitchens"), let steps: [String: [Step]] = read("steps") else { return nil }
        return Cookbook(foods: foods, dishes: dishes, kitchens: kitchens, steps: steps)
    }

    private static func read<Value: Decodable>(_ name: String) -> Value? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "cookbook"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }
}
