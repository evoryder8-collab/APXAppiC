import XCTest
@testable import APEX

/// shared/cookbook/prep-cases.json holds meal prep, the simple plate and the plan around them to the same answers as the website, which writes it
/// (tools/cookbook/prep-cases.mjs) and checks it in tests/meal-plan-prep.test.ts.
final class MealPrepTests: XCTestCase {
    private typealias Cases = MealPlanCasesTests

    func testEveryCaseGivesWhatTheWebsiteGives() throws {
        let cooking = try XCTUnwrap(Cooking.shared)
        try Cases.check("prep-cases") { try Self.run($0, $1, $2, cooking) ?? Cases.run($0, $1, $2) }
    }

    private static func run(_ call: String, _ given: Cases.Given, _ book: Cookbook, _ cooking: Cooking) throws -> JSONValue? {
        func json(_ value: some Encodable) throws -> JSONValue { try Cases.json(value) }
        func pot() throws -> MealPrep.Pot {
            try MealPrep.pot(XCTUnwrap(book.findDish(given.read("dish"))), given.read("meal"), given.read("count"), given.read("plan"), given.facts(), book, cooking)
        }
        switch call {
        case "keeps":
            return try .array(given.read("dishes", [JSONValue].self).map { each in
                let keeps: MealPrep.Keeps
                if case .string(let id) = each { keeps = try MealPrep.keeps(id, XCTUnwrap(book.findDish(id)).foods, book) } else {
                    let own = try JSONDecoder().decode(Own.self, from: JSONEncoder().encode(each))
                    keeps = MealPrep.keeps(own.id, own.foods, book)
                }
                return try .object(["days": json(keeps.days), "freezes": json(keeps.freezes), "fresh": json(keeps.fresh),
                                    "by": keeps.by.map { try .object(["food": json($0.food), "why": json($0.why)]) } ?? .null])
            })
        case "mostBoxes":
            let meals: [String] = try given.read("meals")
            return try json(given.read("keeps", [Rule].self).map { rule in meals.map { MealPrep.mostBoxes(rule.keeps, $0) } })
        case "stopsAt":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts(), meal: String = try given.read("meal")
            return try .array(given.read("dishes", [String].self).map { id in
                let end = try MealPrep.stopsAt(XCTUnwrap(book.findDish(id)), meal, plan, facts, book)
                return try .object(["count": json(end.count), "why": json(end.why)])
            })
        case "onStove":
            let plan: MealPlan = try given.read("plan"), id: String = try given.read("id")
            let pot = try XCTUnwrap(MealPrep.onStove(XCTUnwrap(plan.batches?.first { $0.id == id }), plan, book, cooking))
            return try .object(["work": json(pot.dish.work), "wait": json(pot.dish.wait), "foods": json(pot.foods), "fresh": json(pot.fresh)])
        case "goodUntil":
            let batch: MealPlan.Batch = try given.read("batch")
            return try json(batch.boxes.map { MealPrep.goodUntil($0, batch, book) })
        case "cookDay":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts(), meals: [String] = try given.read("meals")
            return try json(given.read("days", [String].self).map { day in meals.map { MealPrep.cookDay(plan, $0, today: day, facts, book) } })
        case "split":
            let days: [String] = try given.read("days"), cooked: String = try given.read("cooked")
            return try json(given.read("keeps", [Rule].self).map { MealPrep.split(days, cooked: cooked, $0.keeps) })
        case "pot":
            let pot = try pot()
            return try .object(["work": json(pot.dish.work), "wait": json(pot.dish.wait), "foods": json(pot.foods), "portions": json(pot.portions),
                                "totals": Cases.json(pot.totals), "hit": json(pot.hit.rawValue)])
        case "potMinutes":
            return try .array(given.read("plates", [Double].self).map { plates in
                let all = book.dishes.map { dish in MealPrep.potMinutes(dish, dish.foods.map { .init($0.food, $0.grams * plates) }, book, cooking) }
                return try .object(["work": json(all.reduce(0) { $0 + $1.work }), "wait": json(all.reduce(0) { $0 + $1.wait })])
            })
        case "batchOf": return try json(MealPrep.batch(given.read("id"), pot(), given.read("meal"), on: given.read("day"), count: given.read("count")))
        case "fill":
            let batch: MealPlan.Batch = try given.read("batch")
            return try .array(given.read("weighed", [Double?].self).map { weighed in
                try .object(MealPrep.fill(batch, book, weighed: weighed).mapValues { try .object(["part": json($0.part), "grams": json($0.grams)]) })
            })
        case "cooling": return try json(given.read("batches", [MealPlan.Batch].self).map { MealPrep.cooling($0, book) })
        case "state":
            let batch: MealPlan.Batch = try given.read("batch"), days: [String] = try given.read("days")
            return try json(batch.boxes.map { box in days.map { MealPrep.state(box, batch, $0, book).rawValue } })
        case "notFor":
            let batches: [MealPlan.Batch] = try given.read("batches")
            return try json(given.read("people", [Person].self).map { person in
                var plan = MealPlan(answers: .init(), madeFor: .init(kcal: 0, protein: 0, carbs: 0, fat: 0), seed: 0)
                (plan.answers.diet, plan.answers.leaveOut, plan.answers.kitchens) = (person.diet, person.leaveOut, person.kitchens)
                return batches.map { MealPrep.notFor($0, plan, book) }
            })
        case "next":
            let plan: MealPlan = try given.read("plan"), meals: [String?] = try given.read("meals")
            return try json(given.read("days", [String].self).map { day in meals.map { MealPrep.next(plan, day, book, meal: $0).map(name) } })
        case "eatenAs":
            let plan: MealPlan = try given.read("plan"), today: String = try given.read("today"), meals: [String] = try given.read("meals")
            return try json(given.read("times", [String].self).map { now in
                var facts = try given.facts()
                facts.now = now
                return try meals.map { try MealPrep.eatenAs(XCTUnwrap(MealPrep.next(plan, today, book, meal: $0)), plan, today: today, facts, book) }
            })
        case "eatenOn":
            let batches: [MealPlan.Batch] = try given.read("batches"), today: String = try given.read("today")
            return try json(given.read("times", [String?].self).map { now in
                var facts = try given.facts()
                facts.now = now
                return batches.map { MealPrep.eatenOn($0, today: today, facts) }
            })
        case "prepDays":
            return try json(MealPrep.prepDays(given.read("plan"), from: given.read("from"), given.facts(), book).map { "\($0.day) \($0.meal) \(name($0.at))" })
        case "withBoxes": return try json(MealPrep.withBoxes(given.read("plan"), from: given.read("from"), given.facts(), book).days)
        case "cooked": return try places(MealPrep.cooked(given.read("plan"), given.read("id"), today: given.read("today"), given.facts(), book))
        case "evening":
            let all = try MealPrep.evening(given.read("plan"), today: given.read("today"), given.facts(), book)
            return try .object(["thaw": json(all.thaw.map(name)), "freeze": json(all.freeze.map(name)), "again": json(all.again.map(\.meal))])
        case "boxes":
            var now: MealPlan = try given.read("plan")
            return try .array(given.read("steps", [Step].self).map { step in
                let boxes = (now.batches ?? []).flatMap { batch in batch.boxes.map { MealPrep.BoxAt(batch: batch, box: $0) } }.filter { step.boxes.contains(name($0)) }
                let first = step.boxes[0].split(separator: " ").map(String.init), ref = MealPlan.BoxRef(batch: first[0], id: first[1]), day = step.day ?? ""
                switch step.action {
                case "ate": now = MealPrep.ate(now, ref, on: day, as: step.meal ?? "")
                case "putBack": now = MealPrep.putBack(now, ref)
                case "moved": now = MealPrep.moved(now, boxes, to: step.to ?? "", today: day)
                default: now = MealPrep.putAway(now, boxes, today: day)
                }
                return try places(now)
            })
        case "runsLow":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts()
            return try .array(given.read("days", [String].self).map { day in
                try .array(MealPrep.runsLow(plan, today: day, facts, book).map {
                    try .object(["meal": json($0.meal), "left": json($0.left), "cook": json($0.cook), "batch": json($0.batch.id)])
                })
            })
        case "tidied":
            let plan: MealPlan = try given.read("plan")
            return try json(given.read("days", [String].self).map { MealPrep.tidied(plan, today: $0).batches?.map(\.id) })
        case "withPot":
            let next = try MealPlanFlow.withPot(given.read("plan"), given.read("batch"), today: given.read("today"), given.facts(), book)
            return try .object(["days": json(next.days), "batches": places(next)])
        case "leavesOut":
            let plan: MealPlan = try given.read("plan"), today: String = try given.read("today"), facts = try given.facts()
            var there = plan
            there.answers.leaveOut = try given.read("leaveOut")
            let here = MealPlanFlow.answered(plan, there.answers, today: today, facts, book).plan
            return try .array([here, MealPlanFlow.tended(there, today: today, facts, book).plan].map { next in
                try .object(["pots": json(next.batches?.map(\.id)), "dishes": json(next.days.mapValues { $0.mapValues(\.dish) }),
                             "isSettled": json(MealPlanFlow.tended(next, today: today, facts, book).plan == next)])
            })
        case "listAfterPot":
            let today: String = try given.read("today"), next = try MealPlanFlow.withPot(given.read("plan"), given.read("batch"), today: today, given.facts(), book)
            return try .object(["bought": json(next.bought), "from": json(MealPlanFlow.listStart(next, today: today))])
        case "minutesOf":
            let shown = try MealPrep.withBoxes(given.read("plan"), from: given.read("from"), given.facts(), book)
            return try json(given.read("days", [String].self).map { day in shown.days[day]?.mapValues { MealPlanFlow.minutes($0, shown, book) } })
        case "boxedWeek":
            let facts = try given.facts(), all = try MealPrep.withBoxes(given.read("plan"), from: given.read("from"), facts, book)
            return try .array(PlanLimits.brokenWeek(all, given.read("last"), facts, book).map(Cases.json))
        case "forBoxes":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts(), meal: String = try given.read("meal")
            return try json(given.read("counts", [Int].self).map { count in
                let mine = MealPrep.forBoxes(meal, count, plan, facts, book)
                return mine.dishes.map(\.id) + mine.kitchens.flatMap(\.sides)
            })
        case "recommendBoxes":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts(), meal: String = try given.read("meal"), count: Int = try given.read("count")
            let found = try PlanDay.recommend(plan, given.read("day"), meal, mood: nil, seen: given.read("seen"), facts,
                                              MealPrep.forBoxes(meal, count, plan, facts, book), boxes: count)
            return try .object(["moods": json(found.moods), "pick": Cases.json(found.pick)])
        case "boxHabit":
            let history = try given.history(), meal: String = try given.read("meal")
            return try json([PlanLearn.habit(history, meal), PlanLearn.habit(MealPrep.besideBoxes(given.read("plan"), history), meal)])
        case "simpleDish": return try json(given.read("ids", [String].self).map { said($0, book) })
        case "everySimpleDish":
            return try json(given.read("stops", [Int].self).map { stop in sum(of: everyId(at: stop, book.simple!).compactMap { said($0, book) }) })
        case "simpleName":
            let simple = book.simple!, ids: [String] = try given.read("ids"), all = (0...3).flatMap { everyId(at: $0, simple) }
            var words = try XCTUnwrap(Cookbook.words(.english))
            return try .object(simple.words.mapValues { own in
                words.simple = own
                return try .object(["names": json(ids.map { SimplePlate.simpleName($0, words) }), "every": json(sum(of: all.compactMap { SimplePlate.simpleName($0, words) }))])
            })
        case "simpleParts":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts()
            return try .array(given.read("asks", [Ask].self).map { ask in
                let parts = PlanDay.simpleParts(plan, kitchen: ask.kitchen, stop: ask.stop, facts, book)
                return try .object(["proteins": json(parts.proteins), "sides": json(parts.sides), "greens": json(parts.greens)])
            })
        case "simplePlate":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts(), day: String = try given.read("day"), meal: String = try given.read("meal")
            return try .array(given.read("choices", [Ask].self).map { ask in
                let choice = SimplePlate.Choice(protein: ask.protein ?? "", side: ask.side ?? "", green: ask.green ?? "", kitchen: ask.kitchen, stop: ask.stop)
                return try Cases.json(PlanDay.simplePlate(plan, day, meal, choice, facts, book))
            })
        default: return nil
        }
    }

    /// One line that says everything about a simple plate, as in prep-cases.mjs.
    private static func said(_ id: String, _ book: Cookbook) -> String? {
        guard let dish = SimplePlate.simpleDish(id, book) else { return nil }
        let keeps = MealPrep.keeps(id, dish.foods, book), foods = dish.foods.map { "\($0.food) \(Int(($0.grams * 10).rounded()))" }
        let steps = (dish.steps ?? []).map { "\($0.action) \($0.foods.joined(separator: ",")) \($0.minutes.map(String.init) ?? "") \($0.degrees.map(String.init) ?? "")" }
        let numbers = [dish.stop, dish.score, dish.work, dish.wait, dish.serves].map(String.init), lists = [foods, dish.contains, dish.needs ?? []].map { $0.joined(separator: ",") }
        let marks = [dish.diet ?? "", dish.photo ?? "", "\(dish.alcohol == true)", "\(dish.airFryer == true)", steps.joined(separator: ",")]
        let boxes = ["\(MealPrep.suitsBoxes(dish, book))", String(keeps.days), "\(keeps.freezes)", keeps.fresh.joined(separator: ",")]
        return ([id, dish.kitchen] + numbers + [dish.meal] + lists + marks + boxes).joined(separator: "|")
    }

    private static func everyId(at stop: Int, _ simple: Cookbook.Simple) -> [String] {
        let kitchens = simple.kitchens.keys.sorted()
        return simple.order.filter { simple.proteins[$0] != nil }.flatMap { protein in simple.order.filter { simple.sides[$0] != nil }.flatMap { side in
            simple.order.filter { simple.greens[$0] != nil }.flatMap { green in
                kitchens.map { SimplePlate.Choice(protein: protein, side: side, green: green, kitchen: $0, stop: stop).id }
            }
        } }
    }

    /// One number for many lines (FNV-1a), so that no line can differ.
    private static func sum(of lines: [String]) -> UInt32 { lines.joined(separator: "\n").utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }

    private struct Ask: Decodable { let kitchen: String, stop: Int; var protein: String?, side: String?, green: String? }

    private static func name(_ at: MealPrep.BoxAt) -> String { "\(at.batch.id) \(at.box.id)" }

    private static func places(_ plan: MealPlan) throws -> JSONValue {
        try .array((plan.batches ?? []).map { try .object(["id": Cases.json($0.id), "day": Cases.json($0.day), "boxes": Cases.json($0.boxes)]) })
    }

    private struct Own: Decodable { let id: String, foods: [MealPlan.Portion] }
    private struct Person: Decodable { let diet: MealPlan.Diet, leaveOut: [String], kitchens: [String] }

    private struct Rule: Decodable {
        let days: Int, freezes: Bool

        var keeps: MealPrep.Keeps { .init(days: days, freezes: freezes, fresh: []) }
    }

    private struct Step: Decodable {
        let action: String, boxes: [String], day: String?, meal: String?, to: String?

        enum CodingKeys: String, CodingKey { case action = "do", boxes, day, meal, to }
    }
}
