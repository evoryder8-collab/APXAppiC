import XCTest
@testable import APEX

/// shared/cookbook/cases.json holds the engines of the website and of the iPhone to the same answers, gram for gram. The website
/// writes it (tools/cookbook/cases.mjs) and checks it in tests/meal-plan-cases.test.ts.
final class MealPlanCasesTests: XCTestCase {
    struct File: Decodable {
        let books: [String: JSONValue]
        let cases: [Case]
    }

    struct Case: Decodable {
        let name: String
        let call: String
        let book: String?
        let given: JSONValue
        let out: JSONValue

        enum CodingKeys: String, CodingKey { case name, call, book, given = "in", out }
    }

    func testEveryCaseGivesWhatTheWebsiteGives() throws { try Self.check("cases", Self.run) }

    /// Asks everything a file of cases asks. `run` is nil for a call nobody answers.
    static func check(_ name: String, _ run: (String, Given, Cookbook) throws -> JSONValue?) throws {
        let file = try JSONDecoder().decode(File.self, from: Self.data(name))
        let shared = try SharedBook(), whole = try shared.book(with: nil), books = try file.books.mapValues { try shared.book(with: $0) }
        XCTAssertGreaterThan(file.cases.count, 50)
        for each in file.cases {
            let book = try each.book.map { try XCTUnwrap(books[$0], each.name) } ?? whole
            let given = Given(fields: each.given.objectValue ?? [:])
            let got = try XCTUnwrap(run(each.call, given, book), "\(each.call) has no Swift side")
            if let difference = Self.difference(each.out, got) { XCTFail("\(each.name) (\(each.call)): \(difference)") }
        }
    }

    // MARK: - The functions of the engine

    static func run(_ call: String, _ given: Given, _ book: Cookbook) throws -> JSONValue? {
        func dish(_ id: String) throws -> Cookbook.Dish { try XCTUnwrap(book.dishes.first { $0.id == id }, id) }
        func dishes() throws -> [Cookbook.Dish] { try given.read("dishes", [String].self).map(dish) }
        switch call {
        case "dice":
            let dice = try PlanNumbers.Dice(seed: given.read("seed")), sides: Int = try given.read("sides")
            return try json((0..<given.read("times", Int.self)).map { _ in dice.roll(sides) })
        case "addDays":
            let day: String = try given.read("day")
            return try json(given.read("by", [Int].self).map { PlanNumbers.addDays(day, $0) })
        case "daysBetween":
            let from: String = try given.read("from")
            return try json(given.read("to", [String].self).map { PlanNumbers.daysBetween(from, $0) })
        case "round": return try json(given.read("values", [Double].self).map(PlanNumbers.round))
        case "mealGoal": return try json(PlanGoal.mealGoal(given.read("day"), given.read("meal"), given.read("enabled")))
        case "goalOf": return try json(PlanGoal.goalOf(given.read("day"), given.read("meal"), given.facts()))
        case "stillToCome":
            let day: String = try given.read("day"), facts = try given.facts()
            return try json(facts.enabled.filter { PlanGoal.stillToCome(day, $0, facts) })
        case "totals": return try json(PlanPlate.totals(given.read("foods"), book))
        case "verdict":
            let goal: MealPlan.DayGoal = try given.read("goal")
            return try json(given.read("plates", [MealPlan.DayGoal].self).map {
                PlanPlate.verdict(.init(kcal: $0.kcal, protein: $0.protein, carbs: $0.carbs, fat: $0.fat), goal).rawValue
            })
        case "servePlate":
            return try json(PlanPlate.servePlate(
                dish(given.read("dish")), given.read("goal"), way: given.read("way"), sides: given.read("sides"),
                fixed: given.has("fixed") ? given.read("fixed") : [:], book: book
            ))
        case "sharePlate":
            let (pot, shares) = try PlanPlate.sharePlate(
                dish(given.read("dish")), given.read("goals"), way: given.read("way"), sides: given.read("sides"), book: book
            )
            guard case .object(var fields) = try json(pot) else { return nil }
            fields["shares"] = try .array(shares.map {
                try .object(["part": .number($0.part), "foods": json($0.foods), "totals": json($0.totals), "hit": json($0.hit.rawValue)])
            })
            return .object(fields)
        case "replaceFood":
            let other: Other = try given.read("other")
            let label = other.food.map {
                PlanPlate.OtherFood(kcal: $0.kcal, protein: $0.protein, carbs: $0.carbs, fat: $0.fat, salt: $0.salt, fibre: $0.fibre, source: $0.source)
            }
            let next = try PlanPlate.replaceFood(dish(given.read("dish")), given.read("food"), with: other.key, label: label, book: book)
            XCTAssertNotNil(next.book.foods[other.key], "The dish can be weighed with the book that came back")
            return try recipe(next.dish)
        case "measure":
            return try .array(given.read("amounts", [MealPlan.Portion].self).map { each in
                guard let found = try PlanPlate.measure(XCTUnwrap(book.foods[each.food]), each.grams) else { return .null }
                return .object(["count": .number(found.count), "unit": .string(found.unit)])
            })
        case "dishFor": return try recipe(PlanEater.dishFor(dish(given.read("dish")), given.answers(), book))
        case "isPure": return try json(dishes().map { PlanEater.isPure($0, book) })
        case "mayEat":
            let answers = try given.answers(), hidden = try Set(given.read("hidden", [String].self))
            return try json(dishes().map { PlanEater.mayEat(PlanEater.dishFor($0, answers, book), answers, hidden: hidden, book) })
        case "inKitchen":
            let appliances = try given.answers().appliances
            return try .array(dishes().map { try kitchen(PlanTools.inKitchen($0, appliances, book)) })
        case "allInKitchen":
            let appliances: [String] = try given.read("appliances"), all = book.dishes.map { PlanTools.inKitchen($0, appliances, book) }
            let steps = all.flatMap { $0.steps ?? [] }
            return try .object([
                "canCook": json(all.count { $0.lacks == 0 }), "missing": json(all.reduce(0) { $0 + $1.lacks }),
                "work": json(all.reduce(0) { $0 + $1.work }), "wait": json(all.reduce(0) { $0 + $1.wait }),
                "actions": json(Dictionary(grouping: steps, by: \.action).mapValues(\.count)),
                "minutes": json(steps.reduce(0) { $0 + ($1.minutes ?? 0) + ($1.degrees ?? 0) })
            ])
        case "stepsFor":
            let dish = try dish(given.read("dish"))
            return try .array(given.read("plates", [OnPlate].self).map { try json(PlanTools.stepsFor(dish, $0.planned, book)) })
        case "allSteps":
            let by: Double = try given.read("by"), instead: [String: String] = try given.read("instead")
            let all = book.dishes.map { dish in
                PlanTools.stepsFor(dish, .init(dish: dish.id, foods: dish.foods.map { .init(instead[$0.food] ?? $0.food, $0.grams * by) }, way: .original, instead: instead), book)
            }
            let lines = all.flatMap(\.self), water = lines.filter { $0.action == "add_water" }.reduce(0) { $0 + ($1.minutes ?? 0) }
            return try .object(["actions": json(Dictionary(grouping: lines, by: \.action).mapValues(\.count)), "foods": json(lines.reduce(0) { $0 + $1.foods.count }),
                                "water": json(water), "nights": json(all.count(where: PlanTools.isOvernight))])
        case "aheadOf":
            return try .array(MealPlanFlow.aheadOf(given.read("plan"), today: given.read("today"), given.facts(), book).map {
                try .object(["dish": json($0.dish), "what": json($0.what.rawValue), "foods": json($0.foods)])
            })
        case "keepsDishes":
            let before: MealPlan.Answers = try given.read("before")
            return try json(given.read("after", [MealPlan.Answers].self).map { PlanTools.keepsDishes(before, $0) })
        case "eatAlong": return try json(given.read("guests", [MealPlan.Guest].self).eatAlong.map(\.name))
        case "sidesFor":
            let answers = try given.answers(), mine = try PlanEater.dishFor(dish(given.read("dish")), answers, book)
            return try json(PlanEater.sidesFor(mine, answers, hidden: Set(given.read("hidden", [String].self)), book))
        case "cautions":
            var plates = try [dish(given.read("dish"))]
            for swap in try given.read("swaps", [[String]].self) {
                plates.append(PlanPlate.replaceFood(plates[plates.count - 1], swap[0], with: swap[1], book: book).dish)
            }
            return try json(plates.map { book.cautions(of: $0.foods.map(\.food)) })
        case "change":
            let plan: MealPlan = try given.read("plan"), day: String = try given.read("day"), meal: String = try given.read("meal")
            let facts = try given.facts(), table = PlanTable(plan, facts, book), aim = PlanGoal.goalOf(day, meal, facts)
            var now = try XCTUnwrap(plan.days[day]?[meal])
            return try .array(given.read("steps", [Change].self).map { step in
                if let instead = step.instead { now = table.putInstead(now, instead[0], instead[1], aim) }
                else if let off = step.off { now = table.takeOff(now, off, aim) }
                else {
                    now.way = step.way ?? now.way
                    now = table.weighAgain(now, step.goal ?? aim, step.goal.map { _ in .init(kind: .goalMoved) })
                }
                return try .object(["now": json(now), "swaps": json(table.swappedAway(day, meal, now))])
            })
        case "countPlate": return try json(PlanLimits.countPlate(given.read("foods"), book))
        case "brokenWeek":
            return try .array(PlanLimits.brokenWeek(given.read("plan"), given.read("last"), given.facts(), book).map(json))
        case "helpsFor":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts()
            return try json(given.read("limits", [String].self).map { limit in
                try PlanLimits.helpsFor(XCTUnwrap(PlanLimits.Limit(rawValue: limit), limit), plan, facts).map(\.rawValue)
            })
        case "learnHand": return try json(PlanLearn.learnHand(given.history(), given.read("plan")))
        case "learnSwaps":
            let swaps = try PlanLearn.learnSwaps(given.read("plan"))
            return try json(["foods": swaps.foods, "dishes": swaps.dishes])
        case "habit": return try json(PlanLearn.habit(given.history(), given.read("meal")))
        case "openPacks": return try json(PlanShopping.openPacks(given.read("plan"), given.read("day"), book))
        case "shoppingList": return try json(PlanShopping.shoppingList(given.read("plan"), from: given.read("from"), days: given.read("days"), book))
        case "keeps": return try json(dishes().map { PlanEater.keeps($0) })
        case "dayMinutes":
            let plan: MealPlan = try given.read("plan")
            return try json(given.read("days", [String].self).map { PlanWeek.dayMinutes(plan, $0, book) })
        case "clearPlan": return try json(PlanWeek.clearPlan(given.read("plan"), from: given.read("from")).days)
        case "fillPlan":
            let done = try PlanWeek.fillPlan(given.read("plan"), from: given.read("from"), days: given.read("days"), given.facts(), book)
            return try .object(["madeFor": json(done.plan.madeFor), "days": json(done.plan.days), "gaveWay": .array(done.gaveWay.map(json))])
        case "bend":
            let day: String = try given.read("day"), eaten = try given.read("eaten", [Ate].self).map(\.meal)
            return try json(PlanDay.bend(given.read("plan"), day, eaten: eaten, given.facts(), book).days[day])
        case "tonight":
            return try json(PlanDay.tonight(
                given.read("plan"), given.read("day"), given.read("meal"), stop: given.read("stop"), given.facts(), book,
                because: given.has("because") ? given.read("because") : .init(kind: .tonightOnly)
            ))
        case "alternatives":
            let offers = try PlanDay.alternatives(given.read("plan"), given.read("day"), given.read("meal"), given.facts(), book)
            return try .array(offers.prefix(given.read("first")).map(json))
        case "recommend":
            let found = try PlanDay.recommend(
                given.read("plan"), given.read("day"), given.read("meal"), mood: given.has("mood") ? given.read("mood") : nil,
                seen: given.read("seen"), given.facts(), book
            )
            return try .object(["moods": json(found.moods), "pick": json(found.pick)])
        case "ownRecipeFor":
            let recipe: MealPlan.Recipe = try given.read("recipe"), scanned: [String] = given.has("scanned") ? try given.read("scanned") : []
            let known = scanned.reduce(book) { $0.adding(Food(
                id: $1, ownerUserID: nil, name: "Scanned", namesI18n: [:], source: "open_food_facts", nutritionBasis: "per_100g", preparationState: "as_sold",
                kcal100: 200, protein100: 10, carbs100: 20, fat100: 8, salt100: 1, confidence: "complete"
            )) }
            return try .array(given.read("people", [JSONValue].self).map { each in
                let answers = try Given(fields: ["answers": each]).answers()
                return try .object(["may": json(PlanEater.mayEat(PlanTable.ownDish(recipe), answers, hidden: [], known)), "line": json(MealPlanFlow.lineInTheWay(recipe, answers, known))])
            })
        case "withRecipe":
            return try json(MealPlanFlow.withRecipe(given.read("plan"), given.read("recipe"), today: given.read("today"), given.facts(), book).days)
        case "withoutRecipe":
            let next = try MealPlanFlow.withoutRecipe(given.read("plan"), given.read("recipe"))
            return try .object(["days": json(next.days), "recipes": json(next.recipes.map(\.id))])
        case "placeFor":
            let plan: MealPlan = try given.read("plan"), today: String = try given.read("today"), facts = try given.facts()
            return try .array(given.read("recipes", [MealPlan.Recipe].self).map { json(MealPlanFlow.placeFor($0, in: plan, today: today, facts)) })
        case "isUnknown":
            let plan: MealPlan = try given.read("plan")
            return try json(given.read("meals", [MealPlan.Dish].self).map { MealPlanFlow.isUnknown($0, plan, book) })
        case "knowing":
            let rows: [Food] = try given.read("rows"), mine = try book.knowing(rows, in: given.read("plan"))
            return .array(rows.map { mine.foods[$0.id.lowercased()] == nil ? .null : json(PlanPlate.totals([.init($0.id.lowercased(), 100)], mine)) })
        case "tended":
            let today: String = try given.read("today"), facts = try given.facts(), next = try MealPlanFlow.tended(given.read("plan"), today: today, facts, book)
            return try .object(["days": json(next.plan.days), "gaveWay": .array(next.gaveWay.map(json)), "goesOnUntil": json(next.goesOnUntil),
                                "isSettled": json(MealPlanFlow.tended(next.plan, today: today, facts, book).plan == next.plan)])
        case "answered": return try json(MealPlanFlow.answered(given.read("plan"), given.read("answers"), today: given.read("today"), given.facts(), book).plan.days)
        case "paused": return try json(MealPlanFlow.paused(given.read("plan"), today: given.read("today"), days: given.read("days"), given.facts(), book).plan.days)
        case "resumed": return try json(MealPlanFlow.resumed(given.read("plan"), today: given.read("today"), given.facts(), book).plan.days)
        case "nextMeals":
            let today: String = try given.read("today"), facts = try given.facts()
            return try .array([json(MealPlanFlow.nextMain(today, facts))] + facts.meals.map { try json(MealPlanFlow.nextTime($0.meal, today, facts)) })
        case "startsAgain":
            let today: String = try given.read("today"), facts = try given.facts()
            return try json(given.read("plans", [MealPlan].self).map { MealPlanFlow.startsAgain($0, today: today, facts) })
        case "halfADay":
            return try json(given.read("meals", [[String]].self).map { meals in
                MealPlanFlow.halfADay(PlanFacts(goal: .init(kcal: 2134, protein: 156, carbs: 245, fat: 59), lowest: 1500, meals: meals.map { .init(meal: $0, time: "12:00") }))
            })
        case "forTheShop":
            let list: String? = given.has("list") ? try given.read("list") : nil, shop = try MealPlanFlow.forTheShop(given.read("plan"), list: list, given.facts(), book)
            return try .object(["list": json(PlanShopping.shoppingList(shop, from: list ?? "2027-01-04", days: 7, book)),
                                "open": json(PlanShopping.openPacks(shop, given.read("day"), book))])
        case "dishAt":
            var plan: MealPlan = try given.read("plan")
            let facts = try given.facts(), day: String = try given.read("day"), meal: String = try given.read("meal")
            return try json((given.has("kitchens") ? given.read("kitchens") : [plan.answers.kitchens]).map { kitchens in
                plan.answers.kitchens = kitchens
                let table = PlanTable(plan, facts, book)
                return (0...3).map { table.dishAt($0, day, meal).map { shown in shown.dish.id + (shown.from.map { " from \($0)" } ?? "") } }
            })
        case "allFor": return try json(PlanTable(given.read("plan"), given.facts(), book).allFor(given.read("meal")).map(\.id))
        case "serve":
            let plan: MealPlan = try given.read("plan"), facts = try given.facts(), day: String = try given.read("day"), meal: String = try given.read("meal")
            let table = PlanTable(plan, facts, book), guest: MealPlan.Guest? = given.has("guest") ? try given.read("guest") : nil
            var now = given.has("dish") ? try table.serve(XCTUnwrap(table.dish(given.read("dish"))), day, meal, with: guest.map(facts.of))
                : try XCTUnwrap(plan.days[day]?[meal].flatMap { table.servePlanned($0, day, meal) })
            let plates = try [json(now)] + given.read("steps", [Hand].self).map { step in
                guard let next = step.on(now, table) else { return .null }
                now = next
                return try json(next)
            }
            return try .object(["goal": json(now.goal), "plates": .array(plates), "taken": json([now.chosen(), now.chosen(isTonight: false)])])
        case "allByHand":
            let table = PlanTable(MealPlan(madeFor: .init(kcal: 2134, protein: 156, carbs: 245, fat: 59), seed: 7), PlanFacts(goal: .init(kcal: 2134, protein: 156, carbs: 245, fat: 59), lowest: 1500, meals: []), book)
            return try .array(given.read("grams", [Double].self).map { grams in
                try .array([1.0, -1].map { by in
                    let all = book.foods.keys.sorted(by: PlanNumbers.inOrder).map { table.servePlanned(.init(dish: "ME06", foods: [.init($0, grams)], way: .tailored), "2027-01-04", "dinner")?.setByHand($0, by: by)?.foods[0].grams }
                    return try .object(["sum": json(all.reduce(0) { $0 + ($1 ?? 0) }), "none": json(all.count { $0 == nil })])
                })
            })
        case "standIns":
            let table = try PlanTable(given.read("plan"), given.facts(), book)
            var now = try table.serve(XCTUnwrap(table.dish(given.read("dish"))), "2027-01-04", "dinner")
            if given.has("swap") { let swap: [String] = try given.read("swap"); now = now.takeInstead(swap[1], for: swap[0], table) }
            return try json(given.read("foods", [String].self).map { table.standIns(for: $0, in: now) })
        case "leftRaw":
            struct Plate: Decodable { let dish: String, swaps: [Hand.Swap] }
            let table = try PlanTable(given.read("plan"), given.facts(), book)
            return try json(given.read("plates", [Plate].self).map { plate in
                let start = try table.serve(XCTUnwrap(table.dish(plate.dish)), "2027-01-04", "dinner")
                return table.leftRaw(in: plate.swaps.reduce(start) { $0.takeInstead($1.new, label: $1.label, for: $1.old, table) })
            })
        case "mayHold":
            let hidden = try Set(given.read("hidden", [String].self)), foods: [String] = try given.read("foods")
            return try .array(given.read("people", [JSONValue].self).map { each in
                let answers = try Given(fields: ["answers": each]).answers(), goal = MealPlan.DayGoal(kcal: 2134, protein: 156, carbs: 245, fat: 59)
                var plan = MealPlan(madeFor: goal, seed: 7)
                plan.answers = answers
                let table = PlanTable(plan, PlanFacts(goal: goal, lowest: 1500, meals: []), book)
                return try .object(["all": json(book.foods.keys.count { table.mayHold($0, hidden: hidden) }), "these": json(foods.filter { table.mayHold($0, hidden: hidden) })])
            })
        case "readRecipe":
            let reading = try finder(given.read("language"), book).read(given.read("text"), serves: given.read("serves"))
            return try .object(["title": json(reading.title), "lines": .array(reading.lines.map {
                try .object(["text": json($0.text), "food": json($0.food), "isUnsure": json($0.isUnsure), "grams": json($0.grams), "isGuess": json($0.isGuess)])
            })])
        case "reopenRecipe":
            let finder = try finder(given.read("language"), book), unknown: [String] = try given.read("unknown")
            let recipe = MealPlan.Recipe(id: "a", name: "A", serves: try given.read("serves"), meal: "dinner", foods: try given.read("foods"), unknown: unknown), open = finder.reopen(recipe)
            return try .object(["rows": .array(open.rows.map { try .object(["food": json($0.food), "grams": json($0.grams), "unsure": json($0.unsure)]) }),
                                "unknown": json(open.unknown), "search": json(unknown.map(finder.word))])
        case "readLines":
            let language: String = try given.read("language"), finder = try finder(language, book)
            let lines = try XCTUnwrap(JSONDecoder().decode([String: [[String]]].self, from: data("recipe-lines"))[language])
            return try json(lines.map { line in
                finder.read(line[0], serves: 2).lines.map { ($0.food ?? "") + ($0.isUnsure ? "?" : "") }.joined(separator: " + ")
            })
        default: return nil
        }
    }

    private static func finder(_ language: String, _ book: Cookbook) throws -> MealPlanFoodFinder {
        try MealPlanFoodFinder(book, XCTUnwrap(AppLanguage(rawValue: language).flatMap(Cookbook.words)))
    }

    // MARK: - Reading the questions

    struct Given {
        let fields: [String: JSONValue]

        func has(_ key: String) -> Bool { fields[key] != nil }

        func read<Value: Decodable>(_ key: String, _ type: Value.Type = Value.self) throws -> Value {
            try JSONDecoder().decode(type, from: JSONEncoder().encode(XCTUnwrap(fields[key], key)))
        }

        func facts() throws -> PlanFacts { try read("facts", Facts.self).facts }
        func history() throws -> [PlanFacts.Eaten] { try read("history", [Ate].self).map(\.meal) }

        /// A question only names the answers that matter to it.
        func answers() throws -> MealPlan.Answers {
            var all = try XCTUnwrap(json(MealPlan.Answers()).objectValue)
            all.merge(fields["answers"]?.objectValue ?? [:]) { $1 }
            return try JSONDecoder().decode(MealPlan.Answers.self, from: JSONEncoder().encode(all))
        }
    }

    struct Ate: Decodable {
        let day: String, meal_: String?
        let kcal: Double, protein: Double, carbs: Double, fat: Double
        let foods: [MealPlan.Portion]

        enum CodingKeys: String, CodingKey { case day, meal_ = "meal", kcal, protein, carbs, fat, foods }

        var meal: PlanFacts.Eaten {
            .init(day: day, meal: meal_, sum: .init(kcal: kcal, protein: protein, carbs: carbs, fat: fat), foods: foods)
        }
    }

    struct Facts: Decodable {
        struct Meal: Decodable { let meal: String; let time: String }

        let goal: MealPlan.DayGoal, lowest: Double, meals: [Meal]
        let goals: [String: MealPlan.DayGoal]?, training: [String: String]?, now: String?, hidden: [String]?, eaten: [Ate]?

        var facts: PlanFacts {
            PlanFacts(goal: goal, goals: goals ?? [:], lowest: lowest, meals: meals.map { .init(meal: $0.meal, time: $0.time) },
                      training: training ?? [:], now: now, hidden: hidden ?? [], eaten: eaten?.map(\.meal) ?? [])
        }
    }

    private struct Change: Decodable { let instead: [String]?, off: String?, goal: MealPlan.DayGoal?, way: MealPlan.Way? }

    /// What a hand does to a plate: a step of one food, another food (one of the cookbook or a row of the search), one less, or the rest fitted.
    private struct Hand: Decodable {
        struct Step: Decodable {
            let food: String, by: Double

            init(from decoder: Decoder) throws {
                var pair = try decoder.unkeyedContainer()
                (food, by) = try (pair.decode(String.self), pair.decode(Double.self))
            }
        }

        struct Swap: Decodable {
            let old: String, new: String, label: PlanPlate.OtherFood?

            init(from decoder: Decoder) throws {
                var pair = try decoder.unkeyedContainer()
                old = try pair.decode(String.self)
                if let key = try? pair.decode(String.self) {
                    (new, label) = (key, nil)
                } else {
                    let row = try pair.decode(Food.self)
                    (new, label) = (row.id.lowercased(), .init(row))
                }
            }
        }

        let hand: Step?, instead: Swap?, off: String?, way: MealPlan.Way?

        func on(_ now: PlateServing, _ table: PlanTable) -> PlateServing? {
            if let hand { return now.setByHand(hand.food, by: hand.by) }
            if let instead { return now.takeInstead(instead.new, label: instead.label, for: instead.old, table) }
            if let off { return now.leaveOut(off, table) }
            return now.fitAgain(table, way: way ?? .tailored)
        }
    }

    private struct OnPlate: Decodable {
        let foods: [MealPlan.Portion], sides: [String]?, instead: [String: String]?

        var planned: MealPlan.Dish { .init(dish: "", foods: foods, sides: sides, way: .original, instead: instead) }
    }

    private struct Other: Decodable {
        struct Food: Decodable { let kcal: Double, protein: Double, carbs: Double, fat: Double, salt: Double, fibre: Double, source: String }

        let key: String
        let food: Food?
    }

    private static func data(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "cookbook")))
    }

    /// The cookbook that ships with the app, and the same with a few things set, the way `bookOf` in cases.mjs does it.
    private struct SharedBook {
        typealias Fields = [String: Any]
        let foods: [String: Fields], dishes: [Fields], kitchens: [Fields], steps: [String: [Cookbook.Step]], actions: [String: Cookbook.Action]
        let simple: Cookbook.Simple

        init() throws {
            func read<Value>(_ name: String, _ type: Value.Type) throws -> Value {
                try XCTUnwrap(JSONSerialization.jsonObject(with: data(name)) as? Value)
            }
            (foods, dishes, kitchens) = try (read("foods", [String: Fields].self), read("dishes", [Fields].self), read("kitchens", [Fields].self))
            steps = try JSONDecoder().decode([String: [Cookbook.Step]].self, from: data("steps"))
            actions = try JSONDecoder().decode([String: Cookbook.Action].self, from: data("actions"))
            simple = try JSONDecoder().decode(Cookbook.Simple.self, from: data("simple"))
        }

        func book(with set: JSONValue?) throws -> Cookbook {
            let set = try set.map { try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) as? Fields) } ?? [:]
            let only = set["only"] as? [String], first = set["kitchens"] as? [Fields] ?? []
            var foods = foods
            for (key, fields) in set["foods"] as? [String: Fields] ?? [:] { foods[key]?.merge(fields) { $1 } }
            let mine = dishes.compactMap { dish -> Fields? in
                guard let id = dish["id"] as? String, only?.contains(id) ?? true else { return nil }
                return dish.merging((set["dishes"] as? [String: Fields])?[id] ?? [:]) { $1 }
            }
            let rest = kitchens.filter { kitchen in !first.contains { $0["id"] as? String == kitchen["id"] as? String } }
            func decoded<Value: Decodable>(_ value: Any) throws -> Value {
                try JSONDecoder().decode(Value.self, from: JSONSerialization.data(withJSONObject: value))
            }
            return try Cookbook(foods: decoded(foods), dishes: decoded(mine), kitchens: decoded(first + rest), steps: steps, actions: actions,
                                keeping: set["keeping"].map(decoded), simple: simple)
        }
    }

    // MARK: - Comparing the answers

    static func json<Value: Encodable>(_ value: Value) throws -> JSONValue {
        try JSONDecoder().decode([JSONValue].self, from: JSONEncoder().encode([value]))[0]
    }

    static func json(_ sum: PlanPlate.Totals) -> JSONValue {
        .object(["kcal": .number(sum.kcal), "protein": .number(sum.protein), "carbs": .number(sum.carbs), "fat": .number(sum.fat),
                 "salt": .number(sum.salt), "fibre": .number(sum.fibre), "saturated": .number(sum.saturated), "sugar": .number(sum.sugar)])
    }

    private static func json(_ sum: PlanLimits.Count) -> JSONValue {
        .object(["kcal": .number(sum.kcal), "protein": .number(sum.protein), "fibre": .number(sum.fibre), "salt": .number(sum.salt),
                 "saturated": .number(sum.saturated), "freeSugar": .number(sum.freeSugar), "greens": .number(sum.greens), "red": .number(sum.red),
                 "processed": .number(sum.processed), "whole": .number(sum.whole), "refined": .number(sum.refined), "oily": .number(sum.oily),
                 "ultra": .number(sum.ultra)])
    }

    private static func json(_ plate: PlanPlate.Plate) throws -> JSONValue {
        try .object(["foods": json(plate.foods), "sides": json(plate.sides), "totals": json(plate.totals), "hit": json(plate.hit.rawValue)])
    }

    static func json(_ offer: PlanDay.Offer?) throws -> JSONValue {
        guard let offer else { return .null }
        return try .object(["planned": json(offer.planned), "stop": json(offer.stop), "totals": json(offer.totals), "hit": json(offer.hit.rawValue),
                            "missing": json(offer.missing), "without": json(offer.without)])
    }

    static func json(_ gave: PlanLimits.GaveWay) throws -> JSONValue {
        try .object(["limit": .string(gave.limit.rawValue), "day": json(gave.day), "meal": json(gave.meal), "is": .number(gave.amount),
                     "aim": .number(gave.aim), "helps": json(gave.helps.map(\.rawValue))])
    }

    private static func json(_ packs: [PlanShopping.OpenPack]) -> JSONValue {
        .array(packs.map { .object(["food": .string($0.food), "grams": .number($0.grams), "day": .string($0.day)]) })
    }

    private static func json(_ list: [PlanShopping.Item]) -> JSONValue {
        .array(list.map {
            .object(["food": .string($0.food), "aisle": .string($0.aisle.rawValue), "need": .number($0.need), "buy": .number($0.buy),
                     "packs": $0.packs.map(JSONValue.number) ?? .null])
        })
    }

    private static func json(_ serving: PlateServing) throws -> JSONValue {
        try .object(["planned": json(serving.planned), "kcal": .number(serving.totals.kcal), "salt": .number(serving.totals.salt), "hit": json(serving.hit.rawValue),
                     "pot": serving.pot.map { try .object(["mine": json($0.mine), "theirs": json($0.theirs)]) } ?? .null])
    }

    private static func json(_ spot: MealPlanFlow.Spot?) -> JSONValue {
        spot.map { .object(["day": .string($0.day), "meal": .string($0.meal)]) } ?? .null
    }

    private static func json(_ steps: [Cookbook.Step]) throws -> JSONValue {
        try .array(steps.map { step in
            let numbers: [JSONValue] = (step.minutes.map { [.number(Double($0))] } ?? []) + (step.degrees.map { [.number(Double($0))] } ?? [])
            return try .array([.string(step.action), json(step.foods)] + numbers)
        })
    }

    private static func kitchen(_ dish: Cookbook.Dish) throws -> JSONValue {
        try .object(["missing": json(dish.missing), "madeWith": json(dish.madeWith), "steps": dish.steps.map(json) ?? .null,
                     "work": json(dish.work), "wait": json(dish.wait)])
    }

    private static func recipe(_ dish: Cookbook.Dish) throws -> JSONValue {
        try .object(["foods": json(dish.foods), "contains": json(dish.contains), "instead": json(dish.instead)])
    }

    /// Where the two differ first. What one side leaves out is null on the other.
    static func difference(_ web: JSONValue?, _ phone: JSONValue?, _ place: String = "") -> String? {
        switch (web ?? .null, phone ?? .null) {
        case let (.number(web), .number(phone)) where abs(web - phone) <= 0.001: return nil
        case let (.array(web), .array(phone)) where web.count == phone.count:
            return zip(web, phone).enumerated().lazy.compactMap { difference($1.0, $1.1, "\(place)[\($0)]") }.first
        case let (.object(web), .object(phone)):
            return Set(web.keys).union(phone.keys).sorted().lazy.compactMap { difference(web[$0], phone[$0], "\(place).\($0)") }.first
        case let (web, phone):
            return web == phone ? nil : "\(place) is \(phone), on the website \(web)"
        }
    }
}
