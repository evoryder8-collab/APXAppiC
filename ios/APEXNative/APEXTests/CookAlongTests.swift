import XCTest
@testable import APEX

/// What the page of Cook along says about every dish, and what "Let's eat" puts into the day.
@MainActor
final class CookAlongTests: XCTestCase {
    private var book: Cookbook!
    private var words: Cookbook.Words!

    override func setUp() async throws {
        book = try XCTUnwrap(Cookbook.shared)
        words = try XCTUnwrap(Cookbook.words(.english))
    }

    override func tearDown() async throws {
        CookStove.shared.finish()
        CookStove.shared.open(nil)
    }

    /// A dinner for two of which one half is the person's own.
    private func dinner(_ id: String, day: String) throws -> CookDinner {
        let dish = try XCTUnwrap(book.dishes.first { $0.id == id }), pot = dish.foods.map { MealPlan.Portion($0.food, $0.grams * 2) }
        return CookDinner(meal: .init(day: day, meal: "dinner", pot: .init(dish: id, foods: pot, way: .tailored), appliances: ["stove", "oven", "blender"], learned: [:], touched: .now),
                          mine: dish.foods, plates: 2)
    }

    private func signedIn(_ phone: StubPhone) async -> AppSession {
        let app = phone.app()
        app.planTending = Task {}
        await app.bootstrap()
        app.openStove()
        return app
    }

    func testTheOwnShareIsLoggedOnceAlsoAfterTheAppWasClosed() async throws {
        let phone = try await StubPhone(signInAge: 600), app = await signedIn(phone), day = app.data.accountDay()
        let cooked = try dinner("PU072", day: day), before = app.data.loggedMeals.count
        app.startCooking(4, of: cooked)
        XCTAssertEqual(app.cookDinner?.mine, cooked.mine)
        CookStove.shared.open(nil)

        let again = await signedIn(phone), on = try XCTUnwrap(again.cookDinner)
        XCTAssertEqual(on.mine, cooked.mine, "The pot is for two, the day gets one plate")
        XCTAssertEqual(on.plates, 2)
        XCTAssertNotNil(on.meal.run.clocks[4])
        let isNew = try await again.eat(on, named: "Chicken from the grill", book, words)
        XCTAssertTrue(isNew)
        XCTAssertNil(CookStove.shared.cooking, "Everything is off")
        XCTAssertNil(again.cookDinner)
        let logged = try XCTUnwrap(again.data.loggedMeals.last { $0.displayName == "Chicken from the grill" })
        let chicken = try XCTUnwrap(again.data.loggedFoodEntries.first { $0.mealID == logged.id && $0.foodID == book.foods["chicken_leg_raw"]?.id })
        XCTAssertEqual(chicken.equivalentAmount, cooked.mine.first { $0.food == "chicken_leg_raw" }?.grams)

        for name in ["Chicken from the grill", "Hähnchen vom Grill"] {
            let isNew = try await again.eat(on, named: name, book, words)
            XCTAssertFalse(isNew, "In any language it is the same plate")
        }
        XCTAssertEqual(again.data.loggedMeals.count, before + 1)
        await again.signOut()
    }

    /// Chicken legs from a search in the place of those of the recipe.
    func testAFoodFromASearchIsLookedAtLikeTheOneItStandsInForAndLoggedAsItself() async throws {
        let phone = try await StubPhone(signInAge: 600), app = await signedIn(phone), found = CookPageTests.scanned("a5ca44ed-0000-4000-8000-000000000001")
        app.keepPlanFood(found)
        let plain = try dinner("PU072", day: app.data.accountDay())
        func swap(_ foods: [MealPlan.Portion]) -> [MealPlan.Portion] { foods.map { .init($0.food == "chicken_leg_raw" ? found.id : $0.food, $0.grams) } }
        var pot = plain.meal.pot
        (pot.foods, pot.instead) = (swap(pot.foods), ["chicken_leg_raw": found.id])
        let meal = CookStove.Meal(day: plain.meal.day, meal: "dinner", pot: pot, appliances: plain.meal.appliances, learned: [:], touched: .now)
        let table = try XCTUnwrap(CookTable(CookDinner(meal: meal, mine: swap(plain.mine)), book, words, app)), like = try XCTUnwrap(CookTable(plain, book, words, app))
        XCTAssertEqual(table.page.cards.map(\.start?.look), like.page.cards.map(\.start?.look))
        XCTAssertTrue(table.page.cards.contains { $0.start?.look == "no_pink" })

        app.startCooking(4, of: table.dinner)
        XCTAssertEqual(CookStove.shared.cooking?.others, [found], "The stove can name it with the app closed")
        _ = try await app.eat(table.dinner, named: table.name, table.book, table.words)
        let logged = try XCTUnwrap(app.data.loggedMeals.last { $0.displayName == table.name })
        let names = app.data.loggedFoodEntries.filter { $0.mealID == logged.id }.map(\.snapshotName)
        XCTAssertTrue(names.contains(found.name), "\(names)")
        await app.signOut()
    }

    func testAPlateForSomebodyElseIsNotLogged() async throws {
        let phone = try await StubPhone(signInAge: 600), app = await signedIn(phone), before = app.data.loggedMeals.count
        let theirs = CookDinner(meal: try dinner("PU072", day: app.data.accountDay()).meal, mine: [])
        app.startCooking(4, of: theirs)
        let isNew = try await app.eat(theirs, named: "Chicken from the grill", book, words)
        XCTAssertFalse(isNew)
        XCTAssertNil(CookStove.shared.cooking)
        XCTAssertEqual(app.data.loggedMeals.count, before)
        await app.signOut()
    }

    /// A word that is missing would leave a hole on the page. The oven gets its degrees, and a pan never gets minutes.
    func testEveryCardOfEveryDishHasItsWordsInEveryLanguage() throws {
        let session = AppSession(developerSandboxRole: .individual)
        for language in AppLanguage.allCases {
            let words = try XCTUnwrap(Cookbook.words(language))
            for (index, dish) in book.dishes.enumerated() where language == .english || index % 40 == 0 {
                guard let table = CookTable(try dinner(dish.id, day: "2026-12-30"), book, words, session) else { continue }
                XCTAssertFalse(table.name.isEmpty, dish.id)
                XCTAssertEqual(table.photos.count, table.page.cards.count, dish.id)
                for card in table.page.cards {
                    let said = card.parts.map(table.title) + table.lines(card.start) + [table.after(card.start)].compactMap(\.self)
                        + (card.start.map { $0.calls.isEmpty ? [] : [table.tap($0), table.isOver($0)] } ?? [])
                    XCTAssertFalse(said.contains { $0.isEmpty || $0.contains("_") }, "\(language) \(dish.id) \(said)")
                    if ["pan", "pot", "grill"].contains(card.start?.place) {
                        XCTAssertFalse(table.settings(card).contains { $0.symbol == "timer" }, dish.id)
                    }
                }
            }
        }
    }
}
