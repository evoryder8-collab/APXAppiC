import XCTest
@testable import APEX

final class CookbookFoodsTests: XCTestCase {
    func testTheCookbookOfTheAppOpensInEveryLanguage() async throws {
        for language in AppLanguage.allCases {
            let opened = await Cookbook.open(in: language)
            let (book, words) = try XCTUnwrap(opened, language.rawValue)
            XCTAssertTrue(book.foods.keys.allSatisfy { words.foods[$0]?.isEmpty == false }, language.rawValue)
            XCTAssertTrue(book.dishes.allSatisfy { words.dishes[$0.id]?.isEmpty == false }, language.rawValue)
            XCTAssertTrue(book.kitchens.allSatisfy { words.kitchens[$0.id] != nil && words.regions[$0.region] != nil }, language.rawValue)
        }
    }

    func testAFoodIsTheRowOfTheServer() throws {
        let book = try XCTUnwrap(Cookbook.shared), words = try XCTUnwrap(Cookbook.words(.english))
        let states = try XCTUnwrap(SupabaseEnumContract.values["preparation_state"])
        for (key, food) in book.foods {
            let row = try XCTUnwrap(book.food(key, words))
            XCTAssertEqual(row.id, food.id.uuidString.lowercased())
            XCTAssertTrue(states.contains(row.preparationState), key)
        }
        let egg = try XCTUnwrap(book.food("egg_boiled", words)), unit = try XCTUnwrap(book.foods["egg_boiled"])
        XCTAssertEqual(egg.name, words.foods["egg_boiled"])
        XCTAssertEqual([egg.providerProductID, egg.preparationState, egg.nutritionBasis], ["fitr-kitchen:egg_boiled", "cooked", "per_100g"])
        XCTAssertEqual([egg.kcal100, egg.protein100, egg.carbs100, egg.fat100, egg.salt100], [unit.kcal, unit.protein, unit.carbs, unit.fat, unit.salt])
        XCTAssertEqual(egg.pieceGramsOrML, unit.unitGrams)
        XCTAssertNil(egg.servingGramsOrML)
        let oil = try XCTUnwrap(book.food("olive_oil", words)) // a teaspoon is a serving
        XCTAssertEqual([oil.servingGramsOrML, oil.servingAmount, oil.pieceGramsOrML], [book.foods["olive_oil"]?.unitGrams, 1, nil])
        XCTAssertNil(book.food("no such food", words))
    }

    func testAPlateIsLoggedWithTheGramsAndTheNumbersItShows() throws {
        let book = try XCTUnwrap(Cookbook.shared), words = try XCTUnwrap(Cookbook.words(.english))
        let egg = try XCTUnwrap(book.foods["egg_boiled"]?.unitGrams)
        let plate: [MealPlan.Portion] = [.init("egg_boiled", 2 * egg), .init("skyr", 150), .init("olive_oil", 4.5)]
        let items = book.items(plate, words)
        XCTAssertEqual(items.map(\.unit), ["piece", "g", "g"])
        XCTAssertEqual(items.map(\.quantity), [2, 150, 4.5])
        XCTAssertEqual(items.map(\.equivalentAmount), plate.map(\.grams))
        XCTAssertEqual(items.map(\.foodID), plate.map { book.foods[$0.food]?.id })
        let sum = PlanPlate.totals(plate, book)
        XCTAssertEqual(items.reduce(0) { $0 + $1.nutrients.kcal }, sum.kcal, accuracy: 0.001)
        XCTAssertEqual(items.reduce(0) { $0 + $1.nutrients.proteinG }, sum.protein, accuracy: 0.001)
        XCTAssertTrue(items.allSatisfy(\.isLoggablePortion))
        XCTAssertEqual(book.items([.init("egg_boiled", 80)], words).first?.unit, "g", "Part of an egg is weighed")
    }

    func testAScannedFoodOfAPlateIsLoggedToo() throws {
        let book = try XCTUnwrap(Cookbook.shared), words = try XCTUnwrap(Cookbook.words(.english)), id = UUID()
        let scanned = Food(id: id.uuidString.lowercased(), ownerUserID: nil, name: "Oat drink", namesI18n: [:], source: "open_food_facts",
                       nutritionBasis: "per_100ml", preparationState: "as_sold", kcal100: 46, protein100: 1, carbs100: 6.7, fat100: 1.5, confidence: "complete")
        let plate: [MealPlan.Portion] = [.init(id.uuidString.lowercased(), 200), .init("nobody knows it", 30)]
        let items = book.items(plate, words, others: [scanned])
        XCTAssertEqual(items.map(\.name), ["Oat drink"])
        XCTAssertEqual(items.map(\.unit), ["ml"])
        XCTAssertEqual(items.first?.foodID, id)
    }
}
