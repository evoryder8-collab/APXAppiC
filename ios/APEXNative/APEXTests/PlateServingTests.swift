import XCTest
@testable import APEX

/// What the plate does with a dish. The website holds itself to the same in tests/meal-plan-serving.test.ts.
final class PlateServingTests: XCTestCase {
    private static let day = "2026-12-30"
    private static let facts = PlanFacts(
        goal: .init(kcal: 2759, protein: 152, carbs: 344, fat: 84), lowest: 1500,
        meals: [.init(meal: "breakfast", time: "07:00"), .init(meal: "lunch", time: "13:00"), .init(meal: "dinner", time: "19:00"), .init(meal: "snack", time: "16:00")]
    )
    private var book: Cookbook!

    override func setUpWithError() throws { book = try XCTUnwrap(Cookbook.shared) }

    private func table(_ kitchens: [String] = ["mediterranean"], _ diet: MealPlan.Diet = .everything) -> PlanTable {
        PlanTable(MealPlan(answers: .init(diet: diet, kitchens: kitchens), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
    }

    private func dinner(_ table: PlanTable, _ stop: Int = 0) throws -> PlateServing {
        table.serving(try XCTUnwrap(table.dish(at: stop, Self.day, "dinner")).dish, Self.day, "dinner")
    }

    func testEveryKitchenShowsItsOwnPhotographedDinnerAtEveryStop() {
        for kitchen in book.kitchens {
            let table = table([kitchen.id])
            for stop in 0...3 {
                let shown = table.dish(at: stop, Self.day, "dinner")
                XCTAssertEqual(shown?.dish.photo, "\(kitchen.id)-\(stop)")
                XCTAssertNil(shown?.from)
            }
        }
    }

    func testTheSecondPhotoOfAStopIsForThoseWhoCannotEatTheFirst() throws {
        let whole = try XCTUnwrap(book), first = try XCTUnwrap(whole.dishes.first { $0.photo == "thai-1" }), foods = first.foods.map(\.food)
        let answers = MealPlan.Answers(kitchens: ["thai"]), plan = MealPlan(answers: answers, madeFor: Self.facts.goal, seed: 1)
        // Any other dish of this stop that does without one food of the first plays the second one.
        var other = try XCTUnwrap(PlanTable(plan, Self.facts, whole).more(at: 1, not: first.id).first { dish in
            dish.kitchen == "thai" && ["lunch", "dinner"].contains(dish.meal) && !foods.allSatisfy(Set(dish.foods.map(\.food)).contains)
        })
        other.photo = "thai-1v"
        let missing = try XCTUnwrap(foods.first { !other.foods.map(\.food).contains($0) })
        let both = Cookbook(foods: whole.foods, dishes: whole.dishes.map { $0.id == other.id ? other : $0 }, kitchens: whole.kitchens, steps: whole.steps)
        XCTAssertEqual(PlanTable(plan, Self.facts, both).dish(at: 1, Self.day, "dinner")?.dish.photo, "thai-1")
        var facts = Self.facts
        facts.hidden = [missing]
        XCTAssertEqual(PlanTable(plan, facts, both).dish(at: 1, Self.day, "dinner")?.dish.photo, "thai-1v")
    }

    func testADishWithAPhotoOfItsOwnComesAfterTheMainDinnerAndBeforeAllOthers() throws {
        let whole = try XCTUnwrap(book), plan = MealPlan(answers: .init(kitchens: ["thai"]), madeFor: Self.facts.goal, seed: 1), table = PlanTable(plan, Self.facts, whole)
        let main = try XCTUnwrap(whole.dishes.first { $0.photo == "thai-1" }), foods = main.foods.map(\.food)
        func shown(_ meal: String, with photo: Cookbook.Dish, _ facts: PlanFacts = Self.facts) -> String? {
            let some = whole.dishes.map { dish in
                var next = dish
                if dish.id == photo.id { next.photo = dish.id.lowercased() }
                return next
            }
            return PlanTable(plan, facts, Cookbook(foods: whole.foods, dishes: some, kitchens: whole.kitchens, steps: whole.steps)).dish(at: 1, Self.day, meal)?.dish.id
        }
        // The last of the list each time, so that nothing but the photo can have chosen it.
        let dinner = try XCTUnwrap(table.more(at: 1, not: main.id).last { dish in
            dish.kitchen == "thai" && ["lunch", "dinner"].contains(dish.meal) && !foods.allSatisfy(Set(dish.foods.map(\.food)).contains)
        })
        XCTAssertEqual(shown("dinner", with: dinner), main.id)
        var facts = Self.facts
        facts.hidden = [try XCTUnwrap(foods.first { !dinner.foods.map(\.food).contains($0) })]
        XCTAssertEqual(shown("dinner", with: dinner, facts), dinner.id)

        let breakfast = try XCTUnwrap(table.more(at: 1, not: nil).last { $0.kitchen == "thai" && $0.meal == "breakfast" && $0.id != table.dish(at: 1, Self.day, "breakfast")?.dish.id })
        XCTAssertEqual(shown("breakfast", with: breakfast), breakfast.id)
    }

    func testADietThePhotosDoNotSuitGetsADishWithoutOneAndSaysWhereItIsFrom() {
        var elsewhere = 0
        for kitchen in book.kitchens {
            let table = table([kitchen.id], .vegan)
            for stop in 0...3 {
                let shown = table.dish(at: stop, Self.day, "dinner")
                XCTAssertEqual(shown?.dish.diet, "vegan", "\(kitchen.id) \(stop)")
                if shown?.from != nil { elsewhere += 1 }
            }
        }
        XCTAssertLessThan(elsewhere, 12)
    }

    func testTheListHasEveryOtherDishOfTheKitchensOnceAndTheFirstKitchenFirst() throws {
        let one = table(), shown = try dinner(one).dish.id, more = one.more(at: 0, not: shown).map(\.id)
        XCTAssertGreaterThan(more.count, 10)
        XCTAssertEqual(Set(more).count, more.count)
        XCTAssertFalse(more.contains(shown))
        let two = table(["mediterranean", "thai"]).more(at: 0, not: shown).map(\.id)
        XCTAssertGreaterThan(two.count, more.count)
        XCTAssertEqual(Array(two.prefix(more.count)), more)
    }

    func testAGramMovedByHandMovesNothingElseUntilTheRestIsFittedAndThenItStays() throws {
        let table = table(), start = try dinner(table), key = start.foods[0].food
        var now = start
        for _ in 0..<5 { now = try XCTUnwrap(now.moved(key, by: 1)) }
        XCTAssertGreaterThan(now.foods[0].grams, start.foods[0].grams)
        XCTAssertEqual(Array(now.foods.dropFirst()), Array(start.foods.dropFirst()))
        XCTAssertEqual(now.hand, [key])
        let fitted = now.fitted(table)
        XCTAssertEqual(fitted.grams(key), now.grams(key))
        XCTAssertLessThan(abs(fitted.totals.kcal - start.goal.kcal), abs(now.totals.kcal - start.goal.kcal))
    }

    func testAFoodStopsAtItsFirstStepAndAtItsLimit() throws {
        var now = try dinner(table()), steps = 0
        let key = now.foods[0].food
        while let next = now.moved(key, by: -1) { now = next; steps += 1; if steps > 500 { return XCTFail("It never stops") } }
        XCTAssertGreaterThan(now.foods[0].grams, 0)
        while let next = now.moved(key, by: 1) { now = next; steps += 1; if steps > 900 { return XCTFail("It never stops") } }
        XCTAssertLessThanOrEqual(now.foods[0].grams, try XCTUnwrap(book.foods[key]).max)
    }

    func testAFoodSomeoneDoesNotHaveIsLeftOutOrReplaced() throws {
        let table = table(), start = try dinner(table)
        let fish = try XCTUnwrap(start.foods.map(\.food).first { book.foods[$0]?.tags.contains("fish") == true })
        let without = start.without(fish, table)
        XCTAssertNil(without.grams(fish))
        XCTAssertNil(without.fitted(table).grams(fish), "Fitting again must not bring it back")

        let others = table.standIns(for: fish, in: start)
        XCTAssertEqual(others.count, 5)
        XCTAssertTrue(others.allSatisfy { book.foods[$0]?.kind == .protein && start.grams($0) == nil })
        let instead = start.taking(others[0], for: fish, table)
        XCTAssertNotNil(instead.grams(others[0]))
        XCTAssertNil(instead.grams(fish))
        XCTAssertEqual(instead.totals.protein, start.totals.protein, accuracy: start.goal.protein * 0.2)
        XCTAssertEqual(instead.taking(others[1], for: others[0], table).planned.instead, [fish: others[1]], "The steps name what is there in the end")
        XCTAssertNil(instead.fitted(table, way: .original).grams(fish), "The other way must not bring it back either")
        let vegan = self.table(["mediterranean"], .vegan)
        XCTAssertFalse(vegan.standIns(for: fish, in: try dinner(vegan)).contains { book.foods[$0]?.animal == true })
    }

    func testAScannedFoodTakesThePlaceOfAnotherAndIsLoggedWithItsOwnRow() throws {
        let table = table(), words = try XCTUnwrap(Cookbook.words(.english)), start = try dinner(table), key = start.foods[0].food
        var row = Food(id: UUID().uuidString.lowercased(), ownerUserID: nil, name: "From the shelf", namesI18n: [:], source: "open_food_facts",
                       nutritionBasis: "per_100g", preparationState: "as_sold", kcal100: 350, protein100: 12, carbs100: 70, fat100: 2, confidence: "complete")
        let label = try XCTUnwrap(PlanPlate.OtherFood(row)), now = start.taking(row.id, label: label, for: key, table)
        XCTAssertNotNil(now.grams(row.id))
        let items = book.items(now.foods, words, others: [row])
        XCTAssertEqual(items.count, now.foods.count)
        XCTAssertEqual(items.reduce(0) { $0 + $1.nutrients.kcal }, now.totals.kcal, accuracy: 1, "What is logged is what the screen says")
        row.nutritionBasis = "per_100ml"
        XCTAssertNil(PlanPlate.OtherFood(row))
        row.nutritionBasis = "per_100g"
        row.fat100 = nil
        XCTAssertNil(PlanPlate.OtherFood(row))
    }

    func testOnePotForTwoIsSharedToTheLastGram() throws {
        let guest = Self.facts.of(.init(id: UUID(), name: "", sex: "female", kg: 60, goal: .maintain, level: .light))
        let table = table(), now = table.serving(try dinner(table).dish, Self.day, "dinner", with: guest), pot = try XCTUnwrap(now.pot)
        for (index, each) in now.foods.enumerated() {
            XCTAssertEqual(pot.mine[index].grams + pot.theirs[index].grams, each.grams, accuracy: 1e-6)
        }
        XCTAssertEqual(now.totals.kcal, now.goal.kcal, accuracy: now.goal.kcal * 0.12)
        XCTAssertGreaterThan(pot.mine[0].grams, pot.theirs[0].grams)
        XCTAssertEqual(now.mine, pot.mine)
    }

    func testADishForTonightComesBackWithExactlyTheGramsItWasGiven() throws {
        let table = table(), start = try dinner(table, 1), now = try XCTUnwrap(start.moved(start.foods[0].food, by: 1))
        let back = try XCTUnwrap(table.serving(now.chosen(), Self.day, "dinner"))
        XCTAssertEqual(back.foods, now.foods)
        XCTAssertEqual(back.sides, now.sides)
        XCTAssertEqual(back.hand, now.hand)
        XCTAssertEqual(back.totals, now.totals)
        XCTAssertEqual(now.chosen().mine, true)
        XCTAssertEqual(now.chosen().why, [.init(kind: .tonightOnly)])
        XCTAssertNil(now.chosen(isTonight: false).why, "Thursday's lunch is not tonight")
    }
}
