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
    private let language = LanguageState.shared
    private var before = AppLanguage.english

    override func setUp() async throws {
        book = try XCTUnwrap(Cookbook.shared)
        (saved, before, language.language) = ([], language.language, .english)
    }

    override func tearDown() async throws { language.language = before }

    private func model(_ purpose: PlateView.Purpose = .setUp, _ plan: MealPlan? = nil) async -> PlateModel {
        let start = plan ?? MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1)
        let model = PlateModel(purpose, start, Self.facts, book, today: Self.day) { self.saved.append($0) }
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

    func testARecommendedDishIsWeighedAgainForTheOriginalRecipe() async throws {
        let model = await model()
        await model.recommend(nil, seen: [])
        let dish = try XCTUnwrap(model.picked).dinner.serving.dish
        XCTAssertEqual(model.shown?.serving.way, .tailored)
        model.choose(.original)
        await laid(model) { $0.shown?.serving.way == .original }
        XCTAssertEqual(model.shown?.serving.way, .original)
        XCTAssertEqual(model.shown?.serving.dish.id, dish.id)
    }

    func testTonightOnlyChangesOneMealAndNoAnswer() async throws {
        let table = PlanTable(MealPlan(answers: .init(stop: 2, kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        var plan = table.plan
        let dish = try XCTUnwrap(table.dish(at: 2, Self.day, "dinner")).dish
        plan.days = [Self.day: ["dinner": table.serving(dish, Self.day, "dinner").tonight], "2026-12-31": ["dinner": table.serving(dish, "2026-12-31", "dinner").tonight]]
        let model = await model(.single(day: Self.day, meal: "dinner"), plan)
        XCTAssertEqual(model.shown?.serving.dish.id, dish.id)
        model.move(to: 0)
        model.choose(kitchens: ["thai"])
        await laid(model) { $0.shown?.serving.dish.stop == 0 && $0.shown?.serving.dish.kitchen == "thai" }
        model.rest()
        XCTAssertTrue(saved.isEmpty)
        let easy = try XCTUnwrap(model.shown?.serving.tonight)
        model.take(easy)
        let kept = try XCTUnwrap(saved.last)
        XCTAssertEqual(kept.days[Self.day]?["dinner"]?.dish, easy.dish)
        XCTAssertEqual(kept.days["2026-12-31"], plan.days["2026-12-31"])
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
        model.choose(.both)
        await laid(model) { $0.shown?.serving.pot != nil }
        XCTAssertNotNil(model.shown?.serving.pot)
    }

    func testALoggedDishKeepsItsGrams() async throws {
        let model = await model(), shown = try XCTUnwrap(model.shown?.serving), key = try XCTUnwrap(shown.foods.first?.food)
        let more = try XCTUnwrap(shown.moved(key, by: 1))
        model.added(more, as: shown.dish.id)
        XCTAssertEqual(model.serving(shown.dish)?.foods, more.foods)
    }

    // MARK: - Kitchens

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

    func testEverySwitchedStepStillNamesWhatIsOnThePlate() throws {
        let say = try say(.english)
        for dish in book.dishes where dish.photo != nil {
            for step in book.steps[dish.id] ?? [] where !step.foods.isEmpty {
                XCTAssertNil(say.step(step, size: 1) { _ in nil }, "A step without its foods is left out")
                XCTAssertNotNil(say.step(step, size: 1) { say.words.foods[$0] }, dish.id)
            }
        }
    }

    // MARK: - The week

    func testAChangeInTheWeekIsKeptAndTwoSwapsAreRemembered() throws {
        let table = PlanTable(MealPlan(answers: .init(kitchens: ["mediterranean"]), madeFor: Self.facts.goal, seed: 1), Self.facts, book)
        let serving = table.serving(try XCTUnwrap(table.dish(at: 0, Self.day, "dinner")).dish, Self.day, "dinner"), key = try XCTUnwrap(serving.foods.first?.food)
        var plan = table.plan
        plan.days[Self.day] = ["dinner": serving.tonight]
        plan.days[Self.day]?["dinner"]?.mine = true

        let more = try XCTUnwrap(serving.moved(key, by: 1))
        IngredientSheet.put(more, gone: nil, Self.day, "dinner", into: &plan, book)
        XCTAssertEqual(plan.days[Self.day]?["dinner"]?.foods, more.foods)
        XCTAssertEqual(plan.days[Self.day]?["dinner"]?.hand, [key])
        XCTAssertEqual(plan.days[Self.day]?["dinner"]?.mine, true)
        XCTAssertTrue(plan.swaps.isEmpty)

        IngredientSheet.put(serving.without(key, []), gone: key, Self.day, "dinner", into: &plan, book)
        XCTAssertEqual(plan.swaps.map(\.food), [key])

        // A scanned food is in no cookbook, and a plan with it could not be read on another phone.
        var scanned = serving
        scanned.foods.append(.init("4000000000000", 100))
        let kept = plan
        IngredientSheet.put(scanned, gone: key, Self.day, "dinner", into: &plan, book)
        XCTAssertEqual(plan, kept)
    }

    // MARK: - Photographs

    func testEveryPhotographedDinnerIsInTheAppWithAllItsFoods() async throws {
        let names = Set(book.dishes.compactMap(\.photo))
        XCTAssertEqual(names.count, book.kitchens.count * 4)
        XCTAssertNotNil(PlatePhotos.emptyPlate())
        for name in names.sorted() {
            let dinner = await PlatePhotos.shared.dinner(name)
            XCTAssertFalse(try XCTUnwrap(dinner, name).foods.isEmpty, name)
        }
    }

    func testADishWithBroadBeansSaysWhoShouldLeaveItAlone() throws {
        let words = try JSONDecoder().decode(Cookbook.Words.self, from: Data("""
        {"foods":{},"dishes":{},"how":{},"kitchens":{},"regions":{},"tips":{},"actions":{},"units":{},"cautions":{"broad_beans":"Not with favism."}}
        """.utf8))
        let dishes = book.dishes, beans = try XCTUnwrap(dishes.first { $0.broadBeans == true }), other = try XCTUnwrap(dishes.first { $0.broadBeans != true })
        XCTAssertEqual(PlateSay(words: words).caution(beans), "Not with favism.")
        XCTAssertNil(PlateSay(words: words).caution(other))
    }
}
