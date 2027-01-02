import SwiftUI

/// The meal plan from its first question to the week that runs. It covers the whole screen, because it is its own room.
struct MealPlanHome: View {
    private struct Inputs: Equatable {
        let revision: UInt64
        let language: AppLanguage
        let isActive: Bool
        let isRead: Bool
    }

    private enum Stage { case ready, cards }

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var desk = MealPlanDesk()
    /// The answers of a plan nobody has saved yet. Leaving before "Make my week" leaves nothing behind.
    @State private var draft: MealPlan?
    @State private var stage: Stage?
    /// What opens first once the plan is there: the plate of the one meal, or the pot.
    @State private var first: MealPlanWeek.Page?

    var body: some View {
        let stored = session.mealPlan, light = light(of: stored?.plan ?? draft)
        ZStack {
            PlateBackdrop(light: light)
            if let stored, desk.hasLooked { content(stored) } else { MealPlanWait() }
        }
        .animation(reduceMotion ? nil : APEXMotion.calm, value: stage)
        .foregroundStyle(PlateColor.text)
        .modifier(PlateRoomLight(light: light))
        .task(id: Inputs(revision: session.dataRevision, language: language.language, isActive: scenePhase == .active, isRead: session.mealPlan != nil)) {
            await desk.look(session)
            if draft == nil, let goal = desk.table?.facts.goal {
                draft = .draft(for: goal, in: language.language, seed: .random(in: 1...1_000_000))
            }
        }
        .modifier(MealPlanMessage())
        .environment(desk)
    }

    @ViewBuilder private func content(_ stored: StoredPlan) -> some View {
        if stored.needsNewerApp {
            MealPlanStop(title: "This plan needs a newer app", text: "It was changed with a newer version of FITR MAX. Update the app and it is here again. Nothing is lost.")
        } else if let table = desk.table {
            if let plan = stored.plan {
                switch stage {
                case .ready:
                    MealPlanReady(desk: desk, table: table, plan: plan, showCards: { stage = .cards }, openWeek: { stage = nil })
                case .cards:
                    GuideCards(meals: cards(session.shownPlan(table.book) ?? plan, table), onDismiss: { stage = nil }, onOpenPlan: { stage = nil })
                case nil:
                    MealPlanWeek(desk: desk, table: table, plan: session.shownPlan(table.book) ?? plan, raw: plan, first: first, close: { dismiss() })
                }
            } else if desk.isPlanning {
                MealPlanWait(text: first == nil ? "Making your week" : nil)
            } else if !stored.isKnown {
                MealPlanStop(title: "We could not look yet", text: "You may already have a plan from another device. With a connection it opens here by itself.")
            } else if let answers = Binding($draft) {
                MealPlanSetup(table: table, draft: answers, log: log, make: make, close: { dismiss() })
            }
        } else {
            MealPlanStop(title: "Your target comes first", text: "A plan needs your daily calories and protein. Set them under Nutrition, then come back.")
        }
    }

    private func make(_ wish: MealPlanWish) {
        guard var draft, let table = desk.table else { return }
        let today = session.data.accountDay(), (facts, book) = (table.facts, table.book)
        if wish != .week { (draft.answers.week, draft.days) = (false, [:]) }
        let plan = draft
        first = wish == .week ? nil : .start(wish, today, facts)
        Task {
            if await desk.plan(session, from: plan, {
                let first = MealPlanFlow.tended($0, today: today, facts, book)
                return .init(plan: first.plan, gaveWay: first.gaveWay)
            }), wish == .week {
                stage = .ready
            }
        }
    }

    private func log(_ portions: [MealPlan.Portion], _ meal: String, _ name: String, _ day: String) async -> Bool {
        await desk.log(session, portions, named: name, as: meal, on: day)
    }

    private func light(of plan: MealPlan?) -> PlateLight {
        PlateLight(desk.table?.book.kitchens.first { $0.id == plan?.answers.kitchens.first })
    }

    /// The meals still to come today, or those of the first day when today is over.
    private func cards(_ plan: MealPlan, _ table: MealPlanDesk.Table) -> [GuideCards.Meal] {
        let today = session.data.accountDay()
        guard let next = MealPlanFlow.next(plan, today: today, table.facts) else { return [] }
        let names = MealPlanNames(plan, table.words, foods: session.planFoods)
        return table.meals(plan, next.day).compactMap { spot in
            guard next.day != today || PlanGoal.stillToCome(today, spot.meal, table.facts) else { return nil }
            let dish: String, kcal: Int, protein: Int
            switch table.there(plan, spot) {
            case .planned:
                guard let meal = session.plannedMeal(spot.meal, on: spot.day, table.book, table.words) else { return nil }
                (dish, kcal, protein) = (meal.name, meal.kcal, meal.protein)
            case .usual(let usual): (dish, kcal, protein) = (names.usual(usual), Int(usual.kcal.rounded()), usual.protein)
            case .unknown, nil: return nil
            }
            let time = table.facts.meals.first { $0.meal == spot.meal }?.time
            return .init(id: spot.meal, name: language.text(MealBlocks.label(for: spot.meal)),
                         time: next.day == today ? time : [MealPlanNames.day(next.day, today: today), time].compactMap(\.self).joined(separator: ", "),
                         dish: dish, kcal: kcal, protein: protein)
        }
    }
}

/// While the cookbook is read or a week is put together.
struct MealPlanWait: View {
    var text: String?

    var body: some View {
        VStack(spacing: 18) {
            ProgressView().controlSize(.large).tint(PlateColor.text)
            if let text { Text(LanguageState.shared.text(text)).font(APEXFont.display(22, cap: 34)) }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(LanguageState.shared.text(text ?? "Opening your plan"))
    }
}

/// Why there is no plan here, and the way back.
struct MealPlanStop: View {
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    let title: String
    let text: String

    var body: some View {
        ScrollView {
            PlateHead(title: language.text(title), hint: language.text(text))
                .frame(maxWidth: 560, alignment: .leading)
                .apexPageMargins()
                .padding(.top, 60)
                .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PlateFooter { Button(language.text("Back to my day")) { dismiss() }.buttonStyle(PlateButton(isWide: true)) }
        }
    }
}
