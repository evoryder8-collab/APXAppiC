import ActivityKit
import Foundation
import Observation
import UIKit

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
        /// Foods of the pot from a search or a scan. The alarms and the Watch name them while nobody has opened the app.
        var others: [Food]?
        var run = CookRun()
        /// The last tap.
        var touched: Date
        var before: Before?
    }

    /// How it was before the last tap, for one that was a mistake.
    struct Before: Codable, Equatable, Sendable {
        let run: CookRun
        let learned: CookPage.Learned
    }

    /// The filled boxes until they have to be in the cold. Their clock runs and calls like that of a pan, also after "Let's eat".
    struct Cooling: Codable, Equatable, Sendable {
        /// The batch of the plan, and its dish.
        let batch: String
        let dish: String
        /// The day the pot was planned for, when it was not cooked yet after all.
        let day: String
        /// How many boxes go where, for the call.
        var fridge: Int
        var freezer: Int
        let from: Date
        var at: Date
        /// The grams of the cooked pot, from whoever has a scale.
        var weighed: Double?

        /// The place of a call that belongs to no card.
        static let card = 1000, more = 5
        var id: String { CookSign.Call.id(Self.card, 0, Int((at.timeIntervalSince1970 * 1000).rounded())) }
    }

    /// An answer from outside the app. It waits until the cookbook is read, and an app that iOS closed meanwhile finds it again.
    private struct Answer: Codable {
        let call: String
        let isDone: Bool
        let at: Date
    }

    private(set) var owner: UUID?
    private(set) var cooking: Meal?
    private(set) var cooling: Cooling?
    /// What "Not yet" taught about this stove so far.
    private(set) var learned: CookPage.Learned = [:]
    /// What is on, in words, for the alarms, the lock screen and the Watch. Nil when nothing calls any more.
    private(set) var sign: CookSign?
    /// What the person has to know about being called. The page shows it.
    private(set) var note: CookCalls.Note?
    /// Someone tapped a call. Whoever shows the page takes this back.
    var wantsPage = false
    /// The page says when it opens and closes. It shows the call itself, so nothing else may cover the food.
    var isPageOpen = false
    /// False as soon as the phone is locked, also with the page still open behind it.
    var isInFront = false
    var isPageSeen: Bool { isPageOpen && isInFront }

    @ObservationIgnored private lazy var calls = CookCalls(isPageSeen: { [weak self] in self?.isPageSeen == true })
    @ObservationIgnored private let show: @Sendable (_ sign: CookSign?, _ mayBegin: Bool) async -> Void
    @ObservationIgnored private var renewing: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var isStale = false
    @ObservationIgnored private var isAnew = false
    /// Only a tap in the open app may put a new one on the lock screen.
    @ObservationIgnored private var mayBegin = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isUnlocked: @MainActor () -> Bool
    /// Nobody stands at the stove for so long. A phone that was off for the night must not ring for yesterday's rice.
    private static let forgotten: TimeInterval = 12 * 60 * 60
    private static let lastOwner = "apex.cook-along.owner"

    /// Tests bring their own calls and lock screen.
    init(defaults: UserDefaults = .standard, calls: CookCalls? = nil,
         isUnlocked: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
         show: @escaping @Sendable (CookSign?, Bool) async -> Void = CookActivity.show) {
        (self.defaults, self.isUnlocked, self.show) = (defaults, isUnlocked, show)
        if let calls { self.calls = calls }
    }

    /// The app was started, perhaps only because someone answered on the lock screen.
    func wake() {
        let center = NotificationCenter.default
        center.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.renew(isAnew: true) }
        }
        center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openLast() }
        }
        for (name, isInFront) in [(UIApplication.didBecomeActiveNotification, true), (UIApplication.willResignActiveNotification, false)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isInFront = isInFront }
            }
        }
        // The app does not exist yet where this is called.
        Task { openLast() }
    }

    /// The last account counts until its sign-in is read. Behind a locked screen its name can be read. Before the first unlock after a
    /// restart nothing can, and an empty stove would take the alarms away.
    private func openLast() {
        let last = defaults.string(forKey: Self.lastOwner)
        guard last != nil || isUnlocked() else { return }
        open(last.flatMap(UUID.init(uuidString:)))
        // Without an account nothing may ring either.
        renew()
    }

    /// The account that is signed in, or nil after it signed out. What was on belongs to that account.
    func open(_ owner: UUID?) {
        guard owner != self.owner else { return }
        self.owner = owner
        defaults.set(owner?.uuidString, forKey: Self.lastOwner)
        cooking = read("cooking")
        cooling = read("cooling")
        learned = read("learned") ?? [:]
        note = nil
        if isForgotten { finish() } else { renew() }
    }

    private var isForgotten: Bool { cooking.map { Date.now.timeIntervalSince($0.touched) > Self.forgotten } ?? false }

    /// The page someone cooks from. Nil for a recipe of the person, which has no steps.
    static func page(_ meal: Meal, _ book: Cookbook) -> CookPage? {
        guard let recipe = dish(meal, book), let table = Cooking.shared else { return nil }
        return CookPage(recipe, meal.pot, book, table, learned: meal.learned)
    }

    private static func dish(_ meal: Meal, _ book: Cookbook) -> Cookbook.Dish? {
        book.findDish(meal.pot.dish).map { PlanTools.inKitchen($0, meal.appliances, book) }
    }

    /// "It's in the pan". The first tap of a dish takes the stove. Whoever asks has made sure that nothing else is still on.
    func start(_ card: Int, of meal: Meal, now: Date = .now) {
        if cooking.map({ !$0.isSame(meal) }) ?? true {
            cooking = meal
        }
        change(now) { $0.start(card, $1) }
        askToCall()
    }

    /// The pot is in its boxes. Only one pot cools at a time, so a new one takes the clock.
    func cool(_ boxes: Cooling) {
        cooling = boxes
        write(cooling, "cooling")
        askToCall()
        renew()
    }

    /// All boxes are away.
    func cooled() {
        cooling = nil
        write(cooling, "cooling")
        renew()
    }

    /// A box was eaten or put back meanwhile, here or on another device. The call only speaks of those that are left.
    func recount(_ batches: [MealPlan.Batch]) {
        guard var next = cooling, let batch = batches.first(where: { $0.id == next.batch }), !batch.isWaiting else { return }
        (next.fridge, next.freezer) = (batch.left(in: "fridge"), batch.left(in: "freezer"))
        guard next != cooling else { return }
        guard next.fridge + next.freezer > 0 else { return cooled() }
        cooling = next
        write(cooling, "cooling")
        renew()
    }

    /// "Not yet"
    func coolLater(_ now: Date = .now) {
        cooling?.at = now.addingTimeInterval(Double(Cooling.more * 60))
        write(cooling, "cooling")
        renew()
    }

    func weigh(_ grams: Double?) {
        cooling?.weighed = grams
        write(cooling, "cooling")
    }

    private func askToCall() {
        mayBegin = true
        guard owner != nil, asking == nil else { return }
        asking = Task {
            await calls.ask { note = $0 }
            asking = nil
            renew()
        }
    }

    /// An answer from an alarm, a notification, the lock screen or the Watch, by the id of its call. One for a call that was answered or
    /// moved meanwhile changes nothing. `at` is the moment of the tap. When this returns, everybody knows of it.
    func answer(_ call: String, of owner: UUID, isDone: Bool, at: Date = .now) async {
        // Before anything can say no: a tap on the lock screen may have started the app just now, and nobody taps twice.
        write((read("answers", of: owner) ?? []) + [Answer(call: call, isDone: isDone, at: at)], "answers", of: owner)
        await calls.hush(call)
        if self.owner == nil { openLast() }
        guard owner == self.owner else { return }
        await renew().value
    }

    func answer(_ page: CookPage, card: Int, call: Int, isDone: Bool, now: Date = .now) {
        guard change(now, { $0.answer(page, card: card, call: call, isDone: isDone, $1) }), !isDone, let start = page.cards[card].start else { return }
        learned = CookPage.learnMore(learned, start)
        write(learned, "learned")
    }

    /// The last tap was a mistake, wherever it was given. Only one goes back, and only the page offers it.
    var canTakeBack: Bool { cooking?.before != nil }

    func takeBack() {
        guard var next = cooking, let before = next.before else { return }
        (learned, next.run, next.before, next.touched) = (before.learned, before.run, nil, .now)
        write(learned, "learned")
        // The very first tap took the stove.
        guard next.run != CookRun() else { return finish() }
        // A call that comes back may need the lock screen again.
        if sign == nil { mayBegin = true }
        cooking = next
        write(cooking, "cooking")
        renew()
    }

    /// "Let's eat", or the clocks were stopped.
    func finish() {
        (cooking, wantsPage) = (nil, false)
        write(cooking, "cooking")
        write([Answer]?.none, "answers")
        renew()
    }

    // MARK: - Everybody who shows it

    /// Makes everything outside the page anew from what is on now. The last state wins, and never two at once.
    @discardableResult
    func renew(isAnew: Bool = false) -> Task<Void, Never> {
        isStale = true
        if isAnew { self.isAnew = true }
        if let renewing { return renewing }
        let work = Task {
            while isStale { await tellEverybody() }
            renewing = nil
        }
        renewing = work
        return work
    }

    /// Returns once `sign` is what is on.
    func settled() async { await renewing?.value }

    private func tellEverybody() async {
        if isForgotten { finish() }
        if let cooling, Date.now.timeIntervalSince(cooling.at) > Self.forgotten { cooled() }
        let all = cooking == nil && cooling == nil ? nil : await Cookbook.open(in: LanguageState.shared.language)
        // Read here for the first time, away from the main actor.
        let photoTable = cooking == nil ? nil : await Task.detached { Cooking.shared == nil ? nil : CookPhotos.shared }.value
        if let all { takeAnswers(all.book) }
        isStale = false
        var open: [CookSign.Call] = [], name = ""
        if let cooking {
            // Without the cookbook nothing is known. What was set stays set.
            guard let all else { return }
            let book = cooking.knowing(all.book), words = cooking.naming(all.words)
            guard let dish = Self.dish(cooking, book), let page = Self.page(cooking, book) else { return }
            let photos = photoTable?.of(page, dish, book) ?? []
            open = cooking.run.openCalls(page).map { CookSign.Call($0, page, photos, cooking.pot, book, words) }
            if !open.isEmpty { name = words.dish(dish.id) ?? "" }
        }
        if let cooling, let all {
            let call = CookSign.Call(cooling, all.book, all.words)
            open = (open + [call]).sorted { $0.at < $1.at }
            if name.isEmpty { name = call.food }
        }
        let next = owner.flatMap { open.isEmpty ? nil : CookSign(owner: $0, dish: name, calls: open) }
        let (anew, begins) = (isAnew, mayBegin)
        (isAnew, mayBegin) = (false, false)
        if sign != next { sign = next }
        await calls.set(next, isAnew: anew)
        // Allowed in Settings meanwhile.
        if note == .refused, await calls.mayCall() { note = nil }
        await show(next, begins)
    }

    private func takeAnswers(_ book: Cookbook) {
        guard let answers: [Answer] = read("answers") else { return }
        for answer in answers {
            if answer.call == cooling?.id {
                if answer.isDone { cooled() } else { coolLater(answer.at) }
                continue
            }
            guard let cooking, let page = Self.page(cooking, cooking.knowing(book)),
                  let open = cooking.run.openCalls(page).first(where: { CookSign.Call.id($0.card, $0.call, $0.at) == answer.call }) else { continue }
            self.answer(page, card: open.card, call: open.call, isDone: answer.isDone, now: answer.at)
        }
        write([Answer]?.none, "answers")
    }

    @discardableResult
    private func change(_ now: Date, _ edit: (inout CookRun, Int) -> Void) -> Bool {
        guard var next = cooking else { return false }
        edit(&next.run, Int(now.timeIntervalSince1970 * 1000))
        guard let run = cooking?.run, next.run != run else { return false }
        (next.before, next.touched) = (Before(run: run, learned: learned), now)
        cooking = next
        write(cooking, "cooking")
        renew()
        return true
    }

    private func key(_ name: String, _ owner: UUID?) -> String? { (owner ?? self.owner).map { "apex.cook-along.\(name).\($0.uuidString)" } }

    private func read<Value: Decodable>(_ name: String, of owner: UUID? = nil) -> Value? {
        key(name, owner).flatMap { defaults.data(forKey: $0) }.flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func write<Value: Encodable>(_ value: Value?, _ name: String, of owner: UUID? = nil) {
        guard let key = key(name, owner) else { return }
        if let value, let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

extension CookStove.Meal {
    func isSame(_ other: Self) -> Bool { (day, meal, pot.dish) == (other.day, other.meal, other.pot.dish) }

    /// The cookbook with what only this pot has.
    func knowing(_ book: Cookbook) -> Cookbook { (others ?? []).reduce(book) { $0.adding($1) }.standingIn(for: pot) }

    @MainActor func naming(_ words: Cookbook.Words) -> Cookbook.Words {
        var words = words
        for food in others ?? [] { words.foods[food.id.lowercased()] = food.localizedName(LanguageState.shared.language) }
        return words
    }
}

extension CookActivity {
    /// Nil takes it away. The tap that starts a clock may put one there; one that was swiped away otherwise stays away.
    @Sendable static func show(_ sign: CookSign?, mayBegin: Bool) async {
        let shown = Activity<CookActivity>.activities
        guard let sign = sign?.onLockScreen else {
            for activity in shown { await activity.end(nil, dismissalPolicy: .immediate) }
            return
        }
        // iOS draws it again at that moment, by itself. Before a workout in the Dynamic Island, because a pan can burn.
        let content = ActivityContent(state: sign, staleDate: sign.nextChange(after: .now), relevanceScore: 1)
        for activity in shown { await activity.update(content) }
        // Not allowed in Settings, or too many already: the alarms ring without it.
        if mayBegin, shown.isEmpty { _ = try? Activity.request(attributes: CookActivity(), content: content) }
    }
}
