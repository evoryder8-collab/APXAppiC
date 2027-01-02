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

    private func table(_ kitchens: [String], with tools: [String], _ book: Cookbook) -> PlanTable {
        PlanTable(MealPlan(answers: .init(kitchens: kitchens, appliances: tools), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
    }

    private func dinner(_ table: PlanTable, _ stop: Int = 0) throws -> PlateServing {
        table.serve(try XCTUnwrap(table.dishAt(stop, Self.day, "dinner")).dish, Self.day, "dinner")
    }

    func testEveryKitchenShowsItsOwnPhotographedDinnerAtEveryStop() {
        for kitchen in book.kitchens {
            let table = table([kitchen.id])
            for stop in 0...3 {
                let shown = table.dishAt(stop, Self.day, "dinner")
                XCTAssertEqual(shown?.dish.photo, "\(kitchen.id)-\(stop)")
                XCTAssertNil(shown?.from)
            }
        }
    }

    func testTheSecondPhotoOfAStopIsForThoseWhoCannotEatTheFirst() throws {
        let plan = table(["thai"]).plan, first = try XCTUnwrap(book.dishes.first { $0.photo == "thai-1" }), second = try XCTUnwrap(book.dishes.first { $0.photo == "thai-1v" })
        XCTAssertEqual(PlanTable(plan, Self.facts, book).dishAt(1, Self.day, "dinner")?.dish.id, first.id)
        var facts = Self.facts
        facts.hidden = [try XCTUnwrap(first.foods.first { food in !second.foods.contains { $0.food == food.food } }).food]
        XCTAssertEqual(PlanTable(plan, facts, book).dishAt(1, Self.day, "dinner")?.dish.id, second.id)
    }

    func testADishWithAPhotoOfItsOwnComesAfterTheMainDinnerAndBeforeAllOthers() throws {
        // Only the main dinner and one other dish have a photo here.
        let whole = try XCTUnwrap(book), plan = MealPlan(answers: .init(kitchens: ["thai"]), madeFor: Self.facts.goal, seed: 1), table = PlanTable(plan, Self.facts, whole)
        let main = try XCTUnwrap(whole.dishes.first { $0.photo == "thai-1" }), foods = main.foods.map(\.food)
        func shown(_ meal: String, with photo: Cookbook.Dish? = nil, _ facts: PlanFacts = Self.facts) -> String? {
            let some = whole.dishes.map { dish in
                var next = dish
                next.photo = dish.id == main.id ? main.photo : dish.id == photo?.id ? dish.id.lowercased() : nil
                return next
            }
            return PlanTable(plan, facts, Cookbook(foods: whole.foods, dishes: some, kitchens: whole.kitchens, steps: whole.steps, actions: whole.actions)).dishAt(1, Self.day, meal)?.dish.id
        }
        // The last of the list each time, so that nothing but the photo can have chosen it.
        let dinner = try XCTUnwrap(table.allFor("dinner").last { dish in
            dish.stop == 1 && dish.id != main.id && !foods.allSatisfy(Set(dish.foods.map(\.food)).contains)
        })
        XCTAssertEqual(shown("dinner", with: dinner), main.id)
        var facts = Self.facts
        facts.hidden = [try XCTUnwrap(foods.first { !dinner.foods.map(\.food).contains($0) })]
        XCTAssertEqual(shown("dinner", with: dinner, facts), dinner.id)

        let usual = shown("breakfast"), breakfast = try XCTUnwrap(table.allFor("breakfast").last { $0.stop == 1 && $0.id != usual })
        XCTAssertEqual(shown("breakfast", with: breakfast), breakfast.id)
    }

    func testADietThePhotosDoNotSuitGetsADishOfTheSameKitchenFromTheNearestStop() throws {
        for kitchen in book.kitchens {
            let table = table([kitchen.id], .vegan), all = table.allFor("dinner")
            for stop in 0...3 {
                let shown = try XCTUnwrap(table.dishAt(stop, Self.day, "dinner"))
                XCTAssertEqual(shown.dish.diet, "vegan", "\(kitchen.id) \(stop)")
                XCTAssertNil(shown.from, "\(kitchen.id) \(stop)")
                XCTAssertTrue(table.isOf(shown.dish, kitchen.id), "\(kitchen.id) \(stop): \(shown.dish.id)")
                XCTAssertEqual(abs(shown.dish.stop - stop), all.map { abs($0.stop - stop) }.min(), "\(kitchen.id) \(stop) has a nearer one")
            }
        }
    }

    func testAKitchenThatHasNothingAtAllForSomeoneAsksAnotherOneAndSaysSo() throws {
        func table(_ kitchens: [String]) -> PlanTable {
            PlanTable(MealPlan(answers: .init(leaveOut: ["soy"], kitchens: kitchens), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        }
        let japanese = table(["japanese"]), shown = try XCTUnwrap(japanese.dishAt(2, Self.day, "dinner"))
        XCTAssertTrue(japanese.allFor("dinner").isEmpty)
        XCTAssertEqual(shown.from, shown.dish.kitchen)
        XCTAssertEqual(table(["japanese", "thai"]).dishAt(2, Self.day, "dinner")?.dish.kitchen, "thai", "The second chosen kitchen comes first")
    }

    func testTheLibraryHasEveryDishOfTheKitchensForAMealOnceAndTheSimplestFirst() {
        let table = table(), dinners = table.allFor("dinner"), lunches = table.allFor("lunch")
        XCTAssertEqual(dinners.map(\.id).sorted(), book.dishes.filter { $0.kitchen == "mediterranean" && ["lunch", "dinner"].contains($0.meal) }.map(\.id).sorted())
        XCTAssertEqual(dinners.map(\.stop), dinners.map(\.stop).sorted())
        XCTAssertEqual(lunches.map(\.id).sorted(), dinners.map(\.id).sorted(), "Lunch and dinner share their dishes")
        XCTAssertEqual([dinners.first?.meal, lunches.first?.meal], ["dinner", "lunch"])
        XCTAssertTrue(table.allFor("breakfast").allSatisfy { $0.meal == "breakfast" })
        XCTAssertEqual(self.table(["mediterranean", "thai"]).allFor("dinner").count, dinners.count + self.table(["thai"]).allFor("dinner").count)
    }

    func testALunchOrDinnerThatStandsForHoursComesAfterThoseThatCanStillBeCookedToday() throws {
        for kitchen in book.kitchens {
            let table = table([kitchen.id])
            for meal in ["lunch", "dinner"] {
                let all = table.allFor(meal)
                for stop in 0...3 {
                    let waits = all.filter { $0.stop == stop }.map { $0.wait >= 300 }, name = "\(kitchen.id) \(stop) \(meal)"
                    XCTAssertEqual(waits, waits.sorted { !$0 && $1 }, name)
                    XCTAssertEqual(try XCTUnwrap(table.dishAt(stop, Self.day, meal)).dish.wait >= 300, waits.allSatisfy { $0 }, name)
                }
            }
        }
    }

    /// What was seen on 2 January: Thai, Normal, no stove ticked, and the app showed Tandoori chicken.
    func testAKitchenKeepsToItsOwnDishesWhateverToolIsMissingAndTheSignSaysWhatIs() throws {
        for tool in Cookbook.appliances {
            for kitchen in book.kitchens {
                let table = table([kitchen.id], with: Cookbook.appliances.filter { $0 != tool }, book), all = table.allFor("dinner")
                for stop in 0...3 {
                    let shown = try XCTUnwrap(table.dishAt(stop, Self.day, "dinner")), name = "\(kitchen.id) \(stop) without \(tool): \(shown.dish.id)"
                    XCTAssertTrue(shown.from == nil && table.isOf(shown.dish, kitchen.id) && shown.dish.stop == stop, name)
                    XCTAssertEqual(shown.dish.lacks, all.filter { $0.stop == stop }.map(\.lacks).min(), name)
                }
            }
        }
        let thai = try XCTUnwrap(table(["thai"], with: ["kettle", "microwave", "oven"], book).dishAt(2, Self.day, "dinner")).dish
        XCTAssertEqual(thai.kitchen, "thai")
        XCTAssertEqual(thai.missing, ["hob"])
    }

    func testTheLibraryHidesNothingAndShowsFirstWhatCanBeCooked() {
        for kitchen in ["italian", "british", "indian"] {
            let all = table([kitchen]).allFor("dinner"), some = table([kitchen], with: ["hob", "kettle"], book).allFor("dinner")
            XCTAssertEqual(Set(some.map(\.id)), Set(all.map(\.id)), "\(kitchen) hides something")
            for stop in 0...3 {
                let lacks = some.filter { $0.stop == stop }.map(\.lacks)
                XCTAssertEqual(lacks, lacks.sorted(), "\(kitchen) \(stop)")
            }
        }
    }

    func testAGramMovedByHandMovesNothingElseUntilTheRestIsFittedAndThenItStays() throws {
        let table = table(), start = try dinner(table), key = start.foods[0].food
        var now = start
        for _ in 0..<5 { now = try XCTUnwrap(now.setByHand(key, by: 1)) }
        XCTAssertGreaterThan(now.foods[0].grams, start.foods[0].grams)
        XCTAssertEqual(Array(now.foods.dropFirst()), Array(start.foods.dropFirst()))
        XCTAssertEqual(now.hand, [key])
        let fitted = now.fitAgain(table)
        XCTAssertEqual(fitted.grams(key), now.grams(key))
        XCTAssertLessThan(abs(fitted.totals.kcal - start.goal.kcal), abs(now.totals.kcal - start.goal.kcal))
    }

    func testAFoodStopsAtItsFirstStepAndAtItsLimit() throws {
        var now = try dinner(table()), steps = 0
        let key = now.foods[0].food
        while let next = now.setByHand(key, by: -1) { now = next; steps += 1; if steps > 500 { return XCTFail("It never stops") } }
        XCTAssertGreaterThan(now.foods[0].grams, 0)
        while let next = now.setByHand(key, by: 1) { now = next; steps += 1; if steps > 900 { return XCTFail("It never stops") } }
        XCTAssertLessThanOrEqual(now.foods[0].grams, try XCTUnwrap(book.foods[key]).max)
    }

    func testAFoodSomeoneDoesNotHaveIsLeftOutOrReplaced() throws {
        let table = table(), start = try dinner(table)
        let fish = try XCTUnwrap(start.foods.map(\.food).first { book.foods[$0]?.tags.contains("fish") == true })
        let without = start.leaveOut(fish, table)
        XCTAssertNil(without.grams(fish))
        XCTAssertNil(without.fitAgain(table).grams(fish), "Fitting again must not bring it back")

        let others = table.standIns(for: fish, in: start)
        XCTAssertEqual(others.count, 5)
        XCTAssertTrue(others.allSatisfy { book.foods[$0]?.kind == .protein && start.grams($0) == nil })
        let instead = start.takeInstead(others[0], for: fish, table)
        XCTAssertNotNil(instead.grams(others[0]))
        XCTAssertNil(instead.grams(fish))
        XCTAssertEqual(instead.totals.protein, start.totals.protein, accuracy: start.goal.protein * 0.2)
        XCTAssertEqual(instead.takeInstead(others[1], for: others[0], table).planned.instead, [fish: others[1]], "The steps name what is there in the end")
        XCTAssertNil(instead.fitAgain(table, way: .original).grams(fish), "The other way must not bring it back either")
        let vegan = self.table(["mediterranean"], .vegan)
        XCTAssertFalse(vegan.standIns(for: fish, in: try dinner(vegan)).contains { book.foods[$0]?.animal == true })
    }

    func testThePageSaysWhatItsStepsLeaveRaw() throws {
        let table = table(), label = PlanPlate.OtherFood(kcal: 140, protein: 25, carbs: 1, fat: 4, salt: 1, fibre: 0, source: "open_food_facts")
        func left(_ id: String, _ swaps: (old: String, new: String)...) throws -> [String] {
            let start = table.serve(try XCTUnwrap(table.dish(id)), Self.day, "dinner")
            return table.leftRaw(in: swaps.reduce(start) { $0.takeInstead($1.new, label: $1.new == "scanned" ? label : nil, for: $1.old, table) })
        }
        XCTAssertEqual(try left("US101"), [], "As it is written nothing stays raw")
        XCTAssertEqual(try left("US101", ("rot_breast", "chicken_breast_raw")), ["chicken_breast_raw"], "Two minutes in the microwave cook no raw chicken")
        XCTAssertEqual(try left("US111", ("rot_breast", "chicken_breast_raw"), ("rot_thigh", "chicken_breast_raw")), ["chicken_breast_raw"], "Named once")
        XCTAssertEqual(try left("PH118", ("chicken_breast_raw", "shrimp_raw")), [], "A pan that fries raw chicken fries raw prawns")
        XCTAssertEqual(try left("PH118", ("chicken_breast_raw", "chicken_leg_skin_raw")), ["chicken_leg_skin_raw"], "But not a whole leg, which no dish of the book uses")
        XCTAssertEqual(try left("ME06", ("sardine_oil", "tuna_raw")), ["tuna_raw"], "Raw tuna belongs only into a dish that is eaten raw")
        XCTAssertEqual(try left("JP102", ("salmon_raw", "tuna_raw")), [])
        XCTAssertEqual(try left("US101", ("rot_breast", "scanned")), ["scanned"], "Nobody knows whether a pack from a scan is cooked")
        XCTAssertEqual(try left("PH118", ("chicken_breast_raw", "scanned")), [])
        XCTAssertEqual(try left("US101", ("cabbage", "cauliflower"), ("carrot", "mushroom")), [], "Vegetables may stay raw")
    }

    func testAScannedFoodTakesThePlaceOfAnotherAndIsLoggedWithItsOwnRow() throws {
        let table = table(), words = try XCTUnwrap(Cookbook.words(.english)), start = try dinner(table), key = start.foods[0].food
        var row = Food(id: UUID().uuidString.lowercased(), ownerUserID: nil, name: "From the shelf", namesI18n: [:], source: "open_food_facts",
                       nutritionBasis: "per_100g", preparationState: "as_sold", kcal100: 350, protein100: 12, carbs100: 70, fat100: 2, confidence: "complete")
        let label = try XCTUnwrap(PlanPlate.OtherFood(row)), now = start.takeInstead(row.id, label: label, for: key, table)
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
        let table = table(), now = table.serve(try dinner(table).dish, Self.day, "dinner", with: guest), pot = try XCTUnwrap(now.pot)
        for (index, each) in now.foods.enumerated() {
            XCTAssertEqual(pot.mine[index].grams + pot.theirs[index].grams, each.grams, accuracy: 1e-6)
        }
        XCTAssertEqual(now.totals.kcal, now.goal.kcal, accuracy: now.goal.kcal * 0.12)
        XCTAssertGreaterThan(pot.mine[0].grams, pot.theirs[0].grams)
        XCTAssertEqual(now.mine, pot.mine)
    }

    func testADishForTonightComesBackWithExactlyTheGramsItWasGiven() throws {
        let table = table(), start = try dinner(table, 1), now = try XCTUnwrap(start.setByHand(start.foods[0].food, by: 1))
        let back = try XCTUnwrap(table.servePlanned(now.chosen(), Self.day, "dinner"))
        XCTAssertEqual(back.foods, now.foods)
        XCTAssertEqual(back.sides, now.sides)
        XCTAssertEqual(back.hand, now.hand)
        XCTAssertEqual(back.totals, now.totals)
        XCTAssertEqual(now.chosen().mine, true)
        XCTAssertEqual(now.chosen().why, [.init(kind: .tonightOnly)])
        XCTAssertNil(now.chosen(isTonight: false).why, "Thursday's lunch is not tonight")
    }
}
