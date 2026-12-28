import Supabase
import XCTest
@testable import APEX

/// A food a person types in from its label: what is refused, what is sent, in which order, and what deleting leaves.
@MainActor
final class OwnFoodTests: XCTestCase {
    private let owner = UUID()
    private let code = "7610000000017"

    private func label(
        _ name: String = "Oat bar", basis: OwnFood.Basis = .per100g, serving: String = "",
        kcal: String = "400", protein: String = "10", carbs: String = "60", fat: String = "13", barcode: String? = nil,
        more: [OwnFood.Field: String] = [:]
    ) -> OwnFood {
        var food = OwnFood(name: name, barcode: barcode)
        food.basis = basis
        food.text.merge([.servingWeight: serving, .kcal: kcal, .protein: protein, .carbs: carbs, .fat: fat]) { $1 }
        food.text.merge(more) { $1 }
        return food
    }

    func testAFieldThatWasOnlyVisitedIsNoChange() {
        var food = OwnFood(name: "Oat bar")
        food.text[.kcal] = ""
        XCTAssertTrue(food.says(theSameAs: OwnFood(name: "Oat bar")))
        food.text[.kcal] = "4"
        XCTAssertFalse(food.says(theSameAs: OwnFood(name: "Oat bar")))
        food.text[.kcal] = nil
        food.basis = .perServing
        XCTAssertFalse(food.says(theSameAs: OwnFood(name: "Oat bar")))
    }

    // MARK: - What is refused

    func testMissingAndUnreadableNumbersAreNamedAtTheirField() {
        XCTAssertEqual(label().problems, [:])
        XCTAssertEqual(Set(OwnFood().problems.keys), [.name, .kcal, .protein, .carbs, .fat])
        XCTAssertEqual(Set(label("  ", kcal: "", fat: "1.2.3").problems.keys), [.name, .kcal, .fat])
        XCTAssertEqual(Set(label(kcal: "-5").problems.keys), [.kcal])
        XCTAssertEqual(label(kcal: "0", protein: "0", carbs: "0", fat: "0").problems, [:], "Water has no calories")
        XCTAssertEqual(Set(label(more: [.fibre: "some", .salt: " "]).problems.keys), [.fibre], "Empty is fine, a word is not")
    }

    func testMoreThanTheFoodWeighsIsRefused() {
        XCTAssertEqual(label(kcal: "400", protein: "0", carbs: "100", fat: "0").problems, [:])
        XCTAssertEqual(label(kcal: "523,1", protein: "33,4", carbs: "33,3", fat: "33,3").problems, [:])
        XCTAssertEqual(Set(label(protein: "40", carbs: "50", fat: "11").problems.keys), [.fat])
        XCTAssertEqual(Set(label(carbs: "120").problems.keys), [.carbs])
        XCTAssertEqual(Set(label(more: [.salt: "101"]).problems.keys), [.salt])
        XCTAssertEqual(label(basis: .per100ml, kcal: "530", protein: "0", carbs: "133", fat: "0").problems, [:], "Syrup is heavy")
        XCTAssertEqual(Set(label(basis: .perServing, serving: "30", kcal: "120", protein: "24", carbs: "5", fat: "2").problems.keys), [.fat])
        XCTAssertEqual(Set(label(basis: .perServing).problems.keys), [.servingWeight])
        XCTAssertEqual(Set(label(more: [.sugar: "61", .saturatedFat: "14"]).problems.keys), [.sugar, .saturatedFat])
    }

    func testEnergyInKilojoulesIsRefusedAndEnergyFarFromTheMacrosIsOnlyAsked() throws {
        XCTAssertEqual(Set(label(kcal: "1674").problems.keys), [.kcal])
        XCTAssertEqual(label(kcal: "900", protein: "0", carbs: "0", fat: "100").problems, [:])
        XCTAssertNil(label().questionableEnergy)
        let typo = try XCTUnwrap(label(kcal: "40").questionableEnergy)
        XCTAssertEqual(typo.typed, 40)
        XCTAssertEqual(typo.fromMacros, 397)
        XCTAssertNotNil(label(kcal: "85", protein: "0", carbs: "2,6", fat: "0").questionableEnergy, "Wine: asked, not refused")
        XCTAssertEqual(label(kcal: "85", protein: "0", carbs: "2,6", fat: "0").problems, [:])
        XCTAssertNil(label(kcal: "43", protein: "0,5", carbs: "3,6", fat: "0").questionableEnergy, "Beer is close enough")
        XCTAssertNil(label(kcal: "200", protein: "2", carbs: "2", fat: "1", more: [.fibre: "80"]).questionableEnergy)
        XCTAssertNil(label(kcal: "1674").questionableEnergy, "One thing at a time")
    }

    // MARK: - What is saved and sent

    func testANewFoodHasTheShapeTheWebsiteWrites() throws {
        let food = try XCTUnwrap(label("  Oat \n bar ", kcal: "400,5", barcode: code).food(ownerID: owner))
        XCTAssertEqual(food.name, "Oat bar")
        XCTAssertEqual(food.kcal100, 400.5)
        let row = try sent(food)
        XCTAssertEqual(row["owner_user_id"] as? String, owner.uuidString)
        XCTAssertEqual(row["source"] as? String, "private")
        XCTAssertEqual(row["confidence"] as? String, "user_entered")
        XCTAssertEqual(row["nutrition_basis"] as? String, "per_100g")
        XCTAssertEqual(row["preparation_state"] as? String, "as_sold")
        XCTAssertEqual(row["names_i18n"] as? [String: String], ["en": "Oat bar"])
        XCTAssertEqual(row["barcode"] as? String, code)
        for column in ["brand", "fibre_100", "sugar_100", "saturated_fat_100", "salt_100", "serving_grams_or_ml"] {
            XCTAssertTrue(row[column] is NSNull, "\(column) is sent as empty")
        }
        // These have a value the server sets itself and refuses as null.
        for column in ["nutrient_evidence", "created_at"] { XCTAssertNil(row[column]) }
        XCTAssertNotNil(row["updated_at"] as? String, "The phone loads the newest foods first")
        let water = try XCTUnwrap(row["water_ml_100"] as? Double)
        XCTAssertTrue((0...100).contains(water))
        XCTAssertNotNil(row["water_basis"] as? String)
        XCTAssertNil(OwnFood(name: "Bar", barcode: "12345").barcode, "The table takes 8 to 13 digits")
    }

    func testAServingIsKeptPer100GramsAndOffersOneServingFirst() throws {
        let food = try XCTUnwrap(label(basis: .perServing, serving: "40", kcal: "160", protein: "4", carbs: "24", fat: "5,2").food(ownerID: owner))
        XCTAssertEqual(try XCTUnwrap(food.kcal100), 400, accuracy: 0.001)
        XCTAssertEqual(food.servingGramsOrML, 40)
        let start = FoodPortionMath.defaultSelection(food, preference: nil)
        XCTAssertEqual(start.quantity, 1)
        XCTAssertEqual(start.unit, .serving)
        XCTAssertEqual(FoodPortionMath.portion(food, quantity: 1, unit: .serving)?.kcal, 160)
        let again = OwnFood(correcting: food, locale: Locale(identifier: "de"))
        XCTAssertEqual(again.basis, .perServing)
        XCTAssertEqual(again.text[.kcal], "160")
        XCTAssertEqual(again.text[.fat], "5,2")
    }

    func testACorrectionKeepsTheFoodAndSendsAClearedNumberAsEmpty() throws {
        let first = try XCTUnwrap(label(barcode: code, more: [.salt: "1,2"]).food(ownerID: owner))
        var correction = OwnFood(correcting: first, locale: Locale(identifier: "en"))
        XCTAssertEqual(correction.text[.salt], "1.2")
        correction.text[.salt] = ""
        correction.text[.name] = "Oat bar with nuts"
        let second = try XCTUnwrap(correction.food(ownerID: owner))
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(second.barcode, code)
        XCTAssertEqual(second.localizedName(.english), "Oat bar with nuts")
        XCTAssertTrue(try sent(second)["salt_100"] is NSNull)
    }

    func testAnIncompleteProductIsCompletedInsteadOfTypedAgain() throws {
        var known = try XCTUnwrap(label("Muesli").food(ownerID: owner))
        known.kcal100 = nil
        let draft = OwnFood(completing: known, barcode: code, locale: Locale(identifier: "de"))
        XCTAssertNotEqual(draft.id.uuidString.lowercased(), known.id)
        XCTAssertEqual(draft.text[.protein], "10")
        XCTAssertEqual(Set(draft.problems.keys), [.kcal])
    }

    private func sent(_ food: Food) throws -> [String: Any] {
        let operation = try OfflineOperation.upsert(OwnFoodRow(food: food, updatedAt: Date().ISO8601Format()), table: "foods", onConflict: nil)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(operation.payload)) as? [String: Any])
    }

    // MARK: - Offline

    /// A phone without a connection: every save stays queued until `online` is set.
    private func phone() throws -> (AppSession, OfflineStore, AccountOperationLease) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        session.data = APEXDebugFixture.dashboard(userID: owner)
        session.debugConfigureSignedInOwner(owner)
        addTeardownBlock { @MainActor in EntitlementStore.shared.resetAccount() }
        session.debugReplayOverride = { _ in throw URLError(.notConnectedToInternet) }
        return (session, store, try XCTUnwrap(session.accountOperationLease()))
    }

    private func meal(_ foods: [Food], on day: String = Date().apexDateKey) -> MealComposerDraft {
        MealComposerDraft(
            id: UUID(), localDate: day, mealSlot: "lunch", displayName: "Lunch", finishedAt: .now, sourcePresetID: nil,
            sourcePlannedMealID: nil, replaceMealID: nil, loggedAs: "custom",
            items: foods.map { MealComposerItem(food: $0, quantity: 50, unit: "g") }
        )
    }

    func testTheFoodGoesOutBeforeItsMealAndARetryMakesNoSecondOne() async throws {
        let (session, store, lease) = try phone()
        let food = try XCTUnwrap(label().food(ownerID: owner))
        try await session.saveOwnFood(food, operation: lease)
        XCTAssertEqual(MealMemory.searchFoods(query: "oat bar", foods: session.data.foods, preferences: [], userID: owner).first?.id, food.id)
        try await session.saveStructuredMeal(meal([food]), operation: lease)
        let queued = try await store.pendingOperations(for: owner).filter { $0.table == "foods" || $0.savedMealID != nil }
        XCTAssertEqual(queued.map { $0.rpcFunction ?? $0.table }, ["foods", "log_structured_meal"])

        // The food does not get through, so its meal waits. Everything else goes on.
        let other = meal([session.data.foods[1]])
        try await session.saveStructuredMeal(other, operation: lease)
        let all = try await store.pendingOperations(for: owner)
        nonisolated(unsafe) var tried: [String] = []
        _ = await OfflineQueueDrainer.drain(all, replay: { operation in
            if operation.table == "foods" { throw PostgrestError(code: "57014", message: "Timeout") }
            tried.append(operation.savedMealID?.uuidString ?? operation.table)
        }, remove: { _ in }, quarantine: { _, _ in XCTFail("nothing is refused") }, refreshAuthentication: {},
           classify: SyncFailurePolicy.classify)
        XCTAssertTrue(tried.contains(other.id.uuidString))
        XCTAssertFalse(tried.contains(try XCTUnwrap(queued[1].savedMealID).uuidString), "The meal overtook its food")

        // The answer to the first attempt was lost: the second one writes the same row again.
        let writes = all.filter { $0.table == "foods" }
        XCTAssertEqual(writes.map(\.kind), [.upsert])
        let row = try JSONSerialization.jsonObject(with: try XCTUnwrap(writes.first?.payload)) as? [String: Any]
        XCTAssertEqual(row?["id"] as? String, food.id)
    }

    func testAnUnsentFoodSurvivesARefreshAndIsFoundByTheNextScan() async throws {
        let (session, store, lease) = try phone()
        let food = try XCTUnwrap(label(barcode: code).food(ownerID: owner))
        try await session.saveOwnFood(food, operation: lease)
        var fresh = APEXDebugFixture.dashboard(userID: owner)
        fresh.applyQueuedNutrition(try await store.pendingOperations(for: owner), ownerID: owner, phone: session.data)
        XCTAssertEqual(fresh.foods.filter { $0.id == food.id }.map(\.kcal100), [400])
        session.data = fresh
        let found = try await session.lookupFood(barcode: "0" + code, operation: lease)
        XCTAssertEqual(found.food?.id, food.id)
    }

    func testDeletingTakesTheFoodOutOfSearchAndKeepsItsMeals() async throws {
        let (session, store, lease) = try phone()
        let food = try XCTUnwrap(label(barcode: code).food(ownerID: owner))
        try await session.saveOwnFood(food, operation: lease)
        try await session.saveStructuredMeal(meal([food]), operation: lease)
        let before = session.data.loggedFoodEntries
        try await session.deleteOwnFood(food, operation: lease)
        XCTAssertEqual(session.data.loggedFoodEntries, before)
        XCTAssertTrue(MealMemory.searchFoods(query: "oat bar", foods: session.data.foods,
                                             preferences: session.data.foodPreferences, userID: owner).allSatisfy { $0.id != food.id })
        XCTAssertNil(OwnFood.scanned(code, ownerID: owner, in: session.data))
        let writes = try await store.pendingOperations(for: owner)
        XCTAssertFalse(writes.contains { $0.kind == .delete }, "A removed row would take the food out of saved presets")
        let last = try XCTUnwrap(writes.last { $0.table == "food_preferences" })
        XCTAssertEqual(try JSONDecoder().decode(FoodPreference.self, from: try XCTUnwrap(last.payload)).hidden, true)
        // Logging the old meal again does not bring the food back into the search.
        try await session.saveStructuredMeal(meal([food]), operation: lease)
        XCTAssertNil(OwnFood.scanned(code, ownerID: owner, in: session.data))
    }

    func testACorrectedFoodLeavesPastMealsAlone() async throws {
        let (session, _, lease) = try phone()
        let food = try XCTUnwrap(label().food(ownerID: owner))
        try await session.saveOwnFood(food, operation: lease)
        try await session.saveStructuredMeal(meal([food]), operation: lease)
        let before = session.data.loggedFoodEntries
        var correction = OwnFood(correcting: food, locale: Locale(identifier: "en"))
        correction.text[.kcal] = "410"
        try await session.saveOwnFood(try XCTUnwrap(correction.food(ownerID: owner)), operation: lease)
        XCTAssertEqual(session.data.foods.filter { $0.id == food.id }.map(\.kcal100), [410])
        XCTAssertEqual(session.data.loggedFoodEntries, before)
    }

    func testAnotherPersonsFoodIsNeverSavedOrFound() async throws {
        let (session, store, lease) = try phone()
        let theirs = try XCTUnwrap(label(barcode: code).food(ownerID: UUID()))
        do {
            try await session.saveOwnFood(theirs, operation: lease)
            XCTFail("Saved a food of another account")
        } catch is CancellationError {}
        let writes = try await store.pendingOperations(for: owner)
        XCTAssertTrue(writes.isEmpty)
        session.data.foods.append(theirs)
        XCTAssertNil(OwnFood.scanned(code, ownerID: owner, in: session.data))
    }
}
