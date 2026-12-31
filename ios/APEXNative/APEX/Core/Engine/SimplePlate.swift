import Foundation

/// The simple plate: a protein, a side and a green, and only the seasoning changes with the kitchen (docs/MEAL-PREP.md). Its id says
/// everything, so a plan keeps it like any other dish. The same as src/lib/cookbook/simple.ts.
enum SimplePlate {
    typealias Amount = MealPlan.Portion
    typealias Part = Cookbook.Simple.Part

    struct Choice: Equatable, Sendable {
        var protein: String
        var side: String
        var green: String
        /// Or `plain`: salt, pepper and lemon.
        var kitchen: String
        var stop: Int

        var id: String { ["simple", protein, side, green, kitchen, String(stop)].joined(separator: ":") }
    }

    static func choice(_ id: String) -> Choice? {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 6, let stop = Int(parts[5]) else { return nil }
        let choice = Choice(protein: parts[1], side: parts[2], green: parts[3], kitchen: parts[4], stop: stop)
        return choice.id == id ? choice : nil
    }

    private struct Made {
        let choice: Choice, parts: [Part], style: Cookbook.Simple.Style, top: [Amount], onProtein: [Amount], pure: [String: String]

        func now(_ food: String) -> String { choice.kitchen == "pure" ? pure[food] ?? food : food }
    }

    private static func made(_ id: String, _ simple: Cookbook.Simple?) -> Made? {
        guard let simple, let choice = choice(id), (0...3).contains(choice.stop), let style = simple.kitchens[choice.kitchen] else { return nil }
        let stop = choice.stop, ways = [simple.proteins[choice.protein], simple.sides[choice.side], simple.greens[choice.green]]
        let parts = ways.compactMap { $0.flatMap { $0.indices.contains(stop) ? $0[stop] : nil } }
        guard parts.count == 3 else { return nil }
        let cut = (style.prep ?? []).flatMap(\.foods), salt = style.salt, salted = [Amount("salt", salt), Amount("pepper_black", 0.5)]
        let spice = stop == 3 ? style.marinade : stop > 0 ? style.foods.filter { style.rub?.contains($0.food) == true } : []
        let top = stop > 0 ? style.foods.filter { each in !spice.contains { $0.food == each.food } } : style.quick ?? style.foods.filter { !cut.contains($0.food) }
        return Made(choice: choice, parts: parts, style: style, top: top, onProtein: stop > 0 ? salted + spice : [], pure: simple.pure)
    }

    /// The dish an id stands for. Nil for an id of a newer app, and the plan leaves such a meal as it is.
    static func simpleDish(_ id: String, _ book: Cookbook) -> Cookbook.Dish? {
        guard id.hasPrefix("simple:"), let made = made(id, book.simple) else { return nil }
        let choice = made.choice, stop = choice.stop, parts = made.parts, style = made.style
        let foods = PlanPlate.joined((parts.flatMap(\.foods) + made.top + made.onProtein).map { Amount(made.now($0.food), $0.grams) })
        let tags = Set(foods.flatMap { book.foods[$0.food]?.tags ?? [] })
        func isOn(_ food: String) -> Bool { foods.contains { $0.food == food } }

        func steps(_ all: [Cookbook.Step]) -> [Cookbook.Step] {
            all.map { step in
                .init(action: step.action, foods: step.foods.flatMap { $0 == "*" ? made.onProtein.map(\.food) : [made.now($0)] }, minutes: step.minutes, degrees: step.degrees)
            }
        }
        let seasoning = Set((made.top + made.onProtein).map(\.food)), own = steps(parts[0].steps)
        let cut = stop == 0 ? [] : (style.prep ?? []).map { Cookbook.Step(action: $0.action, foods: $0.foods.filter(seasoning.contains)) }.filter { !$0.foods.isEmpty }
        let soaked = own.firstIndex { $0.action == "marinate" }.map { $0 + 1 } ?? 0, beside = parts.dropFirst()
        let sauce = (style.dress ?? []).filter { food in made.top.contains { $0.food == food } }, isSauce = sauce.count > 1
        let on = made.top.map(\.food).filter { !isSauce || !sauce.contains($0) }
        var all = (soaked > 0 ? cut : []) + own.prefix(soaked) + steps(beside.filter { $0.wait >= 10 }.flatMap(\.steps)) + (soaked > 0 ? [] : cut)
        all += own.dropFirst(soaked) + steps(beside.filter { $0.wait < 10 }.flatMap(\.steps))
        if isSauce { all.append(.init(action: "dress", foods: sauce)) }
        if !on.isEmpty { all.append(.init(action: "top", foods: on)) }

        let cuts = cut.reduce(0) { $0 + $1.foods.count }, work = 2 + parts.reduce(0) { $0 + $1.work } + (stop > 0 ? 1 + cuts : 1)
        let wait = max(work, 4 + (parts.map(\.wait).max() ?? 0))
        let effort = Double(work) + Double(wait - work) / 5 + Double(parts.reduce(cuts) { $0 + $1.head }) // docs/MEAL-PLAN.md: what one plate asks of a cook
        // Chicken, rice and salad was photographed for every kitchen, every other mix once, without a seasoning.
        let isPhotographed = [choice.protein, choice.side, choice.green] == ["chicken", "rice", "salad"] && choice.kitchen != "plain" && style.foods.allSatisfy { isOn($0.food) }
        let photo = isPhotographed ? "simple-\(choice.kitchen)" : parts.allSatisfy { $0.shown == true } ? ["simple", choice.protein, choice.side, choice.green].joined(separator: "-") : nil
        let isAnimal = !tags.isDisjoint(with: ["milk", "egg", "honey"]) || foods.contains { book.foods[$0.food]?.animal == true }
        return Cookbook.Dish(
            id: id, kitchen: choice.kitchen == "plain" ? "mixed" : choice.kitchen, stop: stop, score: Int((100 * pow(2, -effort / 40)).rounded()),
            work: work, wait: wait, serves: stop > 0 ? 2 : 1, meal: "dinner", foods: foods, contains: Cookbook.allergens.filter(tags.contains),
            diet: tags.isDisjoint(with: ["meat", "beef", "pork", "fish", "crustacean", "mollusc"]) ? (isAnimal ? "vegetarian" : "vegan") : nil,
            alcohol: tags.contains("alcohol") ? true : nil, needs: Set(all.compactMap { book.actions[$0.action]?.needs }).sorted(), photo: photo,
            airFryer: all.count { $0.action == "roast" } == 1 ? true : nil, steps: all // one tray for two fits into one basket
        )
    }

    /// How a simple plate keeps in a box: the salad and what goes on top wait for the day it is eaten. Nil for any other dish and for
    /// the first stop, where nothing is cooked.
    static func simpleKeeps(_ id: String, _ book: Cookbook) -> Cookbook.Keeping.Rule? {
        guard let made = made(id, book.simple), made.choice.stop > 0 else { return nil }
        let inside = Set((made.parts.filter { $0.raw != true }.flatMap(\.foods) + made.onProtein).map { made.now($0.food) })
        let later = PlanPlate.joined(made.parts.filter { $0.raw == true }.flatMap(\.foods) + made.top).map { made.now($0.food) }
        let box = made.parts.compactMap(\.box).last
        return .init(freezes: box?.freezes, fresh: later.filter { !inside.contains($0) }, why: box?.why)
    }

    /// "Chicken, rice and salad, seasoned the Thai way." Nil for any other dish: its name stands in names/<lang>.json.
    static func simpleName(_ id: String, _ words: Cookbook.Words) -> String? {
        choice(id).flatMap { choice in words.simple?.styles[choice.kitchen].flatMap { filled(words.simple?.name.replacing("{style}", with: $0), choice, words) } }
    }

    /// The same in two halves, where each has a line of its own: "Chicken, rice and salad" and "Seasoned the Thai way".
    static func simpleTitle(_ id: String, _ words: Cookbook.Words) -> (name: String, style: String)? {
        guard let choice = choice(id), let style = words.simple?.styles[choice.kitchen], let line = words.simple?.name.components(separatedBy: "{style}").first,
              let name = filled(String(line.reversed().drop { " ,（".contains($0) }.reversed()), choice, words) else { return nil }
        return (name, style.prefix(1).uppercased() + style.dropFirst())
    }

    private static func filled(_ line: String?, _ choice: Choice, _ words: Cookbook.Words) -> String? {
        guard var name = line, let simple = words.simple else { return nil }
        for (key, part) in ["protein": choice.protein, "side": choice.side, "green": choice.green] {
            guard let word = simple.parts["\(part):\(choice.stop)"] ?? simple.parts[part] else { return nil }
            name = name.replacing("{\(key)}", with: word)
        }
        return name
    }

    /// How many of these meals had each part on the plate. The first food of a part is the one it is known by.
    static func oftenEaten(_ eaten: [PlanFacts.Eaten], _ parts: [String: [Part]], _ simple: Cookbook.Simple) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: parts.map { part, ways in
            let known = Set(ways.compactMap { $0.foods.first?.food } + (simple.also[part] ?? []))
            return (part, eaten.count { $0.foods.contains { known.contains($0.food) } })
        })
    }
}
