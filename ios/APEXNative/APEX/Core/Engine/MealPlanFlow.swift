import Foundation

/// What the screens around the plate decide: which meal comes next, when the plan goes on by itself, and what a swap or a break
/// leaves in it. Values in, values out, so all of it runs away from the main actor.
enum MealPlanFlow {
    /// One meal of the plan.
    struct Spot: Hashable, Identifiable, Sendable {
        let day: String
        let meal: String
        var id: String { "\(day) \(meal)" }
    }

    /// With fewer days than this after today, the plan goes on by itself.
    static let daysInFront = 3
    static let week = 7
    /// A meal stands as the next one until this many minutes after its time.
    private static let late = 60

    struct Tended: Equatable, Sendable {
        var plan: MealPlan
        var gaveWay: [PlanLimits.GaveWay] = []
        /// The new last day, when the plan just went on by itself.
        var goesOnUntil: String?
    }

    /// The days of the plan from today on that have a meal.
    static func daysAhead(_ plan: MealPlan, today: String) -> [String] {
        plan.days.filter { $0.key >= today && !$0.value.isEmpty }.keys.sorted()
    }

    /// Brings the plan up to today: the next days when few are left, new grams when the target or lunch was another one, and
    /// nothing the person leaves out by now. Twice in a row changes nothing more. A break ends on its own day, not earlier.
    static func tended(_ before: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> Tended {
        let all = MealPrep.tidied(before, today: today), plan = MealPrep.withoutWrongPots(all, book)
        // Where a pot stood until now the days are empty, which is no break: its boxes count once more.
        var stood = all
        if plan != all { (stood.answers.diet, stood.answers.leaveOut) = (.everything, []) }
        let ahead = daysAhead(plan, today: today), start = fillsFrom(stood, today: today, facts, book)
        let left = ahead.last.map { PlanNumbers.daysBetween(today, $0) } ?? 0, goesOn = left < daysInFront
        let count = goesOn ? max(1, week - PlanNumbers.daysBetween(today, start)) : PlanNumbers.daysBetween(start, ahead.last ?? start) + 1
        let settled = settled(plan, from: start, days: count, today: today, facts, book), next = settled.plan
        // New days after the ones that were there, and nothing else: then the plan went on by itself.
        let last = daysAhead(next, today: today).last, isLonger = ahead.last.map { $0 < last ?? $0 } ?? false
        return Tended(plan: next, gaveWay: settled.gaveWay,
                      goesOnUntil: isLonger && ahead.allSatisfy { plan.days[$0]?.count == next.days[$0]?.count } ? last : nil)
    }

    /// Today, or the day a break ends. A break ends with days the plan filled, so a later day that only holds what the person
    /// chose is none.
    private static func fillsFrom(_ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> String {
        guard let first = daysAhead(plan, today: today).first, plan.days[first]?.values.contains(where: {
            $0.mine != true && $0.hand?.isEmpty != false && !isUnknown($0, plan, book)
        }) == true, !isBoxed(plan, from: today, before: first, facts, book) else { return today }
        return first
    }

    /// Whether these days are empty only because each of their meals has a box, was eaten or is always the same.
    private static func isBoxed(_ plan: MealPlan, from: String, before: String, _ facts: PlanFacts, _ book: Cookbook) -> Bool {
        guard var batches = plan.batches, !batches.isEmpty else { return false }
        // A pot nobody cooked on its day holds no meals any more, but the days it was for are still empty.
        for i in batches.indices { for k in batches[i].boxes.indices where batches[i].boxes[k].place == "pot" { batches[i].boxes[k].place = "freezer" } }
        var stood = plan, known = facts
        (stood.batches, known.now) = (batches, nil)
        let all = MealPrep.withBoxes(stood, from: from, known, book), usual = MealPrep.besideBoxes(plan, facts.eaten)
        return (0..<max(0, PlanNumbers.daysBetween(from, before))).map { PlanNumbers.addDays(from, $0) }.allSatisfy { day in
            facts.enabled.allSatisfy { meal in
                all.days[day]?[meal] != nil || facts.eaten.contains { $0.day == day && $0.meal == meal } || PlanLearn.habit(usual, meal) != nil
            }
        }
    }

    /// The plan with new answers. Its days are filled again in the same step, so a dish with something the person just left out is
    /// never seen again. What was eaten today stays, and so does what they chose, as far as they may still eat it. The other way to
    /// weigh, tailored or original, keeps every dish. Someone else at dinner, or one tool more, leaves the week as it is.
    static func answered(_ plan: MealPlan, _ answers: MealPlan.Answers, today: String, _ facts: PlanFacts, _ book: Cookbook) -> PlanWeek.Filled {
        var next = plan
        next.answers = answers
        if PlanTools.keepsDishes(plan.answers, answers) {
            guard answers.way != plan.answers.way else { return .init(plan: next) }
            let table = PlanTable(next, facts, book)
            for (spot, planned) in toCome(plan, today: today, facts) where !isUnknown(planned, plan, book) {
                var planned = planned
                planned.way = answers.way
                next.days[spot.day]?[spot.meal] = table.weighAgain(planned, PlanGoal.goalOf(spot.day, spot.meal, facts), nil)
            }
            return .init(plan: next)
        }
        // Nobody here can say whether an unknown dish holds what the person leaves out from now on.
        let isStricter = answers.diet != plan.answers.diet || !Set(answers.leaveOut).isSubset(of: plan.answers.leaveOut)
        return refilled(plan, next, today: today, facts, book, isStricter: isStricter)
    }

    /// The coming days of `next` filled again, except for what was eaten and what the person chose.
    private static func refilled(
        _ plan: MealPlan, _ next: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook, isStricter: Bool = false
    ) -> PlanWeek.Filled {
        var next = MealPrep.withoutWrongPots(next, book)
        let kept = PlanWeek.clearPlan(plan, from: today)
        for (spot, planned) in toCome(plan, today: today, facts)
        where isUnknown(planned, plan, book) ? isStricter : kept.days[spot.day]?[spot.meal] == nil {
            next.days[spot.day]?[spot.meal] = nil
        }
        next.days = next.days.filter { !$0.value.isEmpty }
        let start = fillsFrom(plan, today: today, facts, book), last = daysAhead(plan, today: today).last ?? today
        return settled(next, from: start, days: max(week - PlanNumbers.daysBetween(today, start), PlanNumbers.daysBetween(start, last) + 1), today: today, facts, book)
    }

    /// Seven days around what was chosen, for whichever day that was.
    static func wholeWeek(_ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> PlanWeek.Filled {
        var answers = plan.answers
        answers.week = true
        return answered(plan, answers, today: today, facts, book)
    }

    /// The same for a plan that a screen was `opened` with and hands back changed. A dish and the swaps in it stay as well, as far as
    /// the new answers allow it.
    static func answered(_ now: MealPlan, from opened: MealPlan, to next: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> PlanWeek.Filled {
        let merged = PlanMerge.plan(from: opened, to: next, onto: now, book: book)
        var before = merged
        before.answers = now.answers
        return answered(before, merged.answers, today: today, facts, book)
    }

    /// What is crossed off was bought before this pot was planned, so its foods are open again. A pot after the end of the running
    /// list needs a new one.
    private static func list(for batch: MealPlan.Batch, _ plan: MealPlan, today: String, _ book: Cookbook) -> [String: [String]] {
        let list = listStart(plan, today: today)
        if PlanNumbers.daysBetween(list, batch.day) >= week { return newList(plan, today: today).bought }
        let foods = Set(batch.portions.values.joined().map { book.foods[$0.food]?.buyAs ?? $0.food })
        let left = (plan.bought[list] ?? []).filter { !foods.contains($0) }
        var bought = plan.bought
        bought[list] = left.isEmpty ? nil : left
        return bought
    }

    /// A big pot joins the plan. The other meals stay, unless a limit of the week breaks next to the boxes.
    static func withPot(_ plan: MealPlan, _ batch: MealPlan.Batch, today: String, _ facts: PlanFacts, _ book: Cookbook) -> MealPlan {
        var next = plan
        next.bought = list(for: batch, plan, today: today, book)
        next.batches = (plan.batches ?? []) + [batch]
        let stays = tended(next, today: today, facts, book)
        if stays.gaveWay.isEmpty { return stays.plan }
        let anew = refilled(next, next, today: today, facts, book)
        return anew.gaveWay.count < stays.gaveWay.count ? anew.plan : stays.plan
    }

    /// The empty meals filled, and today around what was eaten.
    private static func settled(_ plan: MealPlan, from start: String, days: Int, today: String, _ facts: PlanFacts, _ book: Cookbook) -> PlanWeek.Filled {
        var known = facts
        if start != today { known.now = nil }
        var done = filled(plan, from: start, days: days, known, book)
        guard start == today else { return done }
        done.plan = PlanDay.bend(done.plan, today, eaten: facts.eaten, facts, book)
        // What was eaten today has moved the rest of the day by now, so its calories are no longer the ones that were counted.
        if facts.eaten.contains(where: { $0.day == today }) { done.gaveWay.removeAll { $0.day == today && $0.limit == .kcal } }
        return done
    }

    /// Every planned meal from now on.
    private static func toCome(_ plan: MealPlan, today: String, _ facts: PlanFacts) -> [(spot: Spot, planned: MealPlan.Dish)] {
        daysAhead(plan, today: today).flatMap { day in
            (plan.days[day] ?? [:]).filter { day != today || PlanGoal.stillToCome(day, $0.key, facts) }.map { (Spot(day: day, meal: $0.key), $0.value) }
        }
    }

    // MARK: - What stands in a meal

    /// What stands in one meal of a day. Every screen asks here, so none can forget a case. `Usual` is what the person always
    /// has, in the form of the screen.
    enum There<Usual> {
        case planned(MealPlan.Dish), unknown(MealPlan.Dish), usual(Usual)
    }

    static func there<Usual>(_ plan: MealPlan, _ spot: Spot, usual: [String: Usual], _ book: Cookbook) -> There<Usual>? {
        if let planned = plan.days[spot.day]?[spot.meal] { return isUnknown(planned, plan, book) ? .unknown(planned) : .planned(planned) }
        return usual[spot.meal].map { .usual($0) }
    }

    // MARK: - What this version does not know

    /// A dish or a food that a newer version of the app, or a scan on another phone, brought into the plan.
    static func isUnknown(_ planned: MealPlan.Dish, _ plan: MealPlan, _ book: Cookbook) -> Bool {
        guard book.findDish(planned.dish, plan.recipes) != nil else { return !planned.dish.hasPrefix("own:") } // a deleted recipe is known
        return planned.foods.contains { book.foods[$0.food] == nil }
    }

    /// `fillPlan` around the meals this version does not know: they are not weighed, not replaced and not thrown away. Only a food
    /// nobody knows goes as soon as the person leaves something out.
    private static func filled(_ plan: MealPlan, from: String, days: Int, _ facts: PlanFacts, _ book: Cookbook) -> PlanWeek.Filled {
        var known = plan, unknown: [(Spot, MealPlan.Dish)] = []
        let eatsAll = plan.answers.diet == .everything && plan.answers.leaveOut.isEmpty
        for (day, meals) in plan.days where day >= from {
            for (meal, planned) in meals
            where isUnknown(planned, plan, book) && (eatsAll || planned.foods.allSatisfy { book.foods[$0.food] != nil }) {
                unknown.append((Spot(day: day, meal: meal), planned))
                known.days[day]?[meal] = nil
            }
        }
        var filled = PlanWeek.fillPlan(known, from: from, days: days, facts, book)
        // The dinner `fillPlan` thought of for this place is never cooked, so its second half is a lunch of its own.
        for (spot, planned) in unknown where spot.meal == "dinner" {
            let again = PlanNumbers.addDays(spot.day, 1)
            guard var lunch = filled.plan.days[again]?["lunch"], lunch.from == spot.day, lunch.dish != planned.dish else { continue }
            lunch.from = nil
            lunch.why?.removeAll { $0.kind == .cookTwice }
            if lunch.why?.isEmpty == true { lunch.why = nil }
            filled.plan.days[again]?["lunch"] = lunch
        }
        for (spot, planned) in unknown { filled.plan.days[spot.day, default: [:]][spot.meal] = planned }
        return filled
    }

    /// The next meal of the plan, today or on the first day that has one.
    static func next(_ plan: MealPlan, today: String, _ facts: PlanFacts, onlyMain: Bool = false) -> Spot? {
        let now = facts.now.map(PlanNumbers.minuteOfDay) ?? 0
        for day in daysAhead(plan, today: today) {
            let meal = PlanGoal.inTime(facts).first {
                plan.days[day]?[$0.meal] != nil && (!onlyMain || PlanLimits.isMain($0.meal, facts.enabled))
                    && (day != today || PlanGoal.stillToCome(day, $0.meal, facts) && PlanNumbers.minuteOfDay($0.time) >= now - late)
            }
            if let meal { return Spot(day: day, meal: meal.meal) }
        }
        return nil
    }

    /// The next main meal of today, a breakfast too, or the last one when all are over. What a question is set to, for the person to change.
    static func nextMain(_ today: String, _ facts: PlanFacts) -> String {
        let mains = PlanGoal.inTime(facts).map(\.meal).filter { PlanLimits.isMain($0, facts.enabled) }
        return mains.first { PlanGoal.stillToCome(today, $0, facts) } ?? mains.last ?? "dinner"
    }

    /// When this meal is eaten next: today, or tomorrow when it is over.
    static func nextTime(_ meal: String, _ today: String, _ facts: PlanFacts) -> Spot {
        Spot(day: PlanGoal.stillToCome(today, meal, facts) ? today : PlanNumbers.addDays(today, 1), meal: meal)
    }

    /// The meals of one day in the order they are eaten.
    static func meals(_ plan: MealPlan, _ day: String, _ facts: PlanFacts) -> [Spot] {
        PlanGoal.inTime(facts).map(\.meal).filter { plan.days[day]?[$0] != nil }.map { Spot(day: day, meal: $0) }
    }

    /// Hands-on minutes of one meal with the tools at home. A box is only warmed, but the meal of the day its pot is cooked on takes
    /// the whole pot. Nil for a recipe of the person, whose minutes nobody knows.
    static func minutes(_ planned: MealPlan.Dish, _ plan: MealPlan, _ book: Cookbook) -> Int? {
        guard planned.from != nil else { return PlanTools.cooked(planned.dish, plan, book)?.work }
        guard let at = planned.box.flatMap({ MealPrep.find($0, in: plan) }), at.batch.isWaiting,
              plan.days[at.batch.day]?.values.contains(where: { $0.box == planned.box }) == true, let cooking = Cooking.shared else { return 2 }
        return MealPrep.onStove(at.batch, plan, book, cooking)?.dish.work
    }

    /// The meal that finishes the pot of this one, a day or two later.
    static func again(_ plan: MealPlan, _ spot: Spot) -> Spot? {
        guard let cooked = plan.days[spot.day]?[spot.meal], cooked.from == nil else { return nil }
        for day in [1, 2].map({ PlanNumbers.addDays(spot.day, $0) }) {
            if let meal = PlanShopping.meals.first(where: { plan.days[day]?[$0].map { $0.from == spot.day && $0.dish == cooked.dish } == true }) {
                return Spot(day: day, meal: meal)
            }
        }
        return nil
    }

    // MARK: - What the person does

    static func placed(_ plan: MealPlan, _ spot: Spot, _ dish: MealPlan.Dish) -> MealPlan {
        var next = plan
        next.days[spot.day, default: [:]][spot.meal] = dish
        return next
    }

    /// Nothing comes back for it in a plan without a week, which holds only what the person chose.
    static func takenOut(_ plan: MealPlan, _ spot: Spot) -> MealPlan {
        var next = plan
        next.days[spot.day]?[spot.meal] = nil
        if next.days[spot.day]?.isEmpty == true { next.days[spot.day] = nil }
        return next
    }

    /// Another dish for good reason: after the second time the plan stops offering the old one.
    static func swapped(_ plan: MealPlan, _ spot: Spot, to dish: MealPlan.Dish) -> MealPlan {
        var next = placed(plan, spot, dish)
        if let old = plan.days[spot.day]?[spot.meal]?.dish, old != dish.dish {
            next.swaps.append(.init(day: spot.day, meal: spot.meal, dish: old, food: nil))
        }
        return next
    }

    /// Something that was swapped away may come again.
    static func broughtBack(_ plan: MealPlan, food: String? = nil, dish: String? = nil) -> MealPlan {
        var next = plan
        next.swaps.removeAll { $0.food?.isEmpty == false ? $0.food == food : $0.dish == dish }
        return next
    }

    /// No meals from today on, and the plan starts again after `days`.
    static func paused(_ plan: MealPlan, today: String, days: Int, _ facts: PlanFacts, _ book: Cookbook) -> PlanWeek.Filled {
        let back = PlanNumbers.addDays(today, days)
        var next = plan, known = facts
        next.days = plan.days.filter { $0.key < today || $0.key >= back }
        known.now = nil
        return filled(next, from: back, days: week, known, book)
    }

    /// The day the plan starts again, during a break: today has nothing although there is still something to eat. A meal that is
    /// empty because the person always has the same there, or a box, is no break. Whoever plans no week has none.
    static func startsAgain(_ plan: MealPlan, today: String, _ facts: PlanFacts) -> String? {
        if plan.answers.week == false { return nil }
        let eaten = MealPrep.besideBoxes(plan, facts.eaten)
        guard let first = daysAhead(plan, today: today).first(where: { plan.days[$0]?.values.contains { $0.box == nil } == true }), first > today,
              facts.enabled.contains(where: {
                  PlanGoal.stillToCome(today, $0, facts) && plan.days[today]?[$0] == nil && PlanLearn.habit(eaten, $0) == nil
              }) else { return nil }
        return first
    }

    /// Whether this day lies in a break. A dish taken there would end it, because the plan is filled from its first day on.
    static func isInBreak(_ plan: MealPlan, _ day: String, today: String, _ facts: PlanFacts) -> Bool {
        startsAgain(plan, today: today, facts.withoutTime).map { day < $0 } ?? false // late in the evening it is still one
    }

    /// The break ends now. The days that were planned for later stay.
    static func resumed(_ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> PlanWeek.Filled {
        guard let first = daysAhead(plan, today: today).first, first > today else { return .init(plan: plan) }
        return settled(plan, from: today, days: PlanNumbers.daysBetween(today, first), today: today, facts, book)
    }

    // MARK: - Own recipes

    /// The next meal this recipe is for. Without a week it is the next time that meal is eaten.
    static func placeFor(_ recipe: MealPlan.Recipe, in plan: MealPlan, today: String, _ facts: PlanFacts) -> Spot? {
        if plan.answers.week == false { return facts.enabled.contains(recipe.meal) ? nextTime(recipe.meal, today, facts) : nil }
        for day in daysAhead(plan, today: today) where day != today || PlanGoal.stillToCome(day, recipe.meal, facts) {
            if plan.days[day]?[recipe.meal] != nil { return Spot(day: day, meal: recipe.meal) }
        }
        return nil
    }

    /// The line nobody found a food for, when it alone keeps this recipe off the table: it may hold what the person leaves out.
    static func lineInTheWay(_ recipe: MealPlan.Recipe, _ answers: MealPlan.Answers, _ book: Cookbook) -> String? {
        var known = PlanTable.ownDish(recipe)
        guard !PlanEater.mayEat(known, answers, hidden: [], book) else { return nil }
        known.unknown = nil
        return PlanEater.mayEat(known, answers, hidden: [], book) ? recipe.unknown?.first : nil
    }

    /// A changed recipe is weighed anew where it already stands in the week. Grams set by hand and replaced foods stay, unless
    /// their food left the recipe.
    static func withRecipe(_ plan: MealPlan, _ recipe: MealPlan.Recipe, today: String, _ facts: PlanFacts, _ book: Cookbook) -> MealPlan {
        var next = plan
        guard let known = plan.recipes.firstIndex(where: { $0.id == recipe.id }) else {
            next.recipes.append(recipe)
            return next
        }
        next.recipes[known] = recipe
        let table = PlanTable(next, facts, book), kept = Set(recipe.foods.map(\.food))
        let left = Set(plan.recipes[known].foods.map(\.food)).subtracting(kept)
        for (spot, planned) in toCome(plan, today: today, facts) where planned.dish == PlanTable.ownDish(recipe).id {
            var planned = planned
            let instead = planned.instead?.filter { !left.contains($0.key) }, gone = Set((planned.instead ?? [:]).values)
                .subtracting((instead ?? [:]).values).union(left).subtracting(kept)
            let hand = planned.hand?.filter { !gone.contains($0) }
            planned.instead = instead?.isEmpty == true ? nil : instead
            planned.hand = hand?.isEmpty == true ? nil : hand
            next.days[spot.day]?[spot.meal] = table.weighAgain(planned, PlanGoal.goalOf(spot.day, spot.meal, facts), nil)
        }
        return next
    }

    /// Its planned meals stay until `tended` puts another dish there. Days emptied here would look like a break.
    static func withoutRecipe(_ plan: MealPlan, _ recipe: String) -> MealPlan {
        var next = plan
        next.recipes.removeAll { $0.id == recipe }
        return next
    }

    // MARK: - The shop

    /// The first day of the list the person is working on. A list started on Wednesday is the same list on Friday.
    static func listStart(_ plan: MealPlan, today: String) -> String {
        plan.bought.filter { !$0.value.isEmpty && $0.key <= today && PlanNumbers.daysBetween($0.key, today) < week }.keys.max() ?? today
    }

    /// A fresh list from today. What was crossed off the old one is at home by now.
    static func newList(_ plan: MealPlan, today: String) -> MealPlan {
        var next = plan
        next.bought = plan.bought.filter { $0.key >= today }
        return next
    }

    static func crossed(_ plan: MealPlan, _ food: String, on list: String) -> MealPlan {
        var next = plan, bought = plan.bought[list] ?? []
        if let known = bought.firstIndex(of: food) { bought.remove(at: known) } else { bought.append(food) }
        next.bought[list] = bought.isEmpty ? nil : bought
        return next
    }

    /// The plan as the shop sees it: what was eaten in place of a planned meal is what left the cupboard, and who eats dinner with
    /// the person needs a share of it. From the first day of a `list` on, a food nobody had planned is not bought afterwards.
    static func forTheShop(_ plan: MealPlan, list: String? = nil, _ facts: PlanFacts, _ book: Cookbook) -> MealPlan {
        var next = plan, eaten: [Spot: [MealPlan.Portion]] = [:]
        for each in facts.eaten where !each.foods.isEmpty {
            if let meal = each.meal { eaten[Spot(day: each.day, meal: meal), default: []] += each.foods.filter { book.foods[$0.food] != nil } }
        }
        for (spot, foods) in eaten {
            guard let planned = plan.days[spot.day]?[spot.meal] else { continue }
            let isOnList = list.map { spot.day >= $0 } ?? false
            next.days[spot.day]?[spot.meal]?.foods = isOnList ? foods.filter { food in planned.foods.contains { $0.food == food.food } } : foods
        }
        let guests = plan.answers.guests.eatAlong
        guard !guests.isEmpty else { return next }
        for (day, meals) in next.days {
            guard let dinner = meals["dinner"] else { continue }
            let share = share(of: guests, day, facts)
            next.days[day]?["dinner"]?.foods = dinner.foods.map { .init($0.food, $0.grams * share) }
        }
        return next
    }

    /// The dinner for everybody at the table, counted in plates of this person.
    private static func share(of guests: [MealPlan.Guest], _ day: String, _ facts: PlanFacts) -> Double {
        let mine = PlanGoal.goalOf(day, "dinner", facts).kcal
        return guests.reduce(1) { $0 + PlanGoal.goalOf(day, "dinner", facts.of($1)).kcal / max(1, mine) }
    }

    /// Everything that is cooked at once: the plan holds the person's own plate, but whoever eats dinner along takes from the same pot, and
    /// so does the later meal that finishes it.
    static func pot(_ plan: MealPlan, _ spot: Spot, _ dish: MealPlan.Dish, _ facts: PlanFacts, _ book: Cookbook) -> (dish: MealPlan.Dish, plates: Int) {
        guard let planned = plan.days[spot.day]?[spot.meal], planned.dish == dish.dish, planned.from == nil else { return (dish, 1) }
        let guests = spot.meal == "dinner" ? plan.answers.guests.eatAlong : [], later = again(plan, spot).flatMap { plan.days[$0.day]?[$0.meal] }
        guard !guests.isEmpty || later != nil else { return (dish, 1) }
        let share = share(of: guests, spot.day, facts)
        // What lies next to it is not cooked, so the later meal brings its own.
        let kept = later?.foods.filter { later?.sides?.contains($0.food) != true } ?? []
        var whole = dish
        whole.foods = dish.foods.map { each in
            let grams = each.grams * share + (kept.first { $0.food == each.food }?.grams ?? 0), food = book.foods[each.food]
            // Nobody weighs 329 g or boils three and a half eggs.
            let step = food?.whole == true ? food?.unitGrams ?? 1 : food?.step ?? 1
            return .init(each.food, grams < step ? grams : PlanNumbers.round(grams / step) * step)
        }
        return (whole, 1 + guests.count + (later == nil ? 0 : 1))
    }

    // MARK: - The evening before

    struct Ahead: Equatable, Sendable {
        enum What: String, Sendable { case soak, marinate, start }
        let dish: String
        let what: What
        /// Keys of the foods that go into water or into the marinade.
        let foods: [String]
    }

    /// What tomorrow's dishes and pots need tonight.
    static func aheadOf(_ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> [Ahead] {
        let tomorrow = PlanNumbers.addDays(today, 1)
        let pots = MealPrep.allowed(plan, book).filter { $0.day == tomorrow && $0.isWaiting }.map {
            MealPlan.Dish(dish: $0.dish, foods: $0.portions["me"] ?? [], way: plan.answers.way, instead: $0.instead)
        }
        return (meals(plan, tomorrow, facts).compactMap { plan.days[tomorrow]?[$0.meal] }.filter { $0.from == nil } + pots).compactMap { planned in
            guard let dish = PlanTools.cooked(planned.dish, plan, book) else { return nil }
            let steps = PlanTools.stepsFor(dish, planned, book)
            guard PlanTools.isOvernight(steps) else { return nil }
            guard let step = steps.first(where: { $0.action.hasSuffix("_overnight") }), !step.foods.isEmpty else {
                return Ahead(dish: dish.id, what: .start, foods: [])
            }
            return Ahead(dish: dish.id, what: step.action == "soak_overnight" ? .soak : .marinate, foods: step.foods)
        }
    }

    /// The meal whose share of the day no plate can hold, because one plate never carries more than half of it.
    static func halfADay(_ facts: PlanFacts) -> String? {
        facts.enabled.first { MealBlocks.guideShare(for: $0, among: facts.enabled) > 0.5 + 1e-6 }
    }

    /// The simplest dinner after a short night, asked for once: not when tonight is simple already or was chosen.
    static func asksForSimple(_ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> Bool {
        guard let dinner = plan.days[today]?["dinner"], dinner.mine != true, dinner.from == nil, PlanGoal.stillToCome(today, "dinner", facts),
              let dish = book.findDish(dinner.dish) else { return false }
        return dish.stop > 0
    }
}
