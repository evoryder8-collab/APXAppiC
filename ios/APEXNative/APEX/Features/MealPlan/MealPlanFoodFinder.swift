import Foundation
import os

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
        /// The same as one word, for whoever writes corn flour or cornflour.
        let oneWord: String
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
    /// "Basil or holy basil" is the name of one food.
    private let orNames: [[String]]
    private let own: [String: [Entry]]
    /// Every name under each word of it, and under all of it as one word.
    private let byWord: [String: [(name: [String], key: String)]]
    private let byName: [String: Set<String>]
    /// What a word holds when the cookbook has no food of that name.
    private let kinds: [String: String]
    private let fakes: NSRegularExpression?
    private let unitOf: [String: String]
    /// What a line of only these words was read as. The same names come up in every step of a recipe.
    private let known = OSAllocatedUnfairLock<[String: Found?]>(initialState: [:])

    init(_ book: Cookbook, _ words: Cookbook.Words) {
        var portions: [String: [Double]] = [:]
        for each in book.dishes.flatMap(\.foods) { portions[each.food, default: []].append(each.grams) }
        let said = Said(words)
        self.book = book
        self.said = said
        let entries = book.foods.sorted { $0.key < $1.key }.flatMap { key, food in
            let name = words.foods[key] ?? key, end = name.firstIndex { ",（(".contains($0) } ?? name.endIndex, behind = said.words(name[end...])
            let grams = (portions[key] ?? []).sorted(), also = words.recipe.also[key].map(Said.list) ?? []
            return (also + [String(name[..<end])]).enumerated().map { index, called in
                let all = said.words(called), at = all.indices.dropFirst().first { said.with.contains(all[$0]) } ?? all.endIndex
                let core = Array(all[..<at]), after = Array(all[at...])
                // Only cheese is called queso fresco.
                let needs = core.filter { !(food.state == "raw" && said.fresh.contains($0)) && !said.small.contains($0) }
                return Entry(key: key, core: core, link: after.filter { !said.with.contains($0) && !said.isNothing($0) }, rest: after + behind, needs: needs.isEmpty ? core : needs, oneWord: (needs.isEmpty ? core : needs).joined(),
                             percent: Self.percent(called) ?? Self.percent(name), state: food.state, unit: food.unit, isName: index == also.count,
                             uses: grams.count, usual: grams.isEmpty ? food.unitGrams ?? 50 : grams[grams.count / 2])
            }
        }
        singles = Set(entries.filter { $0.needs.count == 1 }.flatMap(\.needs))
        phrases = entries.map { $0.core + $0.link }.filter { $0.contains(where: said.ends.contains) }
        orNames = entries.map { $0.core + $0.rest }.filter { $0.contains(where: said.or.contains) }
        own = Dictionary(grouping: entries, by: \.key)
        self.entries = entries
        var byWord: [String: [(name: [String], key: String)]] = [:], byName: [String: Set<String>] = [:]
        // Japanese may cut さば into two letters that alone say nothing. Together they are mackerel.
        for each in entries where each.needs.count > 1 || !each.needs.allSatisfy(said.isNoFood) {
            if each.needs.count > 1 { for form in Set(each.needs.flatMap(said.forms)) { byWord[form, default: []].append((each.needs, each.key)) } }
            for form in said.forms(each.oneWord) { byName[form, default: []].insert(each.key) }
        }
        (self.byWord, self.byName) = (byWord, byName)
        kinds = Dictionary(Said.list(words.recipe.kinds).map { $0.components(separatedBy: " ") }.flatMap { pair in said.forms(Said.fold(pair[0])).map { ($0, pair[1]) } }, uniquingKeysWith: { $1 })
        fakes = words.recipe.fakes.map(Said.list).flatMap { all in
            let any = all.joined(separator: "|")
            return try? NSRegularExpression(pattern: said.isSpaceless ? any : #"(?<!\p{L})(?:\#(any))(?!\p{L})"#, options: .caseInsensitive)
        }
        unitOf = Self.units(words)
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

    struct Amount: Equatable, Sendable {
        var count: Double?
        var unit: String?
        /// "2 200 g fillets" may be two, or 2200 g.
        var isRough = false
        /// The line without both.
        var rest = ""
    }

    private struct Found: Sendable { let key: String; let isUnsure: Bool }

    /// Every method salts, and nobody leaves these out.
    private static let quiet = ["salt", "pepper_black"]
    private static let handful = 30.0

    func read(_ text: String, serves: Double) -> Reading {
        let all = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map {
            $0.replacing(/^[\s\-•*·–▢□]+/, with: "").replacing(/^\d+[.)]\s+/, with: "").trimmingCharacters(in: .whitespaces)
        }
        let hasAmounts = all.contains(where: Self.hasAmount)
        var title: String?, isMethod = false, lines: [Line] = [], names: [String] = [], steps: [String] = []
        func add(_ line: Line) { lines.append(Line(id: lines.count, text: line.text, food: line.food, isUnsure: line.isUnsure, grams: line.grams, isGuess: line.isGuess)) }
        for (index, line) in all.enumerated() {
            let halves = line.split(maxSplits: 1, omittingEmptySubsequences: false) { ":：".contains($0) }, heading = said.words(halves.first ?? "").filter { !said.small.contains($0) }
            let isMethodHead = !heading.isEmpty && heading.allSatisfy(said.stops.contains)
            // Under "Method" stand no foods. Over the first food it heads nothing yet.
            if isMethodHead, !lines.isEmpty { isMethod = true }
            // "Lemon chicken (serves 4)" is a name, "Butter (200 g)" is not.
            if index == 0, !line.isEmpty, !Self.hasAmount(line.replacing(Self.brackets, with: " ")), amount(in: line).unit == nil, hasAmounts { title = line }
            let (head, body) = headOf(line), hasAmount = Self.hasAmount(body), isHeading = line.hasSuffix(":") || line.hasSuffix("：")
            if line.isEmpty || isHeading || title == line || isMethodHead && (halves.count < 2 || halves[1].isEmpty) || isMethod && !Self.startsWithAmount(body)
                || head == nil && !hasAmount && said.words(line).first.map(said.heads.contains) == true {
                if title == line || isHeading { names.append(line) } else { steps.append(line) }
                continue
            }
            func isRead(_ found: [Line]) -> Bool { !found.isEmpty && found.allSatisfy { $0.food != nil && !$0.isUnsure } }
            let whole = hasAmount ? [] : rows(of: body, serves: serves), rows = isRead(whole) ? whole : pieces(of: body).flatMap { self.rows(of: $0, serves: serves) }
            if !isRead(rows) {
                let words = said.words(body.replacing(Self.brackets, with: " ")), unit = amount(in: body).unit, isSentence = line.hasSuffix(".")
                let isStep = (words.count > said.most || words.count > 2 && unit == nil && isSentence) && !Self.startsWithAmount(body)
                if isStep || isMethod && (unit == nil || isSentence) {
                    steps.append(line)
                    continue
                }
            }
            rows.forEach(add)
            names.append(rows.isEmpty ? line : head ?? "")
        }
        // A food that only a heading, a step or the name of the dish tells of stands in no line. Somebody has to look.
        var list = lines.compactMap(\.food), asked = lines.filter { $0.food == nil || $0.isUnsure }.map { said.words($0.text).map(said.forms) }
        for (named, isStep) in steps.flatMap({ self.names(in: $0) }).map({ ($0, true) }) + names.flatMap({ self.names(in: $0) }).map({ ($0, false) }) {
            // A peanut sauce is made of the peanut butter in the list. The peanuts of a step are not.
            if isTold(named, by: isStep ? list.filter { !isMade(of: named, $0) } : list) || asked.contains(where: { words in named.words.allSatisfy { word in words.contains { $0.contains(word) } } }) { continue }
            let food = named.keys.isEmpty ? nil : foodOf(named), takes = food.map { weigh($0, Amount(), serves: serves) }
            if let food { list.append(food) }
            asked.append(named.words.map(said.forms))
            add(Line(id: 0, text: named.text, food: food, isUnsure: food != nil, grams: takes?.grams ?? 0, isGuess: takes?.isGuess ?? true))
        }
        return Reading(title: title, lines: lines)
    }

    /// What to search for when a line is not that food: "rice", or all of a line that names nothing.
    func word(of line: String) -> String { names(in: line).first?.name ?? amount(in: line).rest.trimmingCharacters(in: .whitespaces) }

    struct SavedRow: Equatable, Sendable {
        var food: String
        var grams: Double
        var unsure: String?
    }

    /// A saved recipe as it was before it was saved: a line nobody was sure of stands at the food it was read as, with its amount.
    func reopen(_ recipe: MealPlan.Recipe) -> (rows: [SavedRow], unknown: [String]) {
        var saved = recipe.foods.map { SavedRow(food: $0.food, grams: $0.grams) }
        let unknown = (recipe.unknown ?? []).filter { line in
            let read = rows(of: line, serves: recipe.serves).compactMap { line in line.food.map { (food: $0, grams: line.grams, isGuess: line.isGuess) } }
            let named = names(in: line).compactMap(foodOf).map { food in let takes = weigh(food, amount(in: line), serves: recipe.serves); return (food: food, grams: takes.grams, isGuess: takes.isGuess) }
            for each in read + named {
                guard let at = saved.firstIndex(where: { $0.food == each.food && $0.unsure == nil }) else { continue }
                saved[at].unsure = line
                // Two lines of one food were saved as one amount.
                if !each.isGuess, saved[at].grams > each.grams {
                    saved.insert(SavedRow(food: each.food, grams: saved[at].grams - each.grams), at: at + 1)
                    saved[at].grams = each.grams
                }
                return false
            }
            return true
        }
        return (saved, unknown)
    }

    /// What a line says of a food, or what people usually take. A food from outside the cookbook is known by its weight only.
    func weigh(_ key: String, _ amount: Amount, serves: Double, among: Int = 1) -> (grams: Double, isGuess: Bool) {
        let grams = amount.count.flatMap { grams($0, amount.unit, of: key) }.map { $0 / Double(among) }
        return (max(1, (grams ?? (usual(key) ?? 100) * max(1, serves)).rounded()), grams == nil || among > 1 || amount.isRough || ["pack", "handful"].contains(amount.unit))
    }

    private func rows(of line: String, serves: Double) -> [Line] {
        let amount = amount(in: line)
        // "2 cloves" are the spice, and "2 cloves of garlic" are garlic.
        let named = amount.unit != nil && said.words(amount.rest).allSatisfy(said.isNothing) ? line : amount.rest, found = foods(in: named, amount)
        guard found.isEmpty else {
            return found.map { each in
                let takes = weigh(each.key, amount, serves: serves, among: found.count)
                return Line(id: 0, text: line, food: each.key, isUnsure: each.isUnsure, grams: takes.grams, isGuess: takes.isGuess)
            }
        }
        // Water, or "Serves 4". What nobody knows is shown.
        let parts = parts(of: named), told = (parts.said + parts.more).filter { !said.units.contains($0) }
        let isNothing = told.allSatisfy(said.isNoFood) && (amount.unit == nil || told.isEmpty || told.contains(where: said.water.contains))
        return isNothing ? [] : [Line(id: 0, text: line, grams: 0, isGuess: true)]
    }

    /// "For the sauce: 2 tbsp honey" is a heading with a food behind it. "Rice: 200 g" is a food.
    private func headOf(_ line: String) -> (head: String?, body: String) {
        guard line.contains(where: { ":：,-–—".contains($0) }) else { return (nil, line) }
        let isHeading = said.words(line).first.map(said.heads.contains) == true
        let found = isHeading ? line.firstMatch(of: /^([^:：,\d½¼¾⅓⅔]*?)(?:[:：,]|\s[-–—]\s)(.*)$/) : line.firstMatch(of: /^([^:：\d½¼¾⅓⅔]*?)(?:[:：]|\s[-–—]\s(?=\d))(.*)$/)
        guard let found, !found.1.isEmpty, !found.2.isEmpty else { return (nil, line) }
        let body = String(found.2), isBody = isHeading ? !said.words(body).allSatisfy(said.isNothing) : !names(in: body).isEmpty
        return isBody ? (String(found.1), body.trimmingCharacters(in: .whitespaces)) : (nil, line)
    }

    /// "2 eggs, 100 g flour" are two lines, and so are "200 g rice plus 50 g peanuts". A piece without a food, or without an amount
    /// where others have one, says more about the piece before it.
    private func pieces(of line: String) -> [String] {
        let text = line.replacing(Self.brackets) { String(repeating: " ", count: line[$0.range].utf16.count) } as NSString, whole = line as NSString
        let tokens = tokens(of: text as String), hasAmounts = Self.hasAmount(text as String)
        func between(_ from: Int, _ to: Int, in text: NSString) -> String { text.substring(with: NSRange(location: from, length: max(0, to - from))) }
        let starts = tokens.indices.compactMap { i -> (end: Int, from: Int)? in
            let word = tokens[i].word, from = tokens[i].range.location
            let isJoin = said.and.contains(word) || said.ends.contains(word) && !said.or.contains(word) && !said.heads.contains(word)
            if isJoin, i + 1 < tokens.count { return (from, tokens[i + 1].range.location) }
            guard i > 0 else { return nil }
            let end = tokens[i - 1].range.upperBound, gap = between(end, from, in: text)
            if let sign = gap.firstMatch(of: /[;|•&+，、・]|,(?!\d)/) { return (end + gap[..<sign.range.lowerBound].utf16.count, from) }
            // Thai parts two foods by a space: "peanuts 2 spoons fish sauce 1 spoon".
            return said.isSpaceless && hasAmounts && !gap.isEmpty && tokens[i].isWord && !said.isNothing(word) ? (end, from) : nil
        }
        func hasFood(_ piece: String) -> Bool { names(in: piece).contains { !$0.keys.isEmpty } }
        var pieces: [String] = [], begin = 0
        for (i, start) in starts.enumerated() {
            let stop = i + 1 < starts.count ? starts[i + 1].end : whole.length, next = between(start.from, stop, in: whole), first = said.words(next).first
            if hasAmounts && !Self.hasAmount(between(start.from, stop, in: text)) || first.map({ said.or.contains($0) || said.with.contains($0) }) == true
                || !hasFood(next) || !hasFood(between(begin, start.end, in: whole)) { continue }
            pieces.append(between(begin, start.end, in: whole).trimmingCharacters(in: .whitespaces))
            begin = start.from
        }
        return pieces + [between(begin, whole.length, in: whole).trimmingCharacters(in: .whitespaces)]
    }

    /// "Salt, pepper and paprika" are three foods, when each of them is one for sure.
    private func foods(in line: String, _ amount: Amount) -> [Found] {
        let one = food(in: line, amount), tokens = tokens(of: line), choice = choice(in: line, tokens, amount)
        if let choice, choice.isSame, let key = choice.key { return [Found(key: key, isUnsure: false)] }
        var found = one.map { [$0] } ?? []
        if one?.isUnsure != false {
            func listed(_ words: [String], by next: Set<String>) -> [[String]] { words.split(whereSeparator: next.contains).map(Array.init).filter { !$0.allSatisfy(said.isNoFood) } }
            let lists = line.replacing(Self.brackets, with: " ").split { ",;&+".contains($0) || said.isSpaceless && ("，、・".contains($0) || $0.isWhitespace) }.flatMap { piece in
                let (named, more) = parts(of: String(piece))
                return listed(named + more, by: said.and)
            }
            let each = lists.count < 2 ? [] : lists.flatMap { words -> [Found?] in
                // "Oats with milk, banana and honey" are four foods. Herring in tomato sauce is one, and "rice with peas" may be a dish of its own.
                if let whole = food(in: words.joined(separator: " "), Amount()), !whole.isUnsure { return [whole] }
                return listed(words, by: said.with).map { food(in: $0.joined(separator: " "), Amount()) }
            }
            if !each.isEmpty, each.allSatisfy({ $0?.isUnsure == false }) { found = each.compactMap(\.self) }
        }
        // What the line names besides, behind "or", "for" or "plus", would be lost without a sign.
        let named = names(in: line, tokens), keys = found.map(\.key)
        let isAll = choice == nil && (found.count == 1 && isItsName(named, found[0].key) || named.allSatisfy { isTold($0, by: keys) })
        if isAll || found.contains(where: \.isUnsure) && choice?.key == nil { return found }
        return (choice?.key ?? (one ?? found.first)?.key).map { [Found(key: $0, isUnsure: true)] } ?? []
    }

    /// "Corn or flour tortillas" are corn tortillas, or something else. Nil when no other food stands behind the "or".
    private func choice(in line: String, _ tokens: [Token], _ amount: Amount) -> (key: String?, isSame: Bool)? {
        let text = line as NSString
        // "Basil or holy basil" may be what the cookbook calls it.
        guard let at = tokens.firstIndex(where: { said.or.contains($0.word) }), !orNames.contains(where: { $0.allSatisfy { word in tokens.contains { $0.forms.contains(word) } } }) else { return nil }
        guard at > 0 else { return (nil, false) }
        let stop = tokens[(at + 1)...].firstIndex { $0.isNew || said.isLink($0.word) || said.heads.contains($0.word) } ?? tokens.count
        let behind = tokens[(at + 1)..<max(at + 1, stop)].filter { $0.isWord && !said.isNoFood($0.word) }
        guard let next = behind.first, let end = behind.last, !behind.allSatisfy({ word in tokens[..<at].contains { word.forms.contains($0.word) } }) else { return nil }
        let first = text.substring(to: tokens[at].range.location).trimmingCharacters(in: .whitespaces), last = text.substring(with: end.range).lowercased()
        // "Oliven- oder Rapsöl": the end of the last word belongs to both.
        let named = first.hasSuffix("-") ? last.indices.dropFirst().dropLast().map { first.dropLast() + last[$0...] } : ["\(first) \(last)"]
        let key = named.lazy.compactMap { self.food(in: String($0), amount) }.first { !$0.isUnsure }?.key
        let other = food(in: text.substring(with: NSRange(location: next.range.location, length: end.range.upperBound - next.range.location)), amount)
        return (key, key != nil && other?.isUnsure == false && other?.key == key)
    }

    // MARK: - Names

    /// A word of a text, where it stands, and whether a comma, a bracket or a full stop parts it from the word before it.
    private struct Token {
        let word: String
        let forms: Set<String>
        let range: NSRange
        let isNew: Bool
        /// "450g" is an amount.
        var isWord: Bool { Said.isWord(word) }
    }

    /// A food some text names: every food called so. Of "cheese" or "nuts" the cookbook only knows what they hold.
    private struct Named {
        let text: String
        /// The name itself, as it stands there.
        let name: String
        let words: [String]
        let keys: Set<String>
        let holds: String?
    }

    private func tokens(of line: String) -> [Token] {
        let text = line.replacing(/['’]/, with: " ") as NSString
        var all: [Token] = [], end = 0
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byWords) { word, range, _, _ in
            guard let word, word.contains(where: { $0.isLetter || $0.isNumber }) else { return }
            let gap = all.isEmpty ? "" : text.substring(with: NSRange(location: end, length: range.location - end)), plain = said.spelt(word)
            let isNew = said.isSpaceless ? !gap.isEmpty : gap.contains { !$0.isWhitespace && $0 != "-" } || gap.contains(/\s-\s/)
            all.append(Token(word: plain, forms: said.forms(plain), range: range, isNew: isNew))
            end = range.upperBound
        }
        return all
    }

    /// The foods a text names, each with the words before it. The longest name wins: "peanut butter" is no butter.
    private func names(in line: String, _ cut: [Token]? = nil) -> [Named] {
        let whole = line as NSString, text = NSMutableString(string: line), found = fakes?.matches(in: line, range: NSRange(location: 0, length: whole.length)) ?? []
        for fake in found { text.replaceCharacters(in: fake.range, with: String(repeating: " ", count: fake.range.length)) }
        let tokens = found.isEmpty ? cut ?? tokens(of: line) : tokens(of: text as String)
        var named: [Named] = [], start = 0, at = 0
        while at < tokens.count {
            let token = tokens[at], word = token.word, before = named.count
            if token.isNew { start = token.range.location }
            var keys: Set<String> = [], last = at, words: [String] = []
            func take(_ said: [String], _ end: Int, _ called: Set<String>?) {
                let more = said.joined().utf16.count - words.joined().utf16.count
                guard let called, more >= 0 else { return }
                if more > 0 { (keys, last, words) = (called, end, said) } else { keys.formUnion(called) }
            }
            for part in byWord[word] ?? [] {
                var missing = part.name, told: [String] = [], end = at, i = at
                while !missing.isEmpty, i < tokens.count, i == at || !tokens[i].isNew {
                    if let here = missing.firstIndex(where: tokens[i].forms.contains) {
                        missing.remove(at: here)
                        told.append(tokens[i].word)
                        end = i
                    } else if !said.plain.contains(tokens[i].word), !said.fresh.contains(tokens[i].word) { break }
                    i += 1
                }
                if missing.isEmpty { take(told, end, [part.key]) }
            }
            take([word], at, byName[word])
            if at + 1 < tokens.count, !tokens[at + 1].isNew { take([word, tokens[at + 1].word], at + 1, byName[word + tokens[at + 1].word]) }
            func add(_ told: [String], _ called: Set<String>, _ holds: String?) {
                let end = tokens[last].range.upperBound, from = token.range.location
                named.append(Named(text: whole.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespaces),
                                   name: whole.substring(with: NSRange(location: from, length: end - from)), words: told, keys: called, holds: holds))
            }
            if !keys.isEmpty {
                add(words, keys, last == at ? kinds[word] : nil)
            } else if let holds = kinds[word] {
                add([word], [], holds)
            } else if said.isCompound, !said.isSpaceless, word.count > 4 {
                // "Butterflocken" hold butter, and "Bergkäse" is a cheese.
                for part in [{ String(word.prefix($0)) }, { String(word.suffix($0)) }] as [(Int) -> String] {
                    if let hit = (4..<word.count).reversed().lazy.map(part).first(where: { byName[$0] != nil || kinds[$0] != nil }) { add([hit], byName[hit] ?? [], kinds[hit]) }
                }
            }
            if named.count > before { (at, start) = (last, tokens[last].range.upperBound) } else if said.isLink(word) { start = token.range.upperBound }
            at += 1
        }
        return named
    }

    /// What a line of only these words is read as: "chicken" is a breast, not the marinated one from the shop.
    private func alone(_ named: Named) -> Found? {
        let name = named.words.joined(separator: " ")
        if let known = known.withLock({ $0[name] }) { return known }
        let found = food(in: name, Amount())
        known.withLock { $0[name] = .some(found) }
        return found
    }
    private func foodOf(_ named: Named) -> String? { alone(named)?.key ?? named.keys.min() }

    private func harms(_ key: String?) -> [String] { key.flatMap { book.foods[$0] }?.tags.filter(Cookbook.anything.contains) ?? [] }

    /// "Käse" is a part of Hüttenkäse where words are written together.
    private func isPart(_ word: Set<String>, of other: String) -> Bool {
        word.contains(other) || (said.isCompound || said.isSpaceless) && word.contains { other.hasSuffix($0) || other.hasPrefix($0) }
    }

    /// Peanut butter is made of peanuts, and peanuts on top are another food. The name of a food ends with what it is, or begins with it.
    private func isMade(of named: Named, _ key: String) -> Bool {
        alone(named)?.isUnsure != true && !harms(foodOf(named)).isEmpty && own[key]?.contains { each in
            named.words.contains { isPart(said.forms($0), of: (said.isHeadLast ? each.core.last : each.core.first) ?? "") }
        } != true
    }

    /// Whether a food of the list is this one, or goes by the same words and holds as much: "the chicken" is the chicken breast, and
    /// the fried onion is the onion.
    private func isTold(_ named: Named, by list: [String]) -> Bool {
        if named.keys.contains(where: { Self.quiet.contains($0) || list.contains($0) }) { return true }
        guard !list.isEmpty else { return false }
        let words = named.words.map(said.forms)
        if let holds = named.holds {
            // "Noodles" are the rice noodles of the list.
            return list.contains { key in book.foods[key]?.tags.contains(holds) == true || own[key]?.contains { each in words.allSatisfy { !$0.isDisjoint(with: each.core) } } == true }
        }
        let food = foodOf(named), harms = harms(food), isCooked = food.flatMap { book.foods[$0] }?.state == "cooked"
        return list.contains { key in
            harms.allSatisfy { book.foods[key]?.tags.contains($0) == true } && own[key]?.contains { each in
                words.allSatisfy { word in each.core.contains { isPart(word, of: $0) } || each.rest.contains { isPart(word, of: $0) } } || isCooked && each.needs.allSatisfy { need in words.contains { $0.contains(need) } }
            } == true
        }
    }

    /// "Miso paste without dashi" is called so. In "almond milk or milk" the second one is more than the name says.
    private func isItsName(_ named: [Named], _ key: String) -> Bool {
        let words = named.flatMap(\.words).map(said.forms)
        return own[key]?.contains { each in
            var left = each.core + each.rest
            return words.allSatisfy { word in left.firstIndex { isPart(word, of: $0) }.map { left.remove(at: $0) } != nil }
        } == true
    }

    // MARK: - A food by its words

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
        // Beans that were drained come from a tin.
        let isDrained = (words + more).contains(where: said.drained.contains), isTin = amount.unit == "tin" || isDrained
        if isTin { words += said.tin }
        let forms = words.map(said.forms), moreForms = more.map(said.forms), real = words.indices.filter { !said.isNothing(words[$0]) && !said.tin.contains(words[$0]) }
        if !real.isEmpty, real.allSatisfy({ said.water.contains(words[$0]) }) { return nil }
        func isSaid(_ word: String) -> Bool { forms.contains { $0.contains(word) } || moreForms.contains { $0.contains(word) } }
        // Neighbours of the line as one word too, for whoever writes corn flour or cornflour.
        let runs = words.indices.flatMap { from in words.indices[from...].map { (forms: said.forms(words[from...$0].joined()), places: from...$0) } }
        // "2 peppers" are no pepper, and "1 tsp pepper" is.
        let weight = Self.weights[amount.unit ?? ""].map { (amount.count ?? 0) * $0 }
        let isPinch = amount.count == nil || weight.map { $0 < 30 } ?? Self.spoons.contains(amount.unit)
        let allForms = forms.reduce(into: Set()) { $0.formUnion($1) }, allRuns = runs.reduce(into: Set()) { $0.formUnion($1.forms) }
        var best: (entry: Entry, left: [Int], fit: [Int], isLinked: Bool)?
        for each in entries where each.needs.allSatisfy(allForms.contains) || allRuns.contains(each.oneWord) {
            let places = each.needs.compactMap { word in forms.firstIndex { $0.contains(word) } }
            var named = Set(places)
            if places.count < each.needs.count {
                guard let run = runs.first(where: { $0.forms.contains(each.oneWord) }) else { continue }
                named = Set(run.places)
            }
            let core = Set(each.core), all = core.union(each.rest)
            let left = words.indices.filter { at in
                !named.contains(at) && forms[at].isDisjoint(with: all) && (said.tin.contains(words[at]) ? each.unit != "tin" && !isTin : !said.isNothing(words[at]))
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
        case "handful": return count * Self.handful
        case "cup": return nil
        case "tablespoon", "teaspoon":
            let spoon = food?.unit == "tablespoon" ? food?.unitGrams ?? 13 : food?.unit == "teaspoon" ? (food?.unitGrams ?? 4) * 3 : 13
            return count * (unit == "tablespoon" ? spoon : spoon / 3)
        case "pinch": return count * 0.4
        default:
            if let weight = unit.flatMap({ Self.weights[$0] }) { return count * weight }
            if unit == "pack" || ["tin", "pouch"].contains(unit) && food?.unit != unit { return food?.pack.map { $0.grams * count } }
            // Half a lemon is not half a spoon of juice.
            if unit == nil, Self.spoons.contains(food?.unit) { return nil }
            return food?.unitGrams.map { $0 * count }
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
    /// Those, and what a language calls a pack or a handful. "2 eggs" and "2 tortillas" name the food itself.
    private static func units(_ words: Cookbook.Words) -> [String: String] {
        let recipe = words.recipe, shop = ["pack": recipe.pack, "handful": recipe.handful, "cup": recipe.cup].mapValues { $0.components(separatedBy: " ") }
        return [words.units.filter { !["egg", "tortilla"].contains($0.key) }, units, shop].reduce(into: [:]) { all, units in
            for (unit, names) in units.sorted(by: { $0.key < $1.key }) { for name in names { all[Said.fold(name)] = unit } }
        }
    }

    private static func isAmount(_ sign: Unicode.Scalar) -> Bool { ("0"..."9").contains(sign) || ("０"..."９").contains(sign) || "½¼¾⅓⅔".unicodeScalars.contains(sign) }
    private static func hasAmount(_ text: String) -> Bool { text.unicodeScalars.contains(where: isAmount) }
    private static func startsWithAmount(_ text: String) -> Bool { text.unicodeScalars.first.map { $0 == "~" || isAmount($0) } == true }

    /// "1 ½", "1/2", "2-3" and "1,5" as numbers, the unit behind them, and the line without both.
    func amount(in line: String) -> Amount {
        // 七 is a digit for Swift, and ２ is none for Double.
        var text = line.folding(options: .widthInsensitive, locale: nil), isRough = false
        for (sign, value) in ["½": ".5", "¼": ".25", "¾": ".75", "⅓": ".33", "⅔": ".67"] where text.contains(sign) {
            text = text.replacing(try! Regex("(\\d)[\\sと]*\(sign)")) { "\($0.output[1].substring ?? "")\(value)" }.replacing(sign, with: "0\(value)")
        }
        // "1 1/2" is one and a half, and so is 1と1/2.
        if text.contains("/") { text = text.replacing(/([0-9]+)(?:\s+|と)([0-9]+)\s*\/\s*([1-9][0-9]*)/) { found -> String in
            "\((Double(found.1) ?? 0) + (Double(found.2) ?? 0) / (Double(found.3) ?? 1))"
        } }
        // "3 Knoblauchzehen" are 3 cloves of garlic.
        if text.contains("zehe") { text = text.replacing(/(\p{L}{4,})(zehen?)\b/) { found -> String in "\(found.2) \(found.1)" } }
        func number(_ part: Substring?) -> Double? { part.flatMap { Double($0.replacing(",", with: ".")) } }
        // Japanese writes the spoon before its number.
        if text.contains("さじ"), let spoon = text.firstMatch(of: /(大さじ|小さじ)\s*(\d+(?:[.,]\d+)?)(?:\s*\/\s*(\d+))?/.asciiOnlyDigits()), let count = number(spoon.2) {
            text.removeSubrange(spoon.range)
            return Amount(count: count / max(1, number(spoon.3) ?? 1), unit: unitOf[Said.fold(String(spoon.1))], rest: text)
        }
        lazy var words = said.words(line)
        lazy var isTin = words.contains { said.tin.contains($0) || unitOf[$0] == "tin" }
        func isGrams(_ word: Substring) -> Bool { ["g", "ml"].contains(unitOf[Said.fold(String(word))]) }
        // "1,000 g" and "1 000 g" are a thousand, "1,5 kg" is not. With a space it may also be "2 200 g fillets", or "2 400 g tins".
        if text.count(where: \.isWholeNumber) > 3 { text = text.replacing(/(^|[^\d.,])([1-9]\d{0,2})([.,'’\s])(\d{3})(?=\s*([\p{L}\p{M}]+))/.asciiOnlyDigits()) { found -> String in
            let isSpace = found.3 == " ", isThousand = found.4 == "000"
            guard isGrams(found.5), !isSpace || isThousand || !isTin else { return String(found.0) }
            if !isSpace || isThousand { return "\(found.1)\(found.2)\(found.4)" }
            isRough = true
            return "\(found.1)\((Double(found.2) ?? 0) * (Double(found.4) ?? 0))"
        } }
        if text.contains(where: { "x×".contains($0) }) { text = text.replacing(/(\d+)\s*[x×]\s*(\d+(?:[.,]\d+)?)(?=\s*([\p{L}\p{M}]+))/.asciiOnlyDigits()) { found -> String in
            isGrams(found.3) && !isTin ? "\((Double(found.1) ?? 0) * (number(found.2) ?? 0))" : String(found.0)
        } }
        let found = text.firstMatch(of: /(\d+(?:[.,]\d+)?)(?:\s*\/\s*(\d+))?(?:\s*(?:[-–]|(?:to|or|bis|oder|sau|a|o|ou|ถึง|หรือ)(?=[\s\d]))\s*(\d+(?:[.,]\d+)?))?\s*(\p{L}[\p{L}\p{M}]*)?\.?/.asciiOnlyDigits())
        var count = number(found?.1), unit = found?.4.flatMap { unitOf[Said.fold(String($0))] }
        if let below = number(found?.2), below > 0 { count = count.map { $0 / below } }
        if let least = count, let most = number(found?.3), most > least { count = (least + most) / 2 }
        if count == 0 { count = nil }
        let behind = found.map { String(text[$0.range.lowerBound...]) } ?? text
        if let found { text.replaceSubrange(found.range, with: unit == nil ? " \(found.4 ?? "") " : " ") }
        if unit == nil {
            // "Handful of peanuts", "1 large bag of carrots": the unit stands before the food, not right behind the number.
            let first = said.words(behind), end = first.firstIndex { !said.isNothing($0) } ?? 0
            unit = first[..<end].lazy.compactMap { unitOf[$0] }.first { ["pack", "handful", "cup"].contains($0) }
            if unit != nil { count = count ?? 1 }
        }
        if unit == "pack", let packs = count, let inside = line.firstMatch(of: /[(（]\D*(\d+(?:[.,]\d+)?)\s*([\p{L}\p{M}]+)/.asciiOnlyDigits()), isGrams(inside.2), let grams = number(inside.1) {
            (count, unit, isRough) = (packs * grams, "g", true)
        }
        // Ten cherry tomatoes are no ten tomatoes. Nobody knows what they weigh.
        if unit == nil || unit == "piece" || unit == "ball", words.contains(where: said.tiny.contains) { unit = "cup" }
        return Amount(count: count, unit: unit, isRough: isRough, rest: text)
    }

    private static func percent(_ text: String) -> String? {
        text.firstMatch(of: /(\d+(?:[.,]\d+)?)\s*%/).map { String($0.1).replacing(",", with: ".") }
    }

    /// How people write a recipe in one language.
    private struct Said: Sendable {
        let units, small, plain, fresh, water, with, or, ends, heads, and, stops, drained, tiny: Set<String>
        let tin: [String]
        /// Thai and Japanese write no spaces between their words: a space there parts two foods, and a line has more words.
        let isSpaceless, isCompound, isHeadLast: Bool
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
            (isCompound, isHeadLast) = (recipe.compounds == true, recipe.headLast == true)
            endings = Self.list(recipe.endings).map { $0.split(separator: " ").map { $0 == "-" ? "" : String($0) } }
            (small, fresh, water, with, and, stops, heads) = (all(recipe.small), all(recipe.fresh), all(recipe.water), all(recipe.with), all(recipe.and), all(recipe.stops), all(recipe.heads))
            (or, drained, tiny) = (all(recipe.or), all(recipe.drained), Set(recipe.tiny.split(separator: " ").map { Self.fold(String($0)) }))
            units = all(MealPlanFoodFinder.units(words).keys.joined(separator: " "))
            ends = all(recipe.ends).union(or).union(heads)
            plain = all(recipe.plain).union(small).union(and).union(units).union(drained)
            tin = Self.words(words.units["tin"]?.first ?? "", spelled)
        }

        static func list(_ text: String) -> [String] { text.components(separatedBy: ", ") }

        /// Says nothing about which food it is.
        func isNothing(_ word: String) -> Bool { plain.contains(word) }

        func isNoFood(_ word: String) -> Bool { plain.contains(word) || water.contains(word) || fresh.contains(word) }

        /// Between two foods, or between a food and what is said about it.
        func isLink(_ word: String) -> Bool { and.contains(word) || ends.contains(word) || with.contains(word) }

        func words(_ text: some StringProtocol) -> [String] { Self.words(text, spelled) }

        func spelt(_ word: String) -> String { let plain = Self.fold(word); return spelled[plain] ?? plain }

        /// "450g" is an amount.
        static func isWord(_ word: String) -> Bool { word.contains(where: \.isLetter) && !word.prefix { !$0.isLetter }.contains(where: \.isWholeNumber) }

        /// Words with a letter in them, also where a language writes none apart.
        private static func words(_ text: some StringProtocol, _ spelled: [String: String]) -> [String] {
            let whole = String(text).replacing(/['’]/, with: " ")
            var all: [String] = []
            whole.enumerateSubstrings(in: whole.startIndex..., options: .byWords) { word, _, _, _ in
                guard let word, isWord(word) else { return }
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
