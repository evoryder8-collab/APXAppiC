import Foundation

/// The foods of the cookbook as foods of the app, so a planned meal can be logged without a connection. Each one is the shared
/// row the server has for it, written by tools/cookbook/foods-sql.mjs.
extension Cookbook {
    /// A shop unit you can count is a piece in the food log. A spoon or a tin is a serving.
    private static let pieces = ["piece", "slice", "egg", "tortilla", "ball", "clove", "sheet"]

    func food(_ key: String, _ words: Words) -> Food? {
        guard let food = foods[key] else { return nil }
        let isPiece = food.unit.map(Self.pieces.contains) == true, serving = isPiece ? nil : food.unitGrams
        return Food(
            id: food.id.uuidString.lowercased(), ownerUserID: nil, name: words.foods[key] ?? key, namesI18n: [:], brand: nil, barcode: nil,
            source: "apex_cache", providerProductID: "fitr-kitchen:\(key)", externalImageURL: nil, packageQuantity: nil,
            nutritionBasis: "per_100g", preparationState: ["raw", "ready"].contains(food.state) ? "as_sold" : food.state,
            kcal100: food.kcal, protein100: food.protein, carbs100: food.carbs, fat100: food.fat, fibre100: food.fibre,
            sugar100: food.sugar, saturatedFat100: food.saturated, salt100: food.salt, servingAmount: serving == nil ? nil : 1,
            servingUnit: serving == nil ? nil : "serving", servingGramsOrML: serving, pieceGramsOrML: isPiece ? food.unitGrams : nil,
            confidence: food.source.lowercased().hasPrefix("estimate ") ? "complete" : "provider_verified", referenceNote: food.source
        )
    }

    /// A plate, ready for the food log: grams, and whole pieces of what comes in whole pieces. `others` are the app's own foods,
    /// for one that came from the search or a scan. A food that nobody knows is left out, as it is in the sums of the plate.
    func items(_ plate: [MealPlan.Portion], _ words: Words, others: [Food] = []) -> [MealComposerItem] {
        plate.compactMap { each in
            // First, because the cookbook of a plan with such a food knows its numbers and not its name.
            guard let food = others.first(where: { $0.id.lowercased() == each.food.lowercased() }) ?? food(each.food, words) else { return nil }
            if foods[each.food]?.whole == true, let piece = food.pieceGramsOrML {
                let count = (each.grams / piece).rounded()
                if count >= 1, abs(count * piece - each.grams) < 0.01 { return MealComposerItem(food: food, quantity: count, unit: "piece") }
            }
            return MealComposerItem(food: food, quantity: each.grams, unit: food.nutritionBasis == "per_100ml" ? "ml" : "g")
        }
    }
}
