import SwiftUI

/// "Cook once, eat for days", from the choice to the boxes in the cold. It shows the step the pot is at.
struct PrepHome: View {
    enum Start: Hashable, Identifiable {
        /// `dish` is the one on the plate this was opened from.
        case choose(meal: String?, dish: String?)
        case pot(String)
        /// The same dish for as many meals as in this batch, without another question.
        case again(String)
        var id: Self { self }
    }

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State private var stove = CookStove.shared
    @State private var model: PrepModel?
    @State private var pot: String?
    @State private var dinner: CookDinner?
    @State private var shops = false
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let start: Start

    private var dish: String? {
        switch start {
        case .choose(_, let dish): dish
        case .again(let id): session.mealPlan?.plan?.batches?.first { $0.id == id }?.dish
        case .pot: nil
        }
    }

    var body: some View {
        let plan = session.mealPlan?.plan, batch = plan?.batches?.first { $0.id == pot }
        Group {
            if let plan, let batch {
                if batch.isWaiting {
                    PrepPot(batch: batch, plan: plan, book: table.book, words: table.words, dinner: session.cookDinner(of: batch, table.book, table.words),
                            close: { dismiss() }, shop: { shops = true }, cook: { dinner = $0 }, cooked: cooked, drop: drop)
                } else {
                    PrepFill(batch: batch, plan: plan, book: table.book, words: table.words) { dismiss() }
                }
            } else if let model {
                PrepChoose(model: model, words: table.words, dish: dish, isSaving: desk.isPlanning, close: { dismiss() }, cook: { add($0) })
                    .overlay { if desk.isPlanning { ZStack { PlateBackdrop(light: model.light); MealPlanWait(text: model.plan.answers.week == false ? nil : "Making room in your week") } } }
            } else {
                MealPlanWait().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(PlateColor.text)
        .background { PlateBackdrop(light: light(batch), stop: 1) }
        .modifier(PlateRoomLight(light: light(batch)))
        .apexTaskSheet()
        .sheet(isPresented: $shops) {
            if let plan { MealPlanShopping(desk: desk, table: table, plan: plan).modifier(PlateRoomLight(light: light(batch))).modifier(MealPlanMessage()) }
        }
        .fullScreenCover(item: $dinner, onDismiss: { if isGone || (!isWaiting && stove.cooling == nil) { dismiss() } }) { CookAlong($0) }
        // Not under someone who cooks it right now.
        .onChange(of: isGone) { if isGone, dinner == nil { dismiss() } }
        .task { await open() }
    }

    /// Its pot has left the plan: taken out, by a new answer, or on another device.
    private var isGone: Bool { pot.map { id in session.mealPlan?.plan?.batches?.contains { $0.id == id } != true } ?? false }

    private var isWaiting: Bool {
        session.mealPlan?.plan?.batches?.first { $0.id == pot }?.isWaiting == true
    }

    private func light(_ batch: MealPlan.Batch?) -> PlateLight {
        guard let batch else { return model?.light ?? PlateLight(nil) }
        let kitchen = table.book.findDish(batch.dish)?.kitchen
        return PlateLight(table.book.kitchens.first { $0.id == kitchen })
    }

    private func open() async {
        guard model == nil, pot == nil else { return }
        // Read here for the first time, away from the main actor.
        guard let cooking = await Task.detached(priority: .userInitiated, operation: { Cooking.shared }).value, let plan = session.mealPlan?.plan else { return dismiss() }
        switch start {
        case .pot(let id): pot = id
        case .choose(let meal, _): model = PrepModel(plan, table.facts, table.book, cooking, today: session.data.accountDay(), meal: meal)
        case .again(let id):
            let last = plan.batches?.first { $0.id == id }
            let next = PrepModel(plan, table.facts, table.book, cooking, today: session.data.accountDay(), meal: last?.meal)
            // When the dish no longer fits, or not as often, the person chooses.
            if let last, let batch = await next.again(last) { add(batch) { model = next } } else { model = next }
        }
    }

    /// Whoever plans no week is never asked for their kitchens, so the plan remembers where this pot came from.
    private func add(_ batch: MealPlan.Batch, orElse: @escaping () -> Void = {}) {
        let (today, facts, book, kitchens) = (session.data.accountDay(), table.facts, table.book, model?.plan.answers.kitchens)
        Task {
            if await desk.plan(session, {
                var plan = $0
                if plan.answers.week == false, let kitchens { plan.answers.kitchens = kitchens }
                return .init(plan: MealPlanFlow.withPot(plan, batch, today: today, facts, book))
            }) {
                withAnimation(APEXMotion.calm) { pot = batch.id }
            } else { orElse() }
        }
    }

    private func cooked() {
        guard let pot else { return }
        Task {
            do { try await session.cookedPot(pot, table.book) } catch { desk.failure = language.text("That could not be saved. Please try again.") }
        }
    }

    private func drop() {
        guard let pot else { return }
        Task {
            if await desk.change(session, { plan in
                var next = plan
                next.batches?.removeAll { $0.id == pot }
                return next
            }) { dismiss() }
        }
    }
}
