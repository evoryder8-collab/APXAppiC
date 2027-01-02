import SwiftUI
import XCTest
@testable import APEX

/// The choices on the plate, the sentences it says, and what the week keeps of it.
@MainActor
final class PlateScreenTests: XCTestCase {
    private static let day = "2026-12-30"
    private static let facts = PlanFacts(
        goal: .init(kcal: 2759, protein: 152, carbs: 344, fat: 84), lowest: 1500,
        meals: [.init(meal: "breakfast", time: "07:00"), .init(meal: "lunch", time: "13:00"), .init(meal: "dinner", time: "19:00"), .init(meal: "snack", time: "16:00")]
    )
    private var book: Cookbook!
    private var saved: [MealPlan] = []
    private var kept: [SimplePick] = []
    private let language = LanguageState.shared
    private var before = AppLanguage.english

    override func setUp() async throws {
        book = try XCTUnwrap(Cookbook.shared)
        (saved, kept, before, language.language) = ([], [], language.language, .english)
    }

    override func tearDown() async throws { language.language = before }

    private func model(_ purpose: PlateView.Purpose = .setUp, _ plan: MealPlan? = nil, simple: SimplePick = SimplePick()) async -> PlateModel {
        let start = plan ?? MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1)
        let model = PlateModel(purpose, start, Self.facts, book, today: Self.day, simple: simple, keepSimple: { self.kept.append($0) }) { self.saved.append($0) }
        model.open()
        await laid(model)
        return model
    }

    /// Waits until all four stops are worked out for what is chosen now.
    private func laid(_ model: PlateModel, _ isReady: (PlateModel) -> Bool = { $0.all.count == 4 }) async {
        for _ in 0..<600 where !isReady(model) { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: - The model

    func testTheLastStopWinsAndIsKeptOnceTheHandRests() async {
        let model = await model()
        for stop in [1, 2, 3, 2] { model.move(to: stop) }
        XCTAssertEqual(model.shown?.serving.dish.stop, 2)
        XCTAssertTrue(saved.isEmpty, "Nothing is kept while the finger still moves")
        model.rest()
        model.rest()
        XCTAssertEqual(saved.map(\.answers.stop), [2])
    }

    func testAnotherKitchenShowsItsDinner() async {
        let model = await model()
        model.choose(kitchens: ["thai"])
        XCTAssertNotNil(model.shown, "The plate is never empty in between")
        await laid(model) { $0.shown?.serving.dish.kitchen == "thai" }
        XCTAssertEqual(model.shown?.serving.dish.kitchen, "thai")
        XCTAssertEqual(saved.last?.answers.kitchens, ["thai"])
    }

    func testARecommendedDishIsWeighedAgainAndStays() async throws {
        let model = await model()
        await model.recommend(nil, seen: [])
        let dish = try XCTUnwrap(model.picked).dinner.serving.dish
        XCTAssertEqual(model.shown?.serving.way, .tailored)
        model.choose(.original)
        await laid(model) { $0.shown?.serving.way == .original }
        XCTAssertEqual(model.shown?.serving.way, .original)
        XCTAssertEqual(model.shown?.serving.dish.id, dish.id)
        model.choose(.both)
        await laid(model) { $0.shown?.serving.pot != nil }
        XCTAssertEqual(model.shown?.serving.dish.id, dish.id, "Found for me, eaten by both of us")
    }

    func testTonightOnlyChangesOneMealAndNoAnswer() async throws {
        let table = PlanTable(MealPlan(answers: .init(stop: 2, kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        var plan = table.plan
        let dish = try XCTUnwrap(table.dishAt(2, Self.day, "dinner")).dish
        plan.days = [Self.day: ["dinner": table.serve(dish, Self.day, "dinner").chosen()], "2026-12-31": ["dinner": table.serve(dish, "2026-12-31", "dinner").chosen()]]
        let model = await model(.single(day: Self.day, meal: "dinner"), plan)
        XCTAssertEqual(model.shown?.serving.dish.id, dish.id)
        model.move(to: 0)
        model.choose(kitchens: ["thai"])
        await laid(model) { $0.shown?.serving.dish.stop == 0 && $0.shown?.serving.dish.kitchen == "thai" }
        model.rest()
        XCTAssertTrue(saved.isEmpty)
        model.choose(appliances: Cookbook.appliances)
        XCTAssertEqual(saved.last?.answers.appliances, Cookbook.appliances, "The kitchen is the same tomorrow")
        XCTAssertEqual(saved.last?.answers.kitchens, ["mediterranean"], "Thai was for tonight only")
        XCTAssertEqual(model.plan.answers.kitchens, ["thai"])
        await laid(model) { $0.shown?.serving.dish.stop == 0 && $0.shown?.serving.dish.kitchen == "thai" }
        let easy = try XCTUnwrap(model.shown?.serving.chosen())
        model.take(easy)
        let kept = try XCTUnwrap(saved.last)
        XCTAssertEqual(kept.days[Self.day]?["dinner"]?.dish, easy.dish)
        XCTAssertEqual(kept.days["2026-12-31"], plan.days["2026-12-31"])
    }

    /// What was seen on 2 January: an Indian dinner in the plan, a tap on Thai, and the chicken stayed on the plate.
    func testATappedKitchenShowsItsOwnDinnerOnAPlannedMealToo() async throws {
        var plan = MealPlan(answers: .init(stop: 2, kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1)
        let tandoori = PlanTable(plan, Self.facts, book).serve(try XCTUnwrap(book.findDish("IN145")), Self.day, "dinner").chosen()
        plan.days = [Self.day: ["dinner": tandoori]]
        let model = await model(.single(day: Self.day, meal: "dinner"), plan)
        XCTAssertEqual(model.shown?.serving.dish.id, "IN145")
        XCTAssertEqual(model.plan.answers.kitchens, ["indian"], "The kitchen of the dish is the marked one")
        model.choose(kitchens: ["thai"])
        await laid(model) { $0.shown?.serving.dish.kitchen == "thai" }
        for stop in 0...3 {
            model.move(to: stop)
            XCTAssertEqual(model.shown?.serving.dish.kitchen, "thai", "\(stop)")
        }
        model.move(to: 2)
        model.choose(kitchens: ["indian"])
        await laid(model) { $0.shown?.serving.dish.id == "IN145" }
        XCTAssertEqual(model.shown?.serving.planned.foods, tandoori.foods, "And back again it is the dinner of the plan")
        XCTAssertTrue(saved.isEmpty, "Looking around is no choice")
    }

    /// The same on a planned meal whose kitchens nobody touched: where the plan would choose nothing of them, the list has one with its sign.
    func testTheSliderStaysInTheKitchenOfAPlannedMealAlsoWithoutAStove() throws {
        for kitchen in book.kitchens.map(\.id) {
            var plan = MealPlan(answers: .init(kitchens: [kitchen], appliances: ["kettle", "microwave"]), madeFor: Self.facts.goal, seed: 1)
            let empty = PlanTable(plan, Self.facts, book), first = try XCTUnwrap(empty.dishAt(0, Self.day, "dinner")).dish
            let planned = empty.serve(first, Self.day, "dinner").chosen()
            plan.days = [Self.day: ["dinner": planned]]
            let table = PlanTable(plan, Self.facts, book), room = PlateRoom(table: table, day: Self.day, meal: "dinner", planned: planned, library: [])
            for stop in 0...3 {
                let dish = try XCTUnwrap(room.dinner(at: stop)).serving.dish
                XCTAssertTrue(table.isOf(dish, kitchen), "\(kitchen) \(stop): \(dish.id)")
            }
        }
    }

    /// A second kitchen brings its own dish onto the plate. The dinner of the plan is one tap away in the row, with its grams.
    func testThePlannedDinnerComesBackFromTheRow() async throws {
        var plan = MealPlan(answers: .init(stop: 1, kitchens: ["thai"]), madeFor: Self.facts.goal, seed: 1)
        let table = PlanTable(plan, Self.facts, book), own = table.allFor("dinner").filter { $0.stop == 1 }
        var planned = table.serve(try XCTUnwrap(own.last), Self.day, "dinner").chosen()
        planned.foods[0].grams += 30
        plan.days = [Self.day: ["dinner": planned]]
        let model = await model(.single(day: Self.day, meal: "dinner"), plan)
        XCTAssertEqual(model.shown?.serving.planned.foods, planned.foods)
        model.choose(kitchens: ["thai", "italian"])
        await laid(model) { $0.room?.isPlanned == false && $0.all.count == 4 }
        XCTAssertNotEqual(model.shown?.serving.dish.id, planned.dish)
        model.pick(try XCTUnwrap(model.row.first { $0.id == planned.dish }))
        XCTAssertEqual(model.shown?.serving.dish.id, planned.dish)
        XCTAssertEqual(model.shown?.serving.planned.foods, planned.foods)
    }

    /// Two devices: what one of them left out while the other looked at its first week stays left out.
    func testAWeekThatIsMadeKeepsWhatAnotherDeviceChangedMeanwhile() throws {
        let opened = MealPlan(answers: .init(kitchens: ["thai"], week: false), madeFor: Self.facts.goal, seed: 1)
        var next = opened, now = opened
        (next.answers.week, next.answers.stop) = (true, 2)
        now.answers.leaveOut = ["nuts"]
        now.days = ["2027-01-03": ["lunch": PlanTable(now, Self.facts, book).serve(try XCTUnwrap(book.findDish("TH101")), "2027-01-03", "lunch").chosen()]]
        let made = MealPlanFlow.answered(now, from: opened, to: next, today: Self.day, Self.facts, book).plan
        XCTAssertEqual([made.answers.week == true ? 1 : 0, made.answers.stop], [1, 2])
        XCTAssertEqual(made.answers.leaveOut, ["nuts"])
        XCTAssertEqual(made.days["2027-01-03"]?["lunch"]?.dish, "TH101")
        XCTAssertFalse(made.days.values.flatMap(\.values).contains { book.findDish($0.dish)?.contains.contains("nuts") == true })
    }

    /// A dish taken in the library for a day further on does not end the first week there.
    func testTheFirstWeekHasSevenDaysWhicheverDayADishWasChosenFor() throws {
        for ahead in 0..<7 {
            var plan = MealPlan(answers: .init(kitchens: ["thai"]), madeFor: Self.facts.goal, seed: 1)
            let day = PlanNumbers.addDays(Self.day, ahead)
            plan.days[day] = ["lunch": PlanTable(plan, Self.facts, book).serve(try XCTUnwrap(book.findDish("TH101")), day, "lunch").chosen()]
            let week = MealPlanFlow.wholeWeek(plan, today: Self.day, Self.facts, book).plan
            XCTAssertEqual(MealPlanFlow.daysAhead(week, today: Self.day).count, 7, "\(ahead) days ahead")
            XCTAssertEqual(week.days[day]?["lunch"]?.dish, "TH101")
        }
    }

    func testAMealThatIsTakenOutLeavesNothingBehind() throws {
        let days = [Self.day: ["lunch": MealPlan.Dish(dish: "TH101", foods: [], way: .tailored), "dinner": .init(dish: "TH112", foods: [], way: .tailored)]]
        let plan = MealPlan(answers: .init(week: false), madeFor: Self.facts.goal, seed: 1, days: days)
        let one = MealPlanFlow.takenOut(plan, .init(day: Self.day, meal: "lunch"))
        XCTAssertEqual(one.days[Self.day]?.keys.sorted(), ["dinner"])
        XCTAssertTrue(MealPlanFlow.takenOut(one, .init(day: Self.day, meal: "dinner")).days.isEmpty)
    }

    func testTheRowHasManyDishesAndATappedOneGoesIntoTheFirstWeek() async throws {
        let model = await model(), row = model.row
        XCTAssertGreaterThanOrEqual(row.count, 10)
        XCTAssertEqual(row.first?.id, model.shown?.serving.dish.id)
        XCTAssertNil(model.wanted)
        model.pick(row[3])
        XCTAssertEqual(model.shown?.serving.dish.id, row[3].id)
        XCTAssertEqual(model.row.map(\.id), row.map(\.id), "The row stands still under the finger")
        XCTAssertNil(model.askedFor)
        model.move(to: 2)
        XCTAssertNil(model.wanted, "The slider shows the dish of the app again")
        XCTAssertTrue(model.row.allSatisfy { $0.stop == 2 })
        model.pick(model.row[1])
        let wanted = try XCTUnwrap(model.wanted)
        model.finish()
        let dinner = try XCTUnwrap(saved.last?.days[wanted.spot.day]?["dinner"])
        XCTAssertEqual(dinner.dish, model.row[1].id)
        XCTAssertEqual(dinner.mine, true, "The week keeps it")
        XCTAssertEqual(saved.last?.answers.stop, 2)
        XCTAssertNil(model.wanted, "The same dish stands there now, and is not planned a second time")
        model.pick(model.row[2])
        XCTAssertEqual(model.wanted?.spot.day, PlanNumbers.addDays(wanted.spot.day, 1), "It takes no place of what is chosen already")
    }

    func testTheLibraryTurnsToAnotherMealAndOnlyWhoeverPlansNoWeekKeepsItsKitchen() async throws {
        for week in [nil, false] {
            (saved, kept) = ([], [])
            let plan = MealPlan(answers: .init(kitchens: ["mediterranean"], week: week), madeFor: Self.facts.goal, seed: 1)
            let model = await model(.single(day: Self.day, meal: "dinner"), plan)
            model.turn(to: .init(day: "2026-12-31", meal: "breakfast"))
            model.choose(kitchens: ["indian"])
            await laid(model) { $0.library.first?.kitchen == "indian" && $0.room?.meal == "breakfast" }
            XCTAssertTrue(model.library.allSatisfy { $0.kitchen == "indian" && $0.meal == "breakfast" })
            let dish = try XCTUnwrap(model.library.last), serving = try XCTUnwrap(model.serving(dish))
            model.take(serving.chosen())
            XCTAssertEqual(saved.last?.days["2026-12-31"]?["breakfast"]?.dish, dish.id)
            XCTAssertNil(saved.last?.days[Self.day], "No other meal came with it")
            XCTAssertEqual(saved.last?.answers.kitchens, week == nil ? ["mediterranean"] : ["indian"])
        }
    }

    /// The evening recovery is filled with dinners and snacks, and each of them is weighed and taken as that meal.
    func testADishOfTheLibraryIsWeighedForTheMealThatWasAsked() async throws {
        var facts = Self.facts
        facts.meals.append(.init(meal: "post_workout", time: "21:00"))
        let plan = MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: facts.goal, seed: 1)
        let model = PlateModel(.single(day: Self.day, meal: "post_workout"), plan, facts, book, today: Self.day) { _ in }
        model.open()
        await laid(model)
        let room = try XCTUnwrap(model.room), dish = try XCTUnwrap(model.library.first)
        XCTAssertEqual(model.serving(dish)?.goal, room.table.serve(dish, Self.day, "post_workout").goal)
        XCTAssertNotEqual(model.serving(dish)?.goal, room.table.serve(dish, Self.day, "snack").goal)
    }

    func testATappedDishGoesWhenAnotherDeviceLeavesOutWhatIsInIt() async throws {
        let plan = MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), model = await model(.single(day: Self.day, meal: "dinner"), plan)
        var other = plan
        other.answers.leaveOut = ["milk"]
        let eaten = Set(PlanTable(other, Self.facts, book).listed.map(\.id)), dish = try XCTUnwrap(model.row.first { !eaten.contains($0.id) })
        model.pick(dish)
        XCTAssertEqual(model.shown?.serving.dish.id, dish.id)
        model.adopt(other) { _ in }
        await laid(model) { $0.picked == nil && $0.all.count == 4 }
        XCTAssertNil(model.picked)
        XCTAssertTrue(eaten.contains(try XCTUnwrap(model.shown?.serving.dish.id)))
    }

    /// A plan without a week remembers what the slider said where the library was opened, and not the stop of a dish that is planned.
    func testTheLibraryKeepsTheStopItWasOpenedFrom() async throws {
        let plan = MealPlan(answers: .init(stop: 1, kitchens: ["thai"], week: false), madeFor: Self.facts.goal, seed: 1)
        let model = await model(.single(day: Self.day, meal: "dinner"), plan)
        let dish = try XCTUnwrap(model.library.first { $0.stop == 3 }), serving = try XCTUnwrap(model.serving(dish)?.chosen())
        model.take(serving, at: 2)
        XCTAssertEqual(saved.last?.answers.stop, 2)
        XCTAssertEqual(saved.last?.days[Self.day]?["dinner"]?.dish, dish.id)
    }

    /// The way to keep a choice knows the plan it was made on, and the plan changes while the plate is open.
    func testAPlanThatComesBackBringsItsOwnWayToKeepAChoice() async throws {
        let model = await model(.single(day: Self.day, meal: "dinner"))
        model.choose(appliances: ["hob"])
        XCTAssertEqual(saved.count, 1)
        var later: [MealPlan] = []
        model.adopt(try XCTUnwrap(saved.last)) { later.append($0) }
        let dish = try XCTUnwrap(model.shown?.serving.chosen())
        model.take(dish)
        XCTAssertEqual(saved.count, 1, "The way of the old plan would put the old week back")
        XCTAssertEqual(later.last?.days[Self.day]?["dinner"], dish)
        XCTAssertEqual(later.last?.answers.appliances, ["hob"])
    }

    func testALateRecommendationDoesNotCoverWhatWasChosenMeanwhile() async throws {
        let model = await model()
        let asking = Task { await model.recommend(nil, seen: []) }
        while !model.isLooking { await Task.yield() }
        model.choose(kitchens: ["thai"])
        await asking.value
        XCTAssertNil(model.picked)
        XCTAssertFalse(model.isLooking)
        await laid(model) { $0.shown?.serving.dish.kitchen == "thai" }
        XCTAssertEqual(model.shown?.serving.dish.kitchen, "thai")
    }

    func testRecommendMeShowsOneDishAndNeverTheSameTwice() async throws {
        let model = await model()
        let moods = await model.moods()
        XCTAssertLessThanOrEqual(moods.count, 4, "With \"Surprise me\" that is at most five answers")
        var seen = [try XCTUnwrap(model.shown?.serving.dish.id)]
        for _ in 0..<5 {
            await model.recommend(nil, seen: seen)
            let next = try XCTUnwrap(model.picked?.dinner.serving.dish.id)
            XCTAssertFalse(seen.contains(next))
            seen = try XCTUnwrap(model.picked?.seen)
        }
    }

    func testOnlySomeoneElseIsAskedAndTheirPlateIsNotMine() async throws {
        let model = await model(), mine = try XCTUnwrap(model.shown?.serving.totals.kcal)
        XCTAssertTrue(saved.isEmpty)
        model.choose(.guest)
        await laid(model) { $0.shown?.serving.totals.kcal != mine }
        XCTAssertLessThan(try XCTUnwrap(model.shown?.serving.totals.kcal), mine)
        XCTAssertEqual(saved.last?.answers.guests.count, 1, "They are remembered")
        XCTAssertEqual(saved.last?.answers.guests.eatAlong, [], "But nobody buys for them every evening")
        model.choose(.both)
        await laid(model) { $0.shown?.serving.pot != nil }
        XCTAssertNotNil(model.shown?.serving.pot)
    }

    func testALoggedDishKeepsItsGrams() async throws {
        let model = await model(), shown = try XCTUnwrap(model.shown?.serving), key = try XCTUnwrap(shown.foods.first?.food)
        let more = try XCTUnwrap(shown.setByHand(key, by: 1))
        model.added(more, as: shown.dish.id)
        XCTAssertEqual(model.serving(shown.dish)?.foods, more.foods)
    }

    // MARK: - Kitchens

    // MARK: - The simple plate

    func testASimplePlateStaysThroughEveryKitchenAndTheSliderOnlyChangesTheWork() async throws {
        let model = await model(.change)
        var pick = SimplePick(isOn: true)
        (pick.protein, pick.side, pick.green) = ("chicken", "rice", "salad")
        model.choose(simple: pick)
        var worked: [Int] = []
        for kitchen in ["mediterranean", "thai", "lebanese-syrian"] {
            if model.plan.answers.kitchens != [kitchen] { model.choose(kitchens: [kitchen]) }
            for stop in 0...3 {
                model.move(to: stop)
                let wanted = "simple:chicken:rice:salad:\(kitchen):\(stop)"
                await laid(model) { $0.shown?.serving.dish.id == wanted }
                XCTAssertEqual(model.shown?.serving.dish.id, wanted)
                if kitchen == "thai", let work = model.shown?.serving.dish.work { worked.append(work) }
            }
        }
        XCTAssertEqual(worked.count, 4)
        XCTAssertLessThan(try XCTUnwrap(worked.first), try XCTUnwrap(worked.last))
        XCTAssertEqual(kept, [pick], "One choice for every kitchen, kept once")
        let again = await self.model(.change, simple: pick)
        XCTAssertEqual(again.shown?.serving.dish.id.hasPrefix("simple:chicken:rice:salad:mediterranean:"), true, "And it is there when the app comes back")
    }

    func testASeasoningTheyLeaveOutGivesWayAndThePlateSaysWhy() async throws {
        let plan = MealPlan(answers: .init(leaveOut: ["fish"], stop: 1, kitchens: ["thai"]), madeFor: Self.facts.goal, seed: 1)
        let model = await model(.change, plan, simple: SimplePick(isOn: true, protein: "chicken", side: "rice", green: "salad"))
        let shown = try XCTUnwrap(model.shown)
        XCTAssertEqual(shown.without, ["fish_sauce"])
        XCTAssertEqual(SimplePlate.choice(shown.serving.dish.id)?.kitchen, "plain")
        XCTAssertFalse(shown.serving.planned.foods.contains { $0.food == "fish_sauce" })
    }

    func testTheNameOfASimplePlateIsTheFoodAndThenTheSeasoningInEveryLanguage() throws {
        let id = "simple:chicken:rice:salad:thai:1"
        for language in AppLanguage.allCases {
            let words = try XCTUnwrap(Cookbook.words(language)), title = try XCTUnwrap(SimplePlate.simpleTitle(id, words)), whole = try XCTUnwrap(words.dish(id))
            XCTAssertTrue(whole.hasPrefix(title.name), "\(language): \(title)")
            XCTAssertFalse(try XCTUnwrap(title.style).isEmpty)
            if language == .english { XCTAssertEqual([title.name, title.style], ["Chicken, rice and salad", "Seasoned the Thai way"]) }
        }
    }

    func testAPlannedSimplePlateOpensAsOneAndTheFirstWeekHasNone() async throws {
        let id = "simple:tofu:potato:peas:thai:2", dish = try XCTUnwrap(book.findDish(id))
        var plan = MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1)
        let planned = PlanTable(plan, Self.facts, book).serve(dish, Self.day, "dinner").chosen()
        plan.days = [Self.day: ["dinner": planned]]
        let model = await model(.single(day: Self.day, meal: "dinner"), plan)
        XCTAssertEqual(model.shown?.serving.dish.id, id)
        XCTAssertEqual(model.shown?.serving.planned.foods, planned.foods, "It keeps the grams it has in the plan")
        XCTAssertTrue(model.simple.isOn)
        XCTAssertTrue(kept.isEmpty, "Looking at it is no choice")
        let first = await self.model(.setUp, simple: SimplePick(isOn: true))
        XCTAssertFalse(first.simple.isOn)
        XCTAssertNil(first.shown.flatMap { SimplePlate.choice($0.serving.dish.id) })
    }

    func testTheFirstKitchenCountsMostAndPureStandsAlone() {
        XCTAssertEqual(PlateKitchens.regions(book.kitchens).first, "pure")
        XCTAssertEqual(PlateKitchens.tapped("thai", ["greek"], isAdding: false), ["thai"])
        XCTAssertEqual(PlateKitchens.tapped("thai", ["greek", "thai"], isAdding: false), ["thai", "greek"])
        XCTAssertEqual(PlateKitchens.tapped("thai", ["greek"], isAdding: true), ["greek", "thai"])
        XCTAssertEqual(PlateKitchens.tapped("greek", ["greek", "thai"], isAdding: true), ["thai"])
        XCTAssertEqual(PlateKitchens.tapped("greek", ["greek"], isAdding: true), ["greek"], "One always stays")
        XCTAssertEqual(PlateKitchens.tapped("pure", ["greek", "thai"], isAdding: true), ["pure"])
        XCTAssertEqual(PlateKitchens.tapped("thai", ["pure"], isAdding: true), ["thai"])
    }

    // MARK: - Sentences

    private func say(_ language: AppLanguage) throws -> PlateSay {
        self.language.language = language
        return PlateSay(words: try XCTUnwrap(Cookbook.words(language)))
    }

    func testEveryLanguagePutsNumberAndUnitInItsOwnOrder() throws {
        func measure(_ language: AppLanguage, _ key: String, _ count: Double) throws -> String {
            let food = try XCTUnwrap(book.foods[key])
            return try XCTUnwrap(try say(language).measure(key, food, count * XCTUnwrap(food.unitGrams)), key)
        }
        let spoon = try XCTUnwrap(book.foods.first { $0.value.unit == "tablespoon" }?.key), pinch = try XCTUnwrap(book.foods.first { $0.value.unit == "pinch" }?.key)
        XCTAssertEqual(try measure(.english, "egg", 2), "2 eggs")
        XCTAssertEqual(try measure(.english, "egg", 1), "1 egg")
        XCTAssertEqual(try measure(.german, "egg", 2), "2 Eier")
        XCTAssertEqual(try measure(.japanese, "egg", 2), "2個")
        XCTAssertEqual(try measure(.japanese, spoon, 2), "大さじ2")
        XCTAssertEqual(try measure(.japanese, pinch, 1), "ひとつまみ")
        XCTAssertEqual(try measure(.japanese, "banana", 1), "約1本")
        XCTAssertEqual(try measure(.japanese, "carrot", 2), "約2本")
        XCTAssertEqual(try measure(.english, "banana", 1), "about 1")
        XCTAssertEqual(try measure(.thai, "egg", 2), "2 ฟอง")
        XCTAssertEqual(try measure(.romanian, "egg", 3), "3 ouă")
    }

    func testRomanianSaysDeFromTwentyOn() throws {
        let say = try say(.romanian), language = say.language
        XCTAssertEqual(language.format("%@ eggs", "19"), "19 ouă")
        XCTAssertEqual(language.format("%@ eggs", "20"), "20 de ouă")
        XCTAssertEqual(language.format("%@ eggs", "101"), "101 ouă")
        XCTAssertEqual(language.format("%@ eggs", "120"), "120 de ouă")
        XCTAssertEqual(say.add(9, to: "dinner"), "Adaugă toate cele 9 alimente la cină")
        XCTAssertEqual(say.add(21, to: "dinner"), "Adaugă toate cele 21 de alimente la cină")
        XCTAssertEqual(language.format("%@ for %d portions", say.time(45), 20), "45 min pentru 20 de porții")
        XCTAssertEqual(say.grams(120), "120\u{A0}g")
    }

    func testLongThingsAreFoodsThatAreCountedByThePiece() {
        for key in PlateSay.long { XCTAssertEqual(book.foods[key]?.unit, "piece", key) }
    }

    func testAWaitOfDaysReadsAsAWholeSentence() throws {
        let slow = try XCTUnwrap(book.dishes.first { $0.wait >= 1200 })
        let line = try say(.german).facts(slow, nil)
        XCTAssertTrue(line.contains("fertig\u{A0}in\u{A0}einem\u{A0}Tag") || line.contains("Tagen"), line)
        XCTAssertEqual(try say(.english).time(65), "1 h 5 min")
        XCTAssertEqual(try say(.english).time(251), "4 h 30 min")
    }

    func testEveryStepNamesWhatIsOnThePlate() throws {
        let say = try say(.english)
        for dish in book.dishes where dish.photo != nil {
            for step in book.steps[dish.id] ?? [] {
                let line = say.step(step) { say.words.foods[$0] ?? "?" }
                XCTAssertFalse(line.isEmpty || line.contains("?") || line.contains("_"), "\(dish.id): \(line)")
            }
        }
        let water = Cookbook.Step(action: "add_water", foods: [], minutes: 240)
        XCTAssertTrue(say.step(water) { $0 }.hasSuffix("240\u{A0}ml"), "Water is an amount, not minutes")
        let german = try self.say(.german)
        XCTAssertEqual(german.step(.init(action: "fill", foods: ["Brot"])) { $0 }, "Brot: Füllung hineingeben")
        XCTAssertEqual(german.step(.init(action: "season", foods: ["Brot"])) { $0 }, "Brot: damit würzen")
    }

    func testAnotherToolHasWordsForItsStepsAndNoNoteAboutTheOven() throws {
        let say = try say(.german)
        func table(_ tools: [String]) -> PlanTable {
            PlanTable(MealPlan(answers: .init(kitchens: ["mediterranean"], appliances: tools), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        }
        let poor = table(["air_fryer", "hob"]), rich = table(Cookbook.appliances), other = poor.offered.filter { $0.madeWith != nil }
        XCTAssertGreaterThan(other.count, 100)
        for step in other.flatMap({ $0.steps ?? [] }) { XCTAssertNotNil(say.words.actions[step.action], step.action) }
        let baked = try XCTUnwrap(other.first { $0.madeWith?["oven"] != nil && $0.note?.lowercased().contains("oven") == true })
        XCTAssertFalse(poor.serve(baked, Self.day, "dinner").isAsWritten(book))
        XCTAssertTrue(rich.serve(try XCTUnwrap(rich.dish(baked.id)), Self.day, "dinner").isAsWritten(book))
    }

    // MARK: - Messages

    /// A message shown by a page underneath closes every page above it, with all that was typed there. And when each of them shows
    /// it, none appears.
    func testAFailureIsSaidOnTheTopPageAndClosesNothing() async throws {
        struct Pages: View {
            let desk: MealPlanDesk
            var body: some View {
                Color.clear.modifier(MealPlanMessage()).sheet(isPresented: .constant(true)) {
                    Color.clear.modifier(MealPlanMessage()).sheet(isPresented: .constant(true)) { Color.clear.modifier(MealPlanMessage()) }
                }
                .environment(desk)
            }
        }
        let desk = MealPlanDesk(), window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: Pages(desk: desk))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        /// What lies on the first page, from the bottom up.
        func pile() -> [Bool] {
            sequence(first: window.rootViewController?.presentedViewController) { $0?.presentedViewController }.prefix { $0 != nil }.map { $0 is UIAlertController }
        }
        func becomes(_ wanted: [Bool]) async -> Bool {
            for _ in 0..<500 where pile() != wanted { try? await Task.sleep(for: .milliseconds(20)) }
            try? await Task.sleep(for: .milliseconds(600))
            return pile() == wanted
        }
        let isOpen = await becomes([false, false])
        XCTAssertTrue(isOpen && desk.pages.count == 3)
        desk.failure = "No connection"
        let isSaid = await becomes([false, false, true])
        XCTAssertTrue(isSaid, "\(pile())")
        desk.failure = nil
        let isGone = await becomes([false, false])
        XCTAssertTrue(isGone, "\(pile())")
    }

    // MARK: - The week

    func testAChangeInTheWeekIsKeptAndTwoSwapsAreRemembered() throws {
        let table = PlanTable(MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        let planned = table.serve(try XCTUnwrap(table.dishAt(0, Self.day, "dinner")).dish, Self.day, "dinner").chosen()
        let serving = try XCTUnwrap(table.servePlanned(planned, Self.day, "dinner")), key = try XCTUnwrap(serving.foods.first?.food)
        var plan = table.plan
        plan.days[Self.day] = ["dinner": planned]

        let more = try XCTUnwrap(serving.setByHand(key, by: 1))
        IngredientSheet.put(more, Self.day, "dinner", into: &plan, Self.facts, book)
        XCTAssertEqual(plan.days[Self.day]?["dinner"]?.foods, more.foods)
        XCTAssertEqual(plan.days[Self.day]?["dinner"]?.hand, [key])
        XCTAssertEqual(plan.days[Self.day]?["dinner"]?.mine, true)
        XCTAssertTrue(plan.swaps.isEmpty)

        IngredientSheet.put(serving.leaveOut(key, table), Self.day, "dinner", into: &plan, Self.facts, book)
        XCTAssertEqual(plan.swaps.map(\.food), [key])

        // A scanned food is in no cookbook, and a plan with it could not be read on another phone.
        let label = PlanPlate.OtherFood(kcal: 350, protein: 12, carbs: 70, fat: 2, salt: 0, fibre: 0, source: "open_food_facts"), kept = plan
        let scanned = serving.takeInstead("4000000000000", label: label, for: key, table)
        XCTAssertNotNil(scanned.grams("4000000000000"))
        IngredientSheet.put(scanned, Self.day, "dinner", into: &plan, Self.facts, book)
        XCTAssertEqual(plan, kept)
        XCTAssertFalse(scanned.isPlannable(book))
        let gone = scanned.leaveOut("4000000000000", table)
        XCTAssertFalse(gone.isPlannable(book), "Taken off again it is still named as what stood in for the other one")
        IngredientSheet.put(gone, Self.day, "dinner", into: &plan, Self.facts, book)
        XCTAssertEqual(plan, kept)
    }

    /// "Original recipe" on one meal: this meal only, and no new week takes it away.
    func testTheRecipeAsWrittenIsForOneMealAndStays() throws {
        let table = PlanTable(MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), Self.facts, book), meal = "dinner"
        var plan = PlanWeek.fillPlan(table.plan, from: Self.day, days: 7, Self.facts, book).plan
        let planned = try XCTUnwrap(plan.days[Self.day]?[meal]), before = plan
        XCTAssertEqual(planned.way, .tailored)
        let written = try XCTUnwrap(table.servePlanned(planned, Self.day, meal)).fitAgain(table, way: .original)
        IngredientSheet.put(written, Self.day, meal, into: &plan, Self.facts, book)
        XCTAssertEqual(plan.answers, before.answers)
        XCTAssertEqual(plan.days[Self.day]?[meal]?.foods, written.foods)
        XCTAssertEqual(plan.days[Self.day]?[meal]?.way, .original)
        XCTAssertEqual(plan.days.filter { $0.key != Self.day }, before.days.filter { $0.key != Self.day })
        var answers = plan.answers
        answers.kitchens = ["thai"]
        let next = MealPlanFlow.answered(plan, answers, today: Self.day, Self.facts, book).plan
        XCTAssertEqual(next.days[Self.day]?[meal]?.dish, planned.dish)
        XCTAssertEqual(next.days[Self.day]?[meal]?.way, .original)
    }

    /// Something else out of the cookbook stays in the plan, and nobody is offered what the plan would throw out again.
    func testAFoodSearchedInTheCookbookStaysInThePlan() throws {
        func table(_ diet: MealPlan.Diet) -> PlanTable {
            PlanTable(MealPlan(answers: .init(diet: diet, kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        }
        let words = try XCTUnwrap(Cookbook.words(.english)), finder = MealPlanFoodFinder(book, words), eatsAll = table(.everything)
        var plan = PlanWeek.fillPlan(eatsAll.plan, from: Self.day, days: 3, Self.facts, book).plan
        let planned = try XCTUnwrap(plan.days[Self.day]?["dinner"]), serving = try XCTUnwrap(eatsAll.servePlanned(planned, Self.day, "dinner"))
        let old = try XCTUnwrap(serving.foods.first { book.foods[$0.food]?.kind == .protein }).food
        let found = try XCTUnwrap(finder.search("turkey").first { eatsAll.mayHold($0) && serving.grams($0) == nil })
        IngredientSheet.put(serving.takeInstead(found, for: old, eatsAll), Self.day, "dinner", into: &plan, Self.facts, book)
        let tended = MealPlanFlow.tended(plan, today: Self.day, Self.facts, book).plan
        XCTAssertTrue(tended.days[Self.day]?["dinner"]?.foods.contains { $0.food == found } == true)
        XCTAssertFalse(table(.vegan).mayHold(found))
        XCTAssertTrue(table(.vegan).mayHold("chickpeas_tin"))
    }

    // MARK: - Photographs

    func testEveryPhotoOfADishIsInTheApp() async throws {
        let names = Set(book.dishes.compactMap(\.photo)), ids = Set(book.dishes.map { $0.id.lowercased() }), dinners = names.subtracting(ids)
        XCTAssertGreaterThanOrEqual(dinners.count, book.kitchens.count * 4)
        for name in names { XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "avif", subdirectory: "meal-photos"), name) }
        for name in dinners.sorted() {
            let photo = await PlatePhotos.shared.photo(name, pixels: 60)
            XCTAssertEqual(photo?.width, 60, name)
        }
    }

    /// Stops the change halfway and looks at it: the old photo is still whole under the new one, and nothing shines through.
    func testANewDinnerComesInOverTheOldOneTheWayTheSliderMovedAndTheLastOneWins() async throws {
        let stage = Stage(), first = try await stage.settled("brazilian-1", stop: 1)
        let second = try await stage.settled("mediterranean-2", stop: 2)
        XCTAssertGreaterThan(first.difference(to: second, in: 0..<1), 0.05)

        let back = try await stage.halfway(to: "brazilian-1", stop: 1)
        XCTAssertLessThan(back.difference(to: second, in: 0..<0.2), 0.01, "The left side still shows the dinner that was there")
        XCTAssertLessThan(back.difference(to: first, in: 0.8..<1), 0.01, "The right side already shows the new one")
        XCTAssertFalse(back.hasHole)

        let on = try await stage.halfway(to: "mediterranean-2", stop: 2)
        XCTAssertLessThan(on.difference(to: second, in: 0..<0.2), 0.01)
        XCTAssertLessThan(on.difference(to: first, in: 0.8..<1), 0.01)
        XCTAssertFalse(on.hasHole)

        for (stop, name) in ["mediterranean-0", "mediterranean-1", "mediterranean-2", "brazilian-1"].enumerated() { stage.view.show(name, stop: stop) }
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertLessThan(stage.picture().difference(to: first, in: 0..<1), 0.01)
    }

    func testOnlyThePhotoOnThePlateAndItsNeighboursStayInMemoryNoLargerThanShown() async throws {
        let stage = Stage()
        stage.view.pixels = 300
        for kitchen in ["brazilian", "mediterranean", "thai"] {
            for stop in 0...3 {
                let four = (0...3).map { "\(kitchen)-\($0)" }
                stage.view.show(four[stop], stop: stop)
                stage.view.warm(four.filter { $0 != four[stop] })
                for _ in 0..<300 where stage.view.ready.count < 4 { try await Task.sleep(for: .milliseconds(50)) }
                XCTAssertEqual(stage.view.ready.keys.sorted(), four)
                XCTAssertTrue(stage.view.ready.values.allSatisfy { $0.width == 300 })
            }
        }
    }

    func testACautionFollowsTheFoodsOnThePlateAndNotTheRecipe() throws {
        var words = try XCTUnwrap(Cookbook.words(.english))
        words.cautions = ["broad_beans": "Not with favism."]
        let say = PlateSay(words: words)
        let table = PlanTable(MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        func isBean(_ food: String) -> Bool { book.foods[food]?.caution == "broad_beans" }
        let dish = try XCTUnwrap(book.dishes.first { $0.foods.filter { isBean($0.food) }.count == 1 }), bean = try XCTUnwrap(dish.foods.first { isBean($0.food) }).food
        let with = table.serve(dish, Self.day, "dinner"), without = with.takeInstead("chickpeas_tin", for: bean, table)
        XCTAssertEqual(say.cautions(with), ["Not with favism."])
        XCTAssertEqual(say.cautions(without), [], "Swapped out, it takes its caution away")
        XCTAssertEqual(say.cautions(without.takeInstead(bean, for: "chickpeas_tin", table)), ["Not with favism."], "Swapped in, it brings it")
    }

    func testANoteAboutBoughtChickenGoesWithTheChicken() throws {
        func table(_ leaveOut: [String]) -> PlanTable {
            PlanTable(MealPlan(answers: .init(leaveOut: leaveOut, kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        }
        let bought = try XCTUnwrap(book.dishes.first { $0.note != nil && $0.foods.contains { $0.food == "rot_breast" } && $0.contains.contains("celery") })
        let written = table([]).serve(try XCTUnwrap(table([]).dish(bought.id)), Self.day, "dinner")
        XCTAssertTrue(written.isAsWritten(book))
        let plain = table(["celery"]).serve(try XCTUnwrap(table(["celery"]).dish(bought.id)), Self.day, "dinner")
        XCTAssertNil(plain.grams("rot_breast"))
        XCTAssertFalse(plain.isAsWritten(book))
        XCTAssertEqual(plain.why("chicken_breast_cooked")?.kind, .plainChicken)
        XCTAssertEqual(plain.chosen().why?.map(\.kind), [.tonightOnly, .plainChicken])
    }
}

/// A plate on a loud pink ground, which nobody may ever see through it.
@MainActor
private final class Stage {
    let view = PlateStageView(frame: CGRect(x: 40, y: 100, width: 200, height: 200))
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 280, height: 400))

    init() {
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.backgroundColor = UIColor(red: 1, green: 0, blue: 1, alpha: 1)
        window.isHidden = false
        window.addSubview(view)
        window.layoutIfNeeded()
    }

    func settled(_ name: String, stop: Int) async throws -> Picture {
        view.show(name, stop: stop)
        try await Task.sleep(for: .seconds(1.5))
        return picture()
    }

    /// Holds the time of the plate just before the change, and looks at it when the edge stands in the middle.
    func halfway(to name: String, stop: Int) async throws -> Picture {
        (view.layer.speed, view.layer.timeOffset) = (0, 100)
        view.show(name, stop: stop)
        try await Task.sleep(for: .seconds(1))
        view.layer.timeOffset = 100.187
        let seen = picture()
        (view.layer.speed, view.layer.timeOffset) = (1, 0)
        try await Task.sleep(for: .seconds(1))
        return seen
    }

    func picture() -> Picture {
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.preferredRange) = (1, .standard)
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        return Picture(image.cgImage!.cropping(to: view.frame)!)
    }

    struct Picture {
        private let side: Int
        private var dots: [UInt8]

        init(_ image: CGImage) {
            side = image.width
            dots = [UInt8](repeating: 0, count: side * side * 4)
            let brush = CGContext(data: &dots, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            brush.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }

        /// The dots of the plate itself, in a part of its width.
        private func plate(_ part: Range<Double>) -> [Int] {
            (0..<side * side).filter { dot in
                let x = Double(dot % side) / Double(side), y = Double(dot / side) / Double(side)
                return part.contains(x) && hypot(x - 0.5, y - 0.5) < 0.46
            }
        }

        /// From 0 for the same picture to 1.
        func difference(to other: Picture, in part: Range<Double>) -> Double {
            let places = plate(part).flatMap { [$0 * 4, $0 * 4 + 1, $0 * 4 + 2] }
            return places.reduce(0.0) { $0 + abs(Double(dots[$1]) - Double(other.dots[$1])) } / Double(places.count) / 255
        }

        var hasHole: Bool { plate(0..<1).contains { dots[$0 * 4] > 200 && dots[$0 * 4 + 1] < 60 && dots[$0 * 4 + 2] > 200 } }
    }
}
