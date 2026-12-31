import Foundation

/// How the actions of the recipes behave in the kitchen: shared/cookbook/cooking.json.
struct Cooking: Decodable, Sendable {
    enum Kind: String, Decodable, Sendable { case board, bowl, stand, pan, pot, oven, plate, alone = "self" }

    struct Action: Decodable, Sendable {
        let kind: Kind
        /// Tenths of a minute with the hands on it.
        let hands: Int
        var place: String?
        /// From 1 to 9.
        var heat: Int?
        var minutes: Int?
        /// What the food looks like afterwards, and how it looks when it is done.
        var form: String?
        var look: String?
        /// Takes the food out of its pan or pot.
        var empties: Bool?
        /// Liquid stands in the pot from now on, so nothing can be fried in it.
        var wet: Bool?
        /// Always a pan or pot of its own, or always into the one that is on.
        var own: Bool?
        var joins: Bool?
        /// Without a liquid of its own the water is poured away, so nothing else is in that pot.
        var drained: Bool?
        /// Goes into water that boils already.
        var boils: Bool?
        /// Has a lid on and wants to be left alone.
        var covered: Bool?
        /// A whole piece is turned once.
        var turns: Bool?

        var isHot: Bool { ![.board, .bowl, .stand, .plate].contains(kind) }
    }

    let actions: [String: Action]
    let liquid: Set<String>
    let wilts: Set<String>
    let noodles: Set<String>
    let shells: Set<String>

    static let shared: Cooking? = Cookbook.read("cooking")

    /// An action nobody described is done with the hands, away from the heat.
    func how(_ action: String) -> Action { actions[action] ?? Action(kind: .bowl, hands: 5) }
}

/// What must be done before what. A recipe says it only by its order and by the foods it names, so this follows every food through
/// the recipe: which foods lie together by now, and in which pan or pot. Two steps are free of each other only when that proves it.
/// Where it does not, the later step waits for the earlier one, as in the recipe. The same as src/lib/cookbook/cookSteps.ts.
struct CookSteps {
    struct Step: Sendable {
        let action: String
        var foods: [String]
        var minutes: Int?
        var degrees: Int?
        var water: Int?
        /// Everything that lies together with it now, itself included.
        var holds: [String] = []
        /// Steps that must be over first.
        var after: [Int] = []
        /// The step before in the same pan or pot. It goes on without a break.
        var goesOn: Int?
        /// The water is poured away in the end.
        var drains = false
        /// Nothing in the recipe says whether this is the same pan or pot, so its order stands.
        var unsure = false
        /// Touches raw meat, fish or seafood on the board or with the hands.
        var raw = false
        /// Neither it nor anything before it needs heat.
        var cold = false
    }

    /// `drains`: its water is poured away, so the food moves on to another one.
    private final class Pot {
        var wet = false, last = 0, open = true, drains: Bool
        let own: Bool, covered: Bool

        init(own: Bool, drains: Bool, covered: Bool) { (self.own, self.drains, self.covered) = (own, drains, covered) }
    }

    private final class Lot {
        var foods: Set<String>, last: Int
        let pot: Pot?

        init(_ foods: Set<String>, last: Int, pot: Pot? = nil) { (self.foods, self.last, self.pot) = (foods, last, pot) }
    }

    private let recipe: [Cookbook.Step]
    private let foods: [String: Cookbook.Ingredient]
    private let cooking: Cooking
    private var steps: [Step] = []
    private var handled: [String: Int] = [:]
    private var named: [String: Int] = [:]
    private var lots: [Lot] = []
    private var pots: [Pot] = []
    private var heated: Set<String> = []
    private var topped: Int?

    static func of(_ recipe: [Cookbook.Step], _ book: Cookbook, _ cooking: Cooking) -> [Step] {
        var all = CookSteps(recipe: recipe, foods: book.foods, cooking: cooking)
        for at in recipe.indices { all.take(at) }
        return all.steps
    }

    static func isRaw(_ food: String, _ foods: [String: Cookbook.Ingredient]) -> Bool {
        guard let food = foods[food], food.state == "raw", !food.tags.contains("egg") else { return false }
        return food.tags.contains { ["meat", "fish", "crustacean", "mollusc"].contains($0) }
    }

    /// The key of the food, or of the raw one it stands in for.
    static func like(_ food: String, _ foods: [String: Cookbook.Ingredient]) -> String { foods[food]?.like ?? food }

    private init(recipe: [Cookbook.Step], foods: [String: Cookbook.Ingredient], cooking: Cooking) {
        (self.recipe, self.foods, self.cooking) = (recipe, foods, cooking)
    }

    private func isLight(_ food: String) -> Bool { [.taste, .fat].contains(foods[food]?.kind) }
    private func isRaw(_ food: String) -> Bool { Self.isRaw(food, foods) }
    private func lot(of food: String) -> Lot? { lots.first { $0.foods.contains(food) } }

    /// The lots a step means. Salt or oil means one only where nothing else is named, or where the lot is nothing but such things.
    private func meant(_ foods: [String]) -> [Lot] {
        let alone = foods.allSatisfy(isLight)
        var found: [Lot] = []
        for food in foods {
            guard let lot = lot(of: food), !found.contains(where: { $0 === lot }) else { continue }
            if alone || !isLight(food) || lot.foods.allSatisfy(isLight) { found.append(lot) }
        }
        return found
    }

    private func everything(without later: Set<String>) -> [Lot] {
        lots + handled.filter { lot(of: $0.key) == nil && !later.contains($0.key) }.map { Lot([$0.key], last: $0.value) }
    }

    private mutating func join(_ found: [Lot], _ foods: [String], _ pot: Pot?) -> Lot {
        let lot = Lot(found.reduce(into: Set(foods)) { $0.formUnion($1.foods) }, last: steps.count, pot: pot)
        lots.removeAll { each in found.contains { $0 === each } }
        lots.append(lot)
        return lot
    }

    private mutating func add(_ step: Step, after: [Int], holds: Set<String>) {
        let how = cooking.how(step.action)
        var step = step
        step.after = Set(after + step.foods.compactMap { named[$0] }).sorted()
        step.holds = holds.sorted(by: PlanNumbers.inOrder)
        let touches = [.board, .bowl, .plate].contains(how.kind) && !["season", "whisk", "blend"].contains(step.action)
        step.raw = touches && (step.foods.isEmpty ? step.holds : step.foods).contains { isRaw($0) && !heated.contains($0) }
        step.cold = [.board, .bowl, .stand].contains(how.kind) && step.after.allSatisfy { steps[$0].cold }
        if how.isHot { heated.formUnion(holds) }
        for food in step.foods { named[food] = steps.count }
        steps.append(step)
    }

    private mutating func take(_ at: Int) {
        let (action, foods) = (recipe[at].action, recipe[at].foods), how = cooking.how(action), isWater = action == "add_water"
        // Water goes into the pot or the dough of the next step.
        if isWater, at + 1 < recipe.count, foods.isEmpty || foods.contains(where: recipe[at + 1].foods.contains) { return }
        let poured = at > 0 && recipe[at - 1].action == "add_water"
            && (recipe[at - 1].foods.isEmpty || recipe[at - 1].foods.contains(where: foods.contains)) ? recipe[at - 1] : nil
        let step = Step(action: action, foods: foods, minutes: isWater ? nil : recipe[at].minutes, degrees: recipe[at].degrees,
                        water: isWater ? recipe[at].minutes : poured?.minutes)
        if how.kind == .board, !foods.isEmpty { return cut(step) }

        // "On top", "season with it", "pour over": they mean what came before, unless the sauce is named again and so stands by itself.
        let after = recipe.dropFirst(at + 1).reduce(into: Set<String>()) { $0.formUnion($1.foods) }
        let isSauce = foods.allSatisfy { isLight($0) && lot(of: $0) == nil } && !foods.contains(where: after.contains)
        let isDressing = ["season", "dress", "coat"].contains(action)
        let onAll = foods.isEmpty || action == "top" || (isSauce && at > 0 && isDressing) || (action == "mix" && foods.count == 1 && at > 0)
        if action == "side" { return add(step, after: meant(foods).map(\.last), holds: Set(foods)) }

        // Tomatoes that were only cut and come up again later are for the salad, not in the pot. Whatever is mixed takes them all.
        let found = onAll ? everything(without: how.kind == .bowl && !isDressing ? [] : after) : meant(foods)
        if how.kind == .pan || how.kind == .pot { cook(step, how, found, isWatered: step.water != nil && poured?.foods.isEmpty == false) }
        else { prepare(step, how, found) }
    }

    /// Every food by itself, so what is still cold need not wait for what comes out of the pot, and raw meat comes last.
    private mutating func cut(_ step: Step) {
        let loose = step.foods.filter { lot(of: $0) == nil }
        for group in [loose.filter { !isRaw($0) }, loose.filter(isRaw), step.foods.filter { lot(of: $0) != nil }] where !group.isEmpty {
            let found = meant(group)
            var part = step
            part.foods = group
            add(part, after: found.map(\.last), holds: Set(group))
            for lot in found {
                lot.last = steps.count - 1
                if step.action == "drain" { lot.pot?.open = false }
            }
            for food in group where !found.contains(where: { $0.foods.contains(food) }) { handled[food] = steps.count - 1 }
        }
    }

    private mutating func prepare(_ step: Step, _ how: Cooking.Action, _ found: [Lot]) {
        let wanted = found.compactMap(\.pot).filter(\.open), pot = wanted.max { $0.last < $1.last }
        let stays = how.kind == .bowl && how.empties != true, lasts = found.map(\.last)
        if !stays { for each in wanted { each.open = false } }
        let lot = join(found, step.foods, stays ? pot : nil)
        if step.action == "top" {
            // Basil on the soup, then cheese on the toast: a second topping means what was made after the first one.
            if let topped {
                for between in steps.indices.dropFirst(topped + 1)
                where cooking.how(steps[between].action).kind != .board && !steps[between].after.contains(topped) { steps[between].after.append(topped) }
            }
            topped = steps.count
        }
        add(step, after: lasts, holds: lot.foods)
    }

    /// On the stove: which pan or pot?
    private mutating func cook(_ step: Step, _ how: Cooking.Action, _ found: [Lot], isWatered: Bool) {
        var step = step, found = found, wanted: [Pot] = []
        func want(_ pot: Pot) { if !wanted.contains(where: { $0 === pot }) { wanted.append(pot) } }
        for pot in found.compactMap(\.pot) where pot.open { want(pot) }
        let open = pots.filter(\.open).sorted { $0.last > $1.last }, shared = open.filter { !$0.own }
        let into = shared.isEmpty ? Array(open.prefix(1)) : [shared[0]] + (open[0].own && !open[0].covered ? [open[0]] : [])
        let isDry = how.wet != true, joins = how.joins == true
        // Greens may go into the water of the potatoes, but no gravy is boiled down in it, and a sauce is stirred in once it is poured away.
        func fits(_ pot: Pot) -> Bool {
            !(isDry && pot.wet) && !(pot.drains && (step.action == "reduce" || !shared.isEmpty || !joins))
        }
        let hasLiquid = step.water != nil || step.foods.contains(where: cooking.liquid.contains)
        let isShellSteam = step.action == "steam" && step.foods.contains { cooking.shells.contains(Self.like($0, foods)) }
        if joins || step.foods.isEmpty {
            if wanted.isEmpty || joins { into.filter(fits).forEach(want) }
            step.unsure = into.count > 1
        } else if !wanted.contains(where: fits), !isWatered, how.own != true || isShellSteam {
            let near = (isDry ? Array(shared.prefix(1)) : how.drained == true && !hasLiquid ? [] : shared).filter(fits)
            near.forEach(want)
            step.unsure = !near.isEmpty
        }
        var lasts = found.map(\.last)
        for lot in lots {
            guard let pot = lot.pot, wanted.contains(where: { $0 === pot }) else { continue }
            if !found.contains(where: { $0 === lot }) { found.append(lot) }
            lasts.append(lot.last)
        }
        let first = wanted.filter(fits).min { $0.own != $1.own ? !$0.own : $0.last > $1.last }
        if let first, found.allSatisfy({ $0.pot !== first || $0.last == first.last }) { step.goesOn = first.last }
        for pot in wanted where pot !== first { pot.open = false }
        if let first, first.drains, step.action == "stir_in" {
            first.drains = false
            step.unsure = step.unsure || !step.foods.contains { lot(of: $0) != nil }
        }
        let drains = how.drained == true && !hasLiquid
        let pot = first ?? Pot(own: how.own == true || drains || isWatered, drains: drains, covered: how.covered == true)
        if first == nil { pots.append(pot) }
        pot.wet = pot.wet || how.wet == true || step.water != nil
        pot.last = steps.count
        step.drains = pot.drains
        let lot = join(found, step.foods, pot)
        add(step, after: lasts, holds: lot.foods)
    }
}

extension Cookbook {
    /// What came from a search or a scan has no state anybody knows. In the place of a raw food of the recipe it counts as that one,
    /// so it is cooked, looked at and called like it. The website does the same in `bookOf`.
    func standingIn(for pot: MealPlan.Dish) -> Cookbook {
        var next = self
        for (old, now) in (pot.instead ?? [:]).sorted(by: { PlanNumbers.inOrder($0.key, $1.key) }) {
            guard let was = foods[old], was.state == "raw", var food = next.foods[now], food.id.uuidString.lowercased() == now,
                  !CookSteps.isRaw(now, next.foods) else { continue }
            (food.state, food.kind, food.tags, food.like) = (was.state, was.kind, was.tags, old)
            next.foods[now] = food
        }
        return next
    }
}
