import Foundation

/// Finds a food of the cookbook by the words a person types, and reads the foods out of a recipe someone pasted. Which words count how
/// in a language stands under `recipe` in names/<lang>.json, see "Read a recipe" in docs/MEAL-PLAN.md.
struct MealPlanFoodFinder: Sendable {
    /// A food by its name in the cookbook, or by what else people call it.
    private struct Entry: Sendable {
        let key: String
        /// What it is called: "tinned tuna" of "Tinned tuna in water, only salt added".
        let core: [String]
        /// What it lies in or comes with, "water", and what stands behind a comma or in a bracket.
        let link: [String]
        let rest: [String]
        /// What a line has to say of the name: "coriander" is "Fresh coriander", and "lamb leg" is "Leg of lamb".
        let needs: [String]
        /// The "10" of "Greek yoghurt 10 %".
        let percent: String?
        let state: String
        let unit: String?
        let isName: Bool
        /// Dishes of the cookbook that use it.
        let uses: Int
        /// What one person usually eats of it.
        let usual: Double
    }

    private let entries: [Entry]
    private let book: Cookbook
    private let said: Said
    /// Foods with one word for a name.
    private let singles: Set<String>
    /// Names like "Smântână pentru gătit", where "for" belongs to the food.
    private let phrases: [[String]]

    init(_ book: Cookbook, _ words: Cookbook.Words) {
        var portions: [String: [Double]] = [:]
        for each in book.dishes.flatMap(\.foods) { portions[each.food, default: []].append(each.grams) }
        let said = Said(words)
        self.book = book
        self.said = said
        entries = book.foods.flatMap { key, food in
            let name = words.foods[key] ?? key, end = name.firstIndex { ",（(".contains($0) } ?? name.endIndex, behind = said.words(name[end...])
            let grams = (portions[key] ?? []).sorted(), also = words.recipe.also[key].map(Said.list) ?? []
            return (also + [String(name[..<end])]).enumerated().map { index, called in
                let all = said.words(called), at = all.indices.dropFirst().first { said.with.contains(all[$0]) } ?? all.endIndex
                let core = Array(all[..<at]), after = Array(all[at...])
                // Only cheese is called queso fresco.
                let needs = core.filter { !(food.state == "raw" && said.fresh.contains($0)) && !said.small.contains($0) }
                return Entry(key: key, core: core, link: after.filter { !said.with.contains($0) && !said.isNothing($0) }, rest: after + behind, needs: needs.isEmpty ? core : needs,
                             percent: Self.percent(called) ?? Self.percent(name), state: food.state, unit: food.unit, isName: index == also.count,
                             uses: grams.count, usual: grams.isEmpty ? food.unitGrams ?? 50 : grams[grams.count / 2])
            }
        }
        singles = Set(entries.filter { $0.needs.count == 1 }.flatMap(\.needs))
        phrases = entries.map { $0.core + $0.link }.filter { $0.contains(where: said.ends.contains) }
    }

    // MARK: - Typed

    func search(_ query: String, limit: Int = 12) -> [String] {
        let typed = said.words(query).filter { $0.count > 1 || !$0.allSatisfy(\.isASCII) }.map { (word: $0, forms: said.forms($0)) }
        guard let first = typed.first else { return [] }
        func starts(_ word: String, _ start: (word: String, forms: Set<String>)) -> Bool { word.hasPrefix(start.word) || start.forms.contains(word) }
        var seen: Set<String> = []
        return entries.compactMap { each -> (entry: Entry, place: Int)? in
            let all = each.core + each.rest
            guard typed.allSatisfy({ start in all.contains { starts($0, start) } }) else { return nil }
            if each.core == typed.map(\.word) { return (each, 0) }
            return (each, each.core.first.map { starts($0, first) } == true ? each.core.count : 10 + each.core.count)
        }.sorted {
            if $0.place != $1.place { return $0.place < $1.place }
            return $0.entry.uses == $1.entry.uses ? $0.entry.key < $1.entry.key : $0.entry.uses > $1.entry.uses
        }.map(\.entry.key).filter { seen.insert($0).inserted }.prefix(limit).map(\.self)
    }

    /// What one person usually eats of it.
    func usual(_ key: String) -> Double? { entries.first { $0.key == key }?.usual }

    // MARK: - Pasted

    struct Line: Equatable, Identifiable, Sendable {
        let id: Int
        let text: String
        /// Nil when nothing in the cookbook goes by these words.
        var food: String?
        /// The line says more than the name of the food, or less, so a person has to look.
        var isUnsure = false
        var grams: Double
        /// The line gave no amount this can weigh, so it is what people usually take.
        var isGuess: Bool
    }

    struct Reading: Equatable, Sendable {
        var title: String?
        var lines: [Line] = []
    }

    private struct Found { let key: String; let isUnsure: Bool }
    typealias Amount = (count: Double?, unit: String?)

    func read(_ text: String, serves: Double) -> Reading {
        var reading = Reading()
        let all = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map {
            $0.replacing(/^[\s\-•*·–▢□]+/, with: "").replacing(/^\d+[.)]\s+/, with: "").trimmingCharacters(in: .whitespaces)
        }
        let hasAmounts = all.contains { $0.contains(/[0-9０-９½¼¾⅓⅔]/) }
        for (index, line) in all.enumerated() {
            let whole = said.words(line)
            // Under "Method" stand no foods.
            if !whole.isEmpty, whole.allSatisfy(said.stops.contains) { break }
            guard !line.isEmpty, !line.hasSuffix(":"), !line.hasSuffix("：") else { continue }
            let amount = Self.amount(in: line), words = said.words(line.replacing(Self.brackets, with: " "))
            // "2 cloves" are the spice, and "2 cloves of garlic" are garlic.
            let named = amount.unit != nil && said.words(amount.rest).allSatisfy(said.isNothing) ? line : amount.rest
            let found = foods(in: named, (amount.count, amount.unit))
            // "For the sauce", or a step of the method.
            let isSentence = words.count > 2 && amount.unit == nil && line.hasSuffix(".") && (found.isEmpty || found.contains(where: \.isUnsure))
            if words.count > said.most || isSentence, !line.contains(/^[~\d½¼¾⅓⅔]/) { continue }
            if amount.count == nil, let first = words.first, said.heads.contains(first) { continue }
            // "Tomato pasta" over a list of amounts is its name, and no food.
            if index == 0, amount.count == nil, hasAmounts {
                reading.title = line
                continue
            }
            if found.isEmpty {
                // Water, or "Serves 4". What nobody knows is shown.
                let parts = parts(of: named), told = (parts.said + parts.more).filter { !said.units.contains($0) }
                let isNothing = told.allSatisfy { said.isNothing($0) || said.water.contains($0) || said.fresh.contains($0) }
                if isNothing, amount.unit == nil || told.isEmpty || told.contains(where: said.water.contains) { continue }
                reading.lines.append(Line(id: reading.lines.count, text: line, grams: 0, isGuess: true))
            }
            for each in found {
                let takes = weigh(each.key, (amount.count, amount.unit), serves: serves, among: found.count)
                reading.lines.append(Line(id: reading.lines.count, text: line, food: each.key, isUnsure: each.isUnsure, grams: takes.grams, isGuess: takes.isGuess))
            }
        }
        return reading
    }

    /// What a line says of a food, or what people usually take. A food from outside the cookbook is known by its weight only.
    func weigh(_ key: String, _ amount: Amount, serves: Double, among: Int = 1) -> (grams: Double, isGuess: Bool) {
        let grams = amount.count.flatMap { grams($0, amount.unit, of: key) }.map { $0 / Double(among) }
        return (max(1, (grams ?? (usual(key) ?? 100) * max(1, serves)).rounded()), grams == nil || among > 1)
    }

    /// "Salt, pepper and paprika" are three foods, when each of them is one for sure.
    private func foods(in line: String, _ amount: Amount) -> [Found] {
        let one = food(in: line, amount)
        if let one, !one.isUnsure { return [one] }
        let parts = line.replacing(Self.brackets, with: " ").split { ",;&+，、".contains($0) || said.isSpaceless && $0.isWhitespace }.flatMap { piece in
            parts(of: String(piece)).said.split { said.and.contains($0) }.filter { !$0.allSatisfy(said.isNothing) }
        }
        let each = parts.count > 1 ? parts.map { food(in: $0.joined(separator: " "), (nil, nil)) } : []
        return !each.isEmpty && each.allSatisfy { $0?.isUnsure == false } ? each.compactMap(\.self) : one.map { [$0] } ?? []
    }

    /// The words that name the food, and those that only say more about it: behind a comma, in a bracket, after "with". What follows
    /// "or", "for" or "to taste" says nothing about the food.
    private func parts(of line: String) -> (said: [String], more: [String]) {
        let inside = line.matches(of: Self.brackets).map { String($0.1) }
        let pieces = (line.replacing(Self.brackets, with: " ").split { ",;:&+，、".contains($0) }.map(String.init) + inside).map { piece in
            let words = said.words(piece), forms = words.map(said.forms)
            let phrase = phrases.first { $0.allSatisfy { word in forms.contains { $0.contains(word) } } }
            func isEnd(_ word: String) -> Bool { said.ends.contains(word) && phrase?.contains(word) != true }
            guard let start = words.firstIndex(where: { !isEnd($0) && !said.isNothing($0) }) else { return words.filter { !isEnd($0) } }
            return words[..<(words[start...].firstIndex(where: isEnd) ?? words.endIndex)].filter { !isEnd($0) }
        }
        guard let first = pieces.firstIndex(where: { !$0.allSatisfy(said.isNothing) }) else { return (pieces.flatMap(\.self), []) }
        let named = pieces[first], link = named.indices.dropFirst().first { said.with.contains(named[$0]) } ?? named.endIndex
        return (Array(named[..<link]), named[link...] + pieces[(first + 1)...].flatMap(\.self))
    }

    /// The food a line names. A whole name wins, and the longest one: "chopped spring onion" is spring onion. When the line says more
    /// than the name, someone has to look, and when that is a food too, it is something else: cashew butter is no butter.
    private func food(in line: String, _ amount: Amount) -> Found? {
        var (words, more) = parts(of: line)
        let percent = Self.percent(line)
        if amount.unit == "tin" { words += said.tin }
        let forms = words.map(said.forms), moreForms = more.map(said.forms), real = words.indices.filter { !said.isNothing(words[$0]) && !said.tin.contains(words[$0]) }
        if !real.isEmpty, real.allSatisfy({ said.water.contains(words[$0]) }) { return nil }
        func isSaid(_ word: String) -> Bool { forms.contains { $0.contains(word) } || moreForms.contains { $0.contains(word) } }
        // Neighbours of the line as one word too, for whoever writes corn flour or cornflour.
        let runs = words.indices.flatMap { from in words.indices[from...].map { (forms: said.forms(words[from...$0].joined()), places: from...$0) } }
        // "2 peppers" are no pepper, and "1 tsp pepper" is.
        let weight = Self.weights[amount.unit ?? ""].map { (amount.count ?? 0) * $0 }
        let isPinch = amount.count == nil || weight.map { $0 < 30 } ?? Self.spoons.contains(amount.unit)
        var best: (entry: Entry, left: [Int], fit: [Int], isLinked: Bool)?
        for each in entries {
            let places = each.needs.compactMap { word in forms.firstIndex { $0.contains(word) } }
            var named = Set(places)
            if places.count < each.needs.count {
                let name = each.needs.joined()
                guard let run = runs.first(where: { $0.forms.contains(name) }) else { continue }
                named = Set(run.places)
            }
            let core = Set(each.core), all = core.union(each.rest)
            let left = words.indices.filter { at in
                !named.contains(at) && forms[at].isDisjoint(with: all) && (said.tin.contains(words[at]) ? each.unit != "tin" && amount.unit != "tin" : !said.isNothing(words[at]))
                    && !(said.fresh.contains(words[at]) && ["raw", "ready"].contains(each.state))
            }
            let isLinked = each.link.allSatisfy(isSaid), told = each.rest.count(where: isSaid)
            let covered = words.indices.filter { named.contains($0) || !forms[$0].isDisjoint(with: core) }.map { words[$0].unicodeScalars.count }.reduce(0, +)
            // The first difference decides: the letters of the line it covers, what the food lies in, what stands behind its comma, 
            // the words of the name that miss, whether it comes in spoons, raw before cooked, what the cookbook uses most.
            let fit = [covered, isLinked ? 1 : 0, told, told - each.rest.count, percent == each.percent ? 1 : 0,
                       each.core.count(where: words.contains) - each.core.count, isPinch == Self.spoons.contains(each.unit) ? 1 : 0, -(Self.states.firstIndex(of: each.state) ?? Self.states.count), each.uses]
            if let now = best, now.fit == fit ? now.entry.key <= each.key : fit.lexicographicallyPrecedes(now.fit) { continue }
            best = (each, left, fit, isLinked)
        }
        if let best, best.left.isEmpty, best.isLinked {
            let all = Set(best.entry.core + best.entry.rest)
            let isMore = more.indices.contains { at in
                ![said.fresh, said.water, said.with].contains { $0.contains(more[at]) } && !said.isNothing(more[at]) && moreForms[at].isDisjoint(with: all)
            }
            // "500 g chicken" is not "Chicken, marinated and grilled".
            let isCooked = best.entry.isName && !best.entry.rest.isEmpty && !best.entry.rest.contains(where: isSaid) && !["raw", "dry"].contains(best.entry.state)
            return Found(key: best.entry.key, isUnsure: isMore || isCooked || percent != nil && percent != best.entry.percent)
        }
        // "Flour" is part of "Rye flour", and "Mehl" of "Weizenmehl". 200 g of olives are no olive oil.
        let part = real.isEmpty ? nil : entries.filter { each in
            each.isName && real.allSatisfy { at in each.core.contains { forms[at].contains($0) || said.isCompound && words[at].unicodeScalars.count >= 4 && $0.hasSuffix(words[at]) } }
        }.max {
            let isTooMuch = weight != nil && !isPinch, (one, two) = (isTooMuch && Self.spoons.contains($0.unit), isTooMuch && Self.spoons.contains($1.unit))
            return one != two ? one : $0.uses == $1.uses ? $0.key > $1.key : $0.uses < $1.uses
        }
        if let part { return Found(key: part.key, isUnsure: true) }
        guard let best, !best.left.contains(where: { !forms[$0].isDisjoint(with: singles) }) else { return nil }
        return Found(key: best.entry.key, isUnsure: true)
    }

    private func grams(_ count: Double, _ unit: String?, of key: String) -> Double? {
        let food = book.foods[key]
        switch unit {
        case nil, "piece", "slice", "clove", "tin":
            if unit == "tin", food?.unit != "tin" { return food?.pack.map { $0.grams * count } }
            // Half a lemon is not half a spoon of juice.
            if unit == nil, ["tablespoon", "teaspoon", "pinch"].contains(food?.unit) { return nil }
            return food?.unitGrams.map { $0 * count }
        case "tablespoon", "teaspoon":
            let spoon = food?.unit == "tablespoon" ? food?.unitGrams ?? 13 : food?.unit == "teaspoon" ? (food?.unitGrams ?? 4) * 3 : 13
            return count * (unit == "tablespoon" ? spoon : spoon / 3)
        case "pinch": return count * 0.4
        case .some(let unit): return Self.weights[unit].map { $0 * count }
        }
    }

    // MARK: - Words

    /// A recipe gives raw and dry weights unless it says otherwise.
    private static let states = ["raw", "dry", "ready", "drained", "cooked"]
    private static let spoons: Set<String?> = ["tablespoon", "teaspoon", "pinch"]
    /// Never changed after it is made, which `Regex` cannot say of itself.
    nonisolated(unsafe) private static let brackets = try! Regex<(Substring, Substring)>("[(（\\[]([^)）\\]]*)[)）\\]]?")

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
    private static let unitOf = Dictionary(units.flatMap { unit, names in names.map { (Said.fold($0), unit) } }, uniquingKeysWith: { first, _ in first })

    /// "1 ½", "1/2", "2-3" and "1,5" as numbers, the unit behind them, and the line without both.
    static func amount(in line: String) -> (count: Double?, unit: String?, rest: String) {
        // 七 is a digit for Swift, and ２ is none for Double.
        var text = line.folding(options: .widthInsensitive, locale: nil)
        for (sign, value) in ["½": ".5", "¼": ".25", "¾": ".75", "⅓": ".33", "⅔": ".67"] {
            text = text.replacing(try! Regex("(\\d)\\s*\(sign)")) { "\($0.output[1].substring ?? "")\(value)" }.replacing(sign, with: "0\(value)")
        }
        // "1 1/2" is one and a half.
        text = text.replacing(/([0-9]+)\s+([0-9]+)\s*\/\s*([1-9][0-9]*)/) { found -> String in
            "\((Double(found.1) ?? 0) + (Double(found.2) ?? 0) / (Double(found.3) ?? 1))"
        }
        // "3 Knoblauchzehen" are 3 cloves of garlic.
        text = text.replacing(/(\p{L}{4,})(zehen?)\b/) { found -> String in "\(found.2) \(found.1)" }
        // Japanese writes the spoon before its number.
        let spoon = text.firstMatch(of: /(大さじ|小さじ)\s*(\d+(?:[.,]\d+)?)/.asciiOnlyDigits())
        if let spoon, let count = Double(spoon.2.replacing(",", with: ".")) {
            text.removeSubrange(spoon.range)
            return (count, unitOf[Said.fold(String(spoon.1))], text)
        }
        guard let found = text.firstMatch(of: /(\d+(?:[.,]\d+)?)(?:\s*\/\s*(\d+))?(?:\s*(?:[-–]|(?:to|or|bis|oder|sau|a|o|ou|ถึง|หรือ)(?=[\s\d]))\s*(\d+(?:[.,]\d+)?))?\s*(\p{L}[\p{L}\p{M}]*)?\.?/.asciiOnlyDigits()) else {
            return (nil, nil, text)
        }
        func number(_ part: Substring?) -> Double? { part.flatMap { Double($0.replacing(",", with: ".")) } }
        var count = number(found.1) ?? 0
        if let below = number(found.2), below > 0 { count /= below }
        if let most = number(found.3), most > count { count = (count + most) / 2 }
        let word = found.4.map(String.init), unit = word.flatMap { unitOf[Said.fold($0)] }
        text.replaceSubrange(found.range, with: unit == nil ? " \(word ?? "") " : " ")
        return (count > 0 ? count : nil, unit, text)
    }

    private static func percent(_ text: String) -> String? {
        text.firstMatch(of: /(\d+(?:[.,]\d+)?)\s*%/).map { String($0.1).replacing(",", with: ".") }
    }

    /// How people write a recipe in one language.
    private struct Said: Sendable {
        let units, small, plain, fresh, water, with, ends, heads, and, stops: Set<String>
        let tin: [String]
        /// Thai and Japanese write no spaces between their words: a space there parts two foods, and a line has more words.
        let isSpaceless, isCompound: Bool
        var most: Int { isSpaceless ? 18 : 9 }
        private let endings: [[String]]
        private let spelled: [String: String]

        init(_ words: Cookbook.Words) {
            let recipe = words.recipe
            var spelled: [String: String] = [:]
            for pair in Self.list(recipe.same).map({ $0.split(separator: " ") }) where pair.count == 2 { spelled[Self.fold(String(pair[0]))] = Self.fold(String(pair[1])) }
            func all(_ text: String) -> Set<String> { Set(Self.words(text, spelled)) }
            self.spelled = spelled
            isSpaceless = recipe.endings == "-"
            isCompound = recipe.compounds == true
            endings = Self.list(recipe.endings).map { $0.split(separator: " ").map { $0 == "-" ? "" : String($0) } }
            (small, fresh, water, with, and, stops, heads) = (all(recipe.small), all(recipe.fresh), all(recipe.water), all(recipe.with), all(recipe.and), all(recipe.stops), all(recipe.heads))
            units = all((MealPlanFoodFinder.units.flatMap(\.value) + words.units.filter { !["egg", "tortilla"].contains($0.key) }.flatMap(\.value)).joined(separator: " "))
            ends = all(recipe.ends).union(heads)
            plain = all(recipe.plain).union(small).union(and).union(units)
            tin = Self.words(words.units["tin"]?.first ?? "", spelled)
        }

        static func list(_ text: String) -> [String] { text.components(separatedBy: ", ") }

        /// Says nothing about which food it is.
        func isNothing(_ word: String) -> Bool { plain.contains(word) }

        func words(_ text: some StringProtocol) -> [String] { Self.words(text, spelled) }

        /// Words with a letter in them, also where a language writes none apart. "450g" is an amount.
        private static func words(_ text: some StringProtocol, _ spelled: [String: String]) -> [String] {
            let whole = String(text).replacing(/['’]/, with: " ")
            var all: [String] = []
            whole.enumerateSubstrings(in: whole.startIndex..., options: .byWords) { word, _, _, _ in
                guard let word, word.contains(where: \.isLetter), !word.prefix(while: { !$0.isLetter }).contains(where: \.isWholeNumber) else { return }
                let plain = fold(word)
                all.append(spelled[plain] ?? plain)
            }
            return all
        }

        /// Without accents and capitals. Marks that make another letter stay, as in Thai.
        static func fold(_ word: String) -> String {
            let scalars = word.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) }
            return String(String.UnicodeScalarView(scalars)).lowercased().folding(options: .widthInsensitive, locale: nil).replacing("ß", with: "ss")
        }

        /// The same word in one and many: tomato and tomatoes, Zwiebel and Zwiebeln, cipolla and cipolle. Never by how alike two words
        /// look: paste is no pasta.
        func forms(_ word: String) -> Set<String> {
            var all: Set = [word]
            for group in endings {
                for end in group where word.hasSuffix(end) && word.unicodeScalars.count - end.count >= 3 { all.formUnion(group.map { word.dropLast(end.count) + $0 }) }
            }
            return all
        }
    }
}
