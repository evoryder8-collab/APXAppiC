import Foundation

/// A food as a person types it in from its label. The numbers stay text until the food is saved, so what was
/// typed is what stays on screen.
struct OwnFood: Identifiable {
    enum Basis: CaseIterable { case per100g, per100ml, perServing }

    enum Field: CaseIterable, Hashable {
        case name, servingWeight, kcal, protein, carbs, fat, fibre, sugar, saturatedFat, salt

        /// What the page keeps behind "More".
        static let optional: [Field] = [.fibre, .sugar, .saturatedFat, .salt]
    }

    let id: UUID
    let barcode: String?
    var basis = Basis.per100g
    var text: [Field: String] = [:]
    /// The food being corrected. What the page does not ask for stays as it was.
    private(set) var existing: Food?
    private var brand: String?

    init(name: String = "", barcode: String? = nil) {
        id = UUID()
        // The food table takes 8 to 13 digits.
        self.barcode = barcode.flatMap { (8...13).contains($0.count) && $0.allSatisfy(\.isASCIIDigit) ? $0 : nil }
        text[.name] = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Starts from a product whose label is only partly known, so nobody types what the lookup already read.
    init(completing food: Food, barcode: String?, locale: Locale) {
        self.init(name: food.name, barcode: barcode)
        brand = food.brand
        basis = food.nutritionBasis == "per_100ml" ? .per100ml : .per100g
        fill(from: food, locale: locale)
    }

    init(correcting food: Food, locale: Locale) {
        id = UUID(uuidString: food.id) ?? UUID()
        barcode = food.barcode
        existing = food
        brand = food.brand
        text[.name] = food.name
        if food.nutritionBasis == "per_100ml" { basis = .per100ml }
        else if food.servingGramsOrML != nil { basis = .perServing }
        fill(from: food, locale: locale)
    }

    // MARK: - Checks

    /// The words under each field that keeps the food from being saved.
    var problems: [Field: String] {
        var found: [Field: String] = [:]
        if name.isEmpty { found[.name] = "Give the food a name." }
        if basis == .perServing, (number(.servingWeight) ?? 0) <= 0 {
            found[.servingWeight] = "Enter the weight of one serving in grams."
        }
        for field in [Field.kcal, .protein, .carbs, .fat] where number(field) == nil {
            found[field] = "Enter a number, or 0 if there is none."
        }
        for field in Field.optional where !typed(field).isEmpty && number(field) == nil {
            found[field] = "Enter a number, or leave this empty."
        }
        guard let mass = heaviest else { return found }
        for field in [Field.protein, .carbs, .fat] + Field.optional where (number(field) ?? 0) > mass {
            found[field] = "That is more than the food itself weighs."
        }
        if found[.protein] == nil, found[.carbs] == nil, found[.fat] == nil,
           value(.protein) + value(.carbs) + value(.fat) > mass + 0.05 { // 33.4 + 33.3 + 33.3 is not exactly 100
            found[.fat] = "Protein, carbs and fat together weigh more than the food itself."
        }
        // Pure fat holds 9 kcal per gram and nothing holds more. A label rounds a small serving up by a few.
        if found[.kcal] == nil, value(.kcal) > 9 * mass + (basis == .perServing ? 5 : 0) {
            found[.kcal] = "No food has that much energy. Did you enter kJ?"
        }
        if found[.sugar] == nil, found[.carbs] == nil, value(.sugar) > value(.carbs) {
            found[.sugar] = "Sugar is part of the carbs and cannot be more."
        }
        if found[.saturatedFat] == nil, found[.fat] == nil, value(.saturatedFat) > value(.fat) {
            found[.saturatedFat] = "Saturated fat is part of the fat and cannot be more."
        }
        return found
    }

    /// The energy the macros give when it is far from the energy that was typed. Alcohol and sweeteners explain
    /// some of these, so it is a question and never a refusal.
    var questionableEnergy: (typed: Int, fromMacros: Int)? {
        guard problems.isEmpty else { return nil }
        let expected = 4 * value(.protein) + 4 * value(.carbs) + 9 * value(.fat)
        // Some labels count fibre in the carbs and some beside them.
        let range = max(0, expected - 4 * value(.fibre)) ... expected + 2 * value(.fibre)
        let typed = value(.kcal)
        let gap = max(range.lowerBound - typed, typed - range.upperBound, 0) * per100
        guard gap > max(40, 0.3 * max(typed, expected) * per100) else { return nil }
        return (Int(typed.rounded()), Int(expected.rounded()))
    }

    // MARK: - The saved food

    /// The food as both apps store it, per 100 g or per 100 ml. Nil while something is missing.
    func food(ownerID: UUID) -> Food? {
        guard problems.isEmpty else { return nil }
        func per100(_ field: Field) -> Double? { number(field).map { $0 * self.per100 } }
        let liquid = basis == .per100ml
        // A saved preset or meal can count in servings, so a serving that is known stays known.
        let serving = liquid ? (existing?.nutritionBasis == "per_100ml" ? existing?.servingGramsOrML : nil)
            : number(.servingWeight).flatMap { $0 > 0 ? $0 : nil }
        return FoodHydration.resolved(Food(
            id: id.uuidString.lowercased(), ownerUserID: ownerID, name: name, namesI18n: ["en": name], brand: brand,
            barcode: barcode, source: "private", providerProductID: nil, externalImageURL: existing?.externalImageURL,
            packageQuantity: existing?.packageQuantity, nutritionBasis: liquid ? "per_100ml" : "per_100g",
            preparationState: existing?.preparationState ?? "as_sold",
            kcal100: per100(.kcal), protein100: per100(.protein), carbs100: per100(.carbs), fat100: per100(.fat),
            fibre100: per100(.fibre), sugar100: per100(.sugar), saturatedFat100: per100(.saturatedFat), salt100: per100(.salt),
            servingAmount: serving == nil ? nil : 1, servingUnit: serving == nil ? nil : "serving", servingGramsOrML: serving,
            pieceGramsOrML: existing?.pieceGramsOrML, confidence: "user_entered"
        ))
    }

    /// The person's own food for a barcode, so a label that was typed in once is found by the next scan.
    static func scanned(_ barcode: String, ownerID: UUID, in data: DashboardData) -> Food? {
        // The same product can be read with or without the leading zeros of the longer code.
        func digits(_ code: String) -> Substring { code.drop { $0 == "0" } }
        let deleted = Set(data.foodPreferences.filter { $0.userID == ownerID && $0.hidden }.map(\.foodID))
        return data.foods.first {
            $0.isOwn(of: ownerID) && $0.barcode.map(digits) == digits(barcode)
                && UUID(uuidString: $0.id).map(deleted.contains) != true
        }
    }

    // MARK: - Reading what was typed

    private var name: String {
        (text[.name] ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// An untouched field may hold an empty text or none.
    func says(theSameAs other: OwnFood) -> Bool {
        basis == other.basis && Field.allCases.allSatisfy { typed($0) == other.typed($0) }
    }

    private func typed(_ field: Field) -> String {
        (text[field] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func number(_ field: Field) -> Double? {
        Double(typed: typed(field)).flatMap { FoodQuantity.isRepresentableTotal($0) ? $0 : nil }
    }

    private func value(_ field: Field) -> Double { number(field) ?? 0 }

    private var per100: Double { basis == .perServing ? 100 / max(value(.servingWeight), 0.001) : 1 }

    /// What the amount on the label can weigh at most. 100 ml of syrup weigh up to 140 g.
    private var heaviest: Double? {
        switch basis {
        case .per100g: 100
        case .per100ml: 150
        case .perServing: number(.servingWeight).flatMap { $0 > 0 ? $0 : nil }
        }
    }

    private mutating func fill(from food: Food, locale: Locale) {
        let style = TypedNumberStyle(fraction: 0...2, locale: locale)
        if let serving = food.servingGramsOrML, food.nutritionBasis != "per_100ml" { text[.servingWeight] = style.format(serving) }
        let scale = basis == .perServing ? (food.servingGramsOrML ?? 100) / 100 : 1
        for (field, amount) in [
            (Field.kcal, food.kcal100), (.protein, food.protein100), (.carbs, food.carbs100), (.fat, food.fat100),
            (.fibre, food.fibre100), (.sugar, food.sugar100), (.saturatedFat, food.saturatedFat100), (.salt, food.salt100),
        ] {
            if let amount { text[field] = style.format(amount * scale) }
        }
    }
}

extension Food {
    func isOwn(of ownerID: UUID?) -> Bool { source == "private" && ownerID != nil && ownerUserID == ownerID }
}

/// One of the person's own foods as it is sent. A cleared number is sent as null, because a column that is left out
/// keeps its old value on the server.
struct OwnFoodRow: Encodable, Sendable {
    let food: Food
    let updatedAt: String

    private enum Extra: String, CodingKey { case updatedAt = "updated_at" }

    func encode(to encoder: Encoder) throws {
        var row = encoder.container(keyedBy: Food.CodingKeys.self)
        try row.encode(food.id, forKey: .id)
        try row.encode(food.ownerUserID, forKey: .ownerUserID)
        try row.encode(food.source, forKey: .source)
        try row.encode(food.name, forKey: .name)
        try row.encode(food.namesI18n, forKey: .namesI18n)
        try row.encode(food.brand, forKey: .brand)
        try row.encode(food.barcode, forKey: .barcode)
        try row.encode(food.nutritionBasis, forKey: .nutritionBasis)
        try row.encode(food.preparationState, forKey: .preparationState)
        try row.encode(food.kcal100, forKey: .kcal100)
        try row.encode(food.protein100, forKey: .protein100)
        try row.encode(food.carbs100, forKey: .carbs100)
        try row.encode(food.fat100, forKey: .fat100)
        try row.encode(food.fibre100, forKey: .fibre100)
        try row.encode(food.sugar100, forKey: .sugar100)
        try row.encode(food.saturatedFat100, forKey: .saturatedFat100)
        try row.encode(food.salt100, forKey: .salt100)
        try row.encode(food.waterML100, forKey: .waterML100)
        try row.encode(food.waterBasis ?? FoodHydration.Basis.unknown.rawValue, forKey: .waterBasis)
        try row.encode(food.servingAmount, forKey: .servingAmount)
        try row.encode(food.servingUnit, forKey: .servingUnit)
        try row.encode(food.servingGramsOrML, forKey: .servingGramsOrML)
        try row.encode(food.confidence, forKey: .confidence)
        var extra = encoder.container(keyedBy: Extra.self)
        try extra.encode(updatedAt, forKey: .updatedAt)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
