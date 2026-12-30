import Foundation

/// The plates a week can choose from, each one weighed for its meal. The same as src/lib/cookbook/shelf.ts, down to the order
/// in which dishes and packs get their numbers.
final class PlanShelf {
    typealias Goal = MealPlan.DayGoal

    /// One plate that could stand in a slot.
    final class Option {
        let dish: Cookbook.Dish
        let plate: PlanPlate.Plate
        let count: PlanLimits.Count
        let less: Bool
        /// Zero for a kitchen the person chose, more for one the plan had to borrow from.
        let far: Double
        /// A bit for each of the chosen kitchens it belongs to.
        let home: UInt64
        let cost: Double
        let packs: [(food: Int, grams: Double)]
        /// The number of the food that brings the most protein.
        let hero: Int
        let no: Int
        let keeps: Bool
        /// Every food on it, by its number in `trouble`.
        let basket: [Int]

        init(_ dish: Cookbook.Dish, _ plate: PlanPlate.Plate, count: PlanLimits.Count, less: Bool, far: Double, home: UInt64,
             cost: Double, packs: [(food: Int, grams: Double)], hero: Int, no: Int, keeps: Bool, basket: [Int]) {
            (self.dish, self.plate, self.count, self.less, self.far, self.home) = (dish, plate, count, less, far, home)
            (self.cost, self.packs, self.hero, self.no, self.keeps, self.basket) = (cost, packs, hero, no, keeps, basket)
        }

        func with(cost: Double? = nil, plate: PlanPlate.Plate? = nil, count: PlanLimits.Count? = nil, no: Int? = nil) -> Option {
            Option(dish, plate ?? self.plate, count: count ?? self.count, less: less, far: far, home: home, cost: cost ?? self.cost,
                   packs: packs, hero: hero, no: no ?? self.no, keeps: keeps, basket: basket)
        }
    }

    struct Slot {
        let day: String
        let meal: String
        let goal: Goal
        let share: Double
        let main: Bool
        let light: Bool
        let wanted: Int
        /// Empty for a meal that was there before.
        var options: [Option] = []
        var kept: Option?
        /// The slot whose pot may be eaten again here.
        var pot: Int?
    }

    /// An empty meal, and the stops it may be cooked at.
    struct Want {
        struct Same: Hashable { let kind: PlanTable.Kind; let stops: [Int] }

        let slot: Int
        let same: Same
    }

    private struct Weighing: Hashable { let dish: String; let changed: [MealPlan.Portion]; let goal: Goal }

    private let table: PlanTable
    private let around: (chosen: [String], region: [String], others: [String])
    private let recent: [String: Double]
    private var numbers: [String: Int] = [:]
    private var heroes: [String: Int] = ["": -1]
    private var packAt: [String: Int] = [:]
    private(set) var packed: [Cookbook.Ingredient.Pack] = []
    private let stands: Set<String>
    private var troubleAt: [String: Int] = [:]
    /// What a food costs the first time a week needs it. What lasts is bought once, and what stands in the kitchen is not bought.
    private(set) var trouble: [Double] = []
    var dishes: Int { numbers.count }
    private var weighed: [Weighing: PlanPlate.Plate] = [:]

    init(_ table: PlanTable, first: String) {
        self.table = table
        around = PlanTable.kitchensAround(table.plan.answers, table.book)
        stands = PlanShopping.cupboard(table.plan, first, table.book)
        var recent: [String: Double] = [:] // what the two weeks before had costs more, and last week costs most
        for ago in (1...14).reversed() {
            guard let day = table.plan.days[PlanNumbers.addDays(first, -ago)] else { continue }
            for meal in PlanShopping.meals {
                if let dish = day[meal]?.dish { recent[dish] = ago > 7 ? 0.3 : 0.8 }
            }
        }
        self.recent = recent
    }

    func pack(of food: String) -> Int? {
        if let known = packAt[food] { return known }
        guard let pack = table.book.foods[food]?.pack else { return nil }
        packAt[food] = packed.count
        packed.append(pack)
        return packed.count - 1
    }

    private func trouble(of food: String) -> Int {
        if let known = troubleAt[food] { return known }
        troubleAt[food] = trouble.count
        trouble.append(stands.contains(food) ? 0 : PlanShopping.lasts(table.book.foods[food]) ? 0.5 : 1)
        return trouble.count - 1
    }

    private func number(of key: String, in numbers: inout [String: Int]) -> Int {
        if let known = numbers[key] { return known }
        numbers[key] = numbers.count
        return numbers.count - 1
    }

    func option(_ dish: Cookbook.Dish, _ plate: PlanPlate.Plate, _ goal: Goal, far: Double, less: Bool) -> Option {
        let answers = table.plan.answers
        var hero = "", most = 0.0
        for each in plate.foods {
            let protein = (table.book.foods[each.food]?.protein ?? 0) * each.grams
            if protein > most { (hero, most) = (each.food, protein) }
        }
        let swappedOnce = table.plan.swaps.contains { ($0.food ?? "").isEmpty && $0.dish == dish.id }
        var cost = 0.5 * min(1, PlanPlate.miss(plate.totals, goal)) + (plate.hit == .onGoal ? 0 : plate.hit == .close ? 0.12 : 1)
        cost += far
        cost += less ? 0.12 : 0
        cost -= dish.photo == nil ? 0 : 0.05
        cost += recent[dish.id] ?? 0
        cost += swappedOnce ? 0.6 : 0
        cost += PlanEater.isForFew(dish, table.book) ? 0.6 : 0
        cost += answers.stop < 2 ? 0.02 * Double(dish.work) : 0
        var home: UInt64 = 0
        for (i, kitchen) in around.chosen.enumerated() where table.isOf(dish, kitchen) { home |= 1 << i }
        return Option(
            dish, plate, count: PlanLimits.countPlate(plate.foods, table.book), less: less, far: far, home: home, cost: cost,
            packs: plate.foods.compactMap { each in pack(of: each.food).map { ($0, each.grams) } },
            hero: number(of: hero, in: &heroes), no: number(of: dish.id, in: &numbers), keeps: PlanEater.keeps(dish),
            basket: plate.foods.map { trouble(of: table.book.foods[$0.food]?.buyAs ?? $0.food) }
        )
    }

    func weigh(_ dish: Cookbook.Dish, _ goal: Goal) -> PlanPlate.Plate {
        // A pot the person changed is another dish.
        let key = Weighing(dish: dish.id, changed: dish.instead == nil && dish.off == nil ? [] : dish.foods, goal: goal)
        if let known = weighed[key] { return known }
        let plate = table.serve(dish, goal)
        weighed[key] = plate
        return plate
    }

    /// The dishes worth weighing: the person's kitchens at this stop, and only when they are too few the region, simpler dishes
    /// and the other kitchens. The plain recipe already tells which ones are promising.
    private func promising(_ same: Want.Same, _ goal: Goal, step: Int) -> (far: Double, dishes: [Cookbook.Dish]) {
        let stops = same.stops, below = [2, 1, 0].filter { $0 < stops[0] }
        func best(_ kitchens: [String], _ at: [Int], _ most: Int) -> [Cookbook.Dish] {
            table.offered.indices.compactMap { i -> (i: Int, away: Double)? in
                let dish = table.offered[i]
                guard at.contains(dish.stop), PlanTable.suits(dish, same.kind), kitchens.contains(where: { table.isOf(dish, $0) }) else { return nil }
                return (i, PlanPlate.miss(PlanPlate.servePlate(dish, goal, way: .original, sides: [], book: table.book).totals, goal))
            }.sorted {
                $0.away == $1.away ? PlanNumbers.inOrder(table.offered[$0.i].id, table.offered[$1.i].id) : $0.away < $1.away
            }.prefix(most).map { table.offered[$0.i] }
        }
        func each(_ at: [Int], _ first: Int, _ rest: Int) -> [Cookbook.Dish] {
            around.chosen.enumerated().flatMap { best([$1], at, $0 == 0 ? first : rest) }
        }
        return switch step {
        case 0: (0, each(stops, 28, 14))
        case 1: (0.6, best(around.region, stops, 16))
        case 2: (0.7, each(below, 12, 8))
        case 3: (1.3, best(around.region, below, 12))
        case 4: (1.8, best(around.others, stops, 24))
        default: (2.2, best(around.others, below, 16))
        }
    }

    /// Puts the plates in place that each empty meal can choose from. True when the person's own kitchens were too thin.
    func stock(_ slots: inout [Slot], _ wants: [Want], days: Int, wide: Bool, _ dice: PlanNumbers.Dice) -> Bool {
        struct Pool: Hashable { let same: Want.Same; let goal: Goal }
        var thin = false, pools: [Pool: [Option]] = [:]
        for want in wants {
            let slot = slots[want.slot], key = Pool(same: want.same, goal: slot.goal), main = want.same.kind == .main
            if let pool = pools[key] {
                slots[want.slot].options = pool
                continue
            }
            let need = main ? wants.filter { $0.same == want.same }.count : min(3, days)
            var pool: [Option] = [], fitting = 0
            for step in 0..<6 {
                if step > 0, fitting >= need, !wide { break }
                let (far, dishes) = promising(want.same, slot.goal, step: step)
                if step > 0, main, fitting < need { thin = true }
                for dish in dishes where !pool.contains(where: { $0.dish.id == dish.id }) {
                    let plate = weigh(dish, slot.goal), plain = option(dish, plate, slot.goal, far: far, less: false)
                    let one = plain.with(cost: plain.cost + (Double(dice.roll(1000)) / 4000
                        + (main && (dish.meal == "lunch") != (slot.meal == "lunch") ? 0.08 : 0)))
                    pool.append(one)
                    if plate.hit != .cannot { fitting += 1 }
                    if let less = PlanPlate.lessSalt(plate, slot.goal, table.book) {
                        pool.append(option(dish, less, slot.goal, far: far, less: true).with(cost: one.cost + 0.12))
                    }
                }
            }
            pools[key] = pool
            slots[want.slot].options = pool
        }
        return thin
    }
}
