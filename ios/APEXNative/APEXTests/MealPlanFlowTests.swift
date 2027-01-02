import SwiftUI
import XCTest
@testable import APEX

/// What the screens around the plate decide by themselves.
@MainActor
final class MealPlanFlowTests: XCTestCase {
    private let today = "2026-03-04"
    private func book() throws -> Cookbook { try XCTUnwrap(Cookbook.shared) }

    private func facts(at now: String? = nil, meals: [String] = ["breakfast", "lunch", "snack", "dinner"], eaten: [PlanFacts.Eaten] = []) -> PlanFacts {
        let times = ["breakfast": "07:30", "lunch": "12:30", "snack": "16:00", "dinner": "19:00"]
        var facts = PlanFacts(goal: .init(kcal: 2150, protein: 150, carbs: 230, fat: 70), lowest: 1200, meals: meals.map { .init(meal: $0, time: times[$0] ?? "12:00") })
        facts.now = now
        facts.eaten = eaten
        return facts
    }

    private func week(_ facts: PlanFacts, _ change: (inout MealPlan.Answers) -> Void = { _ in }) throws -> MealPlan {
        var plan = MealPlan(madeFor: facts.goal, seed: 7)
        change(&plan.answers)
        return try PlanWeek.fillPlan(plan, from: today, days: MealPlanFlow.week, facts, book()).plan
    }

    private func day(_ count: Int) -> String { PlanNumbers.addDays(today, count) }

    private func answers(_ plan: MealPlan, _ change: (inout MealPlan.Answers) -> Void) -> MealPlan.Answers {
        var answers = plan.answers
        change(&answers)
        return answers
    }

    // MARK: - Next

    func testAtFiveInTheAfternoonDinnerComesNextAndLateAtNightTomorrow() throws {
        let morning = facts(at: "06:30"), plan = try week(morning)
        XCTAssertEqual(MealPlanFlow.next(plan, today: today, morning), .init(day: today, meal: "breakfast"))
        XCTAssertEqual(MealPlanFlow.next(plan, today: today, facts(at: "17:10")), .init(day: today, meal: "dinner"))
        XCTAssertEqual(MealPlanFlow.next(plan, today: today, facts(at: "23:30")), .init(day: day(1), meal: "breakfast"))
        XCTAssertEqual(MealPlanFlow.next(plan, today: today, facts(at: "14:30"), onlyMain: true), .init(day: today, meal: "dinner"), "A snack is no first cooking")
    }

    func testAPlanMadeAtFiveHasNoBreakfastOfToday() throws {
        let plan = try week(facts(at: "17:00"))
        XCTAssertNil(plan.days[today]?["breakfast"])
        XCTAssertNotNil(plan.days[today]?["dinner"])
    }

    // MARK: - By itself

    func testThePlanGoesOnWhenFewDaysAreLeftSaysHowFarAndOnlyOnce() throws {
        let known = facts(at: "09:00"), plan = try week(known), later = day(4)
        let tended = MealPlanFlow.tended(plan, today: later, known, try book())
        XCTAssertEqual(tended.goesOnUntil, PlanNumbers.addDays(later, 6))
        XCTAssertEqual(MealPlanFlow.daysAhead(tended.plan, today: later).count, 7)
        XCTAssertEqual(tended.plan.days[day(5)], plan.days[day(5)], "A day that was planned stays as it was")
        let again = MealPlanFlow.tended(tended.plan, today: later, known, try book())
        XCTAssertEqual(again.plan, tended.plan)
        XCTAssertNil(again.goesOnUntil)
    }

    func testWithThreeDaysLeftNothingHappens() throws {
        let known = facts(at: "09:00"), plan = try week(known)
        let tended = MealPlanFlow.tended(plan, today: day(3), known, try book())
        XCTAssertNil(tended.goesOnUntil)
        XCTAssertEqual(tended.plan.days.keys.sorted().last, day(6))
    }

    func testABreakLeavesTheDaysEmptyAndEndsByItself() throws {
        let known = facts(at: "09:00"), book = try book(), plan = try week(known)
        let resting = MealPlanFlow.paused(plan, today: today, days: 3, known, book).plan
        XCTAssertTrue((0..<3).allSatisfy { resting.days[day($0)]?.isEmpty ?? true })
        XCTAssertEqual(MealPlanFlow.startsAgain(resting, today: today, known), day(3))
        XCTAssertEqual(resting.days[day(4)], plan.days[day(4)], "What was planned for later stays")
        XCTAssertEqual((0..<5).map { MealPlanFlow.isInBreak(resting, day($0), today: today, known) }, [true, true, true, false, false])
        XCTAssertTrue(MealPlanFlow.isInBreak(resting, day(1), today: today, facts(at: "23:30")), "Late in the evening it is still one")
        XCTAssertFalse(MealPlanFlow.isInBreak(plan, today, today: today, known))
        XCTAssertEqual(MealPlanFlow.tended(resting, today: today, known, book).plan, resting, "Nothing fills a break")
        XCTAssertNil(MealPlanFlow.startsAgain(MealPlanFlow.tended(resting, today: day(3), known, book).plan, today: day(3), known))
        let back = MealPlanFlow.resumed(resting, today: today, known, book).plan
        XCTAssertNil(MealPlanFlow.startsAgain(back, today: today, known))
        XCTAssertTrue((0..<3).allSatisfy { back.days[day($0)]?["dinner"] != nil })
        XCTAssertEqual(back.days[day(4)], resting.days[day(4)])
    }

    func testLateInTheEveningIsNoBreak() throws {
        let plan = try week(facts(at: "23:30"))
        XCTAssertNil(MealPlanFlow.startsAgain(plan, today: today, facts(at: "23:30")))
    }

    func testNewAnswersKeepWhatWasEaten() throws {
        var plan = try week(facts(at: "06:30"))
        plan.batches = [.init(id: "a", dish: "RO103", meal: "lunch", day: today, portions: [:], boxes: [.init(id: "b", of: "me", place: "freezer")])]
        let eaten = facts(at: "13:00", eaten: [.init(day: today, meal: "breakfast", sum: .init(kcal: 500, protein: 30, carbs: 50, fat: 15), foods: [])])
        let next = MealPlanFlow.answered(plan, answers(plan) { $0.stop = 2 }, today: today, eaten, try book()).plan
        XCTAssertEqual(next.batches, plan.batches, "The boxes are in the fridge, whatever was answered")
        XCTAssertEqual(next.days[today]?["breakfast"], plan.days[today]?["breakfast"])
        XCTAssertTrue((1..<7).allSatisfy { next.days[day($0)]?["dinner"] != nil }, "Filled in the same step")
        XCTAssertNotEqual(next.days, plan.days)
        XCTAssertEqual(MealPlanFlow.tended(next, today: today, eaten, try book()).plan, next)
    }

    func testNothingLeftOutIsSeenAgainAndNoDayStaysEmpty() throws {
        let known = facts(at: "06:30"), book = try book()
        var plan = try week(known)
        let far = try XCTUnwrap(plan.days[day(5)]?["dinner"])
        plan.days[day(5)]?["dinner"]?.mine = true
        let next = MealPlanFlow.answered(plan, answers(plan) { ($0.diet, $0.leaveOut) = (.vegetarian, ["gluten", "milk"]) }, today: today, known, book).plan
        XCTAssertEqual(MealPlanFlow.daysAhead(next, today: today), (0..<7).map(day))
        let table = PlanTable(next, known, book)
        for planned in next.days.values.flatMap(\.values) {
            XCTAssertTrue(PlanEater.mayEat(try XCTUnwrap(table.dish(planned.dish)), next.answers, hidden: [], book), planned.dish)
        }
        // The same when only what the person chose is left, five days ahead.
        plan.days = [day(5): ["dinner": far]]
        plan.days[day(5)]?["dinner"]?.mine = true
        XCTAssertEqual(MealPlanFlow.daysAhead(MealPlanFlow.tended(plan, today: today, known, book).plan, today: today), (0..<6).map(day))
    }

    func testTheOtherWayToWeighKeepsEveryDish() throws {
        let known = facts(at: "13:30"), book = try book(), plan = try week(facts(at: "06:30"))
        let next = MealPlanFlow.answered(plan, answers(plan) { $0.way = .original }, today: today, known, book).plan
        for (day, meals) in plan.days {
            XCTAssertEqual(next.days[day]?.mapValues(\.dish), meals.mapValues(\.dish))
        }
        XCTAssertEqual(next.days[today]?["breakfast"], plan.days[today]?["breakfast"], "Breakfast is over")
        XCTAssertEqual(next.days[day(1)]?["dinner"]?.way, .original)
        XCTAssertTrue((1..<7).contains { next.days[day($0)]?["dinner"]?.foods != plan.days[day($0)]?["dinner"]?.foods }, "The grams are other ones")
        XCTAssertNil(MealPlanFlow.tended(next, today: today, known, book).goesOnUntil)
    }

    func testSomeoneElseAtDinnerOrOneToolMoreLeavesTheWeek() throws {
        let known = facts(at: "09:00"), book = try book(), plan = try week(known)
        func days(_ change: (inout MealPlan.Answers) -> Void) -> [String: [String: MealPlan.Dish]] {
            MealPlanFlow.answered(plan, answers(plan, change), today: today, known, book).plan.days
        }
        XCTAssertEqual(days { $0.guests = [.init(id: UUID(), name: "", sex: "male", kg: 85, goal: .maintain, level: .moderate)] }, plan.days)
        XCTAssertEqual(days { $0.appliances.append("grill") }, plan.days)
        XCTAssertNotEqual(days { $0.appliances = ["kettle"] }, plan.days, "What nobody can cook any more goes")
    }

    func testTheMinutesAreThoseOfTheToolsAtHome() throws {
        let book = try book(), potato = try XCTUnwrap(book.dishes.first { $0.id == "US107" })
        func minutes(_ tools: [String]) throws -> Int {
            let plan = MealPlan(answers: .init(appliances: tools), madeFor: facts().goal, seed: 1)
            return try XCTUnwrap(MealPlanFlow.minutes(.init(dish: potato.id, foods: potato.foods, way: .original), plan, book))
        }
        XCTAssertEqual(try minutes(["microwave"]), potato.work)
        XCTAssertGreaterThan(try minutes(["hob"]), potato.work, "A pot is more work than the microwave")
    }

    func testNewAnswersAreNoPlanThatWentOnByItself() throws {
        let known = facts(at: "09:00"), book = try book(), plan = try week(known)
        let next = MealPlanFlow.answered(plan, answers(plan) { $0.stop = 2 }, today: today, known, book).plan
        XCTAssertNil(MealPlanFlow.tended(next, today: today, known, book).goesOnUntil)
    }

    /// The oven goes, and on the same plate another dish is taken for tomorrow. One new week holds both.
    func testADishTakenTogetherWithNewAnswersStaysInTheNewWeek() throws {
        let known = facts(at: "09:00"), book = try book(), opened = try week(known), spot = MealPlanFlow.Spot(day: day(1), meal: "dinner")
        var poor = opened
        poor.answers.appliances.removeAll { $0 == "oven" }
        XCTAssertFalse(PlanTools.keepsDishes(opened.answers, poor.answers))
        var taken = try XCTUnwrap(PlanDay.alternatives(poor, spot.day, spot.meal, known, book).last { $0.missing == nil }).planned
        taken.mine = true
        let next = MealPlanFlow.swapped(poor, spot, to: taken), now = MealPlanFlow.crossed(opened, "chickpeas_tin", on: today)
        let done = MealPlanFlow.answered(now, from: opened, to: next, today: today, known, book).plan
        XCTAssertEqual(done.days[spot.day]?[spot.meal], taken)
        XCTAssertEqual(done.swaps, next.swaps)
        XCTAssertEqual(done.answers, next.answers)
        XCTAssertEqual(done.bought, now.bought, "What another device changed meanwhile stays")
        XCTAssertTrue(done.days.values.flatMap(\.values).allSatisfy { PlanTools.cooked($0.dish, done, book)?.missing == nil }, "And the rest of the week can be cooked")
    }

    func testADishOfANewerAppStaysAsItIs() throws {
        let known = facts(at: "09:00"), book = try book()
        var plan = try week(known)
        let new = MealPlan.Dish(dish: "from_next_year", foods: [.init("moon_rice", 200)], way: .tailored)
        plan.days[day(2)]?["dinner"] = new
        XCTAssertTrue(MealPlanFlow.isUnknown(new, plan, book))
        XCTAssertEqual(MealPlanFlow.tended(plan, today: day(1), known, book).plan.days[day(2)]?["dinner"], new)
        XCTAssertEqual(MealPlanFlow.tended(plan, today: today, known, book).plan, plan, "Nothing around it moves either")
        for change in [{ $0.way = .original }, { $0.stop = 3 }] as [(inout MealPlan.Answers) -> Void] {
            let next = MealPlanFlow.answered(plan, answers(plan, change), today: today, known, book).plan
            XCTAssertEqual(MealPlanFlow.tended(next, today: today, known, book).plan.days[day(2)]?["dinner"], new)
        }
        let stricter = MealPlanFlow.answered(plan, answers(plan) { $0.leaveOut = ["nuts"] }, today: today, known, book).plan
        XCTAssertNotEqual(stricter.days[day(2)]?["dinner"], new, "Nobody here knows whether it holds nuts")
        XCTAssertNotNil(stricter.days[day(2)]?["dinner"])
        // Another person who eats no meat: the dish may stay, a food nobody knows may not.
        var strict = try week(known) { $0.diet = .vegetarian }
        let newDish = MealPlan.Dish(dish: "from_next_year", foods: [.init("pasta_dry", 80)], way: .tailored)
        strict.days[day(2)]?["dinner"] = newDish
        strict.days[day(3)]?["dinner"]?.foods.append(.init("moon_rice", 20))
        let safe = MealPlanFlow.tended(strict, today: today, known, book).plan
        XCTAssertEqual(safe.days[day(2)]?["dinner"], newDish)
        XCTAssertNotNil(safe.days[day(3)]?["dinner"])
        XCTAssertFalse(safe.days.values.flatMap(\.values).flatMap(\.foods).contains { $0.food == "moon_rice" })
        let gone = MealPlan.Dish(dish: "own:gone", foods: [.init("rice_white_dry", 80)], way: .tailored)
        XCTAssertFalse(MealPlanFlow.isUnknown(gone, plan, book), "A deleted recipe makes room for another dish")
    }

    func testAUsualMealIsNoBreak() throws {
        let foods = [MealPlan.Portion("pasta_dry", 80)]
        let same = (1...5).map { PlanFacts.Eaten(day: day(-$0), meal: "dinner", sum: .init(kcal: 600, protein: 30, carbs: 80, fat: 15), foods: foods) }
        let known = facts(at: "17:00", eaten: same), plan = try week(known)
        XCTAssertNil(plan.days[today]?["dinner"], "The plan leaves a habit alone")
        XCTAssertNil(MealPlanFlow.startsAgain(plan, today: today, known))
    }

    @MainActor func testEveryAllergenOfTheCookbookCanBeLeftOut() {
        XCTAssertEqual(Set(MealPlanDietQuestion.allergens.map(\.id)), Set(Cookbook.allergens))
    }

    func testAFoodUntickedAndTickedAgainKeepsTheWeek() throws {
        let known = facts(at: "09:00"), book = try book(), plan = try week(known) { $0.leaveOut = ["milk", "nuts"] }
        var leaveOut = plan.answers.leaveOut
        for _ in 0..<2 { leaveOut = MealPlanDietQuestion.ticked("milk", in: leaveOut) }
        XCTAssertEqual(leaveOut, ["milk", "nuts"])
        XCTAssertEqual(MealPlanFlow.answered(plan, answers(plan) { $0.leaveOut = leaveOut }, today: today, known, book).plan, plan)
        XCTAssertEqual(MealPlanDietQuestion.ticked("egg", in: ["from next year", "nuts"]), ["egg", "nuts", "from next year"])
    }

    func testANewQuestionTakesNoAnswerInItsFirstHalfSecond() {
        let start = ContinuousClock.now
        var question = MealPlanFresh()
        XCTAssertTrue(question.takesAnswer(at: start), "The first question was opened on purpose")
        question.appeared(at: start)
        for gap in [0, 120, 250, 400, 499] { XCTAssertFalse(question.takesAnswer(at: start + .milliseconds(gap)), "\(gap) ms") }
        XCTAssertTrue(question.takesAnswer(at: start + .milliseconds(500)), "Nobody meets a dead button")
    }

    // MARK: - Swap

    func testAfterTheSecondSwapADishStaysAwayUntilItIsBroughtBack() throws {
        let known = facts(at: "06:30"), book = try book()
        var plan = try week(known)
        let old = try XCTUnwrap(plan.days[day(1)]?["dinner"]?.dish)
        for spot in [MealPlanFlow.Spot(day: day(1), meal: "dinner"), .init(day: day(3), meal: "dinner")] {
            plan.days[spot.day]?["dinner"]?.dish = old
            let other = try XCTUnwrap(PlanDay.alternatives(plan, spot.day, spot.meal, known, book).first { $0.planned.dish != old }).planned
            plan = MealPlanFlow.swapped(plan, spot, to: other)
            XCTAssertEqual(plan.days[spot.day]?["dinner"]?.dish, other.dish)
        }
        XCTAssertEqual(plan.swaps.map(\.dish), [old, old])
        XCTAssertTrue(PlanLearn.learnSwaps(plan).dishes.contains(old))
        XCTAssertFalse(PlanLearn.learnSwaps(MealPlanFlow.broughtBack(plan, dish: old)).dishes.contains(old))
    }

    func testTheSameDishAgainIsNoSwap() throws {
        let plan = try week(facts()), dinner = try XCTUnwrap(plan.days[today]?["dinner"])
        XCTAssertTrue(MealPlanFlow.swapped(plan, .init(day: today, meal: "dinner"), to: dinner).swaps.isEmpty)
    }

    // MARK: - Shop

    func testAListIsTheSameListTwoDaysLater() throws {
        var plan = MealPlanFlow.crossed(try week(facts()), "chickpeas_tin", on: today)
        XCTAssertEqual(MealPlanFlow.listStart(plan, today: day(2)), today)
        XCTAssertEqual(MealPlanFlow.listStart(plan, today: day(7)), day(7), "After a week it is an old list")
        XCTAssertEqual(MealPlanFlow.listStart(MealPlanFlow.newList(plan, today: day(2)), today: day(2)), day(2))
        plan = MealPlanFlow.crossed(plan, "chickpeas_tin", on: today)
        XCTAssertTrue(plan.bought.isEmpty, "A second tap takes the tick away")
    }

    func testWhoEatsWithYouIsInTheBasket() throws {
        let known = facts()
        let alone = try week(known), together = try week(known) {
            $0.guests = [.init(id: UUID(), name: "", sex: "male", kg: 85, goal: .maintain, level: .moderate)]
        }
        let mine = try XCTUnwrap(together.days[today]?["dinner"]), both = MealPlanFlow.forTheShop(together, known, try book())
        let shared = try XCTUnwrap(both.days[today]?["dinner"])
        XCTAssertEqual(both.days[today]?["lunch"], together.days[today]?["lunch"], "Only dinner is shared")
        for (one, two) in zip(mine.foods, shared.foods) { XCTAssertGreaterThan(two.grams, one.grams * 1.5) }
        XCTAssertEqual(MealPlanFlow.forTheShop(alone, known, try book()), alone)

        var once = together
        once.answers.guests[0].onPlate = true
        XCTAssertEqual(MealPlanFlow.forTheShop(once, known, try book()), once, "Picked on a plate once, nobody eats along every evening")
        once.answers.guests = MealPlanGuestQuestion.together(once.answers.guests)
        XCTAssertEqual(once, together, "\"Someone eats with me\" makes the one the app remembers count")
        XCTAssertEqual(MealPlanGuestQuestion.together([]).eatAlong.count, 1)
    }

    func testThePotIsForEverybodyWhoEatsFromIt() throws {
        let known = facts(), book = try book(), spot = MealPlanFlow.Spot(day: today, meal: "dinner")
        let rice = MealPlan.Portion("rice_dry", 80), egg = MealPlan.Portion("egg", 55), yogurt = MealPlan.Portion("greek2", 100)
        XCTAssertNotNil(book.foods["egg"]?.unitGrams)
        var plan = MealPlan(madeFor: known.goal, seed: 1), dinner = MealPlan.Dish(dish: "a", foods: [rice, egg, yogurt], way: .tailored)
        dinner.sides = ["greek2"]
        plan.days = [today: ["dinner": dinner]]
        func pot(_ plan: MealPlan) -> (dish: MealPlan.Dish, plates: Int) { MealPlanFlow.pot(plan, spot, dinner, known, book) }
        XCTAssertEqual(pot(plan).dish, dinner)
        XCTAssertEqual(pot(plan).plates, 1)

        var later = dinner
        later.from = today
        plan.days[day(2)] = ["lunch": later]
        XCTAssertEqual(pot(plan).plates, 2)
        XCTAssertEqual(pot(plan).dish.foods, [.init("rice_dry", 160), .init("egg", 110), yogurt], "The yogurt next to it is not cooked")

        plan.answers.guests = [.init(id: UUID(), name: "", sex: "male", kg: 85, goal: .maintain, level: .moderate)]
        let table = pot(plan)
        XCTAssertEqual(table.plates, 3)
        XCTAssertGreaterThan(try XCTUnwrap(table.dish.foods.first).grams, 200)
        let eggs = table.dish.foods[1].grams / (book.foods["egg"]?.unitGrams ?? 1)
        XCTAssertEqual(eggs, eggs.rounded(), "Nobody boils half an egg")
        XCTAssertEqual(MealPlanFlow.pot(plan, spot, .init(dish: "b", foods: [rice], way: .tailored), known, book).plates, 1, "Another dish than the planned one is for one")
    }

    func testTheShopKnowsWhatWasReallyEaten() throws {
        let book = try book(), planned = [MealPlan.Portion("chickpeas_tin", 120), .init("pasta_dry", 80)]
        var plan = MealPlan(madeFor: facts().goal, seed: 1)
        plan.days = [today: ["dinner": .init(dish: "a", foods: planned, way: .tailored)], day(1): ["dinner": .init(dish: "b", foods: planned, way: .tailored)]]
        let known = facts(eaten: [.init(day: today, meal: "dinner", sum: .init(kcal: 500, protein: 40, carbs: 40, fat: 10),
                                        foods: [.init("pasta_dry", 100), .init("chicken_breast_raw", 150), .init("Pizza", 300)])])
        XCTAssertEqual(MealPlanFlow.forTheShop(plan, known, book).days[today]?["dinner"]?.foods, [.init("pasta_dry", 100), .init("chicken_breast_raw", 150)])
        let list = MealPlanFlow.forTheShop(plan, list: today, known, book)
        XCTAssertEqual(list.days[today]?["dinner"]?.foods, [.init("pasta_dry", 100)], "Nobody buys chicken for yesterday")
        XCTAssertEqual(list.days[day(1)], plan.days[day(1)])
        XCTAssertTrue(PlanShopping.openPacks(plan, day(1), book).contains { $0.food == "chickpeas_tin" })
        XCTAssertFalse(PlanShopping.openPacks(MealPlanFlow.forTheShop(plan, known, book), day(1), book).contains { $0.food == "chickpeas_tin" }, "The tin is still closed")
    }

    func testTheSharedListGoesByAisleAndLeavesOutTheBasket() throws {
        let language = LanguageState.shared, before = language.language
        defer { language.language = before }
        language.language = .german
        let known = facts(), book = try book(), plan = try week(known), words = try XCTUnwrap(Cookbook.words(.german))
        let items = PlanShopping.shoppingList(plan, from: today, days: 7, book).filter { $0.buy > 0 }, names = MealPlanNames(plan, words)
        let text = MealPlanShopping.text(Array(items.dropFirst()), names, book)
        XCTAssertEqual(text.components(separatedBy: "\n").count { $0.hasPrefix("- ") }, items.count - 1)
        XCTAssertFalse(text.contains("- \(names.food(items[0].food)),"))
        XCTAssertTrue(text.contains("Obst und Gemüse\n- "))
        XCTAssertEqual(Set(MealPlanShopping.aisles.map(\.0)).isSuperset(of: Set(items.map(\.aisle))), true, "Every aisle has a place on the list")
        for (food, grams, said) in [("pepper", 110.0, "etwa 1 Stück"), ("pepper", 150, "etwa 1 Stück"), ("pepper", 160, "etwa 2 Stück"), ("garlic", 1, "1 Zehe")] {
            let item = PlanShopping.Item(food: food, aisle: .produce, need: grams, buy: grams, packs: nil)
            XCTAssertEqual(names.basket(item, book), said.unbroken, "Nobody buys three quarters of a pepper")
        }
    }

    // MARK: - The evening before, and one plate a day

    func testWhatMustSoakIsSaidTheEveningBefore() throws {
        let known = facts(), book = try book()
        let soaks = try XCTUnwrap(book.dishes.first { dish in
            dish.ahead == true && (book.steps[dish.id] ?? []).contains { $0.action == "soak_overnight" && !$0.foods.isEmpty }
        })
        var plan = MealPlan(madeFor: known.goal, seed: 1)
        plan.days[day(1)] = ["dinner": .init(dish: soaks.id, foods: soaks.foods.map { .init($0.food, $0.grams) }, way: .original)]
        let ahead = MealPlanFlow.aheadOf(plan, today: today, known, book)
        XCTAssertEqual(ahead.map(\.what), [.soak])
        let soaked = try XCTUnwrap(ahead.first).foods, first = try XCTUnwrap(soaked.first)
        func tonight(_ change: (inout MealPlan.Dish) -> Void) -> [String] {
            var other = plan
            change(&other.days[day(1)]!["dinner"]!)
            return MealPlanFlow.aheadOf(other, today: today, known, book).flatMap(\.foods)
        }
        let dry = try XCTUnwrap(["black_beans_dry", "chickpea_dry"].first { $0 != first && book.foods[$0] != nil })
        func with(_ other: String) -> [String] {
            tonight { $0.instead = [first: other]; $0.foods = $0.foods.map { $0.food == first ? .init(other, $0.grams) : $0 } }
        }
        XCTAssertEqual(with(dry), [dry] + soaked.dropFirst())
        XCTAssertEqual(with("chickpeas_tin"), Array(soaked.dropFirst()), "A tin needs no water")
        XCTAssertEqual(tonight { $0.hand = [first]; $0.foods.removeAll { $0.food == first } }, Array(soaked.dropFirst()), "Taken off")
        XCTAssertTrue(MealPlanFlow.aheadOf(plan, today: day(1), known, book).isEmpty, "On the day itself it is too late")
        plan.days[day(1)]?["dinner"]?.from = today
        XCTAssertTrue(MealPlanFlow.aheadOf(plan, today: today, known, book).isEmpty, "The second half of a pot is ready")
    }

    func testOnlyOneMealIsHalfTheDay() {
        XCTAssertEqual(MealPlanFlow.halfADay(facts(meals: ["dinner"])), "dinner")
        XCTAssertNil(MealPlanFlow.halfADay(facts()))
    }

    func testTheSimplerDinnerIsAskedOnlyWhereItWouldBeSimpler() throws {
        let known = facts(at: "09:00"), book = try book(), plan = try week(known) { $0.stop = 3 }
        let dinner = try XCTUnwrap(plan.days[today]?["dinner"]), stop = try XCTUnwrap(book.dishes.first { $0.id == dinner.dish }).stop
        XCTAssertEqual(MealPlanFlow.asksForSimple(plan, today: today, known, book), stop > 0)
        var chosen = plan
        chosen.days[today]?["dinner"]?.mine = true
        XCTAssertFalse(MealPlanFlow.asksForSimple(chosen, today: today, known, book))
        XCTAssertFalse(MealPlanFlow.asksForSimple(try week(known) { $0.stop = 0 }, today: today, known, book), "It is simple already")
    }

    // MARK: - Own recipes

    func testAChangedRecipeIsWeighedAnewWhereItStands() throws {
        let known = facts(), book = try book()
        var recipe = MealPlan.Recipe(id: "abc", name: "Sunday pasta", serves: 2, meal: "dinner", foods: [.init("pasta_dry", 200), .init("chicken_breast_raw", 300)])
        XCTAssertNotNil(book.foods["pasta_dry"])
        XCTAssertNotNil(book.foods["chicken_breast_raw"])
        var plan = MealPlanFlow.withRecipe(try week(known), recipe, today: today, known, book)
        XCTAssertEqual(plan.recipes, [recipe])
        XCTAssertEqual(MealPlanFlow.placeFor(recipe, in: plan, today: today, known), .init(day: today, meal: "dinner"))
        var free = MealPlan(answers: answers(plan) { $0.week = false }, madeFor: known.goal, seed: 1, recipes: [recipe])
        XCTAssertEqual(MealPlanFlow.placeFor(recipe, in: free, today: today, known), .init(day: today, meal: "dinner"), "Without a week it is the next dinner")
        XCTAssertEqual(MealPlanFlow.placeFor(recipe, in: free, today: today, facts(at: "23:30"))?.day, day(1))
        recipe.meal = "post_workout"
        XCTAssertNil(MealPlanFlow.placeFor(recipe, in: free, today: today, known), "Nobody asked for that meal")
        recipe.meal = "dinner"
        free.days[today] = ["dinner": .init(dish: "RO103", foods: [], way: .original, from: day(-1), box: .init(batch: "a", id: "b"))]
        XCTAssertNil(PlanTable(free, known, book).servePlanned(try XCTUnwrap(free.days[today]?["dinner"]), today, "dinner")?.chosen().box, "Chosen, it is a dish to cook and no box")
        plan.days[today]?["dinner"] = .init(dish: "own:abc", foods: [.init("pasta_dry", 100), .init("chicken_breast_raw", 150)], way: .original, mine: true)
        recipe.foods = [.init("pasta_dry", 200), .init("chicken_breast_raw", 200)]
        plan = MealPlanFlow.withRecipe(plan, recipe, today: today, known, book)
        XCTAssertEqual(plan.days[today]?["dinner"]?.foods.count, 2)
        XCTAssertEqual(plan.recipes.count, 1)
        plan.days[today]?["dinner"]?.hand = ["pasta_dry", "chicken_breast_raw"]
        plan.days[today]?["dinner"]?.foods = [.init("pasta_dry", 140), .init("chicken_breast_raw", 90)]
        recipe.foods = [.init("pasta_dry", 200), .init("chickpeas_tin", 240)]
        let fewer = try XCTUnwrap(MealPlanFlow.withRecipe(plan, recipe, today: today, known, book).days[today]?["dinner"])
        XCTAssertEqual(fewer.hand, ["pasta_dry"])
        XCTAssertEqual(fewer.foods.first { $0.food == "pasta_dry" }?.grams, 140, "Grams set by hand stay")
        XCTAssertFalse(fewer.foods.contains { $0.food == "chicken_breast_raw" })
        XCTAssertTrue(MealPlanFlow.withoutRecipe(plan, "abc").recipes.isEmpty)

        // "I have no chicken, I take tofu", and then the recipe changes.
        let table = PlanTable(plan, known, book), goal = PlanGoal.goalOf(today, "dinner", known)
        let tofu = table.putInstead(try XCTUnwrap(plan.days[today]?["dinner"]), "chicken_breast_raw", "tofu", goal)
        XCTAssertEqual(tofu.instead, ["chicken_breast_raw": "tofu"])
        plan.days[today]?["dinner"] = tofu
        recipe.foods = [.init("pasta_dry", 160), .init("chicken_breast_raw", 300)]
        let still = MealPlanFlow.withRecipe(plan, recipe, today: today, known, book).days[today]?["dinner"]
        XCTAssertEqual(still?.instead, tofu.instead)
        XCTAssertEqual(still?.foods.map(\.food).sorted(), ["pasta_dry", "tofu"])
        recipe.foods = [.init("pasta_dry", 160), .init("chickpeas_tin", 240)]
        let without = MealPlanFlow.withRecipe(plan, recipe, today: today, known, book).days[today]?["dinner"]
        XCTAssertNil(without?.instead, "Nothing to replace any more")
        XCTAssertEqual(without?.foods.map(\.food).sorted(), ["chickpeas_tin", "pasta_dry"])
    }

    /// Nobody knows what is in it, so it is only for whoever eats everything.
    func testAScannedFoodCountsAsWhatAnyoneLeavesOut() throws {
        let scanned = Food(id: UUID().uuidString.lowercased(), ownerUserID: nil, name: "Pie", namesI18n: [:], source: "open_food_facts",
                           nutritionBasis: "per_100g", preparationState: "as_sold", kcal100: 240, protein100: 9, carbs100: 25, fat100: 11, confidence: "complete")
        let book = try book().adding(scanned)
        let dish = PlanTable.ownDish(.init(id: "abc", name: "Pie", serves: 1, meal: "lunch", foods: [.init(scanned.id, 200)]))
        func isOffered(_ change: (inout MealPlan.Answers) -> Void) -> Bool {
            var answers = MealPlan.Answers()
            change(&answers)
            return PlanEater.mayEat(dish, answers, hidden: [], book)
        }
        XCTAssertTrue(isOffered { _ in })
        for diet in MealPlan.Diet.allCases where diet != .everything { XCTAssertFalse(isOffered { $0.diet = diet }, "\(diet)") }
        for allergen in Cookbook.allergens { XCTAssertFalse(isOffered { $0.leaveOut = [allergen] }, allergen) }
    }

    func testAPastedRecipeIsReadInTheLanguageOfTheApp() throws {
        let book = try book()
        func read(_ text: String, _ language: AppLanguage) throws -> MealPlanFoodFinder.Reading {
            try MealPlanFoodFinder(book, XCTUnwrap(Cookbook.words(language))).read(text, serves: 2)
        }
        let english = try read("Tomato pasta\n\nIngredients:\n- 200 g pasta\n- 1 tin chopped tomatoes\n2 tbsp olive oil\n1 onion\nSalt\n\nMethod:\nBoil the pasta until it is soft and then drain it well in the sink.", .english)
        XCTAssertEqual(english.title, "Tomato pasta")
        func grams(_ reading: MealPlanFoodFinder.Reading, _ part: String) -> Double? { reading.lines.first { $0.food?.contains(part) == true }?.grams }
        XCTAssertEqual(grams(english, "pasta"), 200)
        XCTAssertEqual(grams(english, "pelati"), 400)
        XCTAssertEqual(try XCTUnwrap(grams(english, "olive_oil")), 27, accuracy: 4)
        XCTAssertEqual(english.lines.first { $0.food?.contains("pasta") == true }?.isGuess, false)
        let german = try read("250 g Reis\n2 Eier\n1 EL Olivenöl\n0,5 kg Hähnchenbrust", .german)
        XCTAssertEqual(german.lines.filter { $0.food == nil }.map(\.text), [])
        XCTAssertEqual(grams(german, "rice"), 250)
        XCTAssertEqual(grams(german, "chicken"), 500)
        XCTAssertGreaterThan(try XCTUnwrap(grams(german, "egg")), 90)
        // The nearest name is the right one: salt is no salami, and what an onion is cut like is no food.
        for (line, language, food) in [
            ("1 onion, chopped as fine as the celery", .english, "onion"), ("1 Zwiebel", .german, "onion"), ("2 Zwiebeln", .german, "onion"), ("3 Knoblauchzehen", .german, "garlic"),
            ("200 g Mehl", .german, "flour"), ("2 EL Öl", .german, "oil"), ("1 cebolla", .spanish, "onion"), ("3 cepe", .romanian, "onion"), ("100 g Greek yoghurt 10 %", .english, "greek10"),
        ] as [(String, AppLanguage, String)] {
            XCTAssertEqual(try read(line, language).lines.map(\.food), [food], line)
        }
        XCTAssertEqual(try read("1 lemon", .english).lines.map(\.isGuess), [true], "One lemon is not one spoon of juice")
        XCTAssertEqual(try read("200 ml Wasser\n200 ml water", .german).lines, [], "Water has nothing to weigh")
        for language in AppLanguage.allCases {
            let words = try XCTUnwrap(Cookbook.words(language))
            for food in ["salt", "butter", "egg", "milk", "mango", "pear", "celery", "lime_juice", "feta", "honey", "melon", "peanut", "beef_mince_raw"] {
                XCTAssertEqual(try read("100 g " + XCTUnwrap(words.foods[food]), language).lines.map(\.food), [food], "\(language)")
            }
        }
        let unknown = try read("300 g dragon scales", .english)
        XCTAssertEqual(unknown.lines.map(\.food), [nil], "What nobody knows is shown, not dropped")
    }

    /// Lines of real recipes, with the foods each one may become. A wrong food without a sign is what an allergy does not forgive,
    /// and so is a line that goes missing. Where no food stands behind a line, a person has to look.
    func testNoLineOfARealRecipeBecomesTheWrongFoodWithoutASign() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "recipe-lines", withExtension: "json", subdirectory: "cookbook"))
        let all = try JSONDecoder().decode([String: [[String]]].self, from: Data(contentsOf: url)), book = try book()
        for language in AppLanguage.allCases {
            let lines = try XCTUnwrap(all[language == .swissGerman ? "de" : language.rawValue], language.rawValue)
            let finder = MealPlanFoodFinder(book, try XCTUnwrap(Cookbook.words(language)))
            var right = 0
            for line in lines {
                let found = finder.read(line[0], serves: 2).lines, wanted = line[1].components(separatedBy: "+").map { $0.components(separatedBy: " ") }
                let sure = found.filter { !$0.isUnsure }.compactMap(\.food), isRead = !found.isEmpty && sure.count == found.count
                let isRight = line[1] == "-" ? found.isEmpty : isRead && sure.count == wanted.count && zip(sure, wanted).allSatisfy { $1.contains($0) }
                let isShown = line[1] == "-" ? found.allSatisfy { $0.food == nil } : !found.isEmpty && !isRead && sure.allSatisfy { food in wanted.contains { $0.contains(food) } }
                XCTAssertTrue(isRight || isShown, "\(language): \(line[0]) becomes \(found.map { $0.food ?? "nothing" }) without a sign")
                right += isRight ? 1 : 0
            }
            XCTAssertGreaterThan(Double(right), 0.9 * Double(lines.count { !$0[1].isEmpty }), "\(language)")
        }
    }

    /// Whole pages, with the foods that are sure and what a person has to look at: a food that only a step names is asked about, one
    /// of the list is not.
    func testNothingAPastedPageNamesGoesMissingAndANormalPageAsksNextToNothing() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "recipe-lines", withExtension: "json", subdirectory: "cookbook"))
        let pages = try XCTUnwrap(JSONDecoder().decode([String: [[String]]].self, from: Data(contentsOf: url))["pages"]), book = try book()
        XCTAssertGreaterThan(pages.count, 12)
        for page in pages {
            let words = try XCTUnwrap(AppLanguage(rawValue: page[0]).flatMap(Cookbook.words)), lines = MealPlanFoodFinder(book, words).read(page[1], serves: 2).lines
            func keys(_ isSure: Bool) -> [String] { lines.filter { ($0.food != nil && !$0.isUnsure) == isSure }.map { $0.food ?? $0.text }.sorted() }
            XCTAssertEqual(keys(true), page[2].components(separatedBy: " ").sorted(), page[1])
            XCTAssertEqual(keys(false), page[3].isEmpty ? [] : page[3].components(separatedBy: ", ").sorted(), page[1])
        }
    }

    func testAmountsInTheEightLanguages() throws {
        let book = try book()
        for (language, line, count, unit) in [
            (.english, "1 ½ cups milk", 1.5, "cup"), (.english, "1/2 onion", 0.5, nil), (.english, "2-3 cloves garlic", 2.5, "clove"), (.italian, "1,5 kg patate", 1.5, "kg"),
            (.italian, "2 cucchiai di olio", 2, "tablespoon"), (.spanish, "3 cdas de aceite", 3, "tablespoon"), (.portuguese, "2 dentes de alho", 2, "clove"),
            (.romanian, "2 linguri ulei", 2, "tablespoon"), (.japanese, "大さじ2 しょうゆ", 2, "tablespoon"), (.japanese, "塩 小さじ1/2", 0.5, "teaspoon"),
            (.japanese, "しょうゆ 大さじ1と1/2", 1.5, "tablespoon"), (.japanese, "みりん 大さじ1と½", 1.5, "tablespoon"), (.thai, "ข้าว 200 กรัม", 200, "g"), (.german, "200g Reis", 200, "g"),
            (.german, "1.000 g Mehl", 1000, "g"), (.english, "1,000 g flour", 1000, "g"), (.spanish, "1 000 g de harina", 1000, "g"), (.german, "1 Packung Speck", 1, "pack"),
            (.portuguese, "1 punhado de amêndoas", 1, "handful"),
        ] as [(AppLanguage, String, Double, String?)] {
            let read = MealPlanFoodFinder(book, try XCTUnwrap(Cookbook.words(language))).amount(in: line)
            XCTAssertEqual(read.count ?? 0, count, accuracy: 0.01, line)
            XCTAssertEqual(read.unit, unit, line)
        }
    }

    func testSearchFindsAFoodByTheStartOfItsName() throws {
        let finder = MealPlanFoodFinder(try book(), try XCTUnwrap(Cookbook.words(.german)))
        XCTAssertTrue(finder.search("kicher").contains("chickpeas_tin"))
        XCTAssertTrue(finder.search("").isEmpty)
        XCTAssertTrue(finder.search("zzzz").isEmpty)
    }

    // MARK: - Large text

    func testAChoiceWiderThanItsRowWrapsInsteadOfRunningOverTheEdge() {
        let row = UIHostingController(rootView: FlowLayout { Text(verbatim: "Fish, but no meat").font(.system(size: 40)) })
        let line = UIFont.systemFont(ofSize: 40).lineHeight
        XCTAssertGreaterThan(row.sizeThatFits(in: CGSize(width: 200, height: 2000)).height, line * 1.5)
        XCTAssertLessThan(row.sizeThatFits(in: CGSize(width: 900, height: 2000)).height, line * 1.5)
    }

    // MARK: - Words

    private let limits: [PlanLimits.Limit] = [
        .kcal, .lowest, .protein, .fibre, .greens, .saltDay, .freeSugar, .mealProtein, .saltWeek, .saturated, .redMeat, .processedMeat, .sameDish, .noDish, .variety,
    ]
    private let helps: [PlanLimits.Help] = [.goalTailored, .anotherMeal, .proteinPowder, .anotherKitchen, .cookMore, .moreAppliances, .unhide]

    func testEveryLimitHasOneSentenceInEveryLanguage() {
        let language = LanguageState.shared, before = language.language
        defer { language.language = before }
        for each in AppLanguage.allCases {
            language.language = each
            for limit in limits {
                for (amount, help) in zip([1.0, 3, 1, 3, 1, 3, 1], helps) {
                    let gave = PlanLimits.GaveWay(limit: limit, day: day(2), meal: limit == .noDish ? "lunch" : nil, amount: amount, aim: 2, helps: [help])
                    let said = MealPlanLimitWords.sentence(gave, today: today)
                    XCTAssertFalse(said.contains("%"), "\(each) \(limit): \(said)")
                    XCTAssertFalse(said.contains("2026"), said)
                }
            }
        }
    }

    func testTheWishForVarietyComesLast() {
        func gave(_ limit: PlanLimits.Limit, _ day: String?) -> PlanLimits.GaveWay { .init(limit: limit, day: day, amount: 1, aim: 2) }
        XCTAssertEqual(MealPlanLimitWords.most([gave(.variety, nil), gave(.fibre, day(1)), gave(.protein, day(2))], from: today)?.limit, .protein)
        XCTAssertNil(MealPlanLimitWords.most([gave(.protein, day(-1))], from: today), "Yesterday needs no advice")
    }

    /// "Rice with furikake" is read as rice, and holds sesame. Nobody said that this is right.
    func testALineThatIsNotSureKeepsARecipeFromWhoeverLeavesSomethingOut() throws {
        let line = "200 g rice with furikake", book = try book(), words = try XCTUnwrap(Cookbook.words(.english))
        let read = try XCTUnwrap(MealPlanFoodFinder(book, words).read(line, serves: 1).lines.first)
        XCTAssertTrue(read.isUnsure && read.food != nil)
        XCTAssertNil(MealPlanRecipeEditor.unclear([]))
        XCTAssertEqual(MealPlanRecipeEditor.unclear([line, line]), [line])
        var recipe = MealPlan.Recipe(id: "a", name: "Seaweed rice", serves: 1, meal: "dinner", foods: [.init("rice_dry", 80), .init("egg", 120)])
        recipe.unknown = MealPlanRecipeEditor.unclear([line])
        var answers = MealPlan.Answers(kitchens: ["japanese"])
        XCTAssertNil(MealPlanFlow.lineInTheWay(recipe, answers, book))
        answers.leaveOut = ["sesame"]
        XCTAssertEqual(MealPlanFlow.lineInTheWay(recipe, answers, book), line)
    }
}
