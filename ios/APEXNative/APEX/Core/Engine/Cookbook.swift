import Foundation

/// The cookbook that ships with the app: foods, dishes and kitchens, the same for everyone. Source: shared/cookbook.
struct Cookbook: Sendable {
    struct Ingredient: Decodable, Sendable {
        struct Pack: Decodable, Sendable { let grams: Double; let days: Int }

        /// The shared row on the server.
        let id: UUID
        var state: String
        var kind: Kind
        // Per 100 g in the state it is weighed in.
        let kcal: Double
        let protein: Double
        let carbs: Double
        let fat: Double
        let salt: Double
        let fibre: Double
        var sugar: Double?
        var saturated: Double?
        let step: Double
        var max: Double
        var unit: String?
        var unitGrams: Double?
        /// Comes in whole pieces: an egg, a slice.
        var whole: Bool?
        /// Cooked grams from one gram.
        var cooked: Double?
        var tags: [String]
        /// One of `cautions`.
        var caution: String?
        var animal: Bool?
        /// Only stands beside a dish without animal food.
        var plain: Bool?
        /// Bread or cooked rice that lies next to the food anyway.
        var free: Bool?
        var family: String?
        /// One thing with nothing added, see "Pure" in docs/MEAL-PLAN.md.
        var pure: Bool?
        /// What the shop sells, and how many days it keeps once open.
        var pack: Pack?
        /// The food to buy for it, gram for gram: a boiled egg is bought as an egg.
        var buyAs: String?
        let source: String
        /// The raw food of the recipe it stands in for, see `standingIn(for:)`.
        var like: String?
    }

    enum Kind: String, Decodable, Sendable { case protein, starch, pulse, fat, veg, taste, other }

    struct Dish: Decodable, Identifiable, Sendable {
        let id: String
        let kitchen: String
        let stop: Int
        let score: Int
        /// Minutes with hands on, and until it is ready.
        var work: Int
        var wait: Int
        let serves: Int
        let meal: String
        /// One portion.
        var foods: [MealPlan.Portion]
        var contains: [String]
        var diet: String?
        var rennet: Bool?
        var alcohol: Bool?
        /// What it feels like: soup, fresh, grill, hearty; for breakfast and snacks sweet or savoury.
        var mood: String?
        var needs: [String]?
        /// Meant to be eaten raw: ceviche, sashimi, tartare.
        var raw: Bool?
        /// Something soaks or rests overnight, so it starts the evening before.
        var ahead: Bool?
        var photo: String?
        var own: String?
        var latin: String?
        var place: String?
        var source: String?
        var note: String?
        /// What `dishFor` and the person changed: old food to new food, and what was taken off.
        var instead: [String: String]?
        var off: [String]?
        /// A person's own recipe with a line nobody found a food for, so it may hold anything.
        var unknown: Bool?
        /// Fits into one basket of an air fryer, without liquid and in pieces. Every dish with this mark was looked at.
        var airFryer: Bool?
        /// How the microwave steps of this one dish go on the stove, before what actions.json says.
        var stove: [StoveWay]?
        /// What `inKitchen` found out: the tools that are missing, who stands in for whom, and the steps for the tools at home.
        var missing: [String]?
        var madeWith: [String: String]?
        var steps: [Step]?
    }

    /// `[action, foods, minutes?, degrees?]` in the file. The words of an action stand in names/<lang>.json.
    struct Step: Decodable, Sendable {
        let action: String
        let foods: [String]
        var minutes: Int?
        var degrees: Int?
    }

    /// What foods become on the stove: minutes of the whole piece, then of the cut one. The first way that knows a food of the
    /// step takes all of them, or with `apart` only those it knows. "" is for a food nobody named.
    struct StoveWay: Decodable, Sendable {
        let action: String
        let minutes: [String: [Int]]
        let apart: Bool

        init(from decoder: Decoder) throws {
            var parts = try decoder.unkeyedContainer()
            action = try parts.decode(String.self)
            minutes = try parts.decode([String: [Int]].self)
            apart = parts.isAtEnd ? false : try parts.decode(String.self) == "apart"
        }
    }

    /// Another tool for the work of a missing one.
    struct StandIn: Decodable, Sendable {
        let tool: String
        var action: String?
        var ways: [StoveWay]?
        // On the minutes of the step, and its degrees.
        var times: Double?
        var more: Int?
        var warmer: Int?
        var degrees: Int?
        // Minutes beside the step: at the pot, and until the water boils.
        var work: Int?
        var wait: Int?
    }

    struct Action: Decodable, Sendable {
        var needs: String?
        var cooks: Bool?
        /// Which tool does it when that one is missing, the best first.
        var instead: [StandIn]?
    }

    /// How food keeps in a box. `foods` holds only what differs from the rule every food has, `dishes` only those somebody has read
    /// and would cook a big pot of. `fresh` never goes into the box, and `why` is a key of the sources in keeping.json.
    struct Keeping: Decodable, Sendable {
        struct Food: Decodable, Sendable { var days: Int?; var freezes: Bool?; var fresh: Bool?; var why: String? }
        struct Rule: Decodable, Sendable { var days: Int?; var freezes: Bool?; var fresh: [String]?; var why: String? }

        let foods: [String: Food]
        let dishes: [String: Rule]
    }

    /// The parts and seasonings of the simple plate (shared/cookbook/simple.json, which says what each word means).
    struct Simple: Decodable, Sendable {
        struct Part: Decodable, Sendable {
            struct Box: Decodable, Sendable { var freezes: Bool?; var why: String? }

            let foods: [MealPlan.Portion]
            let steps: [Step]
            let work: Int
            let wait: Int
            let head: Int
            var look: String?
            var raw: Bool?
            var box: Box?
        }

        struct Style: Decodable, Sendable {
            let foods: [MealPlan.Portion]
            let salt: Double
            var prep: [Step]?
            var rub: [String]?
            var dress: [String]?
            var quick: [MealPlan.Portion]?
            let marinade: [MealPlan.Portion]
        }

        struct Words: Decodable, Sendable { let name: String; let parts: [String: String]; let styles: [String: String] }

        /// Four ways of making each part, one for every stop.
        let proteins: [String: [Part]]
        let sides: [String: [Part]]
        let greens: [String: [Part]]
        let kitchens: [String: Style]
        let order: [String]
        let pure: [String: String]
        let also: [String: [String]]
        let words: [String: Words]
    }

    struct Kitchen: Decodable, Identifiable, Sendable {
        let id: String
        let region: String
        let light: [String]
        let sides: [String]
    }

    /// The words of one language.
    struct Words: Decodable, Sendable {
        var foods: [String: String]
        let dishes: [String: String]
        let how: [String: String]
        let kitchens: [String: String]
        let regions: [String: String]
        let tips: [String: [String]]
        let actions: [String: String]
        /// Of Cook along: whole sentences, so nothing has to be fitted together. {n} and {foods} are filled in.
        var cook: [String: String] = [:]
        /// Singular, then plural.
        let units: [String: [String]]
        /// What a dish says to those it could harm, such as "broad_beans".
        var cautions: [String: String]?
        let recipe: Recipe
        /// From simple.json, see SimplePlate.
        var simple: Simple.Words?

        /// The name of a dish of the book, or of a simple plate.
        func dish(_ id: String) -> String? { dishes[id] ?? SimplePlate.simpleName(id, self) }

        /// How people write a recipe in this language, for MealPlanFoodFinder. Words stand apart by a space, groups and names by a comma.
        struct Recipe: Decodable, Sendable {
            /// Words between words, which nobody needs to say: a, of, the.
            let small: String
            /// Say nothing about which food it is either: large, chopped, to taste.
            let plain: String
            /// The same, unless the food is dry, drained or cooked. A name does not need them: "Fresh coriander" is coriander.
            let fresh: String
            let water: String
            /// What follows is what the food lies in or comes with.
            let with: String
            /// What follows is another food, and the person has to choose.
            let or: String
            /// What follows does not name the food: "to" taste, "until" soft.
            let ends: String
            /// The same, and a line that begins with one and gives no amount is a heading: "For the sauce".
            let heads: String
            let and: String
            /// Headings over the method.
            let stops: String
            /// The food lay in a tin.
            let drained: String
            /// Smaller than the piece the cookbook weighs: cherry tomatoes.
            let tiny: String
            /// What a shop sells, a handful, and a glass or a bowl, which nobody can weigh.
            let pack: String
            let handful: String
            let cup: String
            /// What a word stands for when the cookbook has no food of that name, and what that holds: "cheese milk, nut nuts".
            let kinds: String
            /// Patterns that only sound like a food: "cream the butter", or a "nuez de mantequilla", which is a knob.
            var fakes: String?
            /// The last word of a name says what the food is: peanut butter. Elsewhere it is the first one.
            var headLast: Bool?
            /// Endings that one word takes in one and many, "-" for none: "- s es, y ies".
            let endings: String
            /// Writes words together, so the end of one names the food too: Käse, Hüttenkäse.
            var compounds: Bool?
            /// Another spelling or word, then the one the names use: "yogurt yoghurt".
            let same: String
            /// What else a food of the cookbook is called.
            let also: [String: String]
        }

        /// These words, and those of another language where one is missing.
        fileprivate func filled(from other: Words) -> Words {
            func all<Value>(_ part: KeyPath<Words, [String: Value]>) -> [String: Value] {
                other[keyPath: part].merging(self[keyPath: part]) { $1 }
            }
            return Words(foods: all(\.foods), dishes: all(\.dishes), how: all(\.how), kitchens: all(\.kitchens), regions: all(\.regions),
                         tips: all(\.tips), actions: all(\.actions), cook: all(\.cook), units: all(\.units),
                         cautions: (other.cautions ?? [:]).merging(cautions ?? [:]) { $1 }, recipe: recipe)
        }
    }

    var foods: [String: Ingredient]
    var dishes: [Dish]
    let kitchens: [Kitchen]
    /// By dish id, in cooking order.
    let steps: [String: [Step]]
    let actions: [String: Action]
    var keeping: Keeping?
    var simple: Simple?

    static let allergens = ["gluten", "crustacean", "egg", "fish", "peanut", "soy", "milk", "nuts", "celery", "mustard",
                            "sesame", "sulphite", "lupin", "mollusc"]
    /// What a food nobody knows may hold: everything a person can leave out or not eat.
    static let anything = allergens + ["meat", "pork"]
    /// Warnings that no answer filters out, in the order they are shown.
    static let cautions = ["broad_beans", "blood_thinners", "grapefruit", "iodine", "vitamin_a", "choking"]
    /// In the order the app asks for them.
    static let appliances = ["microwave", "hob", "oven", "air_fryer", "kettle", "blender", "grill", "rice_cooker"]
    /// What someone can feel like, for lunch and dinner and for breakfast and snacks.
    static let moods = (main: ["soup", "fresh", "grill", "hearty"], light: ["sweet", "savoury"])

    /// The warnings of what lies on the plate now, each once and always in the same order.
    func cautions(of foods: [String]) -> [String] {
        Self.cautions.filter { caution in foods.contains { self.foods[$0]?.caution == caution } }
    }

    /// Read once, on first use. That takes a moment, so a screen asks `open` first.
    static let shared = load()

    /// The cookbook and its words in one language, read away from the main actor and kept. Call it early, so that both are
    /// there when a screen needs them.
    static func open(in language: AppLanguage) async -> (book: Cookbook, words: Words)? { await Reader.shared.open(language) }

    private actor Reader {
        static let shared = Reader()
        private var kept: (language: AppLanguage, words: Words)?

        func open(_ language: AppLanguage) -> (book: Cookbook, words: Words)? {
            guard let book = Cookbook.shared else { return nil }
            if let kept, kept.language == language { return (book, kept.words) }
            guard let words = Cookbook.words(language) else { return nil }
            kept = (language, words)
            return (book, words)
        }
    }

    /// English stands in for a name a language does not have yet, and German for Swiss German.
    static func words(_ language: AppLanguage) -> Words? {
        let files = language == .swissGerman ? ["de-CH", "de", "en"] : language == .english ? ["en"] : [language.rawValue, "en"]
        var words = files.compactMap { read("names/\($0)") }.reduce(nil) { (words: Words?, next: Words) in words?.filled(from: next) ?? next }
        words?.simple = files.lazy.compactMap { shared?.simple?.words[$0] }.first
        return words
    }

    private static func load() -> Cookbook? {
        guard let foods: [String: Ingredient] = read("foods"), let dishes: [Dish] = read("dishes"),
              let kitchens: [Kitchen] = read("kitchens"), let steps: [String: [Step]] = read("steps"),
              let actions: [String: Action] = read("actions") else { return nil }
        return Cookbook(foods: foods, dishes: dishes, kitchens: kitchens, steps: steps, actions: actions, keeping: read("keeping"), simple: read("simple"))
    }

    static func read<Value: Decodable>(_ name: String) -> Value? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "cookbook"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }
}

extension Cookbook.Step {
    init(from decoder: Decoder) throws {
        var parts = try decoder.unkeyedContainer()
        action = try parts.decode(String.self)
        foods = try parts.decode([String].self)
        minutes = parts.isAtEnd ? nil : try parts.decodeIfPresent(Int.self)
        degrees = parts.isAtEnd ? nil : try parts.decode(Int.self)
    }
}
