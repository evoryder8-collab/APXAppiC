import Foundation

/// Finds a food of the cookbook by the words a person types, and reads the foods out of a recipe someone pasted.
struct MealPlanFoodFinder: Sendable {
    private struct Entry: Sendable {
        let key: String
        /// The words before a comma or a bracket: "rice" of "Rice, dry".
        let core: [String]
        let rest: [String]
        let order: Int
        /// Dishes of the cookbook that use it.
        let uses: Int
        /// What one person usually eats of it.
        let usual: Double
    }

    private let entries: [Entry]
    private let book: Cookbook

    init(_ book: Cookbook, _ words: Cookbook.Words) {
        var portions: [String: [Double]] = [:]
        for each in book.dishes.flatMap(\.foods) { portions[each.food, default: []].append(each.grams) }
        // A recipe gives raw and dry weights unless it says otherwise.
        let states = ["raw", "dry", "ready", "drained", "cooked"]
        self.book = book
        entries = book.foods.map { key, food in
            let name = words.foods[key] ?? key, cut = name.firstIndex { ",（(".contains($0) } ?? name.endIndex
            let grams = (portions[key] ?? []).sorted()
            return Entry(key: key, core: Self.words(name[..<cut]), rest: Self.words(name[cut...]), order: states.firstIndex(of: food.state) ?? states.count,
                         uses: grams.count, usual: grams.isEmpty ? food.unitGrams ?? 50 : grams[grams.count / 2])
        }
    }

    // MARK: - Typed

    func search(_ query: String, limit: Int = 12) -> [String] {
        let typed = Self.words(query)
        guard !typed.isEmpty else { return [] }
        return entries.compactMap { each -> (entry: Entry, place: Int)? in
            let all = each.core + each.rest
            guard typed.allSatisfy({ word in all.contains { $0.hasPrefix(word) || Self.isSame($0, word) } }) else { return nil }
            return (each, each.core.first.map { $0.hasPrefix(typed[0]) || Self.isSame($0, typed[0]) } == true ? each.core.count : 10 + each.core.count)
        }.sorted {
            if $0.place != $1.place { return $0.place < $1.place }
            return $0.entry.uses == $1.entry.uses ? $0.entry.key < $1.entry.key : $0.entry.uses > $1.entry.uses
        }.prefix(limit).map(\.entry.key)
    }

    /// What one person usually eats of it.
    func usual(_ key: String) -> Double? { entries.first { $0.key == key }?.usual }

    // MARK: - Pasted

    struct Line: Equatable, Identifiable, Sendable {
        let id: Int
        let text: String
        /// Nil when nothing in the cookbook goes by these words.
        var food: String?
        var grams: Double
        /// The line gave no amount this can weigh, so it is what people usually take.
        var isGuess: Bool
    }

    struct Reading: Equatable, Sendable {
        var title: String?
        var lines: [Line] = []
    }

    func read(_ text: String, serves: Double) -> Reading {
        var reading = Reading()
        let all = text.split(whereSeparator: \.isNewline)
        for (id, raw) in all.enumerated() {
            let line = raw.replacing(/^[\s\-•*·–▢□]+/, with: "").replacing(/^\d+[.)]\s+/, with: "").trimmingCharacters(in: .whitespaces)
            // A heading, or a step of the method.
            guard !line.isEmpty, !line.hasSuffix(":"), !line.hasSuffix("："), Self.words(line).count <= 9 else { continue }
            let amount = Self.amount(in: line)
            // "Tomato pasta" over a list of amounts is its name, and no food.
            if id == 0, amount.count == nil, all.dropFirst().contains(where: { Self.amount(in: String($0)).count != nil }) {
                reading.title = line
                continue
            }
            let food = food(in: amount.rest, isTin: amount.unit == "tin")
            if food == nil, amount.count == nil { continue }
            let grams = food.flatMap { key in amount.count.flatMap { self.grams($0, amount.unit, of: key) } }
            let usual = entries.first { $0.key == food }.map { $0.usual * max(1, serves) } ?? 0
            reading.lines.append(Line(id: id, text: line, food: food, grams: (grams ?? usual).rounded(), isGuess: grams == nil))
        }
        return reading
    }

    /// The food whose whole name stands in the line, the longest first: "tinned chopped tomatoes" are tinned tomatoes. Without one,
    /// a food that has every word of the line, "flour" is wheat flour.
    private func food(in line: String, isTin: Bool) -> String? {
        let said = Self.words(line)
        guard !said.isEmpty else { return nil }
        func isSaid(_ word: String) -> Bool { said.contains { Self.isSame($0, word) } }
        let whole = entries.filter { !$0.core.isEmpty && $0.core.allSatisfy(isSaid) }
        if !whole.isEmpty {
            let best = whole.max { a, b in
                let (long, longer) = (a.core.joined().count, b.core.joined().count), (more, most) = (a.rest.count(where: isSaid), b.rest.count(where: isSaid))
                if long != longer { return long < longer }
                if more != most { return more < most }
                if a.order != b.order { return a.order > b.order }
                return a.uses == b.uses ? a.key > b.key : a.uses < b.uses
            }?.key
            // "1 tin chopped tomatoes" are no fresh ones, though the name says only tomatoes.
            guard isTin, let best, book.foods[best]?.pack == nil else { return best }
            let tins = entries.filter { book.foods[$0.key]?.unit == "tin" }.map { ($0, hits: $0.core.count(where: isSaid)) }.filter { $0.hits > 0 }
            return tins.max { a, b in
                if a.hits != b.hits { return a.hits < b.hits }
                return a.0.core.count == b.0.core.count ? a.0.key > b.0.key : a.0.core.count > b.0.core.count
            }?.0.key ?? best
        }
        return entries.filter { each in said.allSatisfy { word in each.core.contains { Self.isSame($0, word) } } }
            .max { $0.uses == $1.uses ? $0.key > $1.key : $0.uses < $1.uses }?.key
    }

    private func grams(_ count: Double, _ unit: String?, of key: String) -> Double? {
        let food = book.foods[key]
        switch unit {
        case nil, "piece", "slice", "clove", "tin":
            if unit == "tin", food?.unit != "tin" { return food?.pack.map { $0.grams * count } }
            return food?.unitGrams.map { $0 * count }
        case "tablespoon", "teaspoon":
            let spoon = food?.unit == "tablespoon" ? food?.unitGrams ?? 13 : food?.unit == "teaspoon" ? (food?.unitGrams ?? 4) * 3 : 13
            return count * (unit == "tablespoon" ? spoon : spoon / 3)
        case "pinch": return count * 0.4
        case .some(let unit): return Self.weights[unit].map { $0 * count }
        }
    }

    // MARK: - Words

    private static let weights = ["g": 1.0, "kg": 1000, "ml": 1, "cl": 10, "dl": 100, "l": 1000, "oz": 28.35, "lb": 453.6]

    /// How the eight languages of the app write a unit in a recipe.
    private static let units: [String: [String]] = [
        "g": ["g", "gr", "gram", "grams", "gramm", "grammi", "grammo", "gramos", "gramas", "grame", "グラム", "กรัม"],
        "kg": ["kg", "kilo", "キロ", "กก", "กิโลกรัม"],
        "ml": ["ml", "มล", "มิลลิลิตร"], "cl": ["cl"], "dl": ["dl"],
        "l": ["l", "liter", "litre", "litres", "litro", "litri", "litros", "litru", "litri", "リットル", "ลิตร"],
        "oz": ["oz", "ounce", "ounces"], "lb": ["lb", "lbs", "pound", "pounds"],
        "tablespoon": ["tbsp", "tbs", "tablespoon", "tablespoons", "el", "esslöffel", "cucchiaio", "cucchiai", "cda", "cdas", "cucharada", "cucharadas",
                       "lingură", "linguri", "大さじ", "ช้อนโต๊ะ", "ชต"],
        "teaspoon": ["tsp", "teaspoon", "teaspoons", "tl", "teelöffel", "cucchiaino", "cucchiaini", "cdta", "cdtas", "cucharadita", "cucharaditas",
                     "linguriță", "lingurițe", "小さじ", "ช้อนชา", "ชช"],
        "pinch": ["pinch", "pinches", "prise", "prisen", "pizzico", "pizzichi", "pizca", "pizcas", "pitada", "pitadas", "ひとつまみ", "หยิบมือ"],
        "tin": ["tin", "tins", "can", "cans", "dose", "dosen", "scatola", "scatole", "lata", "latas", "conservă", "conserve", "缶", "กระป๋อง"],
        "clove": ["clove", "cloves", "zehe", "zehen", "spicchio", "spicchi", "diente", "dientes", "dente", "dentes", "cățel", "căței", "片", "กลีบ"],
        "slice": ["slice", "slices", "scheibe", "scheiben", "fetta", "fette", "rebanada", "rebanadas", "fatia", "fatias", "felie", "felii", "枚", "แผ่น"],
        "piece": ["piece", "pieces", "stück", "pezzo", "pezzi", "unidad", "unidades", "unidade", "bucată", "bucăți", "個", "ชิ้น", "ฟอง"],
        "cup": ["cup", "cups", "tasse", "tassen", "tazza", "tazze", "taza", "tazas", "xícara", "xícaras", "cană", "căni", "カップ", "ถ้วย"],
    ]
    private static let unitOf = Dictionary(units.flatMap { unit, names in names.map { (fold($0), unit) } }, uniquingKeysWith: { first, _ in first })

    /// "1 ½", "1/2", "2-3" and "1,5" as numbers, the unit behind them, and the line without both.
    static func amount(in line: String) -> (count: Double?, unit: String?, rest: String) {
        var text = line
        for (sign, value) in ["½": ".5", "¼": ".25", "¾": ".75", "⅓": ".33", "⅔": ".67"] {
            text = text.replacing(try! Regex("(\\d)\\s*\(sign)")) { "\($0.output[1].substring ?? "")\(value)" }.replacing(sign, with: "0\(value)")
        }
        // Japanese writes the spoon before its number.
        let spoon = text.firstMatch(of: /(大さじ|小さじ)\s*(\d+(?:[.,]\d+)?)/)
        if let spoon, let count = Double(spoon.2.replacing(",", with: ".")) {
            text.removeSubrange(spoon.range)
            return (count, unitOf[fold(String(spoon.1))], text)
        }
        guard let found = text.firstMatch(of: /(\d+(?:[.,]\d+)?)(?:\s*\/\s*(\d+))?(?:\s*[-–]\s*(\d+(?:[.,]\d+)?))?\s*(\p{L}[\p{L}\p{M}]*)?\.?/) else {
            return (nil, nil, text)
        }
        func number(_ part: Substring?) -> Double? { part.flatMap { Double($0.replacing(",", with: ".")) } }
        var count = number(found.1) ?? 0
        if let below = number(found.2), below > 0 { count /= below }
        if let most = number(found.3), most > count { count = (count + most) / 2 }
        let word = found.4.map(String.init), unit = word.flatMap { unitOf[fold($0)] }
        text.replaceSubrange(found.range, with: unit == nil ? " \(word ?? "") " : " ")
        return (count > 0 ? count : nil, unit, text)
    }

    private static func fold(_ word: String) -> String {
        word.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
    }

    /// Words with a letter in them, also where a language writes none apart.
    private static func words(_ text: some StringProtocol) -> [String] {
        let whole = String(text)
        var all: [String] = []
        whole.enumerateSubstrings(in: whole.startIndex..., options: .byWords) { word, _, _, _ in
            if let word, word.contains(where: \.isLetter), word.count > 1 || word.unicodeScalars.contains(where: { $0.value > 0x2E80 }) { all.append(fold(word)) }
        }
        return all
    }

    /// The same word in one and many: tomato and tomatoes, Zwiebel and Zwiebeln, cipolla and cipolle.
    private static func isSame(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let short = min(a.count, b.count), shared = zip(a, b).prefix { $0 == $1 }.count
        return short >= 3 && abs(a.count - b.count) <= 2 && shared >= max(3, short - 1)
    }
}
