import Foundation

/// Fills the empty meals of a plan. First every promising dish is weighed for its meal, then the days are put together from
/// those plates, so the limits are checked on the grams that are really on the table. The same as src/lib/cookbook/week.ts.
enum PlanWeek {
    private typealias Days = [String: [String: MealPlan.Dish]]

    struct Filled: Equatable, Sendable {
        var plan: MealPlan
        var gaveWay: [PlanLimits.GaveWay] = []
    }

    private static let warmUp = 2 // minutes to warm and plate yesterday's portion

    /// Hands-on minutes of a day. A pot that is eaten twice counts once.
    static func dayMinutes(_ plan: MealPlan, _ day: String, _ book: Cookbook) -> Int {
        (plan.days[day] ?? [:]).filter { PlanShopping.meals.contains($0.key) }.values.reduce(0) { sum, planned in
            sum + (planned.from != nil ? warmUp : PlanTools.cooked(planned.dish, plan, book)?.work ?? 0)
        }
    }

    /// Removes what nobody touched from this day on, so that `fillPlan` can fill it with new answers.
    static func clearPlan(_ plan: MealPlan, from: String) -> MealPlan {
        var next = plan
        for (day, meals) in plan.days {
            let kept = meals.filter { meal, planned in
                PlanShopping.meals.contains(meal) && (day < from || planned.mine == true || planned.hand?.isEmpty == false)
            }
            next.days[day] = kept.isEmpty ? nil : kept
        }
        return next
    }

    private static func clearlyMoved(_ a: MealPlan.DayGoal, _ b: MealPlan.DayGoal) -> Bool {
        abs(a.kcal - b.kcal) > b.kcal * 0.05 || abs(a.protein - b.protein) > b.protein * 0.05
    }

    /// The stops a meal is cooked at on the days of a week.
    private static func cooking(_ stop: Int, _ meal: String, isDinner: Bool, days: Int, _ dice: PlanNumbers.Dice) -> [[Int]] {
        func spread(_ cooked: Int) -> [Int] { // the days without cooking lie apart, and never on the first day
            let first = 1 + dice.roll(2)
            return (0..<7 - cooked).map { first + 3 * $0 }
        }
        if isDinner { return Array(repeating: [stop], count: days) }
        if meal == "lunch", stop >= 2 {
            let off = spread(stop == 2 ? 5 : 6)
            return (0..<days).map { off.contains($0) ? [0] : stop == 2 ? [1] : [1, 2] }
        }
        if meal == "breakfast", stop == 3 {
            let first = dice.roll(2)
            return (0..<days).map { $0 >= first && ($0 - first) % 2 == 0 && ($0 - first) / 2 < 3 ? [1] : [0] }
        }
        return Array(repeating: [0], count: days)
    }

    /// The first kitchen counts most: of two it cooks two days in three, of more than two every other day.
    private static func kitchen(at turn: Int, of chosen: Int) -> Int {
        if chosen < 2 { return 0 }
        if chosen == 2 { return turn % 3 == 1 ? 1 : 0 }
        return turn % 2 == 0 ? 0 : 1 + (turn - 1) / 2 % (chosen - 1)
    }

    /// With `week` off nothing is filled: what is there follows the target, and what must not stay goes.
    static func fillPlan(_ plan: MealPlan, from: String, days: Int, _ facts: PlanFacts, _ book: Cookbook) -> Filled {
        let moved = clearlyMoved(facts.goal, plan.madeFor)
        var now = plan
        if moved || plan.days.isEmpty { now.madeFor = facts.goal }
        // Without the dishes the plan thought of for meals that have a box by now.
        for each in MealPrep.prepDays(plan, from: from, facts, book) { now.days[each.day]?[each.meal] = nil }
        now = withoutLost(now, from, facts, book)
        if moved { now = weighAnew(now, from, facts, book) }
        if plan.answers.week == false { return Filled(plan: now) }
        let boxes = MealPrep.boxDays(now, from: from, facts, book)
        var done = Filled(plan: now)
        for start in stride(from: 0, to: days, by: 7) {
            let week = fillWeek(done.plan, PlanNumbers.addDays(from, start), days: min(7, days - start), today: start == 0, boxes, facts, book)
            done.plan = week.plan
            done.gaveWay += week.gaveWay
        }
        return done
    }

    /// What the person changed on the recipe itself goes for everyone who eats from the pot. What lies next to it does not.
    private static func potOf(_ planned: MealPlan.Dish, _ dish: Cookbook.Dish) -> (instead: [String: String], off: [String]) {
        func isIn(_ food: String) -> Bool { dish.foods.contains { $0.food == food } || dish.instead?[food] != nil }
        let instead = (planned.instead ?? [:]).filter { isIn($0.key) }
        return (instead, PlanPlate.takenOff(planned).filter { isIn($0) || instead.values.contains($0) })
    }

    /// The second half of a pot has in it what the pot has. Grams set by hand stay.
    private static func likePot(_ planned: MealPlan.Dish, _ first: MealPlan.Dish, _ dish: Cookbook.Dish, _ goal: MealPlan.DayGoal,
                                _ table: PlanTable) -> MealPlan.Dish {
        let pot = potOf(first, dish)
        if pot == potOf(planned, dish) { return planned }
        var next = planned
        next.foods.removeAll { pot.off.contains($0.food) || pot.instead[$0.food] != nil }
        let hand = (planned.hand ?? []).filter { key in next.foods.contains { $0.food == key } } + pot.off
        next.hand = hand.isEmpty ? nil : hand
        next.instead = pot.instead.isEmpty ? nil : pot.instead
        return table.weighAgain(next, goal, nil)
    }

    /// Takes out what must not stay: a dish the cookbook no longer has, one that holds something the person now leaves out, one
    /// nobody touched with a food that was hidden since, and the second half of a pot that is no longer cooked. A food nobody
    /// knows stays only while the person eats everything. A dish they chose stays when only what lies next to it is wrong.
    private static func withoutLost(_ plan: MealPlan, _ from: String, _ facts: PlanFacts, _ book: Cookbook) -> MealPlan {
        let table = PlanTable(plan, facts, book), eatsAll = plan.answers.diet == .everything && plan.answers.leaveOut.isEmpty
        var next = plan
        for day in plan.days.keys.filter({ $0 >= from }).sorted(by: PlanNumbers.inOrder) {
            var kept: [String: MealPlan.Dish] = [:]
            for meal in PlanShopping.meals {
                guard var planned = next.days[day]?[meal], let dish = table.dish(planned.dish) else { continue }
                let pot = planned.from.flatMap { from in PlanShopping.meals.compactMap { next.days[from]?[$0] }.first { $0.dish == planned.dish } }
                if planned.from != nil, pot == nil { continue }
                let isChosen = planned.mine == true || planned.hand != nil
                func eats(_ foods: [MealPlan.Portion]) -> Bool {
                    var onPlate = dish
                    onPlate.foods = foods.filter { !eatsAll || book.foods[$0.food] != nil }
                    return PlanEater.mayEat(onPlate, plan.answers, hidden: isChosen ? [] : table.hidden, book)
                }
                if !eats(planned.foods) {
                    let foods = planned.foods.filter { planned.sides?.contains($0.food) != true }
                    guard isChosen, eats(foods) else { continue }
                    planned.foods = foods
                    planned = table.weighAgain(planned, PlanGoal.goalOf(day, meal, facts), nil)
                    guard eats(planned.foods) else { continue }
                }
                if let pot, planned.mine != true, day > from || PlanGoal.stillToCome(day, meal, facts) {
                    kept[meal] = likePot(planned, pot, dish, PlanGoal.goalOf(day, meal, facts), table)
                } else {
                    kept[meal] = planned
                }
            }
            next.days[day] = kept
        }
        return next
    }

    /// The target moved: the dishes stay, their grams follow.
    private static func weighAnew(_ plan: MealPlan, _ from: String, _ facts: PlanFacts, _ book: Cookbook) -> MealPlan {
        let table = PlanTable(plan, facts, book)
        var next = plan
        for day in plan.days.keys where day >= from {
            for meal in facts.enabled where day > from || PlanGoal.stillToCome(day, meal, facts) {
                guard let planned = plan.days[day]?[meal] else { continue }
                next.days[day]?[meal] = table.weighAgain(planned, PlanGoal.goalOf(day, meal, facts), .init(kind: .goalMoved))
            }
        }
        return next
    }

    /// What a box has too much or too little, the empty meals of that day make up for, each as much as it is of them.
    private static func besideBox(_ slot: PlanShelf.Slot, _ wants: [PlanShelf.Slot], _ all: MealPlan, _ facts: PlanFacts, _ book: Cookbook) -> MealPlan.DayGoal {
        let boxes = PlanShopping.meals.compactMap { meal in
            all.days[slot.day]?[meal].flatMap { $0.box == nil ? nil : (aim: PlanGoal.goalOf(slot.day, meal, facts), foods: PlanPlate.totals($0.foods, book)) }
        }
        if boxes.isEmpty { return slot.goal }
        let part = slot.goal.kcal / wants.reduce(0) { $1.day == slot.day ? $0 + PlanGoal.goalOf(slot.day, $1.meal, facts).kcal : $0 }
        func next(_ aim: KeyPath<MealPlan.DayGoal, Double>, _ of: KeyPath<PlanPlate.Totals, Double>) -> Double {
            max(slot.goal[keyPath: aim] / 2, slot.goal[keyPath: aim] + part * boxes.reduce(0) { $0 + $1.aim[keyPath: aim] - $1.foods[keyPath: of] })
        }
        return .init(kcal: next(\.kcal, \.kcal), protein: next(\.protein, \.protein), carbs: next(\.carbs, \.carbs), fat: next(\.fat, \.fat))
    }

    private static func fillWeek(
        _ plan: MealPlan, _ first: String, days: Int, today: Bool, _ boxes: Days, _ facts: PlanFacts, _ book: Cookbook
    ) -> Filled {
        let table = PlanTable(plan, facts, book), answers = plan.answers, enabled = PlanGoal.inTime(facts).map(\.meal)
        let last = PlanNumbers.addDays(first, days - 1)
        let dice = PlanNumbers.Dice(seed: plan.seed &+ 7919 * PlanNumbers.daysBetween("2026-01-01", first))
        let (chosen, region, _) = PlanTable.kitchensAround(answers, book), shelf = PlanShelf(table, first: first)

        // The seven days up to the last one: the limits of a week also count what was planned before.
        var slots: [PlanShelf.Slot] = [], wants: [PlanShelf.Want] = [], dinners: [String: Int] = [:], stops: [String: [[Int]]] = [:]
        for meal in enabled {
            let isDinner = meal == "dinner" || (meal == "post_workout" && !enabled.contains("dinner"))
            stops[meal] = cooking(answers.stop, meal, isDinner: isDinner, days: days, dice)
        }
        let turn = dice.roll(6), all = MealPrep.laid(plan, boxes), eaten = MealPrep.besideBoxes(plan, facts.eaten)
        for i in (days - 7)..<days {
            let day = PlanNumbers.addDays(first, i), yesterday = PlanNumbers.addDays(day, -1)
            for meal in PlanShopping.meals where enabled.contains(meal) {
                let main = PlanLimits.isMain(meal, enabled), goal = PlanGoal.goalOf(day, meal, facts)
                var slot = PlanShelf.Slot(
                    day: day, meal: meal, goal: goal, share: PlanGoal.mealShare(meal, enabled), main: main, light: !main || meal == "breakfast",
                    wanted: kitchen(at: turn + 2 * i + 12 + (meal == "dinner" ? 1 : 0), of: chosen.count)
                )
                let planned = all.days[day]?[meal]
                if let planned {
                    guard let dish = table.dish(planned.dish) else { continue }
                    let plate = PlanPlate.Plate(foods: planned.foods, sides: planned.sides ?? [], totals: PlanPlate.totals(planned.foods, book), hit: .onGoal)
                    let pot = potOf(planned, dish)
                    slot.kept = shelf.option(PlanPlate.changedDish(dish, instead: pot.instead, off: pot.off, book), plate, goal, far: 0, less: false)
                    if planned.box != nil { slot.kept?.packs = [] } // opened on the day of the pot
                } else {
                    if i < 0 || (today && i == 0 && !PlanGoal.stillToCome(day, meal, facts)) || PlanLearn.habit(eaten, meal) != nil { continue }
                    let at = stops[meal]?[i] ?? [0]
                    wants.append(.init(slot: slots.count, same: .init(kind: table.kind(of: meal), stops: at)))
                    if meal == "lunch", answers.stop > 0, at.first == 0, let pot = dinners[yesterday] {
                        // Yesterday may have been cooked before the person left something out.
                        var whole = slots[pot].kept?.dish
                        whole?.foods += slots[pot].kept?.plate.foods ?? []
                        if whole.map({ PlanEater.mayEat($0, answers, hidden: table.hidden, book) }) ?? true { slot.pot = pot }
                    }
                }
                if meal == "dinner", planned?.box == nil { dinners[day] = slots.count } // a box is no pot that is left for tomorrow
                slots.append(slot)
            }
        }

        func filled(_ week: PlanSearch.Week, _ thin: Bool) -> MealPlan {
            var next = plan, isTold = false
            for (i, slot) in slots.enumerated() {
                guard slot.kept == nil, let now = week.served[i] else { continue }
                let from = week.again[i] ? slot.pot.map { slots[$0].day } : nil
                var why: [MealPlan.Reason] = []
                if let from { why.append(.init(kind: .cookTwice, day: from)) }
                if now.home == 0 || (thin && now.home & 1 == 0) { why.append(.init(kind: .secondKitchen, kitchen: now.dish.kitchen)) }
                if let around = PlanGoal.aroundTraining(slot.day, facts) {
                    if slot.meal == around.before { why.append(.init(kind: .trainingDay, part: "before")) }
                    if slot.meal == around.after { why.append(.init(kind: .trainingDay, part: "after")) }
                }
                why += now.plate.learned.map { .init(kind: .yourHand, food: $0) }
                if now.less { why.append(.init(kind: .lessSalt)) }
                if !isTold { why += table.away.map { .init(kind: .swappedAway, food: $0) } }
                isTold = true
                var planned = table.intoPlan(now.dish, now.plate, answers.way, why)
                planned.from = from
                next.days[slot.day, default: [:]][slot.meal] = planned
            }
            next.days = withLeftovers(next.days, first, days, plan, book)
            return next
        }
        func broken(_ plan: MealPlan) -> [PlanLimits.GaveWay] {
            PlanLimits.brokenWeek(MealPrep.laid(plan, boxes), last, facts, book).filter { each in each.day.map { $0 >= first } ?? true }
        }

        let empty = wants.map { slots[$0.slot] }
        for want in wants { slots[want.slot].goal = besideBox(slots[want.slot], empty, all, facts, book) }

        var thin = shelf.stock(&slots, wants, days: days, wide: false, dice)
        var week = PlanSearch.findWeek(slots, shelf, first: first, table, dice)
        if !region.isEmpty, !broken(filled(week, thin)).isEmpty { // the person's own kitchens cannot hold every limit, so the region helps out
            if shelf.stock(&slots, wants, days: days, wide: true, dice) { thin = true }
            let wide = PlanSearch.findWeek(slots, shelf, first: first, table, dice)
            if wide.cost < week.cost { week = wide }
        }
        PlanSearch.lift(slots, &week, table)

        var done = Filled(plan: filled(week, thin))
        done.gaveWay = broken(done.plan)
        for meal in enabled {
            let missing = wants.map { slots[$0.slot] }.filter { $0.meal == meal && done.plan.days[$0.day]?[meal] == nil }
            guard let start = missing.first else { continue }
            done.gaveWay.append(.init(limit: .noDish, day: start.day, meal: meal, amount: 0, aim: Double(missing.count),
                                      helps: PlanLimits.helpsFor(.noDish, plan, facts)))
        }
        let mains = slots.indices.compactMap { i in
            slots[i].kept == nil && slots[i].main && !slots[i].light && !week.again[i] ? week.served[i]?.no : nil
        }
        let different = Set(mains).count
        if thin, different < mains.count {
            done.gaveWay.append(.init(limit: .variety, amount: Double(different), aim: Double(mains.count),
                                      helps: PlanLimits.helpsFor(.variety, plan, facts)))
        }
        return done
    }

    /// Says where a dish uses up what an earlier day left open.
    private static func withLeftovers(_ days: Days, _ first: String, _ count: Int, _ plan: MealPlan, _ book: Cookbook) -> Days {
        var next = days
        var stock = Dictionary(uniqueKeysWithValues: PlanShopping.openPacks(plan, first, book).map { ($0.food, $0) })
        for i in 0..<count {
            let day = PlanNumbers.addDays(first, i)
            for meal in PlanShopping.meals {
                guard let planned = next[day]?[meal], planned.from == nil else { continue }
                var most: PlanShopping.OpenPack?, part = 0.2 // a fifth of a pack is worth a word
                for each in planned.foods {
                    guard let pack = book.foods[each.food]?.pack,
                          let left = PlanShopping.takeFrom(&stock, each.food, each.grams, day, pack) else { continue }
                    let same = PlanShopping.meals.contains { next[left.day]?[$0]?.dish == planned.dish } // its own yoghurt, no news
                    if !same, left.grams / pack.grams >= part { (most, part) = (left, left.grams / pack.grams) }
                }
                guard let most, plan.days[day]?[meal] == nil else { continue }
                next[day]?[meal]?.why = [.init(kind: .leftover, food: most.food, grams: most.grams, day: most.day)] + (planned.why ?? [])
            }
            for each in PlanShopping.potted(plan, day) {
                if let pack = book.foods[each.food]?.pack { PlanShopping.takeFrom(&stock, each.food, each.grams, day, pack) }
            }
        }
        return next
    }
}
