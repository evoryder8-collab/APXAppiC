import Foundation
import Observation

/// One dish cooked for so many meals, with everything the page says about it.
struct PrepOffer: Sendable {
    struct Potful: Sendable {
        let pot: MealPrep.Pot
        /// Where the person's own boxes go.
        let fridge: Int
        let freezer: Int
        /// The other dishes for so many boxes.
        let others: [Cookbook.Dish]
    }

    let dish: Cookbook.Dish
    /// Where the slider ends, and why when that is before seven.
    let most: Int
    let why: String?
    /// By the number of meals, from two on.
    let potfuls: [Int: Potful]
}

/// One person's pots for one meal. Everything here takes some milliseconds, so it runs away from the main actor.
struct PrepRoom: Sendable {
    enum Wish: Equatable, Sendable { case dish(String), any(mood: String?, seen: [String]) }

    let plan: MealPlan
    let facts: PlanFacts
    let book: Cookbook
    let cooking: Cooking
    let meal: String
    let day: String
    let today: String

    /// The dishes of the person's kitchens that suit boxes, and for how many meals each one is good.
    private func fitting() -> [(dish: Cookbook.Dish, most: Int)] {
        let table = PlanTable(plan, facts, MealPrep.forBoxes(meal, 2, plan, facts, near)), kind = table.kind(of: meal)
        return table.offered.filter { dish in PlanTable.suits(dish, kind) && plan.answers.kitchens.contains { table.isOf(dish, $0) } }
            .map { ($0, MealPrep.stopsAt($0, meal, plan, facts, book).count) }
    }

    /// Pure takes dishes from every kitchen. All others only have their own.
    private var near: Cookbook {
        guard !plan.answers.kitchens.contains("pure") else { return book }
        var near = book
        near.dishes = book.dishes.filter { plan.answers.kitchens.contains($0.kitchen) }
        return near
    }

    func moods(_ count: Int) -> [String] {
        PlanDay.recommend(plan, day, meal, mood: nil, seen: [], facts, MealPrep.forBoxes(meal, count, plan, facts, near), boxes: count).moods
    }

    /// Nil when nothing is left. A kitchen without a dish for so many meals may have one for fewer.
    func offer(_ wish: Wish, _ count: Int) -> PrepOffer? {
        let id: String? = switch wish {
        case .dish(let id): id
        case .any(let mood, let seen):
            (2...max(2, count)).reversed().lazy.compactMap { count in
                PlanDay.recommend(plan, day, meal, mood: mood, seen: seen, facts, MealPrep.forBoxes(meal, count, plan, facts, near), boxes: count).pick?.planned.dish
            }.first
        }
        // The whole book: the plate this was opened from may stand in a kitchen of one evening. And the dish of the last pot may
        // hold what the person leaves out by now.
        let table = PlanTable(plan, facts, book)
        guard let dish = id.flatMap(table.dish), PlanEater.mayEat(dish, plan.answers, hidden: table.hidden, book), MealPrep.suitsBoxes(dish, book) else { return nil }
        let (most, why) = MealPrep.stopsAt(dish, meal, plan, facts, book)
        guard most >= 2 else { return nil }
        let fitting = fitting().filter { $0.dish.id != dish.id }.sorted {
            $0.dish.stop == $1.dish.stop ? $0.dish.score > $1.dish.score : abs($0.dish.stop - plan.answers.stop) < abs($1.dish.stop - plan.answers.stop)
        }
        return PrepOffer(dish: dish, most: most, why: why, potfuls: Dictionary(uniqueKeysWithValues: (2...most).map { count in
            (count, potful(dish, count, others: fitting.filter { $0.most >= count }.map(\.dish)))
        }))
    }

    private func potful(_ dish: Cookbook.Dish, _ count: Int, others: [Cookbook.Dish]) -> PrepOffer.Potful {
        let pot = MealPrep.pot(dish, meal, count, plan, facts, book, cooking), batch = MealPrep.batch("new", pot, meal, on: day, count: count)
        var then = plan, facts = facts
        then.batches = (plan.batches ?? []) + [batch]
        if day != today { facts.now = nil } // a whole day lies ahead
        let boxes = MealPrep.cooked(then, batch.id, today: day, facts, book).batches?.last?.boxes.filter { $0.of == "me" } ?? []
        return .init(pot: pot, fridge: boxes.count { $0.place == "fridge" }, freezer: boxes.count { $0.place == "freezer" }, others: others)
    }
}

/// "Cook once, eat for days" as the person left it: the meal, the dish, how many, and the day to cook.
@MainActor
@Observable
final class PrepModel {
    static let fewest = 2

    let facts: PlanFacts
    let book: Cookbook
    let cooking: Cooking
    let today: String
    private(set) var plan: MealPlan
    private(set) var meal: String
    private(set) var day: String
    /// Where the person put the slider. A dish that keeps for fewer days stops it earlier.
    private(set) var wanted: Int
    /// It stays until the next one is ready, so the plate is never empty in between.
    private(set) var offer: PrepOffer?
    private(set) var isLooking = false
    /// "Another one" went past every dish that fits.
    private(set) var isLast = false
    /// What was asked for in "Recommend me". Nil before that.
    private(set) var picked: (mood: String?, seen: [String])?

    @ObservationIgnored private var isOwnDay = false
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook, _ cooking: Cooking, today: String, meal: String? = nil) {
        (self.plan, self.facts, self.book, self.cooking, self.today) = (plan, facts, book, cooking, today)
        let meals = MealPrep.meals.filter(facts.enabled.contains), first = meal.flatMap { meals.contains($0) ? $0 : nil } ?? meals.last ?? "dinner"
        self.meal = first
        day = MealPrep.cookDay(plan, first, today: today, facts, book)
        wanted = Self.usual(plan, first)
    }

    /// As many as last time, and six for a first pot.
    private static func usual(_ plan: MealPlan, _ meal: String) -> Int {
        let last = plan.batches?.filter { $0.meal == meal }.max { $0.day < $1.day }?.boxes.count { $0.of == "me" } ?? 6
        return min(MealPrep.mostBoxes, max(fewest, last))
    }

    var meals: [String] { MealPrep.meals.filter(facts.enabled.contains) }
    var count: Int { min(wanted, offer?.most ?? wanted) }
    var potful: PrepOffer.Potful? { offer?.potfuls[count] }
    /// The coming seven days.
    var days: [String] { (0..<7).map { PlanNumbers.addDays(today, $0) } }
    var light: PlateLight {
        let id = offer?.dish.kitchen ?? plan.answers.kitchens.first
        return PlateLight(book.kitchens.first { $0.id == id })
    }
    private var room: PrepRoom { PrepRoom(plan: plan, facts: facts, book: book, cooking: cooking, meal: meal, day: day, today: today) }

    /// `dish` is the one on the plate this was opened from, if it suits boxes.
    func open(_ dish: String? = nil) {
        guard offer == nil, !isLooking else { return }
        look(dish.map { .dish($0) } ?? .any(mood: nil, seen: []), orAny: dish != nil)
    }

    func choose(meal next: String) {
        guard next != meal else { return }
        (meal, wanted, picked, isLast) = (next, Self.usual(plan, next), nil, false)
        if !isOwnDay { day = MealPrep.cookDay(plan, next, today: today, facts, book) }
        look(.any(mood: nil, seen: []))
    }

    func choose(kitchens: [String]) {
        guard kitchens != plan.answers.kitchens else { return }
        plan.answers.kitchens = kitchens
        (picked, isLast) = (nil, false)
        look(.any(mood: nil, seen: []))
    }

    func choose(count next: Int) { wanted = min(max(next, Self.fewest), offer?.most ?? MealPrep.mostBoxes) }

    func choose(day next: String) {
        guard next != day else { return }
        (day, isOwnDay) = (next, true)
        if let offer { look(.dish(offer.dish.id)) }
    }

    func choose(_ dish: Cookbook.Dish) {
        isLast = false
        look(.dish(dish.id))
    }

    func moods() async -> [String] {
        let (room, count) = (room, count)
        return await Task.detached(priority: .userInitiated) { room.moods(count) }.value
    }

    func recommend(_ mood: String?) { another(mood, offer.map { [$0.dish.id] } ?? []) }

    /// "Another one"
    func next() { if let picked { another(picked.mood, picked.seen) } }

    private func another(_ mood: String?, _ seen: [String]) {
        picked = (mood, seen)
        look(.any(mood: mood, seen: seen))
    }

    /// The pot that waits to be cooked.
    func batch() -> MealPlan.Batch? {
        potful.map { MealPrep.batch(UUID().uuidString.lowercased(), $0.pot, meal, on: day, count: count) }
    }

    /// "Same again": the last pot once more, on the day the boxes run out. Nil when the dish no longer goes for so many meals.
    func again(_ last: MealPlan.Batch) async -> MealPlan.Batch? {
        let (room, count) = (room, last.mine.count)
        let found = await Task.detached(priority: .userInitiated) { room.offer(.dish(last.dish), count) }.value
        return found?.potfuls[count].map { MealPrep.batch(UUID().uuidString.lowercased(), $0.pot, meal, on: day, count: count) }
    }

    /// The last call wins.
    private func look(_ wish: PrepRoom.Wish, orAny: Bool = false) {
        work?.cancel()
        isLooking = true
        let (room, wanted) = (room, wanted)
        work = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                room.offer(wish, wanted) ?? (orAny ? room.offer(.any(mood: nil, seen: []), wanted) : nil)
            }.value
            guard !Task.isCancelled, let self else { return }
            isLooking = false
            guard let found else {
                if picked == nil { offer = nil } else { isLast = true }
                return
            }
            (offer, isLast) = (found, false)
            if case .any = wish, let picked { self.picked = (picked.mood, picked.seen + [found.dish.id]) }
        }
    }
}
