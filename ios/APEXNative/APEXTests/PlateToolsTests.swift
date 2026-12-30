import SwiftUI
import XCTest
@testable import APEX

/// What the app says about the tools at home, and that all eight of them stand on one screen.
@MainActor
final class PlateToolsTests: XCTestCase {
    private var book: Cookbook!
    private let language = LanguageState.shared
    private var before = AppLanguage.english

    override func setUp() async throws {
        book = try XCTUnwrap(Cookbook.shared)
        (before, language.language) = (language.language, .english)
    }

    override func tearDown() async throws { language.language = before }

    private func cooked(_ id: String, _ tools: [String]) throws -> Cookbook.Dish {
        PlanTools.inKitchen(try XCTUnwrap(book.dishes.first { $0.id == id }), tools, book)
    }

    // MARK: - Words

    func testADishSaysWhatItNeedsOrWhatDoesTheWork() throws {
        XCTAssertEqual(ToolSay.line(try cooked("IT20", ["hob", "microwave"])), "Needs an oven")
        XCTAssertEqual(ToolSay.line(try cooked("IT20", ["air_fryer"])), "Needs a stove and an oven", "No basket holds a lasagne")
        XCTAssertEqual(ToolSay.line(try cooked("GB132", ["hob", "microwave", "air_fryer"])), "In your air fryer, no oven needed")
        XCTAssertEqual(ToolSay.line(try cooked("US107", ["hob", "oven", "blender", "kettle"])), "On your stove, no microwave needed")
        XCTAssertNil(ToolSay.line(try cooked("IT20", Cookbook.appliances)), "Nothing to say about a dish cooked the way it stands in the book")
    }

    func testTheSentencesInOtherLanguages() {
        var dish = book.dishes[0]
        func says(_ language: AppLanguage, _ missing: [String]?, _ madeWith: [String: String]? = nil) -> [String] {
            self.language.language = language
            (dish.missing, dish.madeWith) = (missing, madeWith)
            return [ToolSay.line(dish) ?? ""] + (missing.map { [ToolSay.lacking($0)] } ?? [])
        }
        XCTAssertEqual(says(.english, ["oven", "blender"]), ["Needs an oven and a blender", "You said you have no oven or blender"])
        XCTAssertEqual(says(.german, ["oven", "blender"]), ["Geht nur mit Backofen und Mixer", "Du hast gesagt, du kochst ohne Backofen oder Mixer"])
        XCTAssertEqual(says(.swissGerman, nil, ["oven": "air_fryer"]), ["In deiner Heissluftfritteuse, ohne Backofen"])
        XCTAssertEqual(says(.spanish, ["oven", "blender"]), ["Necesita horno y batidora", "Dijiste que no tienes horno ni batidora"])
        XCTAssertEqual(says(.english, nil, ["microwave": "hob", "kettle": "hob", "oven": "air_fryer"]), ["On your stove, no microwave or kettle needed\nIn your air fryer, no oven needed"])
    }

    /// Every sentence, for every tool and every way another one stands in, in all nine languages.
    func testNoLanguageLeavesAnyOfItInEnglish() {
        let standIns = Set(book.actions.values.flatMap { action in (action.instead ?? []).compactMap { other in action.needs.map { [$0, other.tool] } } })
        XCTAssertGreaterThan(standIns.count, 5)
        func all(_ language: AppLanguage) -> [String] {
            self.language.language = language
            var dish = book.dishes[0]
            return Cookbook.appliances.flatMap { [ToolSay.needs([$0]), ToolSay.lacking([$0])] } + standIns.sorted { $0.joined() < $1.joined() }.map {
                (dish.missing, dish.madeWith) = (nil, [$0[0]: $0[1]])
                return ToolSay.line(dish) ?? ""
            } + [ToolSay.haveNow(["oven"]), ToolSay.haveNow(["oven", "hob"])]
        }
        let english = all(.english)
        for language in AppLanguage.allCases where language != .english {
            for (here, there) in zip(all(language), english) {
                XCTAssertNotEqual(here, there, language.rawValue)
                XCTAssertFalse(here.isEmpty || here.contains("%"), "\(language.rawValue): \(here)")
            }
        }
    }

    // MARK: - The question

    /// The room between the way back and the button of the setup: 932, 852, 812 and 667 points of phone.
    func testAllEightToolsStandOnTheScreenAtOnce() async {
        for size in [CGSize(width: 430, height: 650), CGSize(width: 393, height: 572), CGSize(width: 375, height: 536), CGSize(width: 375, height: 465)] {
            for each in AppLanguage.allCases {
                language.language = each
                let scrolls = await scrolls(ToolQuestion(has: .constant(["oven"]), hint: "The usual things are ticked. Tap to change."), size)
                XCTAssertFalse(scrolls, "\(each.rawValue) on \(size)")
            }
        }
        language.language = .english
        let scrolls = await scrolls(ToolQuestion(has: .constant(["oven"]), hint: "The usual things are ticked. Tap to change."), CGSize(width: 393, height: 572), .accessibilityExtraExtraExtraLarge)
        XCTAssertTrue(scrolls, "One below the other at the largest text, and nothing cut off")
    }

    private func scrolls(_ view: some View, _ size: CGSize, _ letters: UIContentSizeCategory = .large) async -> Bool {
        let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
        let window = show(host, letters)
        defer { window.isHidden = true }
        func holdsScroll(_ view: UIView) -> Bool { view is UIScrollView || view.subviews.contains(where: holdsScroll) }
        return holdsScroll(host.view)
    }

    private func show(_ host: UIViewController, _ letters: UIContentSizeCategory? = nil) -> UIWindow {
        let window = UIWindow(windowScene: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!)
        if let letters { window.traitOverrides.preferredContentSizeCategory = letters }
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        return window
    }

    /// Kept to look at: the question and the parts for a dish, in English and in the languages with the longest and the widest words.
    /// The app reads its text size from the phone. To see the largest, set that: `simctl ui <phone> content_size`.
    func testPicturesOfTheParts() async throws {
        for each in [AppLanguage.english, .german, .japanese] {
            language.language = each
            for isQuestion in [true, false] {
                let window = show(UIHostingController(rootView: ToolLook(isQuestion: isQuestion)))
                try await Task.sleep(for: .seconds(1.5)) // the photos come in
                let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                window.isHidden = true
                let kept = XCTAttachment(image: picture)
                (kept.name, kept.lifetime) = ("tools-\(isQuestion ? "question" : "dishes")-\(each.rawValue)", .keepAlways)
                add(kept)
            }
        }
    }
}
