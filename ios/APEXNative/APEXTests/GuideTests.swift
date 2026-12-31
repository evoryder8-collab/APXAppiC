import SwiftUI
import XCTest
@testable import APEX

/// The pages that explain what the app does by itself, and the one line on the spot.
final class GuideTests: XCTestCase {
    private let owner = UUID()
    private var defaults = UserDefaults.standard

    override func setUp() {
        let name = "GuideTests-\(UUID())"
        defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
    }

    private let names = Cookbook.Words(
        foods: ["chickpeas": "Chickpeas, cooked", "greek": "Greek yoghurt 2 %", "rice": "Rice, dry"], dishes: [:], how: [:],
        kitchens: ["mexican": "Mexican"], regions: [:], tips: [:], actions: [:], units: [:],
        recipe: .init(small: "", plain: "", fresh: "", water: "", with: "", or: "", ends: "", heads: "", and: "", stops: "", drained: "", tiny: "", pack: "", handful: "", cup: "", kinds: "", endings: "", same: "", also: [:])
    )

    private func reason(_ kind: MealPlan.Reason.Kind, part: String? = nil) -> MealPlan.Reason {
        .init(kind: kind, food: "chickpeas", grams: 119.6, day: "2026-12-27", part: part, minutes: 312, kitchen: "mexican")
    }

    // MARK: - Pages

    func testEveryLanguageShowsEveryPageAlsoBeforeItsFileIsThere() {
        let english = Guide(.english)
        XCTAssertGreaterThan(english.topics.count, 45)
        XCTAssertEqual(english.chapters.first?.title, "Your meal plan")
        XCTAssertEqual(english.advantages.count, 15)
        XCTAssertEqual(english.advantages.first?.id, "the_seed_shot", "The tips stand in the order of the file.")
        for language in AppLanguage.allCases {
            let guide = Guide(language)
            XCTAssertEqual(guide.topics.map(\.id), english.topics.map(\.id), language.rawValue)
            XCTAssertEqual(guide.advantages.map(\.id), english.advantages.map(\.id), language.rawValue)
            for topic in guide.topics { XCTAssertFalse(topic.title.isEmpty || topic.text.isEmpty, "\(language.rawValue) \(topic.id)") }
            for chapter in guide.chapters { XCTAssertFalse(chapter.title.isEmpty, "\(language.rawValue) \(chapter.id)") }
        }
    }

    func testEverySignOfAPageExists() {
        for topic in Guide(.english).topics { XCTAssertNotNil(UIImage(systemName: topic.symbol), "\(topic.id): \(topic.symbol)") }
    }

    func testTheExampleHasTheNumbersOfThePersonOrIsLeftOut() throws {
        var data = DashboardData.empty
        let fixture = APEXDebugFixture.dashboard(userID: owner)
        (data.profile, data.settings) = (fixture.profile, fixture.settings)
        let today = data.accountDay()
        let day = try XCTUnwrap(data.nutritionTargets(on: today))
        let dinner = try XCTUnwrap(MealBlocks.macroGuide(for: "dinner", day: today, data: data))
        let target = Guide.target(on: today, data: data, language: .english)
        let guide = Guide(.english)

        let example = try XCTUnwrap(guide.topic("every_gram")?.example(target))
        XCTAssertTrue(example.contains("\(day.proteinG) g protein"), example)
        XCTAssertTrue(example.contains("\(Int(dinner.kcal.rounded())) kcal and \(Int(dinner.protein.rounded())) g"), example)
        XCTAssertEqual(target["kcal"], AppLanguage.english.locale.format("%d", [day.targetCalories]))
        for topic in guide.topics { XCTAssertFalse(topic.example(target)?.contains("{") ?? true, topic.id) }

        XCTAssertEqual(Guide.target(on: today, data: .empty, language: .english), [:])
        XCTAssertNil(guide.topic("every_gram")?.example([:]))
        XCTAssertNil(guide.topic("limits")?.example([:]))
        XCTAssertNotNil(guide.topic("swap")?.example([:]), "An example without a number needs no target.")
    }

    // MARK: - The line on the spot

    func testEveryReasonHasAPageAndALineInEveryLanguage() throws {
        for language in AppLanguage.allCases {
            let guide = Guide(language)
            for kind in MealPlan.Reason.Kind.allCases {
                let topic = try XCTUnwrap(guide.topic(for: kind), kind.rawValue)
                for part in kind == .trainingDay ? ["before", "after"] : [nil] {
                    let line = try XCTUnwrap(guide.moment(for: reason(kind, part: part), names: names), kind.rawValue)
                    XCTAssertFalse(line.isEmpty || line.contains("{"), "\(language.rawValue): \(line)")
                    XCTAssertNotEqual(line, topic.title, "\(language.rawValue) \(kind.rawValue) has no line of its own.")
                }
            }
        }
    }

    func testTheLineSaysWhatIsMeantHere() {
        let guide = Guide(.english)
        func line(_ kind: MealPlan.Reason.Kind, _ change: (inout MealPlan.Reason) -> Void = { _ in }) -> String? {
            var reason = reason(kind)
            change(&reason)
            return guide.moment(for: reason, names: names)
        }
        XCTAssertEqual(line(.leftover), "120\u{A0}g of chickpeas is still open. That is why this stands first.")
        XCTAssertEqual(guide.moment(for: reason(.leftover), names: names, amount: "Half a tin"),
                       "Half a tin of chickpeas is still open. That is why this stands first.")
        XCTAssertEqual(line(.cookTwice), "You cooked this on Sunday. Today you only warm it up.")
        XCTAssertEqual(line(.shortNight), "Short night, 5 hours. Here is the simplest dinner.")
        XCTAssertEqual(line(.shortNight) { $0.minutes = 330 }, "Short night, 5.5 hours. Here is the simplest dinner.")
        XCTAssertEqual(line(.secondKitchen), "From the Mexican kitchen. This time your first choice alone was not enough.")
        XCTAssertEqual(line(.swappedAway), "No more chickpeas. You swapped it out twice.")
        XCTAssertEqual(line(.yourHand) { $0.food = "greek" }, "You usually take another amount of Greek yoghurt 2 %. From now on the plan does too.")
        XCTAssertEqual(Guide(.german).topic(for: .leftover)?.id, "leftovers")
    }

    func testACardShowsTheFirstSentenceWhole() {
        let guide = Guide(.english)
        XCTAssertEqual(guide.topic("usual_meal")?.opening, "Eat something twice and the app knows it.")
        for topic in guide.topics { XCTAssertTrue(topic.text.hasPrefix(topic.opening) && topic.opening.count > 8, topic.id) }
    }

    func testAMissingValueNeverLeavesABrace() {
        for language in AppLanguage.allCases {
            let guide = Guide(language)
            for kind in MealPlan.Reason.Kind.allCases {
                let line = guide.moment(for: .init(kind: kind), names: nil)
                XCTAssertFalse(line?.isEmpty ?? true, kind.rawValue)
                XCTAssertFalse(line?.contains("{") ?? true, kind.rawValue)
            }
        }
        XCTAssertEqual(Guide(.english).moment(for: .init(kind: .leftover, food: "unknown", grams: 100), names: names), "Half a tin left")
    }

    // MARK: - Finding and noticing

    func testSearchFindsTitlesTextsAndTips() {
        let guide = Guide(.english)
        XCTAssertEqual(guide.search("siri").topics.first?.id, "siri", "A page with the word in its title comes first.")
        XCTAssertTrue(guide.search("leftover fridge").topics.isEmpty)
        XCTAssertEqual(guide.search("  still TIN ").topics.first?.id, "leftovers", "Every word counts, in any order.")
        XCTAssertEqual(guide.search("flax").advantages.map(\.id), ["the_seed_shot"])
        XCTAssertTrue(guide.search("  ").topics.isEmpty)
    }

    func testOnlyAPageThatCameSinceTheLastVisitIsNew() {
        let guide = Guide(.english)
        XCTAssertEqual(guide.new(for: owner, defaults: defaults), [], "On the first visit everything would be new.")
        guide.visited(by: owner, defaults: defaults)
        XCTAssertEqual(guide.new(for: owner, defaults: defaults), [])
        defaults.set(guide.topics.map(\.id).filter { $0 != "siri" }, forKey: "apex.guide.v1.\(owner.uuidString.lowercased())")
        XCTAssertEqual(guide.new(for: owner, defaults: defaults), ["siri"])
        XCTAssertEqual(guide.new(for: UUID(), defaults: defaults), [], "Each account has its own visits.")
        guide.visited(by: owner, defaults: defaults)
        XCTAssertEqual(guide.new(for: owner, defaults: defaults), [])
    }

    // MARK: - Where it leads

    @MainActor
    func testEveryHintAndEveryCardLeadsToAPageThatExists() {
        let guide = Guide(.english)
        for id in GuideCards.topics + GuideCards.clever + [Guide.advantageTopic] { XCTAssertNotNil(guide.topic(id), id) }
        XCTAssertEqual(Set(GuideCards.clever).count, 5)
        let tips: [Tip] = [.usualMeal, .waterButton, .mealTime, .mealReminder, .favourite]
        for tip in tips { XCTAssertTrue(tip.topic.map { guide.topic($0) != nil } ?? true, tip.rawValue) }
        XCTAssertEqual(tips.compactMap(\.topic).count, 4)
    }

    /// A finger needs 44 points, and at the largest letters a line may grow but never be cut.
    @MainActor
    func testTheReasonLineIsHighEnoughForAFinger() {
        let session = AppSession(developerSandboxRole: .coach)
        defer { session.invalidateDeveloperSandbox() }
        func height(_ reason: MealPlan.Reason, _ width: CGFloat) -> CGFloat {
            let line = PlanReasonLine(reason: reason, names: names).environment(session)
            return UIHostingController(rootView: line).sizeThatFits(in: CGSize(width: width, height: 2_000)).height
        }
        for kind in MealPlan.Reason.Kind.allCases {
            XCTAssertGreaterThanOrEqual(height(reason(kind, part: "before"), 700), 44, kind.rawValue)
        }
        XCTAssertGreaterThan(height(reason(.leftover), 200), height(reason(.leftover), 700) + 15)
    }
}
