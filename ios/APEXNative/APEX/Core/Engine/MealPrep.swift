import Foundation

/// Cook once, eat for days (docs/MEAL-PREP.md). Every number is counted from the boxes. The same as src/lib/cookbook/prep.ts, where
/// the limits stand with the pages of the food authorities they come from.
enum MealPrep {
    typealias Batch = MealPlan.Batch
    typealias Box = MealPlan.Batch.Box
    typealias Amount = MealPlan.Portion

    /// The rule of every food keeping.json does not name: days in the fridge.
    private static let fridge = 2
    private static let freezer = 90
    /// Once thawed it is eaten within 24 hours, so on the next day at the latest.
    private static let thawed = 1
    /// Rice wants to be cold within one hour, everything else within two. Half an hour is left for the way to the fridge.
    private static let cools = (rice: 60, other: 90)
    static let mostBoxes = 7
    /// A pot nobody cooked by then leaves the plan, and the word about cooking again stops.
    private static let forgotten = 7
    /// As far ahead as boxes are given a day.
    private static let ahead = 28
    /// Minutes around a mealtime that still belong to it.
    private static let atTable = 60

    static let meals = ["breakfast", "lunch", "dinner"]
    private static let me = "me"

    struct Keeps: Equatable, Sendable {
        /// In the fridge. The day after cooking is the first.
        var days: Int
        var freezes: Bool
        /// Not in the box: added on the day.
        var fresh: [String]
        /// What sets the shorter time: a food, or the dish itself, and the key of its reason in keeping.json.
        var by: Reason?

        struct Reason: Equatable, Sendable { var food: String?; var why: String? }
    }

    /// How long a cooked dish keeps in its box. The strictest food decides, and a food nobody knows is the strictest there is.
    static func keeps(_ dish: String, _ foods: [Amount], _ book: Cookbook) -> Keeps {
        let own = book.keeping?.dishes[dish] ?? SimplePlate.simpleKeeps(dish, book), all = foods.map(\.food)
        func isFresh(_ food: String) -> Bool { book.keeping?.foods[food]?.fresh == true || own?.fresh?.contains(food) == true }
        var rules: [(days: Int, freezes: Bool, by: Keeps.Reason)] = [(own?.days ?? fridge, own?.freezes ?? true, .init(why: own?.why))]
        for food in all where !isFresh(food) {
            let rule = book.keeping?.foods[food], isKnown = book.foods[food] != nil
            rules.append((isKnown ? rule?.days ?? fridge : 1, isKnown ? rule?.freezes ?? true : false, .init(food: food, why: isKnown ? rule?.why : nil)))
        }
        let days = min(fridge, rules.map(\.days).min() ?? fridge), freezes = rules.allSatisfy(\.freezes)
        let by = rules.first { freezes ? days < fridge && $0.days == days : !$0.freezes }
        return Keeps(days: days, freezes: freezes, fresh: all.filter(isFresh), by: by?.by)
    }

    /// The first day a box can be eaten: dinner on the day it is cooked, the other meals from the next day on.
    private static func firstDay(_ batch: Batch) -> String { batch.meal == "dinner" ? batch.day : PlanNumbers.addDays(batch.day, 1) }

    /// How many meals one pot is good for. What cannot be frozen ends with its days in the fridge.
    static func mostBoxes(_ keeps: Keeps, _ meal: String) -> Int { keeps.freezes ? mostBoxes : keeps.days + (meal == "dinner" ? 1 : 0) }

    /// Whether a dish suits a big pot and boxes: somebody has read it and said so. Every simple plate that is cooked does.
    static func suitsBoxes(_ dish: Cookbook.Dish, _ book: Cookbook) -> Bool {
        guard let keeping = book.keeping else { return false }
        return keeping.dishes[dish.id] != nil || SimplePlate.simpleKeeps(dish.id, book) != nil
    }

    /// What a box holds of protein and of the meat a week counts.
    private static func box(of dish: Cookbook.Dish, _ goal: MealPlan.DayGoal, _ plan: MealPlan, _ book: Cookbook) -> PlanLimits.Count {
        PlanLimits.countPlate(PlanPlate.servePlate(dish, goal, way: plan.answers.way, sides: [], book: book).foods, book)
    }

    /// What speaks against so many boxes of a dish: a reason of keeping.json, or the meat a week may have.
    private static func against(_ keep: Keeps, _ box: PlanLimits.Count, _ meal: String, _ count: Int) -> String? {
        if mostBoxes(keep, meal) < count { return keep.by?.why ?? "keeps" }
        if box.red * Double(count) > PlanLimits.redMeat { return "red_meat" }
        return box.processed * Double(count) > PlanLimits.processedMeat ? "processed_meat" : nil
    }

    /// Where the slider ends for a dish and this person, and why when that is before seven.
    static func stopsAt(_ dish: Cookbook.Dish, _ meal: String, _ plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook) -> (count: Int, why: String?) {
        let keep = keeps(dish.id, dish.foods, book), box = box(of: dish, eaters(plan, meal, facts)[0].goal, plan, book)
        for count in 1..<mostBoxes { if let why = against(keep, box, meal, count + 1) { return (count, why) } }
        return (mostBoxes, nil)
    }

    /// What each box is eaten on decides where it goes: into the fridge while that is safe, else into the freezer.
    static func split(_ days: [String], cooked: String, _ keeps: Keeps) -> [String] {
        days.map { keeps.freezes && PlanNumbers.daysBetween(cooked, $0) > keeps.days ? "freezer" : "fridge" }
    }

    /// Who gets a box, and what a box should bring: no certain day, so nothing of a workout. Guests eat along at dinner.
    private static func eaters(_ plan: MealPlan, _ meal: String, _ facts: PlanFacts) -> [(id: String, goal: MealPlan.DayGoal)] {
        let along = meal == "dinner" ? plan.answers.guests.eatAlong : []
        return [(me, PlanGoal.mealGoal(facts.goal, meal, facts.enabled))] + along.map { ($0.id.uuidString, PlanGoal.mealGoal($0.day, meal, facts.enabled)) }
    }

    struct Pot: Sendable {
        /// With the minutes of the whole pot. `CookPage` takes it together with `foods`.
        var dish: Cookbook.Dish
        /// Everything the pot takes, and what is added fresh later.
        var foods: [Amount]
        /// One box of each eater.
        var portions: [String: [Amount]]
        var totals: PlanPlate.Totals
        var hit: PlanPlate.Hit
    }

    /// The whole pot: so many boxes for everyone who eats along. Nothing lies next to a box, so the dish has to fit by itself.
    static func pot(_ dish: Cookbook.Dish, _ meal: String, _ count: Int, _ plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook, _ cooking: Cooking) -> Pot {
        let all = eaters(plan, meal, facts)
        let shares = PlanPlate.sharePlate(dish, all.map(\.goal), way: plan.answers.way, sides: [], book: book).shares
        let foods = shares[0].foods.enumerated().map { at, each in Amount(each.food, shares.reduce(0) { $0 + $1.foods[at].grams } * Double(count)) }
        var whole = dish
        (whole.work, whole.wait) = potMinutes(dish, foods, book, cooking)
        return Pot(dish: whole, foods: foods, portions: Dictionary(uniqueKeysWithValues: zip(all.map(\.id), shares.map(\.foods))),
                   totals: shares[0].totals, hit: shares.map(\.hit).max { $0.rawValue < $1.rawValue } ?? .cannot)
    }

    /// So many plates lie side by side in one pan.
    private static let pan = 4.0

    /// The minutes of a recipe are those for the plates it makes (`serves`). For more plates the knife and what is shaped or filled
    /// by hand take longer in step with the amount, and what is turned in the pan needs one more round for every four plates more.
    /// What simmers, boils or bakes takes as long as before.
    static func potMinutes(_ dish: Cookbook.Dish, _ foods: [Amount], _ book: Cookbook, _ cooking: Cooking) -> (work: Int, wait: Int) {
        func weigh(_ all: [Amount]) -> Double { all.reduce(0) { $0 + $1.grams } }
        let serves = Double(max(1, dish.serves)), plates = weigh(foods) / max(1, weigh(dish.foods)), size = max(1, plates / serves)
        let rounds = max(0, Int((plates / pan - 1e-6).rounded(.up)) - Int((serves / pan).rounded(.up)))
        var cutting = 0, other = 0, bowls = 0, turned = 0
        for step in dish.steps ?? book.steps[dish.id] ?? [] {
            guard let action = cooking.actions[step.action] else { continue }
            if action.kind == .board || (action.kind == .bowl && action.empties == true) { cutting += action.hands }
            else if action.kind == .bowl { bowls += action.hands }
            else if action.kind == .pan, let minutes = step.minutes, minutes > 0, minutes <= 10 { other += minutes * 10 }
            else { other += action.hands }
            if action.turns == true { turned += step.minutes ?? 0 }
        }
        // What the pan and the pot leave of the minutes of the dish is cutting and mixing, but never more than all of them.
        let prep = Double(cutting + bowls), left = min(prep * 3, Double(dish.work * 10), max(Double(dish.work * 10 - other), prep / 2))
        let knife = prep > 0 ? left * Double(cutting) / prep : 0, more = Int(PlanNumbers.round(knife * (size - 1) / 10)), again = turned * rounds
        return (dish.work + more, max(dish.wait, dish.work) + more + again)
    }

    /// A pot that waits to be cooked. Its foods are on the shopping list and its boxes have their days already.
    static func batch(_ id: String, _ pot: Pot, _ meal: String, on day: String, count: Int) -> Batch {
        let eaters = [me] + pot.portions.keys.filter { $0 != me }.sorted(by: PlanNumbers.inOrder)
        return Batch(id: id, dish: pot.dish.id, meal: meal, day: day, instead: pot.dish.instead, portions: pot.portions,
                     boxes: eaters.flatMap { of in (1...max(1, count)).map { Box(id: "\(of)-\($0)", of: of, place: "pot") } })
    }

    /// What goes on the stove for a pot of the plan, with the minutes of all of it. What is added on the day is not in it.
    static func onStove(_ batch: Batch, _ plan: MealPlan, _ book: Cookbook, _ cooking: Cooking) -> (dish: Cookbook.Dish, foods: [Amount], fresh: [String])? {
        guard var dish = book.findDish(batch.dish, plan.recipes) else { return nil }
        let fresh = keeps(batch, book).fresh, foods = (batch.portions[me] ?? []).enumerated().map { at, each in
            Amount(each.food, batch.boxes.reduce(0) { sum, box in sum + (batch.portions[box.of].flatMap { $0.indices.contains(at) ? $0[at].grams : nil } ?? 0) })
        }
        (dish.work, dish.wait) = potMinutes(dish, foods, book, cooking)
        return (dish, foods.filter { !fresh.contains($0.food) }, fresh)
    }

    /// Every box of a batch has the same foods.
    static func keeps(_ batch: Batch, _ book: Cookbook) -> Keeps { keeps(batch.dish, batch.portions[me] ?? [], book) }

    /// What goes into each box. `part` is its share of the pot, for whoever has no scale, and `weighed` the grams of the cooked pot.
    static func fill(_ batch: Batch, _ book: Cookbook, weighed: Double? = nil) -> [String: (part: Double, grams: Double?)] {
        let fresh = keeps(batch, book).fresh
        let size = batch.portions.mapValues { $0.reduce(0) { fresh.contains($1.food) ? $0 : $0 + $1.grams } }
        let all = max(1, batch.boxes.reduce(0) { $0 + (size[$1.of] ?? 0) })
        return size.mapValues { size in (size / all, weighed.map { PlanNumbers.round($0 * size / all / 5) * 5 }) }
    }

    /// Minutes until the boxes must be in the fridge or the freezer.
    static func cooling(_ batch: Batch, _ book: Cookbook) -> Int {
        let fresh = keeps(batch, book).fresh
        let hasRice = (batch.portions[me] ?? []).contains { each in
            !fresh.contains(each.food) && (book.foods[each.food] == nil || book.keeping?.foods[each.food]?.why == "bacillus")
        }
        return hasRice ? cools.rice : cools.other
    }

    /// The days a box is still good for: none left is the last day.
    private static func daysLeft(_ box: Box, _ batch: Batch, _ day: String, _ book: Cookbook) -> Int {
        if box.place == "pot" { return freezer }
        if box.place == "freezer" { return freezer - PlanNumbers.daysBetween(batch.day, day) }
        if let moved = box.thawed { return thawed - PlanNumbers.daysBetween(moved, day) }
        return keeps(batch, book).days - PlanNumbers.daysBetween(batch.day, day)
    }

    /// The last day a box is good for where it stands now.
    static func goodUntil(_ box: Box, _ batch: Batch, _ book: Cookbook) -> String {
        PlanNumbers.addDays(batch.day, daysLeft(box, batch, batch.day, book))
    }

    enum State: String, Sendable { case good, last, old }
    /// A box that is too old is never offered.
    static func state(_ box: Box, _ batch: Batch, _ day: String, _ book: Cookbook) -> State {
        let left = daysLeft(box, batch, day, book)
        return left < 0 ? .old : left == 0 ? .last : .good
    }

    /// What the person leaves out by now and these boxes hold: allergens, or else their diet. Empty when they may have them.
    static func notFor(_ batch: Batch, _ plan: MealPlan, _ book: Cookbook) -> [String] {
        let answers = plan.answers, foods = batch.portions[me] ?? []
        if answers.leaveOut.isEmpty, answers.diet == .everything { return [] }
        // Nobody here knows what is in it.
        guard let dish = book.findDish(batch.dish, plan.recipes), foods.allSatisfy({ book.foods[$0.food] != nil }) else {
            return answers.leaveOut.isEmpty ? [answers.diet.rawValue] : answers.leaveOut
        }
        // The label of a dish speaks of the bought chicken. With a plain one in the box it does not count.
        let plain = PlanEater.dishFor(dish, answers, book), isPlain = !foods.contains { plain.instead?[$0.food] != nil }
        var made = isPlain ? plain : dish
        made.foods = foods
        let holds = made.contains + foods.flatMap { book.foods[$0.food]?.tags ?? [] }, left = answers.leaveOut.filter { PlanEater.isLeftOut([$0], holds) }
        var diet = answers
        diet.leaveOut = []
        return !left.isEmpty || PlanEater.mayEat(made, diet, hidden: [], book) ? left : [answers.diet.rawValue]
    }

    struct BoxAt: Equatable, Sendable {
        let batch: Batch
        let box: Box

        var ref: MealPlan.BoxRef { .init(batch: batch.id, id: box.id) }
    }
    private static let places = ["fridge", "freezer", "pot"]

    /// The batches this person may eat from by now.
    static func allowed(_ plan: MealPlan, _ book: Cookbook) -> [Batch] { (plan.batches ?? []).filter { notFor($0, plan, book).isEmpty } }

    /// The boxes of the person that they can still eat on this day. The one to take first comes first: the fridge before the
    /// freezer, and the one with the fewest days left.
    private static func open(_ batches: [Batch], _ day: String, _ book: Cookbook) -> [(at: BoxAt, left: Int)] {
        batches.flatMap { batch in
            batch.boxes.filter { $0.of == me && $0.gone == nil }.map { (at: BoxAt(batch: batch, box: $0), left: daysLeft($0, batch, day, book)) }
        }.filter { $0.left >= 0 }.enumerated().sorted { a, b in
            let one = a.element, two = b.element, (i, j) = (places.firstIndex(of: one.at.box.place) ?? -1, places.firstIndex(of: two.at.box.place) ?? -1)
            if i != j { return i < j }
            if one.left != two.left { return one.left < two.left }
            return one.at.batch.day == two.at.batch.day ? a.offset < b.offset : PlanNumbers.inOrder(one.at.batch.day, two.at.batch.day)
        }.map(\.element)
    }

    /// The box to eat now.
    static func next(_ plan: MealPlan, _ day: String, _ book: Cookbook, meal: String? = nil) -> BoxAt? {
        open(allowed(plan, book), day, book).first { $0.at.box.place != "pot" && (meal == nil || $0.at.batch.meal == meal) }?.at
    }

    struct BoxMeal: Equatable, Sendable {
        let day: String
        let meal: String
        let at: BoxAt
    }

    /// A box was this meal, logged or only marked.
    private static func isEaten(_ plan: MealPlan, _ day: String, _ meal: String) -> Bool {
        plan.batches?.contains { batch in batch.mine.contains { $0.gone?.how == "eaten" && $0.gone?.day == day && ($0.gone?.meal ?? batch.meal) == meal } } == true
    }

    /// The coming meals these boxes are for. What the person chose for a meal goes first, and the box waits for the next day. On its
    /// last day it goes to the next lunch or dinner instead, so that nobody has to throw it away.
    static func prepDays(_ plan: MealPlan, from: String, _ facts: PlanFacts, _ book: Cookbook) -> [BoxMeal] {
        guard plan.batches?.isEmpty == false else { return [] }
        let mine = allowed(plan, book), enabled = PlanGoal.inTime(facts).map(\.meal)
        var found: [BoxMeal] = [], taken = Set<MealPlan.BoxRef>()
        for i in 0..<ahead {
            let day = PlanNumbers.addDays(from, i)
            let boxes = open(mine, day, book).filter { day >= firstDay($0.at.batch) && ($0.at.box.place != "pot" || $0.at.batch.day >= from) }
            let free = enabled.filter { meal in
                let planned = plan.days[day]?[meal]
                return planned?.mine != true && planned?.hand?.isEmpty != false && (i > 0 || PlanGoal.stillToCome(day, meal, facts) && !isEaten(plan, day, meal))
            }
            func take(_ meal: String, _ now: BoxAt) {
                taken.insert(now.ref)
                found.append(BoxMeal(day: day, meal: meal, at: now))
            }
            for meal in free {
                if let now = boxes.first(where: { $0.at.batch.meal == meal && !taken.contains($0.at.ref) }) { take(meal, now.at) }
            }
            guard i == 0 else { continue }
            for meal in free where ["lunch", "dinner"].contains(meal) && !found.contains(where: { $0.meal == meal }) {
                if let last = boxes.first(where: {
                    $0.at.batch.meal != "breakfast" && !free.contains($0.at.batch.meal) && !taken.contains($0.at.ref) && $0.left == 0
                }) { take(meal, last.at) }
            }
        }
        return found
    }

    private static func asMeal(_ at: BoxAt, _ plan: MealPlan) -> MealPlan.Dish {
        .init(dish: at.batch.dish, foods: at.batch.portions[me] ?? [], way: plan.answers.way, from: at.batch.day, instead: at.batch.instead, box: at.ref)
    }

    /// The meals that come out of a box: those that were eaten, where nothing else stands, and the coming ones.
    static func boxDays(_ plan: MealPlan, from: String, _ facts: PlanFacts, _ book: Cookbook) -> [String: [String: MealPlan.Dish]] {
        var days: [String: [String: MealPlan.Dish]] = [:]
        for batch in plan.batches ?? [] {
            for box in batch.boxes where box.of == me {
                guard let gone = box.gone, gone.how == "eaten", case let meal = gone.meal ?? batch.meal, plan.days[gone.day]?[meal] == nil else { continue }
                days[gone.day, default: [:]][meal] = asMeal(.init(batch: batch, box: box), plan)
            }
        }
        for each in prepDays(plan, from: from, facts, book) { days[each.day, default: [:]][each.meal] = asMeal(each.at, plan) }
        return days
    }

    /// The plan with these meals in it.
    static func laid(_ plan: MealPlan, _ boxes: [String: [String: MealPlan.Dish]]) -> MealPlan {
        var next = plan
        for (day, meals) in boxes { next.days[day, default: [:]].merge(meals) { $1 } }
        return next
    }

    /// The plan with the boxes in their meals, for whoever shows, counts or logs it. Never to save.
    static func withBoxes(_ plan: MealPlan, from: String, _ facts: PlanFacts, _ book: Cookbook) -> MealPlan {
        plan.batches?.isEmpty == false ? laid(plan, boxDays(plan, from: from, facts, book)) : plan
    }

    // MARK: - What the person does

    private static func changed(_ plan: MealPlan, _ refs: some Collection<MealPlan.BoxRef>, _ change: (inout Box, Batch) -> Void) -> MealPlan {
        var next = plan
        for (i, batch) in (plan.batches ?? []).enumerated() {
            for (k, box) in batch.boxes.enumerated() where refs.contains(.init(batch: batch.id, id: box.id)) { change(&next.batches![i].boxes[k], batch) }
        }
        return next
    }

    /// "It's cooked": every box gets its place.
    static func cooked(_ plan: MealPlan, _ id: String, today: String, _ facts: PlanFacts, _ book: Cookbook) -> MealPlan {
        guard let at = plan.batches?.firstIndex(where: { $0.id == id }) else { return plan }
        var now = plan
        now.batches?[at].day = today
        guard let batch = now.batches?[at] else { return plan }
        let keep = keeps(batch, book)
        let days = Dictionary(prepDays(now, from: today, facts, book).filter { $0.at.batch.id == id }.map { (number(of: $0.at.box, in: batch), $0.day) }) { first, _ in first }
        return changed(now, batch.boxes.filter { $0.place == "pot" }.map { .init(batch: id, id: $0.id) }) { box, _ in
            // A box without a day waits in the freezer.
            box.place = days[number(of: box, in: batch)].map { split([$0], cooked: today, keep)[0] } ?? (keep.freezes ? "freezer" : "fridge")
        }
    }

    /// "Not cooked yet": the boxes are a pot again, on the day it was planned for.
    static func uncooked(_ plan: MealPlan, _ id: String, on day: String) -> MealPlan {
        var next = plan
        for i in (plan.batches ?? []).indices where next.batches![i].id == id {
            next.batches![i].day = day
            for k in next.batches![i].boxes.indices { (next.batches![i].boxes[k].place, next.batches![i].boxes[k].thawed) = ("pot", nil) }
        }
        return next
    }

    private static func number(of box: Box, in batch: Batch) -> Int { batch.boxes.filter { $0.of == box.of }.firstIndex { $0.id == box.id } ?? 0 }
    /// A box and those of the guests that go with it: the first with the first, and so on.
    static func along(_ at: BoxAt) -> [BoxAt] {
        at.batch.boxes.filter { number(of: $0, in: at.batch) == number(of: at.box, in: at.batch) }.map { BoxAt(batch: at.batch, box: $0) }
    }

    static func find(_ ref: MealPlan.BoxRef, in plan: MealPlan) -> BoxAt? {
        guard let batch = plan.batches?.first(where: { $0.id == ref.batch }), let box = batch.boxes.first(where: { $0.id == ref.id }) else { return nil }
        return BoxAt(batch: batch, box: box)
    }

    private static func withGuests(_ plan: MealPlan, _ ref: MealPlan.BoxRef) -> [MealPlan.BoxRef] { find(ref, in: plan).map(along)?.map(\.ref) ?? [] }

    /// What to do in the evening: tomorrow's boxes go from the freezer into the fridge, and a box nobody will eat in time goes into
    /// the freezer. Rice must be frozen within the hour, and nothing is frozen twice. `again` is what to cook tomorrow, said once.
    static func evening(_ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> (thaw: [BoxAt], freeze: [BoxAt], again: [RunsLow]) {
        let coming = prepDays(plan, from: today, facts, book), tomorrow = PlanNumbers.addDays(today, 1)
        let late = open(allowed(plan, book), today, book).map(\.at).filter { at in
            let keep = keeps(at.batch, book)
            return at.box.place == "fridge" && at.box.thawed == nil && keep.freezes && keep.days == fridge && !coming.contains { $0.at.ref == at.ref }
        }
        return (
            coming.filter { $0.day == tomorrow && $0.at.box.place == "freezer" }.flatMap { along($0.at) }.filter { $0.box.place == "freezer" && $0.box.gone == nil },
            late.flatMap(along).filter { $0.box.place == "fridge" && $0.box.thawed == nil && $0.box.gone == nil },
            runsLow(plan, today: today, facts, book).filter { $0.cook == tomorrow }
        )
    }

    /// Puts boxes somewhere else.
    static func moved(_ plan: MealPlan, _ boxes: [BoxAt], to place: String, today: String) -> MealPlan {
        changed(plan, boxes.map(\.ref)) { box, _ in
            box.place = place
            if place == "fridge" { box.thawed = today }
        }
    }

    /// Without a logged meal: thrown away, given away, or never there.
    static func putAway(_ plan: MealPlan, _ boxes: [BoxAt], today: String) -> MealPlan {
        changed(plan, boxes.map(\.ref)) { box, _ in if box.gone == nil { box.gone = .init(day: today, how: "away") } }
    }

    struct RunsLow: Equatable, Sendable {
        let meal: String
        let left: Int
        /// The day to cook again.
        let cook: String
        let batch: Batch
    }

    /// The meals whose boxes come to an end: three or fewer, and no more than half of the last pot. Cook on the same weekday as last
    /// time when the boxes last until then or when that was the weekday the time before as well, otherwise on the last day that leaves
    /// no gap.
    static func runsLow(_ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> [RunsLow] {
        let coming = prepDays(plan, from: today, facts, book)
        return meals.compactMap { meal in
            let pots = (plan.batches ?? []).filter { $0.meal == meal }.enumerated().sorted {
                $0.element.day == $1.element.day ? $0.offset < $1.offset : PlanNumbers.inOrder($0.element.day, $1.element.day)
            }.map(\.element)
            guard let batch = pots.last, facts.enabled.contains(meal), !batch.boxes.contains(where: { $0.place == "pot" && $0.gone == nil }) else { return nil }
            let left = open(allowed(plan, book), today, book).count { $0.at.batch.meal == meal }, size = batch.boxes.count { $0.of == me }
            let over = batch.boxes.compactMap(\.gone?.day).max() ?? batch.day
            if left > 3 || left * 2 > size || (left == 0 && PlanNumbers.daysBetween(over, today) > forgotten) { return nil }
            let last = coming.last { $0.meal == meal }?.day ?? (isEaten(plan, today, meal) ? today : PlanNumbers.addDays(today, -1)), until = meal == "dinner" ? PlanNumbers.addDays(last, 1) : last
            let isRhythm = pots.dropLast().last.map { PlanNumbers.daysBetween($0.day, batch.day) % 7 == 0 } ?? false
            var cook = PlanNumbers.addDays(batch.day, 7)
            while cook < today { cook = PlanNumbers.addDays(cook, 7) }
            return RunsLow(meal: meal, left: left, cook: isRhythm || cook <= until ? cook : max(until, today), batch: batch)
        }
    }

    /// The day a new pot is suggested for: when the boxes of this meal run out, else the coming Sunday. The person can take any other.
    static func cookDay(_ plan: MealPlan, _ meal: String, today: String, _ facts: PlanFacts, _ book: Cookbook) -> String {
        let sunday = "2027-01-03"
        return runsLow(plan, today: today, facts, book).first { $0.meal == meal }?.cook
            ?? PlanNumbers.addDays(today, (PlanNumbers.daysBetween(today, sunday) % 7 + 7) % 7)
    }

    /// "I ate one": the logged meal takes the box along, and at dinner those of the guests.
    static func ate(_ plan: MealPlan, _ ref: MealPlan.BoxRef, on day: String, as meal: String) -> MealPlan {
        changed(plan, withGuests(plan, ref).filter { meal == "dinner" || $0 == ref }) { box, batch in
            if box.gone == nil { box.gone = .init(day: day, how: "eaten", meal: meal == batch.meal ? nil : meal) }
        }
    }

    /// Which meal of today a box is eaten as. A dinner box at the time of lunch is lunch, as long as nobody logged one.
    static func eatenAs(_ at: BoxAt, _ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> String {
        if let now = facts.now.map(PlanNumbers.minuteOfDay), at.batch.meal != "breakfast", let near = facts.meals.first(where: { each in
            ["lunch", "dinner"].contains(each.meal) && abs(PlanNumbers.minuteOfDay(each.time) - now) <= atTable
                && !facts.eaten.contains { $0.day == today && $0.meal == each.meal }
        }) { return near.meal }
        return prepDays(plan, from: today, facts, book).first { $0.day == today && $0.at.ref == at.ref }?.meal ?? at.batch.meal
    }

    /// The day a box counts for when it is only marked as eaten. Long before today's mealtime it was yesterday's, and the meal of
    /// today keeps its box.
    static func eatenOn(_ batch: Batch, today: String, _ facts: PlanFacts) -> String {
        guard batch.day < today, let now = facts.now, let time = facts.meals.first(where: { $0.meal == batch.meal })?.time,
              PlanNumbers.minuteOfDay(now) < PlanNumbers.minuteOfDay(time) - atTable else { return today }
        return PlanNumbers.addDays(today, -1)
    }

    /// Undo, or a tap on a mark: the box is there again.
    static func putBack(_ plan: MealPlan, _ ref: MealPlan.BoxRef) -> MealPlan { changed(plan, withGuests(plan, ref)) { box, _ in box.gone = nil } }

    /// Without a pot nobody cooked.
    static func tidied(_ plan: MealPlan, today: String) -> MealPlan {
        var next = plan
        next.batches?.removeAll { batch in batch.boxes.contains { $0.place == "pot" } && PlanNumbers.daysBetween(batch.day, today) > forgotten }
        return next
    }

    /// Without the pots that still wait and hold something the person leaves out by now, so that nobody buys or cooks for them. The
    /// answer may come from another device. Boxes that are cooked stay: somebody else can eat them. So does a pot whose dish only a
    /// newer app knows, when its foods are known and hold nothing of it.
    static func withoutWrongPots(_ plan: MealPlan, _ book: Cookbook) -> MealPlan {
        func isNewer(_ batch: Batch) -> Bool {
            !batch.dish.hasPrefix("own:") && book.findDish(batch.dish, plan.recipes) == nil && (batch.portions[me] ?? []).allSatisfy {
                book.foods[$0.food].map { !PlanEater.isLeftOut(plan.answers.leaveOut, $0.tags) } ?? false
            }
        }
        var next = plan
        next.batches?.removeAll { batch in batch.boxes.allSatisfy { $0.place == "pot" } && !notFor(batch, plan, book).isEmpty && !isNewer(batch) }
        return next
    }

    /// What was eaten without the boxes. Five days from one pot are no habit.
    static func besideBoxes(_ plan: MealPlan, _ eaten: [PlanFacts.Eaten]) -> [PlanFacts.Eaten] {
        guard let batches = plan.batches, !batches.isEmpty else { return eaten }
        return eaten.filter { each in
            !batches.contains { batch in batch.boxes.contains { $0.gone?.how == "eaten" && $0.gone?.day == each.day && ($0.gone?.meal ?? batch.meal) == each.meal } }
        }
    }

    /// The cookbook with the dishes so many boxes can be made of, for `recommend`, `alternatives` and the lists: they suit a pot, keep
    /// that long, make a whole meal without anything next to them, and hold no more red and processed meat than a week may.
    static func forBoxes(_ meal: String, _ count: Int, _ plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook) -> Cookbook {
        let goal = eaters(plan, meal, facts)[0].goal
        return Cookbook(foods: book.foods, dishes: book.dishes.filter { dish in
            let keep = keeps(dish.id, dish.foods, book)
            guard (dish.meal == "breakfast") == (meal == "breakfast"), dish.meal != "snack", suitsBoxes(dish, book), mostBoxes(keep, meal) >= count else { return false }
            let box = box(of: dish, goal, plan, book)
            return box.protein >= PlanLimits.mealProtein && against(keep, box, meal, count) == nil
        }, kitchens: book.kitchens.map { .init(id: $0.id, region: $0.region, light: $0.light, sides: []) }, steps: book.steps, actions: book.actions, keeping: book.keeping)
    }
}

extension MealPlan.Batch {
    /// The boxes of the person themselves, without those of the guests.
    var mine: [Box] { boxes.filter { $0.of == "me" } }
    /// Nobody has cooked it yet.
    var isWaiting: Bool { boxes.contains { $0.place == "pot" } }
}
