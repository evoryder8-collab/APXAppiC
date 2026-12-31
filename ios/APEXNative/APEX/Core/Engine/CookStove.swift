import Foundation
import Observation

/// The dish someone cooks right now, one for the whole app. The page, the alarms, the lock screen and the Watch all read it and
/// answer here, so an answer in one place clears the call everywhere. It stays on this device: the pan is not in two kitchens.
@MainActor
@Observable
final class CookStove {
    static let shared = CookStove()

    struct Meal: Codable, Equatable, Sendable {
        let day: String
        let meal: String
        /// The dish the way it goes into the log, with the whole pot.
        let pot: MealPlan.Dish
        /// The tools of this kitchen, which decide the steps.
        let appliances: [String]
        /// What this stove had taught before the first tap. What it teaches now is for the next time, or a clock would move twice.
        let learned: CookPage.Learned
        var run = CookRun()
        /// The last tap.
        var touched: Date
    }

    private(set) var owner: UUID?
    private(set) var cooking: Meal?
    /// What "Not yet" taught about this stove so far.
    private(set) var learned: CookPage.Learned = [:]
    @ObservationIgnored private let defaults: UserDefaults
    /// Nobody stands at the stove for so long. A phone that was off for the night must not ring for yesterday's rice.
    private static let forgotten: TimeInterval = 12 * 60 * 60

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// The account that is signed in, or nil after it signed out. What was on belongs to that account.
    func open(_ owner: UUID?, now: Date = .now) {
        guard owner != self.owner else { return }
        self.owner = owner
        cooking = read("cooking")
        learned = read("learned") ?? [:]
        if let cooking, now.timeIntervalSince(cooking.touched) > Self.forgotten { finish() }
    }

    /// The page someone cooks from. Nil for a recipe of the person, which has no steps.
    static func page(_ meal: Meal, _ book: Cookbook) -> CookPage? {
        guard let recipe = book.dishes.first(where: { $0.id == meal.pot.dish }), let table = Cooking.shared else { return nil }
        return CookPage(PlanTools.inKitchen(recipe, meal.appliances, book), meal.pot, book, table, learned: meal.learned)
    }

    /// "It's in the pan". The first tap of a dish takes the stove. Whoever asks has made sure that nothing else is still on.
    func start(_ card: Int, of meal: Meal, now: Date = .now) {
        if cooking.map({ !$0.isSame(meal) }) ?? true {
            cooking = meal
        }
        change(now) { $0.start(card, $1) }
    }

    func answer(_ page: CookPage, card: Int, call: Int, isDone: Bool, now: Date = .now) {
        guard change(now, { $0.answer(page, card: card, call: call, isDone: isDone, $1) }), !isDone, let start = page.cards[card].start else { return }
        learned = CookPage.learnMore(learned, start)
        write(learned, "learned")
    }

    /// "Let's eat", or the clocks were stopped.
    func finish() {
        cooking = nil
        write(cooking, "cooking")
    }

    @discardableResult
    private func change(_ now: Date, _ edit: (inout CookRun, Int) -> Void) -> Bool {
        guard var next = cooking else { return false }
        edit(&next.run, Int(now.timeIntervalSince1970 * 1000))
        guard next.run != cooking?.run else { return false }
        next.touched = now
        cooking = next
        write(cooking, "cooking")
        return true
    }

    private func key(_ name: String) -> String? { owner.map { "apex.cook-along.\(name).\($0.uuidString)" } }

    private func read<Value: Decodable>(_ name: String) -> Value? {
        key(name).flatMap { defaults.data(forKey: $0) }.flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func write<Value: Encodable>(_ value: Value?, _ name: String) {
        guard let key = key(name) else { return }
        if let value, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

extension CookStove.Meal {
    func isSame(_ other: Self) -> Bool { (day, meal, pot.dish) == (other.day, other.meal, other.pot.dish) }
}
