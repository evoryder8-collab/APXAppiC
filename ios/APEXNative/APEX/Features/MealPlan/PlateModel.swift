import Foundation
import Observation

/// What stands on the plate at one stop.
struct PlateDinner: Sendable {
    let serving: PlateServing
    var reasons: [MealPlan.Reason] = []
    /// The other dishes this simple.
    var more: [Cookbook.Dish] = []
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

    func dinner(at stop: Int) -> PlateDinner? {
        if let planned, let dish = table.dish(planned.dish) {
            if dish.stop == stop {
                guard eats == .myself else { return dinner(PlanPlate.changedDish(dish, planned, table.book)) }
                return table.serving(planned, day, meal).map { PlateDinner(serving: $0, reasons: planned.why ?? [], more: table.more(at: stop, not: dish.id)) }
            }
            if let near = PlanDay.tonight(table.plan, day, meal, stop: stop, table.facts, table.book), let dish = table.dish(near.planned.dish) {
                return dinner(dish)
            }
        }
        guard let shown = table.dish(at: stop, day, meal) else { return nil }
        return dinner(shown.dish, because: shown.from.map { [.init(kind: .secondKitchen, kitchen: $0)] } ?? [])
    }

    func dinner(_ dish: Cookbook.Dish, because: [MealPlan.Reason] = []) -> PlateDinner {
        let serving = table.serving(dish, day, meal, with: guest), chicken = (serving.planned.why ?? []).filter { $0.kind == .plainChicken }
        return PlateDinner(serving: serving, reasons: because.filter { $0.kind != .plainChicken } + chicken, more: table.more(at: dish.stop, not: dish.id))
    }

    /// The meal a dish of the list would be eaten as.
    func meal(of dish: Cookbook.Dish) -> String { dish.meal == "breakfast" || dish.meal == "snack" ? dish.meal : meal }

    func serving(_ dish: Cookbook.Dish) -> PlateServing { table.serving(dish, day, meal(of: dish), with: guest) }
}

/// The plate as the person left it: their choices, and the dinner that follows from them.
@MainActor
@Observable
final class PlateModel {
    struct Picked {
        let dinner: PlateDinner
        let mood: String?
        let seen: [String]
    }

    let purpose: PlateView.Purpose
    let facts: PlanFacts
    let book: Cookbook
    let today: String
    let day: String
    let meal: String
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
    /// Dishes that went into the food log from here, with the grams they have there.
    private(set) var logged: [String: PlateServing] = [:]

    /// By stop. Nil inside means that nothing fits there.
    private var dinners: [Int: PlateDinner?] = [:]
    /// It knows the plan its choices were made on, so every plan that comes back brings its own.
    @ObservationIgnored private var save: (MealPlan) -> Void
    @ObservationIgnored private var laying: Task<Void, Never>?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private let someone = MealPlan.Guest.someone(onPlate: true)

    init(_ purpose: PlateView.Purpose, _ plan: MealPlan, _ facts: PlanFacts, _ book: Cookbook, today: String, save: @escaping (MealPlan) -> Void) {
        (self.purpose, self.plan, self.facts, self.book, self.today, self.save, lasting) = (purpose, plan, facts, book, today, save, plan.answers)
        if case .single(let day, let meal) = purpose {
            (self.day, self.meal) = (day, meal)
            let planned = plan.days[day]?[meal]
            stop = book.dishes.first { $0.id == planned?.dish }?.stop ?? plan.answers.stop
        } else {
            (day, meal) = (today, ["dinner", "lunch"].first(where: facts.enabled.contains) ?? facts.enabled.first ?? "dinner")
            stop = plan.answers.stop
        }
        stop = min(3, max(0, stop))
    }

    /// Sets the table for the first time.
    func open() { if room == nil { lay() } }

    /// The plan came back from outside, with the choices made here or with what another device changed.
    func adopt(_ next: MealPlan, save: @escaping (MealPlan) -> Void) {
        (lasting, self.save) = (next.answers, save)
        var next = next
        if isSingle { (next.answers.kitchens, next.answers.way) = (plan.answers.kitchens, plan.answers.way) }
        guard next != plan else { return }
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

    private func keep() {
        var next = plan
        if isSingle { (next.answers.kitchens, next.answers.way) = (lasting.kitchens, lasting.way) }
        save(next)
    }

    func choose(kitchens: [String]) {
        unpick()
        change(isLasting: !isSingle) { $0.kitchens = kitchens }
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

    /// "Take this one tonight": only this one meal of the plan changes.
    func take(_ dish: MealPlan.Dish) {
        plan.swaps += room?.table.swappedAway(day, meal, dish) ?? []
        plan.days[day, default: [:]][meal] = dish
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
    }

    /// What a recommendation is for.
    private var asked: Asked {
        var now = Asked(answers: plan.answers, eats: eats)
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
        let eats = eats, guest = eats == .both ? theirs : nil, planned = planned, first = stop, old = picked
        laying = Task { [weak self] in
            let room = await Task.detached(priority: .userInitiated) {
                PlateRoom(table: PlanTable(plan, facts, book), day: day, meal: meal, eats: eats, guest: guest, planned: planned)
            }.value
            if let old {
                let again = await Task.detached(priority: .userInitiated) { room.dinner(old.dinner.serving.dish, because: old.dinner.reasons) }.value
                guard !Task.isCancelled, let self else { return }
                if picked?.seen == old.seen { picked = Picked(dinner: again, mood: old.mood, seen: old.seen) }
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
