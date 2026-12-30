import Foundation

/// Weighs one dish for one person. Every ingredient gets its own grams, and the dish stays the dish. The same sums in the same
/// order as src/lib/cookbook/plate.ts, because the last digit can decide which dish wins.
enum PlanPlate {
    typealias Goal = MealPlan.DayGoal
    typealias Amount = MealPlan.Portion

    struct Totals: Equatable, Sendable {
        var kcal = 0.0, protein = 0.0, carbs = 0.0, fat = 0.0, salt = 0.0, fibre = 0.0, saturated = 0.0, sugar = 0.0
    }

    enum Hit: Int, Sendable { case onGoal, close, cannot }

    struct Plate: Equatable, Sendable {
        var foods: [Amount]
        var sides: [String]
        var totals: Totals
        var hit: Hit
        /// Foods weighed with the hand the plan has learned.
        var learned: [String] = []
    }

    /// How far a kind may move away from the recipe before it is another dish, and how gladly it moves.
    private static func limits(_ kind: Cookbook.Kind) -> (low: Double, high: Double, stay: Double) {
        switch kind {
        case .protein: (0.6, 2, 0.05)
        case .starch: (0.5, 1.8, 0.03)
        case .pulse: (0.6, 1.8, 0.06)
        case .fat: (0.6, 1.8, 0.06)
        case .other: (0.5, 1.6, 0.1)
        case .veg: (0.85, 1.5, 0.25)
        case .taste: (0.7, 1.5, 0) // salt, herbs and sauces follow the size of the dish
        }
    }

    static func totals(_ foods: [Amount], _ book: Cookbook) -> Totals {
        var sum = Totals()
        for each in foods {
            guard let food = book.foods[each.food] else { continue }
            sum.kcal += food.kcal * each.grams / 100
            sum.protein += food.protein * each.grams / 100
            sum.carbs += food.carbs * each.grams / 100
            sum.fat += food.fat * each.grams / 100
            sum.salt += food.salt * each.grams / 100
            sum.fibre += food.fibre * each.grams / 100
            // A table without a value for saturated fat: half of the fat, as in palm oil, so a plan never looks better than it is.
            sum.saturated += (food.saturated ?? food.fat / 2) * each.grams / 100
            sum.sugar += (food.sugar ?? 0) * each.grams / 100
        }
        return sum
    }

    static func verdict(_ sum: Totals, _ goal: Goal) -> Hit {
        func near(_ now: Double, _ aim: Double, _ share: Double, _ least: Double) -> Bool { abs(now - aim) <= max(aim * share, least) }
        if sum.protein >= goal.protein * 0.9, near(sum.kcal, goal.kcal, 0.07, 30),
           near(sum.carbs, goal.carbs, 0.15, 8), near(sum.fat, goal.fat, 0.2, 5) { return .onGoal }
        return sum.protein >= goal.protein * 0.8 && near(sum.kcal, goal.kcal, 0.12, 60) ? .close : .cannot
    }

    /// How far a plate is from the goal. Too little protein counts more than too much.
    static func miss(_ sum: Totals, _ goal: Goal) -> Double {
        miss(sum.kcal, sum.protein, sum.carbs, sum.fat, sum.salt, goal)
    }

    @inline(__always)
    private static func miss(_ kcal: Double, _ protein: Double, _ carbs: Double, _ fat: Double, _ salt: Double, _ goal: Goal) -> Double {
        let k = (kcal - goal.kcal) / max(goal.kcal, 1), p = (protein - goal.protein) / max(goal.protein, 1)
        let c = (carbs - goal.carbs) / max(goal.carbs, 1), f = (fat - goal.fat) / max(goal.fat, 1)
        let far = 4 * (k * k) + (p < 0 ? 4 : 1.5) * (p * p)
        return far + c * c + f * f + (salt > 2.5 ? (salt - 2.5) * (salt - 2.5) * 0.05 : 0)
    }

    /// An egg or a slice counts in whole pieces, unless the recipe only takes a part of one.
    private static func step(_ food: Cookbook.Ingredient, _ base: Double) -> Double {
        if food.whole == true, let piece = food.unitGrams, base >= piece * 0.7 { return piece }
        return food.step
    }

    /// A pinch stays a pinch: saffron to the tenth of a gram, small amounts to the half gram, larger ones to five.
    private static func pinch(_ grams: Double) -> Double {
        if grams < 0.5 { return max(0.1, PlanNumbers.round(grams * 10) / 10) }
        if grams < 5 { return PlanNumbers.round(grams * 2) / 2 }
        return grams < 20 ? PlanNumbers.round(grams) : PlanNumbers.round(grams / 5) * 5
    }

    private struct Item {
        let key: String
        let food: Cookbook.Ingredient
        let base: Double
        let side: Bool

        var isStarch: Bool { food.kind == .starch || food.kind == .pulse }
    }

    private static func besideGrams(_ food: Cookbook.Ingredient) -> Double { food.unitGrams ?? (food.kind == .fat ? 10 : 80) }

    // MARK: - Weighing

    /// What the search below needs of one food, without its words: it runs a few thousand times for every dish.
    private struct Weighed {
        let base: Double, step: Double, low: Double, high: Double, stay: Double
        let kcal: Double, protein: Double, carbs: Double, fat: Double, salt: Double
        let locked: Bool
        /// Too little to count with, such as a spoon of flour or a quarter of an egg: it follows the size of the dish like the spices.
        let tiny: Bool
        let side: Bool
        var grams = 0.0

        init(_ item: Item, fixed: Double?, least: Double?) {
            let food = item.food, base = item.base, limit = limits(food.kind)
            (self.base, side, locked) = (base, item.side, fixed != nil)
            step = PlanPlate.step(food, base)
            tiny = food.kind == .taste || (!item.side && (base < step * 1.4 || (food.kind == .starch && base <= 12)))
            low = item.side ? step : max(base * limit.low, min(least ?? 0, base * limit.high))
            // Bread or cooked rice lies next to the food anyway, so it may grow further than the rest.
            high = item.side ? food.max * 0.7
                : min(food.free == true ? max(base * 1.8, food.max * 0.7) : base * limit.high, food.max)
            stay = limit.stay
            (kcal, protein, carbs, fat, salt) = (food.kcal, food.protein, food.carbs, food.fat, food.salt)
        }

        /// It carries calories of the dish, so it says how large the dish is.
        var counts: Bool { !tiny && !side }
    }

    private static func fit(
        _ items: [Item], _ goal: Goal, _ fixed: [String: Double], starts: [Double], least: [String: Double]
    ) -> [Double] {
        var foods = items.map { Weighed($0, fixed: fixed[$0.key], least: least[$0.key]) }
        let moves = foods.indices.filter { !foods[$0].locked && !foods[$0].tiny }
        var best = items.map(\.base), bestCost = Double.infinity
        foods.withUnsafeMutableBufferPointer { foods in
            var plain = 0.0
            for food in foods where food.counts { plain += food.base * food.kcal }
            for start in starts { // three starts, so a dish does not get stuck at its first good corner
                for (i, item) in items.enumerated() {
                    let food = foods[i]
                    foods[i].grams = food.locked ? fixed[item.key] ?? food.base : food.tiny ? food.base
                        : max(food.step, PlanNumbers.round(min(food.high, max(min(food.low, food.high), food.base * start)) / food.step) * food.step)
                }
                let cost = settle(foods, moves, plain: plain, goal)
                if cost < bestCost { (bestCost, best) = (cost, foods.map(\.grams)) }
            }
            for i in foods.indices { foods[i].grams = best[i] }
            let small = follow(size(foods, plain: plain))
            best = foods.map { $0.tiny && !$0.locked ? pinch($0.base * small) : $0.grams }
        }
        return best
    }

    /// The size of the dish is how much the foods that carry its calories grew on the whole.
    @inline(__always)
    private static func size(_ foods: UnsafeMutableBufferPointer<Weighed>, plain: Double) -> Double {
        var now = 0.0
        for i in 0..<foods.count where foods[i].counts { now += foods[i].grams * foods[i].kcal }
        return plain == 0 ? 1 : now / plain
    }

    private static func follow(_ size: Double) -> Double { min(1.5, max(0.7, size)) }

    private static func cost(_ foods: UnsafeMutableBufferPointer<Weighed>, plain: Double, _ goal: Goal) -> Double {
        let big = size(foods, plain: plain), small = follow(big)
        var kcal = 0.0, protein = 0.0, carbs = 0.0, fat = 0.0, salt = 0.0, moved = 0.0
        for i in 0..<foods.count {
            let tiny = foods[i].tiny, locked = foods[i].locked, base = foods[i].base
            let now = tiny && !locked ? base * small : foods[i].grams
            kcal += foods[i].kcal * now / 100
            protein += foods[i].protein * now / 100
            carbs += foods[i].carbs * now / 100
            fat += foods[i].fat * now / 100
            salt += foods[i].salt * now / 100
            if !locked, !foods[i].side, !tiny {
                let away = now / base - big
                moved += foods[i].stay * (away * away)
            }
        }
        return miss(kcal, protein, carbs, fat, salt, goal) + moved
    }

    /// Moves one food at a time, then two against each other, until nothing gets better.
    private static func settle(_ foods: UnsafeMutableBufferPointer<Weighed>, _ moves: [Int], plain: Double, _ goal: Goal) -> Double {
        var now = cost(foods, plain: plain, goal)

        /// A little less of one food for a little more of another.
        func tradeTwo() -> Bool {
            for i in moves {
                for j in moves where i != j {
                    let a = foods[i].grams, b = foods[j].grams, more = a + foods[i].step, less = b - foods[j].step
                    if more > foods[i].high + foods[i].step / 2 || less < max(foods[j].step, foods[j].low - foods[j].step / 4) { continue }
                    foods[i].grams = more
                    foods[j].grams = less
                    let then = cost(foods, plain: plain, goal)
                    if then < now - 1e-9 { now = then; return true }
                    foods[i].grams = a
                    foods[j].grams = b
                }
            }
            return false
        }

        var better = true, turns = 0
        while better, turns < 200 {
            better = false
            for i in moves {
                let step = foods[i].step, least = max(step, foods[i].low - step / 4), most = foods[i].high + step / 2
                for jump in [8.0, -8, 3, -3, 1, -1] {
                    let was = foods[i].grams, to = was + jump * step
                    if to < least || to > most { continue }
                    foods[i].grams = to
                    let then = cost(foods, plain: plain, goal)
                    if then < now - 1e-9 { now = then; better = true } else { foods[i].grams = was }
                }
            }
            if !better { better = tradeTwo() }
            turns += 1
        }
        return now
    }

    /// `tailored` moves each food by itself and may put two things next to the dish. `original` keeps the proportions.
    /// `fixed` are the grams the person set by hand. `beside` lies next to the dish in any case, because the person put it in the
    /// place of something there.
    static func servePlate(
        _ dish: Cookbook.Dish, _ goal: Goal, way: MealPlan.Way, sides: [String], fixed: [String: Double] = [:], beside: [String] = [],
        book: Cookbook
    ) -> Plate {
        var items: [Item] = [], unknown: [Amount] = []
        items.reserveCapacity(dish.foods.count + 2)
        for each in dish.foods where fixed[each.food] != 0 {
            if let food = book.foods[each.food] {
                items.append(Item(key: each.food, food: food, base: each.grams, side: false))
            } else { // A food whose values nobody knows keeps its grams and is left out of the sums.
                unknown.append(Amount(each.food, fixed[each.food] ?? each.grams))
            }
        }
        for key in Set(fixed.keys).union(beside).sorted(by: PlanNumbers.inOrder) where fixed[key] != 0 { // something the person put next to it
            guard let food = book.foods[key], !dish.foods.contains(where: { $0.food == key }) else { continue }
            items.append(Item(key: key, food: food, base: fixed[key] ?? besideGrams(food), side: true))
        }
        func plate(_ items: [Item], _ grams: [Double]) -> Plate {
            let foods = zip(items, grams).map { Amount($0.key, $1) }, sum = totals(foods, book)
            let beside = items.filter(\.side).map(\.key), own = foods.count - beside.count
            return Plate(foods: foods[..<own] + unknown + foods[own...], sides: beside, totals: sum, hit: verdict(sum, goal))
        }
        if way == .original { return plate(items, sizedRecipe(items, goal, fixed)) }

        var grams = fit(items, goal, fixed, starts: [0.7, 1, 1.4], least: [:]), now = plate(items, grams)
        // A dish without animal food stays one: plant protein goes next to it, never yoghurt.
        let plain = items.allSatisfy { $0.food.animal != true }
        let offers = sides.compactMap { key -> Item? in
            guard let food = book.foods[key], fixed[key] == nil, (plain ? food.animal : food.plain) != true else { return nil }
            return Item(key: key, food: food, base: besideGrams(food), side: true)
        }
        /// What lies next to a dish never pushes its own fish, meat, bread or rice below the recipe. Beans keep all they have grown
        /// to, because they carry protein. So do its bread and rice next to other bread, rice or beans: the dish first uses up its own.
        func least(_ tried: [Item]) -> [String: Double] {
            let isFull = tried.contains { $0.side && $0.isStarch }
            var least: [String: Double] = [:]
            for (item, grams) in zip(items, grams) where !item.side && (item.isStarch || item.food.kind == .protein) {
                least[item.key] = item.food.kind == .pulse || (isFull && item.isStarch) ? grams : min(grams, item.base)
            }
            return least
        }
        while now.hit != .onGoal, now.sides.count < 2 {
            var best: Item?, bestMiss = Double.infinity
            for item in offers {
                if items.contains(where: { $0.key == item.key || (!$0.side && $0.food.family != nil && $0.food.family == item.food.family) }) { continue }
                let tried = items + [item]
                let away = miss(plate(tried, fit(tried, goal, fixed, starts: [1], least: least(tried))).totals, goal)
                if away < bestMiss { (best, bestMiss) = (item, away) }
            }
            guard let best, bestMiss <= miss(now.totals, goal) - 0.03 else { break }
            items.append(best)
            grams = fit(items, goal, fixed, starts: [0.7, 1, 1.4], least: least(items))
            now = plate(items, grams)
        }
        return now
    }

    /// The recipe's own proportions. Only the size of the portion follows the calories of the meal.
    private static func sizedRecipe(_ items: [Item], _ goal: Goal, _ fixed: [String: Double]) -> [Double] {
        var kcal = 0.0
        for item in items where !item.side { kcal += item.food.kcal * item.base / 100 }
        let size = kcal == 0 ? 1 : PlanNumbers.clamp(goal.kcal / kcal, 0.6, 1.8)
        return items.map { item in
            if let grams = fixed[item.key] { return grams }
            if item.side { return item.base }
            let step = step(item.food, item.base), grams = item.base * size
            return item.food.kind == .taste || grams < step ? pinch(grams) : PlanNumbers.round(grams / step) * step
        }
    }

    // MARK: - Changing a plate

    /// Half of the salty sauces: the grams the plan takes off to keep a salty dish on the table. What the person set by `hand` stays.
    static func lessSalt(_ plate: Plate, _ goal: Goal, _ book: Cookbook, hand: [String] = []) -> Plate? {
        var next = plate
        for (i, each) in plate.foods.enumerated() where !hand.contains(each.food) {
            guard let food = book.foods[each.food], food.kind == .taste, food.salt >= 4, each.grams * food.salt >= 40 else { continue }
            next.foods[i].grams = each.grams < 1 ? each.grams / 2 : max(0.5, PlanNumbers.round(each.grams) / 2)
        }
        guard next.foods != plate.foods else { return nil }
        next.totals = totals(next.foods, book)
        next.hit = verdict(next.totals, goal)
        return next
    }

    /// The grams the person set, food by food. A food they took off the plate has none.
    static func byHand(_ planned: MealPlan.Dish) -> [String: Double] {
        var fixed: [String: Double] = [:]
        for key in planned.hand ?? [] { fixed[key] = planned.foods.first { $0.food == key }?.grams ?? 0 }
        return fixed
    }

    struct Share: Equatable, Sendable {
        /// Of the pot, from 0 to 1.
        let part: Double
        let foods: [Amount]
        let totals: Totals
        let hit: Hit
    }

    /// One pot for several people. Everyone takes a share of everything, as large as their goal.
    static func sharePlate(
        _ dish: Cookbook.Dish, _ goals: [Goal], way: MealPlan.Way, sides: [String], book: Cookbook
    ) -> (pot: Plate, shares: [Share]) {
        let people = Double(goals.count)
        var all = Goal(kcal: 0, protein: 0, carbs: 0, fat: 0), pot = dish, foods: [String: Cookbook.Ingredient] = [:]
        for goal in goals {
            all.kcal += goal.kcal
            all.protein += goal.protein
            all.carbs += goal.carbs
            all.fat += goal.fat
        }
        for key in dish.foods.map(\.food) + sides where foods[key] == nil {
            foods[key] = book.foods[key]
            foods[key]?.max *= people
        }
        pot.foods = dish.foods.map { Amount($0.food, $0.grams * people) }
        let plate = servePlate(pot, all, way: way, sides: sides, book: Cookbook(foods: foods, dishes: [], kitchens: [], steps: [:], actions: [:]))
        return (plate, goals.map { goal in
            let part = goal.kcal / all.kcal, own = plate.foods.map { Amount($0.food, $0.grams * part) }, sum = totals(own, book)
            return Share(part: part, foods: own, totals: sum, hit: verdict(sum, goal))
        })
    }

    private static func isFlesh(_ food: Cookbook.Ingredient) -> Bool {
        food.tags.contains { ["meat", "fish", "crustacean", "mollusc"].contains($0) }
    }

    private static func isAnimal(_ food: Cookbook.Ingredient) -> Bool {
        food.animal ?? (isFlesh(food) || food.tags.contains { ["milk", "egg", "honey"].contains($0) })
    }

    /// Grams of the new food that do the work of the old one: as much protein, or as many calories.
    private static func gramsInstead(_ base: Double, _ old: Cookbook.Ingredient?, _ now: Cookbook.Ingredient) -> Double {
        func value(_ each: Cookbook.Ingredient) -> Double { now.kind == .protein ? each.protein : each.kcal }
        var wanted = base
        if let old, now.kind != .veg, now.kind != .taste, value(old) > 0, value(now) > 0 { wanted = base * value(old) / value(now) }
        return max(now.step, PlanNumbers.round(PlanNumbers.clamp(wanted, 0, now.max) / now.step) * now.step)
    }

    /// Foods the person took off the plate.
    static func takenOff(_ planned: MealPlan.Dish) -> [String] {
        (planned.hand ?? []).filter { key in !planned.foods.contains { $0.food == key } }
    }

    /// The recipe the way the person changed it: new foods in the place of the old ones, and without what they took off.
    static func changedDish(_ dish: Cookbook.Dish, _ own: MealPlan.Dish, _ book: Cookbook) -> Cookbook.Dish {
        changedDish(dish, instead: own.instead ?? [:], off: takenOff(own), book)
    }

    static func changedDish(_ dish: Cookbook.Dish, instead changes: [String: String], off: [String], _ book: Cookbook) -> Cookbook.Dish {
        if changes.isEmpty, off.isEmpty { return dish }
        var instead = changes
        // The person took tuna for the bought chicken, and later the app put plain chicken there: tuna it stays.
        for (old, plain) in (dish.instead ?? [:]).sorted(by: { PlanNumbers.inOrder($0.key, $1.key) }) {
            if let own = instead[old], own != plain, instead[plain] == nil { instead[plain] = own }
        }
        var next = dish, added: [Cookbook.Ingredient] = []
        next.foods = joined(dish.foods.compactMap { each in
            let key = instead[each.food] ?? each.food
            if off.contains(key) { return nil }
            guard key != each.food, let food = book.foods[key] else { return Amount(key, each.grams) }
            added.append(food)
            return Amount(key, gramsInstead(each.grams, book.foods[each.food], food))
        })
        next.instead = (dish.instead ?? [:]).merging(instead) { $1 }
        if !off.isEmpty { next.off = off }
        next.contains = Cookbook.allergens.filter { each in dish.contains.contains(each) || added.contains { $0.tags.contains(each) } }
        if added.contains(where: isFlesh) { next.diet = nil } else if dish.diet == "vegan", added.contains(where: isAnimal) { next.diet = "vegetarian" }
        return next
    }

    /// A food from the search or a scan, with the values of its label. Nobody knows its allergens, so it counts as all of them.
    struct OtherFood: Sendable {
        /// Its row on the server when it has one.
        var id = UUID()
        var kcal: Double, protein: Double, carbs: Double, fat: Double, salt: Double, fibre: Double
        var sugar: Double?
        var saturated: Double?
        var source: String
    }

    /// "I don't have sardines", for a food the cookbook may not have (`label`). The book that comes back knows it, so the dish can
    /// be weighed.
    static func replaceFood(
        _ dish: Cookbook.Dish, _ food: String, with key: String, label: OtherFood? = nil, book: Cookbook
    ) -> (dish: Cookbook.Dish, book: Cookbook) {
        var next = book
        if let label {
            let old = book.foods[food]
            next.foods[key] = Cookbook.Ingredient(
                id: label.id, state: "ready", kind: old?.kind ?? .other, kcal: label.kcal, protein: label.protein, carbs: label.carbs,
                fat: label.fat, salt: label.salt, fibre: label.fibre, sugar: label.sugar, saturated: label.saturated,
                step: old?.whole == true ? 5 : old?.step ?? 5, max: old?.max ?? 300, tags: Cookbook.allergens, animal: true, source: label.source
            )
        }
        guard next.foods[key] != nil, key != food else { return (dish, next) }
        return (changedDish(dish, instead: [food: key], off: [], next), next)
    }

    /// A food that stands in the list twice is one food, where it stood first.
    static func joined(_ foods: [Amount]) -> [Amount] {
        var all: [Amount] = []
        for each in foods {
            if let same = all.firstIndex(where: { $0.food == each.food }) { all[same].grams += each.grams } else { all.append(each) }
        }
        return all
    }

    /// "2 eggs", "half a tin", so nobody needs a scale. Nil when the food has no unit or the amount is too far from one.
    static func measure(_ food: Cookbook.Ingredient, _ grams: Double) -> (count: Double, unit: String)? {
        guard let unit = food.unit, let piece = food.unitGrams, piece > 0, grams > 0 else { return nil }
        let exact = grams / piece, part: Double = food.whole == true || exact >= 3 ? 1 : exact >= 1 ? 2 : 4
        let count = PlanNumbers.round(exact * part) / part
        return count > 0 && abs(count - exact) <= exact * 0.2 ? (count, unit) : nil
    }
}
