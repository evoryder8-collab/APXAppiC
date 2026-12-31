import Foundation

/// What a plan takes out of the cupboard, and what goes into the basket. The same as src/lib/cookbook/shopping.ts.
enum PlanShopping {
    /// Meals in the order of a day, for sums that must not depend on the order of keys.
    static let meals = ["breakfast", "lunch", "snack", "dinner", "post_workout"]

    struct OpenPack: Equatable, Sendable {
        let food: String
        var grams: Double
        let day: String
    }
    /// Food by food what is left in the packs that were opened.
    typealias Stock = [String: OpenPack]

    /// Takes grams out of the open pack first and opens new ones for the rest. Returns what came out of the older pack.
    @discardableResult
    static func takeFrom(_ stock: inout Stock, _ food: String, _ grams: Double, _ day: String, _ pack: Cookbook.Ingredient.Pack) -> OpenPack? {
        let open = stock[food].flatMap { PlanNumbers.daysBetween($0.day, day) <= pack.days ? $0 : nil }
        let used = open.map { min($0.grams, grams) } ?? 0, rest = grams - used
        if rest > 0 {
            stock[food] = OpenPack(food: food, grams: (rest / pack.grams).rounded(.up) * pack.grams - rest, day: day)
        } else if let open {
            stock[food]?.grams = open.grams - used
        }
        guard let open, used > 0, open.day != day else { return nil }
        return OpenPack(food: food, grams: used, day: open.day)
    }

    /// Every food that is taken out of a cupboard, in the order it happens. A pot that is eaten twice is cooked once.
    private static func used(_ plan: MealPlan, _ from: String, before: String, today: String) -> [(day: String, food: String, grams: Double)] {
        Set(Array(plan.days.keys) + (plan.batches ?? []).map { takenOn($0, today) }).filter { $0 >= from && $0 < before }.sorted(by: PlanNumbers.inOrder).flatMap { day in
            var cooked = meals.compactMap { plan.days[day]?[$0] }.filter { $0.from == nil }
            for later in 0...2 {
                let next = plan.days[PlanNumbers.addDays(day, later)]
                cooked += meals.compactMap { next?[$0] }.filter { $0.from == day && $0.box == nil }
            }
            return (cooked.flatMap(\.foods) + potted(plan, day, today: today)).map { (day, $0.food, $0.grams) }
        }
    }

    /// The day a pot takes its foods. One that still waits after its day takes them today.
    private static func takenOn(_ batch: MealPlan.Batch, _ today: String) -> String { batch.day < today && batch.isWaiting ? today : batch.day }

    /// What the pots of a day take, box by box.
    static func potted(_ plan: MealPlan, _ day: String, today: String = "") -> [MealPlan.Portion] {
        (plan.batches ?? []).filter { takenOn($0, today) == day }.flatMap { batch in batch.boxes.flatMap { batch.portions[$0.of] ?? [] } }
    }

    /// What is left of the packs opened before this day, while it keeps. "Half a tin of chickpeas."
    static func openPacks(_ plan: MealPlan, _ day: String, _ book: Cookbook) -> [OpenPack] {
        var stock: Stock = [:]
        for each in used(plan, PlanNumbers.addDays(day, -30), before: day, today: day) {
            if let pack = book.foods[each.food]?.pack { takeFrom(&stock, each.food, each.grams, each.day, pack) }
        }
        return stock.values.filter { open in
            guard let pack = book.foods[open.food]?.pack else { return false }
            return open.grams >= pack.grams * 0.1 && PlanNumbers.daysBetween(open.day, day) <= pack.days
        }.sorted { PlanNumbers.inOrder($0.food, $1.food) }
    }

    /// Oil, spices and sauces: bought once, they last for months.
    static func lasts(_ food: Cookbook.Ingredient?) -> Bool {
        guard let food else { return false }
        return (food.kind == .taste && food.state != "raw") || (food.kind == .fat && food.fat >= 90)
    }

    /// Those of them that should still stand in the kitchen: the month before this day used some, but not a whole bottle or jar.
    static func cupboard(_ plan: MealPlan, _ day: String, _ book: Cookbook) -> Set<String> {
        var gone: [String: Double] = [:]
        for each in used(plan, PlanNumbers.addDays(day, -30), before: day, today: day) where lasts(book.foods[each.food]) { gone[each.food, default: 0] += each.grams }
        return Set(gone.filter { key, grams in
            let food = book.foods[key]
            return grams < (food?.kind == .fat ? 450 : food?.state == "dry" ? 30 : 200)
        }.keys)
    }

    /// In the order of a walk through the shop.
    enum Aisle: String, CaseIterable, Sendable {
        case produce, meatFish = "meat_fish", dairyEggs = "dairy_eggs", bread, dryTins = "dry_tins", saucesSpices = "sauces_spices"
    }

    /// `need` is what the plan uses, `buy` what goes into the basket, in `packs` when the shop sells the food in packs.
    struct Item: Equatable, Sendable {
        let food: String
        let aisle: Aisle
        let need: Double
        let buy: Double
        let packs: Double?
    }

    private static func aisle(of food: Cookbook.Ingredient?) -> Aisle {
        guard let food else { return .dryTins }
        if lasts(food) { return .saucesSpices }
        // A scanned food counts as every allergen, which says nothing about its shelf.
        if Cookbook.allergens.allSatisfy(food.tags.contains) { return food.kind == .veg ? .produce : food.kind == .protein ? .meatFish : .dryTins }
        func has(_ tags: String...) -> Bool { food.tags.contains(where: tags.contains) }
        if food.unit == "tin" || food.state == "dry" { return .dryTins }
        if food.kind == .taste { return .produce }
        if has("meat", "fish", "crustacean", "mollusc") { return .meatFish }
        // Milk or egg baked into granola, crackers or toast does not put them next to the yoghurt.
        if has("milk", "egg"), !(food.kind == .starch && food.state == "ready") { return .dairyEggs }
        if food.family == "bread" { return .bread }
        return has("veg", "fruit") || food.state == "raw" ? .produce : .dryTins
    }

    /// Every food once, summed, by aisle. What is still open at home is not bought again.
    static func shoppingList(_ plan: MealPlan, from: String, days: Int, _ book: Cookbook) -> [Item] {
        var need: [String: Double] = [:]
        for each in used(plan, from, before: PlanNumbers.addDays(from, days), today: from) {
            need[book.foods[each.food]?.buyAs ?? each.food, default: 0] += each.grams
        }
        var home = Dictionary(uniqueKeysWithValues: openPacks(plan, from, book).map { ($0.food, $0.grams) })
        for food in cupboard(plan, from, book) { home[food] = .infinity }
        let items = Aisle.allCases.map { aisle in
            need.compactMap { key, grams -> Item? in
                let food = book.foods[key], short = max(0, grams - (home[key] ?? 0))
                guard self.aisle(of: food) == aisle else { return nil }
                if let pack = food?.pack {
                    let packs = (short / pack.grams).rounded(.up)
                    return Item(food: key, aisle: aisle, need: grams, buy: packs * pack.grams, packs: packs)
                }
                let step = (food?.whole == true ? food?.unitGrams : nil) ?? (grams < 20 ? 1 : 10)
                return Item(food: key, aisle: aisle, need: grams, buy: (short / step - 1e-9).rounded(.up) * step, packs: nil)
            }.sorted { PlanNumbers.inOrder($0.food, $1.food) }
        }
        return items.flatMap(\.self)
    }
}
