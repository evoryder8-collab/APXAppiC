import XCTest
@testable import APEX

/// shared/cookbook/cook-cases.json holds Cook along on the website and on the iPhone to the same page: the order, every call, every
/// photo. The website writes it (tools/cookbook/cook-cases.mjs) and checks it in tests/cook-along.test.ts.
final class CookPageTests: XCTestCase {
    private struct File: Decodable {
        struct Case: Decodable {
            let given: Given
            let out: JSONValue

            enum CodingKeys: String, CodingKey { case given = "in", out }
        }

        struct Given: Decodable {
            let name: String
            let dish: String
            var appliances: [String]?
            var plates: Int?
            var instead: [String: String]?
            var scanned: String?
            var off: [String]?
            var learned: CookPage.Learned?
        }

        struct Prints: Decodable { let name: String, appliances: [String], prints: String }

        /// Seconds and a card, or an answer: seconds, card, call, whether it was done.
        struct Tap: Decodable {
            let at: Int, card: Int, call: Int?, isDone: Bool?

            init(from decoder: Decoder) throws {
                var all = try decoder.unkeyedContainer()
                (at, card) = try (all.decode(Int.self), all.decode(Int.self))
                (call, isDone) = all.isAtEnd ? (nil, nil) : try (all.decode(Int.self), all.decode(Bool.self))
            }
        }

        struct Evening: Decodable { let dish: String, taps: [Tap], said: [String], calls: [String] }

        let cases: [Case]
        let evenings: [Evening]
        let prints: [Prints]
    }

    private func open() throws -> (file: File, book: Cookbook, cooking: Cooking, photos: CookPhotos) {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "cook-cases", withExtension: "json", subdirectory: "cookbook"))
        return try (JSONDecoder().decode(File.self, from: Data(contentsOf: url)), XCTUnwrap(Cookbook.shared), XCTUnwrap(Cooking.shared), XCTUnwrap(CookPhotos.shared))
    }

    func testThePagesAreThoseOfTheWebsite() throws {
        let (file, book, cooking, photos) = try open()
        XCTAssertGreaterThan(file.cases.count, 15)
        for each in file.cases {
            let given = each.given
            let dish = PlanTools.inKitchen(try XCTUnwrap(book.dishes.first { $0.id == given.dish }, given.name), given.appliances ?? Cookbook.appliances, book)
            var pot = Self.pot(dish)
            pot.foods = dish.foods.filter { given.off?.contains($0.food) != true }.map { .init(given.instead?[$0.food] ?? $0.food, $0.grams * Double(given.plates ?? 1)) }
            pot.instead = given.instead
            let known = (given.scanned.map { book.adding(Self.scanned($0)) } ?? book).standingIn(for: pot)
            let page = CookPage(dish, pot, known, cooking, learned: given.learned ?? [:])
            let web = each.out.objectValue ?? [:], phone = Self.json(page, photos.of(page, dish, known)).objectValue ?? [:]
            for part in Set(web.keys).union(phone.keys).sorted() { XCTAssertEqual(phone[part], web[part], "\(given.name), \(part)") }
        }
    }

    func testEveryDishInEveryKitchenIsThatOfTheWebsite() throws {
        let (file, book, cooking, photos) = try open()
        XCTAssertEqual(file.prints.count, 5)
        for kitchen in file.prints {
            let web = Array(kitchen.prints.utf8)
            XCTAssertEqual(web.count, 4 * book.dishes.count)
            let different = book.dishes.enumerated().filter { at, each in
                let dish = PlanTools.inKitchen(each, kitchen.appliances, book), page = CookPage(dish, Self.pot(dish), book, cooking)
                return Self.print(page, photos.of(page, dish, book)) != String(decoding: web[(at * 4)..<(at * 4 + 4)], as: UTF8.self)
            }
            XCTAssertEqual(different.map(\.element.id), [], kitchen.name)
        }
    }

    func testTheEveningsAtTheStoveGoAsOnTheWebsite() throws {
        let (file, book, cooking, photos) = try open()
        XCTAssertGreaterThan(file.evenings.count, 10)
        for evening in file.evenings {
            let dish = try XCTUnwrap(book.dishes.first { $0.id == evening.dish }), page = CookPage(dish, Self.pot(dish), book, cooking)
            let shown = photos.of(page, dish, book), words = try XCTUnwrap(Cookbook.words(.english))
            var run = CookRun(), calls: [String] = []
            for (tap, said) in zip(evening.taps, evening.said) {
                if let call = tap.call {
                    let open = try XCTUnwrap(run.openCalls(page).first { $0.card == tap.card && $0.call == call })
                    let words = CookSign.Call(open, page, shown, Self.pot(dish), book, words)
                    calls.append([words.food, words.title, words.look, words.late, words.yes, words.no, words.photo].compactMap(\.self).joined(separator: "|"))
                    run.answer(page, card: tap.card, call: call, isDone: tap.isDone == true, tap.at * 1000)
                } else {
                    run.start(tap.card, tap.at * 1000)
                }
                let now = run.callNow(page, tap.at * 1000).map { "\($0.card).\($0.call)" } ?? ""
                XCTAssertEqual(([now] + run.openCalls(page).map { "\($0.card).\($0.call)@\($0.from / 1000)-\($0.at / 1000)" }).joined(separator: " "), said, "\(evening.dish) at \(tap.at)")
            }
            XCTAssertTrue(run.openCalls(page).isEmpty)
            XCTAssertEqual(calls, evening.calls, evening.dish)
            XCTAssertEqual(try JSONDecoder().decode(CookRun.self, from: JSONEncoder().encode(run)), run)
        }
    }

    func testEveryPhotoIsInTheApp() throws {
        let (_, book, cooking, photos) = try open()
        let shown = book.dishes.reduce(into: Set<String>()) { all, dish in
            let page = CookPage(dish, Self.pot(dish), book, cooking)
            for card in photos.of(page, dish, book) { all.formUnion(card.card + [card.done].compactMap(\.self)) }
        }
        XCTAssertGreaterThan(shown.count, 1000)
        XCTAssertEqual(shown.filter { Bundle.main.url(forResource: $0, withExtension: "avif") == nil }, [])
    }

    /// Which words a page needs is checked in tests/cook-words.test.ts. Here only that the app reads its own, not the English ones.
    func testTheAppReadsTheWordsInItsLanguages() throws {
        let titles = try AppLanguage.allCases.map { try XCTUnwrap(Cookbook.words($0)?.cook["scroll"], $0.rawValue) }
        XCTAssertEqual(Set(titles).count, AppLanguage.allCases.count - 1, "only the Swiss read as the Germans do")
    }

    func testAStoveThatIsSlowGetsMoreTimeFromTheStart() throws {
        let (_, book, cooking, _) = try open()
        let dish = try XCTUnwrap(book.dishes.first { $0.id == "TX145" })
        func look(_ learned: CookPage.Learned) throws -> CookPage.Start {
            try XCTUnwrap(CookPage(dish, Self.pot(dish), book, cooking, learned: learned).cards.compactMap(\.start).first { $0.look == "no_pink" })
        }
        let first = try look([:])
        XCTAssertEqual(first.calls.last?.what, .check)
        XCTAssertEqual(try look(CookPage.learnMore([:], first)).minutes, first.minutes + 2)
        XCTAssertEqual(try look(CookPage.learnMore(CookPage.learnMore([:], first), first)).minutes, first.minutes + 4)
    }

    /// A food from a search or a scan, of which nobody knows more than its label.
    static func scanned(_ id: String) -> Food {
        Food(id: id, ownerUserID: nil, name: "Village meat, frozen", namesI18n: [:], source: "open_food_facts", nutritionBasis: "per_100g",
             preparationState: "as_sold", kcal100: 200, protein100: 20, carbs100: 0, fat100: 13, salt100: 1, confidence: "complete")
    }

    static func pot(_ dish: Cookbook.Dish) -> MealPlan.Dish { .init(dish: dish.id, foods: dish.foods, way: .original) }

    // MARK: - The page as the website writes it

    private static func object(_ fields: [String: JSONValue?]) -> JSONValue { .object(fields.compactMapValues(\.self)) }
    private static func number(_ value: Int?) -> JSONValue? { value.map { .number(Double($0)) } }
    private static func text(_ value: String?) -> JSONValue? { value.map { .string($0) } }

    private static func json(_ page: CookPage, _ shown: [CookPhotos.OfCard]) -> JSONValue {
        let cards = page.cards.map { card in
            object(["parts": .array(card.parts.map(json)), "start": card.start.map(json), "waits": number(card.waits),
                    "ahead": card.ahead ? .bool(true) : nil, "wash": card.wash ? .bool(true) : nil])
        }
        let photos = shown.map { object(["card": .array($0.card.map { .string($0) }), "done": text($0.done)]) }
        return object(["cards": .array(cards), "minutes": number(page.minutes), "uncooked": .array(page.uncooked.map { .string($0) }),
                       "unsure": .bool(page.unsure), "photos": .array(photos)])
    }

    private static func json(_ part: CookPage.Part) -> JSONValue {
        let foods = part.foods.map { JSONValue.array([.string($0.food)] + ($0.grams.map { [.number($0)] } ?? [])) }
        return object(["action": .string(part.action), "foods": .array(foods), "water": number(part.water), "minutes": number(part.minutes),
                       "degrees": number(part.degrees)])
    }

    private static func json(_ start: CookPage.Start) -> JSONValue {
        let calls = start.calls.map { object(["after": number($0.after), "do": .string($0.what.rawValue), "card": number($0.card)]) }
        return object(["place": .string(start.place), "minutes": number(start.minutes), "heat": number(start.heat), "look": text(start.look),
                       "stay": start.stay ? .bool(true) : nil, "bubbles": start.bubbles ? .bool(true) : nil, "drains": start.drains ? .bool(true) : nil,
                       "over": start.over ? .bool(true) : nil,
                       "more": number(start.more), "key": .string(start.key), "calls": .array(calls)])
    }

    /// `textOf` and `print` in tools/cookbook/cook-cases.mjs.
    private static func print(_ page: CookPage, _ shown: [CookPhotos.OfCard]) -> String {
        func text(_ value: Int?) -> String { value.map(String.init) ?? "" }
        var lines = zip(page.cards, shown).map { card, photo -> String in
            var line = card.parts.map { part -> String in
                let foods = part.foods.map { "\($0.food):\(text($0.grams.map { Int(PlanNumbers.round($0 * 10)) }))" }
                return ([part.action] + foods + [text(part.water), text(part.minutes), text(part.degrees)]).joined(separator: " ")
            }
            line.append(card.start.map { start -> String in
                let how = [start.place, text(start.minutes), text(start.heat), start.look ?? "", start.stay ? "stay" : "",
                           start.bubbles ? "bubbles" : "", start.drains ? "drains" : "", start.over ? "over" : "", text(start.more), start.key]
                return (how + start.calls.map { "\($0.after)\($0.what.rawValue)\(text($0.card))" }).joined(separator: " ")
            } ?? "")
            line += [text(card.waits), card.ahead ? "ahead" : "", card.wash ? "wash" : "", photo.card.joined(separator: " "), photo.done ?? ""]
            return line.joined(separator: "|")
        }
        lines += [text(page.minutes), page.uncooked.joined(separator: " "), page.unsure ? "unsure" : ""]
        let hash = lines.joined(separator: "\n").utf8.reduce(UInt32(0x811c_9dc5)) { ($0 ^ UInt32($1)) &* 0x0100_0193 }
        return String(format: "%04x", hash & 0xffff)
    }
}
