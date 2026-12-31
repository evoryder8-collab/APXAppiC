import Foundation

/// Puts a week together from the plates on the shelf. The same as src/lib/cookbook/search.ts: every sum in the same order and
/// every throw of the dice at the same moment, or two phones would plan two different weeks.
struct PlanSearch {
    typealias Option = PlanShelf.Option

    /// `again` marks the lunches that finish yesterday's pot.
    struct Week {
        var served: [Option?]
        let again: [Bool]
        let cost: Double
    }

    private static let shuffles = 16
    private static let potTwice = 3 // at most so many lunches of a week are yesterday's dinner
    private static let again = -1
    private static let hard = 6.0, steep = 60.0 // of a broken limit, and per hundred percent it is broken by
    /// A goal nobody can reach, a whole day in one meal, must not cost the person the food they love. A ceiling can always be
    /// held, so going over one never gets cheaper.
    private static let farOff = 0.12, flat = 8.0

    /// What never changes about a slot while the week is put together.
    private struct Place {
        let day: Int
        let kept: Bool, main: Bool, light: Bool
        let wanted: UInt64
        let share: Double, kcal: Double
        let dayGoal: MealPlan.DayGoal
    }

    private let table: PlanTable
    private let shelf: PlanShelf
    private let places: [Place]
    private let open: [Int]
    /// The dinner to the lunch that may finish its pot.
    private let eatAgain: [Int: Int]
    private let home: [(pack: Int, grams: Double, day: Int)]
    private let eatsFish: Bool
    private var slots: [PlanShelf.Slot]
    private var pick: [Int]
    private var laid: [Option?]
    // Counters of `price`, by the numbers the shelf gave dishes and packs.
    private var uses: [Int], fresh: [Int], lastDay: [Int], left: [Double], opened: [Int], inBasket: [Bool]

    static func findWeek(_ slots: [PlanShelf.Slot], _ shelf: PlanShelf, first: String, _ table: PlanTable, _ dice: PlanNumbers.Dice) -> Week {
        var search = PlanSearch(slots, shelf, first: first, table)
        // Choosing and weighing take turns, because a plate that was weighed again makes room for another one.
        var cost = search.land(search.search(dice)), turns = 0
        while turns < 2, cost >= hard {
            cost = search.land(search.settle())
            turns += 1
        }
        return Week(served: search.laid, again: search.pick.map { $0 == again }, cost: cost)
    }

    private init(_ slots: [PlanShelf.Slot], _ shelf: PlanShelf, first: String, _ table: PlanTable) {
        (self.table, self.shelf, self.slots) = (table, shelf, slots)
        let facts = table.facts, book = table.book
        places = slots.map { slot in
            Place(day: PlanNumbers.daysBetween(first, slot.day), kept: slot.kept != nil, main: slot.main, light: slot.light,
                  wanted: 1 << slot.wanted, share: slot.share, kcal: slot.goal.kcal, dayGoal: PlanGoal.dayGoal(slot.day, facts))
        }
        open = slots.indices.filter { slots[$0].kept == nil }
        eatAgain = Dictionary(open.compactMap { i in slots[i].pot.map { ($0, i) } }, uniquingKeysWith: { $1 })
        home = PlanShopping.openPacks(table.plan, first, book).compactMap { each in
            shelf.pack(of: each.food).map { ($0, each.grams, PlanNumbers.daysBetween(first, each.day)) }
        }
        eatsFish = table.offered.contains { $0.foods.contains { book.foods[$0.food]?.tags.contains("oily") == true } }
        pick = Array(repeating: 0, count: slots.count)
        laid = slots.map(\.kept)
        // Room for the whole cookbook: a plate that is weighed again may bring something new to lie next to it. The
        // simple plate stands in no book.
        let dishes = book.dishes.count + table.plan.recipes.count + slots.count, foods = book.foods.count
        (uses, fresh, lastDay) = (Array(repeating: 0, count: dishes), Array(repeating: 0, count: dishes), Array(repeating: 0, count: dishes))
        (left, opened) = (Array(repeating: 0, count: foods), Array(repeating: 0, count: foods))
        inBasket = Array(repeating: false, count: foods)
    }

    private func potAgain(_ i: Int) -> Option? {
        guard let pot = slots[i].pot, let cooked = laid[pot], cooked.keeps else { return nil }
        let goal = slots[i].goal
        if goal == slots[pot].goal { return cooked }
        return shelf.option(cooked.dish, shelf.weigh(cooked.dish, goal), goal, far: 0, less: false).with(no: cooked.no)
    }

    private mutating func lay(_ i: Int, _ choice: Int) {
        pick[i] = choice
        laid[i] = slots[i].kept ?? (choice == Self.again ? potAgain(i) : slots[i].options.indices.contains(choice) ? slots[i].options[choice] : nil)
        if let lunch = eatAgain[i], pick[lunch] == Self.again { laid[lunch] = potAgain(lunch) }
    }

    /// What a whole week costs. A broken limit weighs more than all wishes together.
    private mutating func price() -> Double {
        var cost = 0.0, again = 0, waste = 0.0, basket = 0.0
        var salt = 0.0, saturated = 0.0, kcalWeek = 0.0, shareWeek = 0.0, red = 0.0, processed = 0.0, fibreWeek = 0.0, greensWeek = 0.0
        var whole = 0.0, refined = 0.0, oily = 0, ultra = 0.0
        func over(_ by: Double) { if by > 1e-9 { cost += Self.hard + Self.steep * by } }
        func short(_ by: Double, _ weight: Double = 1) {
            if by > 1e-9 { cost += weight * (Self.hard + Self.steep * min(by, Self.farOff) + Self.flat * max(0, by - Self.farOff)) }
        }
        for no in 0..<shelf.dishes { (uses[no], fresh[no], lastDay[no]) = (0, 0, -99) }
        for pack in shelf.packed.indices { left[pack] = 0 }
        for food in shelf.trouble.indices { inBasket[food] = false }
        for each in home { (left[each.pack], opened[each.pack]) = (each.grams, each.day) }

        var i = 0
        while i < places.count {
            let day = places[i].day, goal = places[i].dayGoal
            var kcal = 0.0, protein = 0.0, fibre = 0.0, saltDay = 0.0, sugar = 0.0, greens = 0.0, share = 0.0, hero = -1
            while i < places.count, places[i].day == day {
                let place = places[i], isAgain = pick[i] == Self.again
                defer { i += 1 }
                guard let now = laid[i] else {
                    if !place.kept, isAgain { cost += 50 }
                    continue
                }
                let count = now.count, no = now.no
                kcal += count.kcal; protein += count.protein; fibre += count.fibre; saltDay += count.salt; sugar += count.freeSugar
                greens += count.greens; share += place.share; saturated += count.saturated; red += count.red; processed += count.processed
                whole += count.whole; refined += count.refined; ultra += count.ultra
                if count.oily >= 60 { oily += 1 }
                if place.main {
                    short((PlanLimits.mealProtein - count.protein) / PlanLimits.mealProtein)
                    if hero == now.hero { cost += 0.15 }
                    hero = now.hero
                }
                uses[no] += 1
                if lastDay[no] == day { cost += Self.hard } // not twice on one day, and a main dish not on the next one either
                else if !place.light, !place.kept, !isAgain, lastDay[no] == day - 1 { cost += 0.8 }
                lastDay[no] = day
                if Double(uses[no]) > (place.light ? PlanLimits.sameBreakfast : PlanLimits.sameDish) { cost += Self.hard + Self.steep / 3 }
                if day >= 0 { for food in now.basket where !inBasket[food] { inBasket[food] = true; basket += shelf.trouble[food] } }
                if place.kept { continue }
                if isAgain {
                    again += 1
                    cost += table.plan.answers.stop > 1 ? -0.35 : -0.1
                } else {
                    let before = fresh[no]
                    fresh[no] += 1
                    if before > 0 {
                        cost += place.light ? (before == 1 ? 0.1 : before == 2 ? 0.25 : 0.6) : before == 1 ? 1 : 1.7
                    }
                    cost += now.cost + (now.far == 0 && now.home & place.wanted == 0 ? 0.3 : 0)
                }
                if abs(count.kcal - place.kcal) > place.kcal * 0.15 { cost += 0.1 }
                for (food, grams) in now.packs {
                    let pack = shelf.packed[food]
                    if left[food] > 0, day - opened[food] > pack.days { waste += left[food] / pack.grams; left[food] = 0 }
                    let rest = grams - left[food]
                    if rest > 0 {
                        left[food] = (rest / pack.grams).rounded(.up) * pack.grams - rest
                        opened[food] = day
                    } else {
                        left[food] = -rest
                    }
                }
            }
            if share == 0 { continue }
            let aim = goal.kcal * share, lowest = min(table.facts.lowest, goal.kcal) * share
            if kcal < lowest { cost += 3 * (Self.hard + Self.steep * (lowest - kcal) / aim) }
            short(abs(kcal - aim) / aim - PlanLimits.kcalOff, 3) // before calories, protein gives way
            cost += abs(kcal - aim) / aim
            short((goal.protein * share - protein) / (goal.protein * share))
            over(sugar * 4 / max(1, kcal) - PlanLimits.freeSugar)
            if share >= 0.5 {
                short((PlanLimits.fibre * share - fibre) / PlanLimits.fibre)
                short((PlanLimits.greens * share - greens) / PlanLimits.greens)
                over((saltDay - PlanLimits.saltDay * share) / PlanLimits.saltDay)
            }
            salt += saltDay; kcalWeek += kcal; shareWeek += share; fibreWeek += fibre; greensWeek += greens
        }
        if shareWeek == 0 { return cost }
        if shareWeek >= 2 {
            over(salt / shareWeek / PlanLimits.saltWeek - 1)
            over(saturated * 9 / max(1, kcalWeek) / PlanLimits.saturated - 1)
        }
        over(red / PlanLimits.redMeat - 1)
        over(processed / PlanLimits.processedMeat - 1)
        if again > Self.potTwice { cost += 5 * Double(again - Self.potTwice) }
        for (k, pack) in shelf.packed.enumerated() { waste += 0.5 * left[k] / pack.grams }
        // The wishes, the least important first: photo and variety stand above, then a short shopping list (it counts more where someone wants almost no work), whole grain, oily fish and more vegetables.
        let grain = whole + refined
        cost += 0.12 * waste
        cost += (table.plan.answers.stop > 0 ? 0.3 : 0.5) * basket
        cost += 0.6 * max(0, 0.5 - (grain == 0 ? 0.5 : whole / grain))
        cost += 0.5 * max(0, 1 - fibreWeek / shareWeek / 30)
        cost += max(0, ultra / max(1, kcalWeek) - 0.2)
        cost += eatsFish && oily == 0 && shareWeek > 5 ? 0.8 : 0
        cost += 3 * max(0, 1 - greensWeek / shareWeek / 600)
        return cost
    }

    /// Takes the best plate for one meal after the other until no change makes the week better.
    private mutating func settle() -> Double {
        var now = price(), better = true, turns = 0
        while better, turns < 12 {
            better = false
            for i in open {
                var best = pick[i]
                for choice in Array(slots[i].options.indices) + (slots[i].pot == nil ? [] : [Self.again]) where choice != best {
                    lay(i, choice)
                    let then = price()
                    if then < now - 1e-9 { (now, best, better) = (then, choice, true) }
                }
                lay(i, best)
            }
            turns += 1
        }
        return now
    }

    private mutating func draw(_ which: [Int], _ dice: PlanNumbers.Dice) {
        for i in which {
            let options = slots[i].options
            var best = 0
            for k in 0..<3 where !options.isEmpty {
                let next = dice.roll(options.count)
                if k == 0 || options[next].cost < options[best].cost { best = next }
            }
            lay(i, best)
        }
    }

    /// One good week, then a few meals of it drawn anew again and again. That finds more than starting over.
    private mutating func search(_ dice: PlanNumbers.Dice) -> Double {
        draw(open, dice)
        var now = settle(), best = pick
        guard !open.isEmpty else { return now }
        for _ in 0..<Self.shuffles {
            draw((0..<4).map { _ in open[dice.roll(open.count)] }, dice)
            let then = settle()
            if then < now - 1e-9 { (now, best) = (then, pick) } else { for i in open { lay(i, best[i]) } }
        }
        return now
    }

    /// Weighs one meal of a day again so that the whole day lands: the goal of that meal plus what the day still lacks.
    private mutating func land(_ before: Double) -> Double {
        var now = before, days: [Int] = []
        for i in open where !days.contains(places[i].day) { days.append(places[i].day) }
        for day in days {
            for _ in 0..<3 {
                let all = places.indices.filter { places[$0].day == day && laid[$0] != nil }
                guard let goal = all.first.map({ places[$0].dayGoal }) else { break }
                let share = all.reduce(0) { $0 + places[$1].share }
                func lack(_ goal: Double, _ part: KeyPath<PlanPlate.Totals, Double>) -> Double {
                    goal * share - all.reduce(0) { $0 + (laid[$1]?.plate.totals[keyPath: part] ?? 0) }
                }
                let kcal = lack(goal.kcal, \.kcal), protein = lack(goal.protein, \.protein)
                let carbs = lack(goal.carbs, \.carbs), fat = lack(goal.fat, \.fat)
                if abs(kcal) <= goal.kcal * share * 0.02, protein <= 0 { break }
                var best: (i: Int, option: Option)?, bestPrice = now
                for i in all where !places[i].kept && pick[i] != Self.again {
                    guard let old = laid[i] else { continue }
                    let was = slots[i].goal, own = old.plate.totals
                    let aim = MealPlan.DayGoal(
                        kcal: max(was.kcal * 0.6, own.kcal + kcal), protein: max(own.protein + protein * 1.05, was.protein * 0.6),
                        carbs: max(was.carbs * 0.4, own.carbs + carbs), fat: max(was.fat * 0.4, own.fat + fat)
                    )
                    let plate = table.serve(old.dish, aim), lighter = old.less ? PlanPlate.lessSalt(plate, aim, table.book) : nil
                    let next = shelf.option(old.dish, lighter ?? plate, was, far: old.far, less: lighter != nil).with(cost: old.cost)
                    let choice = pick[i]
                    slots[i].options.append(next)
                    lay(i, slots[i].options.count - 1)
                    let then = price()
                    if then < bestPrice - 1e-9 { (best, bestPrice) = ((i, next), then) }
                    slots[i].options.removeLast()
                    lay(i, choice)
                }
                guard let best else { break }
                slots[best.i].options.append(best.option)
                lay(best.i, slots[best.i].options.count - 1)
                now = bestPrice
            }
        }
        return now
    }

    /// The lowest energy is never given up. When no plate of a day is big enough, the new ones grow as they are.
    static func lift(_ slots: [PlanShelf.Slot], _ week: inout Week, _ table: PlanTable) {
        let days = Set(slots.filter { $0.kept == nil }.map(\.day))
        for day in days {
            let all = slots.indices.filter { slots[$0].day == day && week.served[$0] != nil }
            let fresh = all.filter { slots[$0].kept == nil && !week.again[$0] }
            func kcal(_ some: [Int]) -> Double { some.reduce(0) { $0 + (week.served[$1]?.count.kcal ?? 0) } }
            let lowest = min(table.facts.lowest, PlanGoal.dayGoal(day, table.facts).kcal), now = kcal(fresh)
            let short = lowest * all.reduce(0) { $0 + slots[$1].share } - kcal(all)
            guard short > 0, now > 0 else { continue }
            let by = 1 + short / now
            for i in fresh {
                guard let served = week.served[i] else { continue }
                var plate = served.plate
                for (k, each) in plate.foods.enumerated() {
                    let step = table.book.foods[each.food]?.step ?? 1
                    plate.foods[k].grams = (each.grams * by / step - 1e-9).rounded(.up) * step
                }
                week.served[i] = served.with(plate: plate, count: PlanLimits.countPlate(plate.foods, table.book))
            }
        }
    }
}
