import Foundation

/// What the app does by itself and why, one page for each thing. Source: shared/guide and shared/cookbook/advantage.
struct Guide: Sendable {
    struct Topic: Identifiable, Sendable {
        let id: String
        let chapter: String
        let symbol: String
        let reasons: [String]
        let title: String
        let text: String
        fileprivate let page: Page

        /// The first sentence. Thai marks no end of a sentence, so there it is the whole text.
        var opening: String { text.firstRange(of: /[.!?](?=\s)|[。！？]/).map { String(text[..<$0.upperBound]) } ?? text }

        /// The everyday case, with the person's own numbers in it. Nil when it needs a number that is not known.
        func example(_ target: [String: String]) -> String? { Guide.fill(page.example, target) }
    }

    struct Chapter: Identifiable, Sendable {
        let id: String
        let title: String
        let topics: [Topic]
    }

    /// One of the "unfair advantage" tips.
    struct Advantage: Decodable, Identifiable, Sendable {
        var id = ""
        let name, hook, text, todo, careful: String
        let get, more: String?

        private enum CodingKeys: String, CodingKey { case name, hook, text, todo = "do", careful, get, more }
    }

    /// The page that opens the fifteen tips.
    static let advantageTopic = "unfair_advantage"

    let chapters: [Chapter]
    let advantages: [Advantage]

    var topics: [Topic] { chapters.flatMap(\.topics) }

    func topic(_ id: String) -> Topic? { topics.first { $0.id == id } }

    func topic(for reason: MealPlan.Reason.Kind) -> Topic? { topics.first { $0.reasons.contains(reason.rawValue) } }

    /// The one line on the spot. `names` are the cookbook's in the same language, `amount` is a kitchen measure ("Half a
    /// tin") that takes the place of the grams. A line that misses a value gives way to the title of its page.
    func moment(for reason: MealPlan.Reason, names: Cookbook.Words?, amount: String? = nil) -> String? {
        guard let topic = topic(for: reason.kind) else { return nil }
        let key = [reason.kind.rawValue, reason.part].compactMap(\.self).joined(separator: ".")
        guard let line = topic.page.moments?[key] else { return topic.title }
        let locale = language.locale
        var values: [String: String] = [:]
        values["food"] = reason.food.flatMap { names?.foods[$0] }.map { inSentence($0, first: line.hasPrefix("{food}")) }
        values["amount"] = amount ?? reason.grams.map { locale.format("%d g", [Int($0.rounded())]).unbroken }
        values["day"] = reason.day.flatMap(APEXDateMath.date(from:)).map {
            $0.formatted(Date.FormatStyle(locale: locale, calendar: APEXDateMath.calendar, timeZone: .gmt).weekday(.wide))
        }
        values["kitchen"] = reason.kitchen.flatMap { names?.kitchens[$0] }
        values["hours"] = reason.minutes.map { ((Double($0) / 30).rounded() / 2).formatted(.number.locale(locale)) }
        return Guide.fill(line, values) ?? topic.title
    }

    /// Every word of the query stands in the title or the text. What has it in the title comes first.
    func search(_ query: String) -> (topics: [Topic], advantages: [Advantage]) {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return ([], []) }
        func has(_ text: String) -> Bool { words.allSatisfy { text.localizedStandardContains($0) } }
        let found = topics.filter { has($0.title + " " + $0.text) }
        return (found.filter { has($0.title) } + found.filter { !has($0.title) },
                advantages.filter { has([$0.name, $0.hook, $0.text, $0.todo].joined(separator: " ")) })
    }

    // MARK: - What is new

    /// Pages that came with an update since the person last opened the guide. Before the first visit nothing is new.
    func new(for ownerID: UUID, defaults: UserDefaults = .standard) -> Set<String> {
        guard let known = defaults.stringArray(forKey: Guide.key(ownerID)) else { return [] }
        return Set(topics.map(\.id)).subtracting(known)
    }

    func visited(by ownerID: UUID, defaults: UserDefaults = .standard) {
        defaults.set(topics.map(\.id), forKey: Guide.key(ownerID))
    }

    private static func key(_ ownerID: UUID) -> String { "apex.guide.v1.\(ownerID.uuidString.lowercased())" }

    // MARK: - The words

    /// The person's day and dinner, for the examples. Empty until the day's targets can be trusted.
    static func target(on day: String, data: DashboardData, language: AppLanguage) -> [String: String] {
        guard let targets = data.nutritionTargets(on: day), targets.isPublishable,
              let dinner = MealBlocks.macroGuide(for: "dinner", day: day, data: data) else { return [:] }
        return ["kcal": targets.targetCalories, "protein": targets.proteinG,
                "mealKcal": Int(dinner.kcal.rounded()), "mealProtein": Int(dinner.protein.rounded())]
            .mapValues { language.locale.format("%d", [$0]) }
    }

    /// Nil when a value is missing, so a brace never reaches the screen.
    private static func fill(_ text: String, _ values: [String: String]) -> String? {
        let full = values.reduce(text) { $0.replacing("{\($1.key)}", with: $1.value) }
        return full.contains("{") ? nil : full
    }

    /// The cookbook writes a food as on a label, "Chickpeas, cooked". A sentence wants "chickpeas"; only German keeps the
    /// capital there.
    private func inSentence(_ label: String, first: Bool) -> String {
        let food = label.prefix { !",(、（".contains($0) }.trimmingCharacters(in: .whitespaces)
        if first || language == .german || language == .swissGerman { return food }
        if language == .english, let first = food.split(separator: " ").first, Guide.properNames.contains(String(first)) { return food }
        return food.prefix(1).lowercased(with: language.locale) + food.dropFirst()
    }

    private static let properNames: Set<String> = [
        "Arctic", "Asian", "Baltic", "Brazil", "Brussels", "Chinese", "Danish", "Finnish", "Greek", "Guinea", "Indian", "Indonesian",
        "Italian", "Japanese", "Korean", "Monterey", "New", "North", "Oaxaca", "Savoy", "Spanish", "Swedish", "Swiss", "Thai",
        "Vietnamese", "Weetabix", "Worcestershire", "Yorkshire",
    ]

    // MARK: - Reading the files

    private let language: AppLanguage

    fileprivate struct Page: Decodable, Sendable {
        let title, text, example: String
        let moments: [String: String]?
    }

    private struct Words: Decodable {
        let chapters: [String: String]
        let topics: [String: Page]
    }

    private struct Entry: Decodable {
        let id, chapter, symbol: String
        let reasons: [String]?
        /// "iphone" for a page the website leaves out.
        let only: String?
    }

    @MainActor private static var read: [AppLanguage: Guide] = [:]

    @MainActor static func of(_ language: AppLanguage) -> Guide {
        if let guide = read[language] { return guide }
        let guide = Guide(language)
        read[language] = guide
        return guide
    }

    /// A language whose file is missing, or lacks a page, shows that page in English.
    init(_ language: AppLanguage) {
        self.language = language
        let entries: [Entry] = Guide.file("guide", "topics") ?? []
        let english: Words? = Guide.file("guide", "en"), own: Words? = Guide.file("guide", language.rawValue)
        let topics: [Topic] = entries.filter { ($0.only ?? "iphone") == "iphone" }.compactMap { entry in
            guard let page = own?.topics[entry.id] ?? english?.topics[entry.id] else { return nil }
            return Topic(id: entry.id, chapter: entry.chapter, symbol: entry.symbol, reasons: entry.reasons ?? [],
                         title: page.title, text: page.text, page: page)
        }
        var order: [String] = []
        for topic in topics where !order.contains(topic.chapter) { order.append(topic.chapter) }
        chapters = order.map { id in
            Chapter(id: id, title: own?.chapters[id] ?? english?.chapters[id] ?? "", topics: topics.filter { $0.chapter == id })
        }

        let tips: [String: Advantage] = Guide.file("cookbook/advantage", "en") ?? [:]
        let ownTips: [String: Advantage] = Guide.file("cookbook/advantage", language.rawValue) ?? [:]
        // A dictionary has no order, the file has one.
        let source = Guide.data("cookbook/advantage", "en").map { String(decoding: $0, as: UTF8.self) } ?? ""
        advantages = tips.keys
            .sorted { (source.range(of: "\"\($0)\"")?.lowerBound ?? source.endIndex) < (source.range(of: "\"\($1)\"")?.lowerBound ?? source.endIndex) }
            .compactMap { id in
                var tip = ownTips[id] ?? tips[id]
                tip?.id = id
                return tip
            }
    }

    private static func data(_ folder: String, _ name: String) -> Data? {
        Bundle.main.url(forResource: name, withExtension: "json", subdirectory: folder).flatMap { try? Data(contentsOf: $0) }
    }

    private static func file<Value: Decodable>(_ folder: String, _ name: String) -> Value? {
        data(folder, name).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }
}
