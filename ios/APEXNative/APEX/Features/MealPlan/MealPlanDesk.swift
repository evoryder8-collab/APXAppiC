import Foundation
import Observation

extension UsualMeal.Suggestion {
    var protein: Int { Int(items.reduce(0) { $0 + $1.nutrients.proteinG }.rounded()) }
}

/// What the screens of the plan share: the cookbook, its words, and what the app knows about the person. It keeps the plan up to
/// today while one of them is open.
@MainActor @Observable
final class MealPlanDesk {
    struct Table {
        let book: Cookbook
        let words: Cookbook.Words
        let facts: PlanFacts
        /// What the person always has in a meal. The plan leaves that meal empty on purpose.
        let usual: [String: UsualMeal.Suggestion]

        /// The meals of a day in the order they are eaten.
        func meals(_ plan: MealPlan, _ day: String) -> [MealPlanFlow.Spot] {
            PlanGoal.inTime(facts).map { .init(day: day, meal: $0.meal) }.filter { there(plan, $0) != nil }
        }

        func there(_ plan: MealPlan, _ spot: MealPlanFlow.Spot) -> MealPlanFlow.There<UsualMeal.Suggestion>? {
            MealPlanFlow.there(plan, spot, usual: usual, book)
        }

        /// What the foods on this plate say to those they could harm.
        func cautions(_ foods: [MealPlan.Portion]) -> [String] { book.cautions(of: foods.map(\.food)).compactMap { words.cautions?[$0] } }
    }

    /// Nil until it is read, and while the app shows no daily target.
    private(set) var table: Table?
    private(set) var hasLooked = false
    private(set) var gaveWay: [PlanLimits.GaveWay] = []
    /// A week is being put together.
    private(set) var isPlanning = false
    var failure: String?
    /// The pages that are open, the top one last.
    var pages: [UUID] = []
    @ObservationIgnored private var turn = 0

    func look(_ session: AppSession) async {
        turn += 1
        let mine = turn
        if let (book, words) = await Cookbook.open(in: LanguageState.shared.language) {
            let known = book.knowing(session.planFoods, in: session.mealPlan?.plan), facts = await session.planFacts(known)
            let usual = await Self.usual(session.data, facts, session.mealPlan?.plan)
            // The page of a pot tells its minutes. Read here for the first time, away from the main actor.
            if session.mealPlan?.plan?.batches?.isEmpty == false { _ = await Task.detached { Cooking.shared }.value }
            guard mine == turn else { return }
            table = facts.map { Table(book: known, words: words, facts: $0, usual: usual) }
        }
        await tend(session)
        if mine == turn { hasLooked = true }
    }

    /// Keeps a change, and lets the plan fall into place around it. A plan that was ended on another device meanwhile stays ended.
    @discardableResult
    func change(_ session: AppSession, _ edit: @escaping @MainActor @Sendable (MealPlan) -> MealPlan) async -> Bool {
        await keep(session) { $0.map(edit) }
    }

    /// A week put together away from the main actor and kept in one step: the first one from a draft, or the days of the plan
    /// after new answers and around a break.
    func plan(_ session: AppSession, from draft: MealPlan? = nil, _ fill: @escaping @Sendable (MealPlan) -> PlanWeek.Filled) async -> Bool {
        guard let plan = draft ?? session.mealPlan?.plan else { return false }
        isPlanning = true
        defer { isPlanning = false }
        var done = (from: plan, filled: await Task.detached(priority: .userInitiated) { fill(plan) }.value)
        // Another change came in meanwhile.
        while draft == nil, let now = session.mealPlan?.plan, now != done.from {
            done = (now, await Task.detached(priority: .userInitiated) { fill(now) }.value)
        }
        let (start, next) = done
        guard await keep(session, { now in
            guard let now else { return draft == nil ? nil : next.plan }
            return now == start ? next.plan : fill(now).plan
        }) else { return false }
        gaveWay = next.gaveWay
        return true
    }

    func log(_ session: AppSession, _ portions: [MealPlan.Portion], named name: String, as meal: String, on day: String) async -> Bool {
        guard let table else { return false }
        do {
            try await session.logPlannedMeal(portions, named: name, as: meal, on: day, table.book, table.words)
            return true
        } catch {
            tell(error)
            return false
        }
    }

    func end(_ session: AppSession) async -> Bool {
        do {
            try await session.endMealPlan()
            session.setPlanMark(.goesOn, nil)
            return true
        } catch {
            tell(error)
            return false
        }
    }

    private func keep(_ session: AppSession, _ edit: @escaping @MainActor @Sendable (MealPlan?) -> MealPlan?) async -> Bool {
        do {
            try await session.changeMealPlan(edit)
        } catch {
            tell(error)
            return false
        }
        if let table {
            self.table = Table(book: table.book.knowing(session.planFoods, in: session.mealPlan?.plan), words: table.words, facts: table.facts, usual: table.usual)
        }
        await tend(session)
        return true
    }

    /// Worked out away from the main actor, because it reads four weeks of meals.
    private static func usual(_ data: DashboardData, _ facts: PlanFacts?, _ plan: MealPlan?) async -> [String: UsualMeal.Suggestion] {
        guard let facts, let owner = data.profile?.userID else { return [:] }
        let today = data.accountDay()
        return await Task.detached(priority: .userInitiated) {
            let eaten = plan.map { MealPrep.besideBoxes($0, facts.eaten) } ?? facts.eaten
            return facts.enabled.reduce(into: [:]) { usual, meal in
                guard PlanLearn.habit(eaten, meal) != nil else { return }
                usual[meal] = UsualMeal.suggestions(block: meal, on: today, ownerID: owner, data: data, limit: 1).first
            }
        }.value
    }

    private func tend(_ session: AppSession) async {
        guard let table else { return }
        do {
            if let tended = try await session.tendMealPlan(table.facts, table.book) { gaveWay = tended.gaveWay }
        } catch { tell(error) }
    }

    private func tell(_ error: any Error) {
        failure = AuthFailureCopy.key(for: error).map { LanguageState.shared.text($0) }
    }
}
