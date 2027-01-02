import Foundation
import Observation

/// What stands on the plate at one stop.
struct PlateDinner: Sendable {
    let serving: PlateServing
    var reasons: [MealPlan.Reason] = []
    /// The foods of a kitchen's seasoning the person leaves out. A simple plate has salt, pepper and lemon then.
    var without: [String] = []
}

/// One person's table for one meal. Everything here takes some milliseconds, so it runs away from the main actor.
struct PlateRoom: Sendable {
    let table: PlanTable
    let day: String
    let meal: String
    /// Whom the table is set for.
    var eats = PlateEats.myself
    /// The other one, when both eat from one pot.
    var guest: PlanFacts?
    /// The dish of the plan this plate was opened on.
    var planned: MealPlan.Dish?
    /// False once the person tapped another kitchen. Then the plate shows what that one has, and no longer the dish of the plan.
    var isPlanned = true
    var simple = SimplePick()
    let library: [Cookbook.Dish]

    func dinner(at stop: Int) -> PlateDinner? {
        if simple.isOn, let plate = simplePlate(at: stop) { return plate }
        if isPlanned, let planned, let dish = table.dish(planned.dish) {
            if dish.stop == stop {
                guard eats == .myself else { return dinner(PlanPlate.changedDish(dish, planned, table.book)) }
                return table.servePlanned(planned, day, meal).map { PlateDinner(serving: $0, reasons: table.plan.reasons(planned)) }
            }
            if let near = PlanDay.tonight(table.plan, day, meal, stop: stop, table.facts, table.book), let dish = table.dish(near.planned.dish),
               dish.kitchen == "own" || table.plan.answers.kitchens.contains(where: { table.isOf(dish, $0) }) {
                return dinner(dish)
            } // nothing of these kitchens the plan would choose, so what the list has first
        }
        guard let shown = table.dishAt(stop, day, meal) else { return nil }
        return dinner(shown.dish, because: shown.from.map { [.init(kind: .secondKitchen, kitchen: $0)] } ?? [])
    }

    /// What the person can put on a simple plate at this stop, and what lies on it now.
    func parts(_ pick: SimplePick, at stop: Int) -> (all: PlanDay.SimpleParts, chosen: SimplePlate.Choice?) {
        let kitchen = pick.kitchen(table.plan), all = PlanDay.simpleParts(table.plan, kitchen: kitchen, stop: stop, table.facts, table.book)
        return (all, pick.choice(all, kitchen, stop))
    }

    private func simplePlate(at stop: Int) -> PlateDinner? {
        guard let choice = parts(simple, at: stop).chosen else { return nil }
        // The plate the plan has here keeps its grams.
        if let planned, planned.dish == choice.id, eats == .myself, let kept = table.servePlanned(planned, day, meal) {
            return PlateDinner(serving: kept, reasons: table.plan.reasons(planned))
        }
        guard let offer = PlanDay.simplePlate(table.plan, day, meal, choice, table.facts, table.book), let dish = table.dish(offer.planned.dish) else { return nil }
        return PlateDinner(serving: table.serve(dish, day, meal, with: guest), reasons: offer.planned.why ?? [], without: offer.without ?? [])
    }

    func dinner(_ dish: Cookbook.Dish, because: [MealPlan.Reason] = []) -> PlateDinner {
        let serving = serving(dish), chicken = (serving.planned.why ?? []).filter { $0.kind == .plainChicken }
        return PlateDinner(serving: serving, reasons: because.filter { $0.kind != .plainChicken } + chicken)
    }

    /// The dish the plan has here keeps its grams, from wherever it is opened.
    func serving(_ dish: Cookbook.Dish) -> PlateServing {
        if let planned, planned.dish == dish.id, eats == .myself, let kept = table.servePlanned(planned, day, meal) { return kept }
        return table.serve(dish, day, meal, with: guest)
    }
}

/// The plate as the person left it: their choices, and the dinner that follows from them.
@MainActor
@Observable
final class PlateModel {
    struct Picked {
        let dinner: PlateDinner
        let mood: String?
        let seen: [String]
        /// Tapped by the person in the row, and not found by "Recommend me".
        var isOwn = false
    }

    let purpose: PlateView.Purpose
    let facts: PlanFacts
    let book: Cookbook
    let today: String
    private(set) var day: String
    private(set) var meal: String
    private(set) var plan: MealPlan
    /// The answers the plan keeps. `plan` has the kitchens and the way of this plate in them, and those can be for one meal only.
    @ObservationIgnored private var lasting: MealPlan.Answers
    private(set) var stop: Int
    private(set) var eats = PlateEats.myself
    /// What lies on the plate. It stays until the next one is ready, so the plate is never empty in between.
    private(set) var shown: PlateDinner?
    private(set) var picked: Picked?
    private(set) var isLooking = false
    /// "Another one" went past every dish that fits.
    private(set) var isLast = false
    private(set) var room: PlateRoom?
    /// Every dish of the chosen kitchens for this meal.
    var library: [Cookbook.Dish] { room?.library ?? [] }
    /// "Simple plate", for every kitchen.
    private(set) var simple: SimplePick
    /// Dishes that went into the food log from here, with the grams they have there.
    private(set) var logged: [String: PlateServing] = [:]

    /// The kitchens this plate was opened with.
    @ObservationIgnored private var home: [String] = []
    /// By stop. Nil inside means that nothing fits there.
    private var dinners: [Int: PlateDinner?] = [:]
    /// It knows the plan its choices were made on, so every plan that comes back brings its own.
    @ObservationIgnored private var save: (MealPlan) -> Void
    @ObservationIgnored private let keepSimple: (SimplePick) -> Void
    @ObservationIgnored private var laying: Task<Void, Never>?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private let someone = MealPlan.Guest.someone(onPlate: true)

    /// `kitchens` are the ones somebody looks at right now, when they are others than those of the plan.
    init(_ purpose: PlateView.Purpose, _ plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook, today: String, kitchens: [String]? = nil, simple: SimplePick = SimplePick(),
         keepSimple: @escaping (SimplePick) -> Void = { _ in }, save: @escaping (MealPlan) -> Void) {
        (self.purpose, self.plan, self.facts, self.book, self.today, self.save, lasting) = (purpose, plan, facts, book, today, save, plan.answers)
        (self.simple, self.keepSimple) = (simple, keepSimple)
        if case .single(let day, let meal) = purpose {
            (self.day, self.meal) = (day, meal)
            let planned = plan.days[day]?[meal]
            stop = planned.flatMap { book.findDish($0.dish) }?.stop ?? plan.answers.stop
            if let has = planned.flatMap({ SimplePlate.choice($0.dish) }) {
                self.simple = SimplePick(isOn: true, protein: has.protein, side: has.side, green: has.green, isPlain: has.kitchen == "plain")
                if !self.simple.isPlain { self.plan.answers.kitchens = [has.kitchen] }
            } else if let dish = planned.flatMap({ book.findDish($0.dish) }), book.kitchens.contains(where: { $0.id == dish.kitchen }),
                      plan.answers.kitchens.first != PlateKitchens.pure, !plan.answers.kitchens.contains(dish.kitchen) {
                self.plan.answers.kitchens = [dish.kitchen] // so that a tap on the kitchen of the plan brings a dish of it
            }
        } else {
            (day, meal) = (today, ["dinner", "lunch"].first(where: facts.enabled.contains) ?? facts.enabled.first ?? "dinner")
            stop = plan.answers.stop
        }
        stop = min(3, max(0, stop))
        if let kitchens { self.plan.answers.kitchens = kitchens }
        home = self.plan.answers.kitchens
        if purpose == .setUp { self.simple.isOn = false } // a week is filled with the dishes of its kitchens
    }

    /// Sets the table for the first time.
    func open() { if room == nil { lay() } }

    /// The plan came back from outside, with the choices made here or with what another device changed.
    func adopt(_ next: MealPlan, save: @escaping (MealPlan) -> Void) {
        (lasting, self.save) = (next.answers, save)
        var next = next
        if isSingle { (next.answers.kitchens, next.answers.way) = (plan.answers.kitchens, plan.answers.way) }
        guard next != plan else { return }
        if purpose == .setUp, next.days != plan.days { unpick() } // chosen in the library, after the one in the row
        let old = (plan, planned), isWaiting = plan.answers.stop != stop && !isSingle
        plan = next
        if !isSingle, !isWaiting { stop = min(3, max(0, next.answers.stop)) }
        settle()
        // A week that was filled around this plate changes nothing on it.
        if old.0.answers != next.answers || old.0.swaps != next.swaps || old.0.recipes != next.recipes || old.1 != planned { lay() }
    }

    var guest: MealPlan.Guest { plan.answers.guests.first ?? someone }
    var theirs: PlanFacts { facts.of(guest) }
    var isSingle: Bool { if case .single = purpose { true } else { false } }
    var isTonight: Bool { day == today && meal == "dinner" }
    /// The dish of the plan, while this plate is about one meal of it.
    var planned: MealPlan.Dish? { isSingle ? plan.days[day]?[meal] : nil }
    var light: PlateLight {
        let id = shown?.serving.dish.kitchen
        return PlateLight(book.kitchens.first { $0.id == id } ?? book.kitchens.first { $0.id == plan.answers.kitchens.first })
    }
    /// The photos the next move of the finger could ask for.
    var near: [String] { [stop - 1, stop + 1, stop - 2, stop + 2].compactMap { dinners[$0]??.serving.dish.photo } }
    /// The dinners of all four stops, so the page can keep room for the longest name.
    var all: [PlateDinner] { (0...3).compactMap { dinners[$0] ?? nil } }

    // MARK: - Choices

    func move(to next: Int) {
        guard next != stop || picked != nil else { return }
        stop = next
        unpick()
        settle()
        guard !isSingle else { return } // "Tonight only" leaves the plan as it is
        resting?.cancel()
        // The plan hears of it once the hand has rested, because every change is kept and sent.
        resting = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { rest() }
        }
    }

    /// Keeps what the slider says now.
    func rest() {
        resting?.cancel()
        guard !isSingle, plan.answers.stop != stop else { return }
        plan.answers.stop = stop
        keep()
    }

    /// The other meal of the library.
    func turn(to spot: MealPlanFlow.Spot) {
        guard (spot.day, spot.meal) != (day, meal) else { return }
        (day, meal, logged) = (spot.day, spot.meal, [:])
        unpick()
        lay()
    }

    private func keep() {
        var next = plan
        if isSingle { (next.answers.kitchens, next.answers.way) = (lasting.kitchens, lasting.way) }
        save(next)
    }

    func choose(kitchens: [String]) {
        unpick()
        change(isLasting: !isSingle) { $0.kitchens = kitchens }
    }

    func choose(simple next: SimplePick) {
        guard next != simple || picked != nil else { return }
        unpick()
        simple = next
        keepSimple(next)
        lay()
    }

    func choose(_ next: PlateEats) {
        guard next != eats else { return }
        eats = next
        if next != .myself, plan.answers.guests.isEmpty { choose(guest) } else { lay() }
    }

    func choose(_ guest: MealPlan.Guest) { change { $0.guests = [guest] + $0.guests.dropFirst() } }

    func choose(appliances: [String]) {
        unpick()
        change { $0.appliances = appliances }
    }

    func choose(_ way: MealPlan.Way) {
        guard way != plan.answers.way else { return }
        change(isLasting: !isSingle) { $0.way = way }
    }

    private func change(isLasting: Bool = true, _ edit: (inout MealPlan.Answers) -> Void) {
        edit(&plan.answers)
        if !isSingle { plan.answers.stop = stop }
        resting?.cancel()
        if isLasting { keep() }
        lay()
    }

    // MARK: - Ingredients

    /// What the ingredients of a dish open with. One that is in the day already shows the grams it has there.
    func serving(_ dish: Cookbook.Dish) -> PlateServing? {
        if eats != .guest, let known = logged[dish.id] { return known }
        return dish.id == shown?.serving.dish.id ? shown?.serving : room?.serving(dish)
    }

    func added(_ serving: PlateServing, as dish: String) { logged[dish] = serving }

    // MARK: - "Recommend me"

    func moods() async -> [String] {
        let ask = asking
        return await Task.detached(priority: .userInitiated) { ask(nil, []).moods }.value
    }

    /// "Take this one tonight": only this one meal of the plan changes. Whoever plans no week is never asked for their kitchens, so
    /// the plan remembers where this dish came from. `slider` is the stop the library was opened from, or the plan's own.
    func take(_ dish: MealPlan.Dish, at slider: Int? = nil) {
        plan.swaps += room?.table.swappedAway(day, meal, dish) ?? []
        plan.days[day, default: [:]][meal] = dish
        if plan.answers.week == false { (lasting.kitchens, plan.answers.stop) = (plan.answers.kitchens, slider ?? stop) }
        keep()
    }

    // MARK: - The row under the slider

    /// Every dish this simple, the one the app shows by itself in front. The order stays while the person taps through it.
    var row: [Cookbook.Dish] {
        guard let shown else { return [] }
        let first = (dinners[stop] ?? nil)?.serving.dish.id, here = library.filter { $0.stop == shown.serving.dish.stop }
        return here.filter { $0.id == first } + here.filter { $0.id != first }
    }

    /// The stop on the slider, when the dish had to come from another one.
    var askedFor: Int? {
        guard let dish = shown?.serving.dish, dish.stop != stop, picked != nil || (dinners[stop] ?? nil)?.serving.dish.id == dish.id else { return nil }
        return stop
    }

    func pick(_ dish: Cookbook.Dish) {
        guard let room else { return }
        unpick()
        if dish.id != (dinners[stop] ?? nil)?.serving.dish.id { picked = Picked(dinner: room.dinner(dish), mood: nil, seen: [dish.id], isOwn: true) }
        settle()
    }

    /// The dish of the row that goes into the first week, and when it is eaten: the next time that holds no other choice yet.
    var wanted: (spot: MealPlanFlow.Spot, dish: MealPlan.Dish)? {
        guard purpose == .setUp, let picked, picked.isOwn else { return nil }
        var day = MealPlanFlow.nextTime(meal, today, facts).day
        while let there = plan.days[day]?[meal] {
            if there.dish == picked.dinner.serving.dish.id { return nil } // it stands there already
            day = PlanNumbers.addDays(day, 1)
        }
        return (.init(day: day, meal: meal), picked.dinner.serving.chosen(isTonight: false))
    }

    /// Once more before the week is made: what the slider says, and the dish they tapped.
    func finish() {
        rest()
        guard let wanted else { return }
        plan.days[wanted.spot.day, default: [:]][meal] = wanted.dish
        keep()
    }

    func recommend(_ mood: String?, seen: [String]) async {
        guard let room, !isLooking else { return }
        isLooking = true
        let ask = asking, before = asked, found = await Task.detached(priority: .userInitiated) { () -> (PlateDinner, String)? in
            guard let planned = ask(mood, seen).pick?.planned, let dish = room.table.dish(planned.dish) else { return nil }
            return (room.dinner(dish, because: (planned.why ?? []).filter { $0.kind == .leftover }), dish.id)
        }.value
        isLooking = false
        guard before == asked else { return } // they chose something else meanwhile
        guard let (dinner, id) = found else { return isLast = true }
        isLast = false
        picked = Picked(dinner: dinner, mood: mood, seen: seen + [id])
        shown = dinner
    }

    private struct Asked: Equatable {
        var answers: MealPlan.Answers
        let eats: PlateEats
        let simple: SimplePick
    }

    /// What a recommendation is for.
    private var asked: Asked {
        var now = Asked(answers: plan.answers, eats: eats, simple: simple)
        now.answers.stop = stop
        return now
    }

    private var asking: @Sendable (_ mood: String?, _ seen: [String]) -> PlanDay.Recommended {
        var plan = plan
        plan.answers = asked.answers
        let (now, day, meal, facts, book) = (plan, day, meal, eats == .guest ? theirs : facts, book)
        return { PlanDay.recommend(now, day, meal, mood: $0, seen: $1, facts, book) }
    }

    private func unpick() { (picked, isLast) = (nil, false) }

    // MARK: - Laying the table

    /// Works out all four stops, the one on the plate first. The last call wins.
    private func lay() {
        laying?.cancel()
        let (plan, facts, book, day, meal) = (plan, eats == .guest ? theirs : facts, book, day, meal)
        let eats = eats, guest = eats == .both ? theirs : nil, planned = planned, isPlanned = plan.answers.kitchens == home, first = stop, old = picked, simple = simple
        laying = Task { [weak self] in
            let room = await Task.detached(priority: .userInitiated) {
                let table = PlanTable(plan, facts, book)
                return PlateRoom(table: table, day: day, meal: meal, eats: eats, guest: guest, planned: planned, isPlanned: isPlanned, simple: simple, library: table.allFor(meal))
            }.value
            if let old {
                // Another device may leave out something in it meanwhile.
                let again = await Task.detached(priority: .userInitiated) { () -> PlateDinner? in
                    let dish = old.dinner.serving.dish
                    return room.table.listed.contains { $0.id == dish.id } ? room.dinner(dish, because: old.dinner.reasons) : nil
                }.value
                guard !Task.isCancelled, let self else { return }
                if picked?.seen == old.seen { picked = again.map { Picked(dinner: $0, mood: old.mood, seen: old.seen, isOwn: old.isOwn) } }
            }
            var found: [Int: PlateDinner?] = [:]
            for stop in (0...3).sorted(by: { abs($0 - first) < abs($1 - first) }) {
                let dinner = await Task.detached(priority: .userInitiated) { room.dinner(at: stop) }.value
                guard !Task.isCancelled, let self else { return }
                found[stop] = .some(dinner)
                (self.room, self.dinners) = (room, found)
                settle()
            }
        }
    }

    private func settle() {
        if let picked { shown = picked.dinner } else if let known = dinners[stop] { shown = known }
    }
}
