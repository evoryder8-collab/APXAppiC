import Foundation

/// The supplement catalogue, and a search that forgives how it is typed.
///
/// People do not spell these. "ashwaganda", "citruline", "kreatine" and "alpha
/// gpc" all have to find the right row, because a picker that only matches
/// exact prefixes is slower than typing the name in by hand -- which is what
/// it is replacing.
///
/// Matching runs in tiers so the ordering stays predictable: an exact name or
/// alias first, then a prefix, then a contained substring, then an approximate
/// match by edit distance. Within a tier, shorter names win, so "Creatine
/// Monohydrate" beats a longer entry that merely contains the word.
enum SupplementCatalogue {
    struct Entry: Decodable, Identifiable, Hashable {
        let id: String
        let name: String
        let aliases: [String]
        let category: String
        let doses: [Double]
        let unit: String
        let evidence: String
        let summary: String
        let timing: String
        /* Hidden from accounts under eighteen. Not a claim that these are
           poisons: pharmacologically active botanicals are almost never
           trialled in adolescents, so there is no safety basis to put one in
           front of a sixteen year old, and several carry real interaction,
           bleeding, hormonal or liver risk that makes that absence matter.
           Nutrients a diet already contains are never restricted. */
        let adultOnly: Bool?
        let restriction: String?
        let youthNote: String?
        /// A documented, sex-specific reason for caution. Deliberately rare:
        /// most supplements have none, and warning women about creatine or
        /// iron would be both wrong and patronising.
        let femaleWarning: String?

        /// At most two ready-made sizes, because the third pill is the one
        /// that matters: whatever is actually printed on the tub the user
        /// bought. Brands vary enough that a fixed list is always wrong for
        /// somebody, and asking for the brand name would be worse.
        var presetDoses: [Double] { Array(doses.prefix(2)) }

        /// How well supported this is, said plainly. A catalogue that presents
        /// tribulus and creatine identically is not being straight with anyone.
        var evidenceLabel: String {
            switch evidence {
            case "strong": return "Strong evidence"
            case "moderate": return "Moderate evidence"
            case "limited": return "Limited evidence"
            default: return "Not supported by evidence"
            }
        }

        func formattedDose(_ value: Double) -> String {
            let number = value.formatted(
                .number.grouping(.never).precision(.fractionLength(0...3)).locale(Locale(identifier: "en_US_POSIX"))
            )
            return "\(number) \(unit)"
        }
    }

    private struct Payload: Decodable {
        let categories: [String]
        let supplements: [Entry]
    }

    private static let payload: Payload = {
        guard let url = Bundle.main.url(forResource: "supplement-catalogue", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(Payload.self, from: data)
        else { return Payload(categories: [], supplements: []) }
        return decoded
    }()

    static var all: [Entry] { payload.supplements }

    /// The catalogue as it should appear to someone of this age.
    ///
    /// The app already holds sixteen as its floor, so the population this
    /// affects is sixteen and seventeen year olds who can otherwise use
    /// everything. They keep creatine, protein, vitamins, minerals, fibre and
    /// caffeine -- with caffeine carrying the paediatric guidance rather than
    /// being hidden -- and lose the botanicals nobody has tested on them.
    static func visible(forAge age: Int) -> [Entry] {
        guard age > 0, age < 18 else { return all }
        return all.filter { $0.adultOnly != true }
    }
    static var categories: [String] { payload.categories }

    /// "5000 IU" as the stack keeps it, with its figure and its unit as the person writes them.
    @MainActor
    static func localizedDose(_ dose: String, language: LanguageState) -> String {
        let parts = dose.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, Double(parts[0]) != nil else { return language.text(dose) }
        let amount = parts[0].replacing(".", with: language.language.locale.decimalSeparator ?? ".")
        return "\(amount) \(language.text(parts[1]))"
    }

    private static func normalise(_ value: String) -> String {
        value.lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Levenshtein distance, capped: past the limit the exact figure does not
    /// matter, only that it is too far to be what was meant.
    private static func editDistance(_ lhs: [Character], _ rhs: [Character], limit: Int) -> Int {
        if abs(lhs.count - rhs.count) > limit { return limit + 1 }
        var previous = Array(0...rhs.count)
        var current = [Int](repeating: 0, count: rhs.count + 1)
        for i in 1...max(1, lhs.count) {
            guard i <= lhs.count else { break }
            current[0] = i
            var rowBest = current[0]
            for j in 1...max(1, rhs.count) {
                guard j <= rhs.count else { break }
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowBest = min(rowBest, current[j])
            }
            if rowBest > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[rhs.count]
    }

    /// A typo budget that scales with the word: one slip in a short name, more
    /// in a long one, because "ashwaganda" is two edits from "ashwagandha".
    private static func tolerance(for query: String) -> Int {
        switch query.count {
        case 0...4: return 1
        case 5...8: return 2
        default: return 3
        }
    }

    /// Whether a supplement the person named is creatine. One check for the
    /// evening reminder and the report, so neither misses "Creatine powder"
    /// or "Kreatin".
    static func isCreatine(_ name: String) -> Bool {
        let folded = name.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        // Every shipped language spells it with one of these. The catalogue adds its aliases and near misses.
        return ["creatin", "kreatin", "クレアチン", "ครีเอทีน"].contains { folded.contains($0) || name.contains($0) }
            || search(name, limit: 1).first?.id == "creatine_monohydrate"
    }

    /// The creatine the evening reminder and the report both judge: the person's daily creatine. One taken on
    /// training days only is not expected every day, so neither judges it. `inStack` is false once every such
    /// entry has been removed; its check-offs stay, and the days after the last one are no longer expected.
    static func dailyCreatine(ownerID: UUID, in supplements: [Supplement]) -> (ids: Set<UUID>, inStack: Bool) {
        let daily = supplements.filter { $0.userID == ownerID && !$0.trainingDaysOnly && isCreatine($0.name) }
        return (Set(daily.map(\.id)), daily.contains { !$0.archived })
    }

    static func search(_ raw: String, age: Int = 0, limit: Int = 40) -> [Entry] {
        let all = visible(forAge: age)
        let query = normalise(raw)
        guard !query.isEmpty else {
            let coreIDs = ["whey_protein", "creatine_monohydrate"]
            let core = coreIDs.compactMap { id in all.first { $0.id == id } }
            let coreSet = Set(core.map(\.id))
            let alphabetical = all
                .filter { !coreSet.contains($0.id) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return Array((core + alphabetical).prefix(limit))
        }
        let queryChars = Array(query)
        let budget = tolerance(for: query)

        var scored: [(entry: Entry, tier: Int, length: Int)] = []
        for entry in all {
            let candidates = [entry.name] + entry.aliases
            var best: Int?
            for candidate in candidates {
                let target = normalise(candidate)
                guard !target.isEmpty else { continue }
                let tier: Int
                if target == query {
                    tier = 0
                } else if target.hasPrefix(query) {
                    tier = 1
                } else if target.contains(query) {
                    tier = 2
                } else if editDistance(queryChars, Array(target), limit: budget) <= budget {
                    tier = 3
                } else if target.split(separator: " ").contains(where: { $0.hasPrefix(query) }) {
                    tier = 2
                } else {
                    continue
                }
                best = min(best ?? tier, tier)
            }
            if let best { scored.append((entry, best, entry.name.count)) }
        }

        return scored
            .sorted {
                $0.tier != $1.tier ? $0.tier < $1.tier
                    : $0.length != $1.length ? $0.length < $1.length
                    : $0.entry.name < $1.entry.name
            }
            .prefix(limit)
            .map(\.entry)
    }
}
