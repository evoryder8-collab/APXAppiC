import SwiftUI

/// All other dishes this simple. Names, minutes and scores stand there at once, and the plates are weighed behind them, so that
/// scrolling never waits.
struct PlateDishes: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var weighed: [String: PlanPlate.Totals] = [:]
    @State private var opened: Cookbook.Dish?
    let model: PlateModel
    let say: PlateSay
    let log: PlateView.Log
    let take: (MealPlan.Dish) -> Void

    private static let groups = [(name: "Lunch and dinner", meals: ["lunch", "dinner"]), (name: "Breakfast", meals: ["breakfast"]), (name: "Snacks", meals: ["snack"])]

    var body: some View {
        let dishes = model.shown?.more ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PlateHead(title: say.list(model.plan.answers.kitchens.map { say.words.kitchens[$0] ?? $0 }),
                          kicker: language.text(PlateSlider.names[model.shown?.serving.dish.stop ?? model.stop]))
                    .padding(.bottom, 14)
                ToolOrder(dishes: dishes)
                ForEach(Self.groups, id: \.name) { group in
                    let rows = dishes.filter { group.meals.contains($0.meal) }
                    if !rows.isEmpty {
                        PlateHeading(text: group.name)
                        ForEach(rows) { dish in
                            Button { opened = dish } label: { PlateDishRow(dish: dish, totals: weighed[dish.id], book: model.book, say: say) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("plate-dish-\(dish.id)")
                        }
                    }
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .plateFade(below: PlateFade.bar)
        .navigationBarTitleDisplayMode(.inline)
        .background { PlateBackdrop(light: light, stop: 0) }
        .navigationDestination(isPresented: Binding { opened != nil } set: { if !$0 { opened = nil } }) {
            if let opened { PlateIngredients(dish: opened, model: model, say: say, log: log, take: take) }
        }
        .task(id: model.room?.table.plan.answers) { await weigh(dishes) }
    }

    private func weigh(_ dishes: [Cookbook.Dish]) async {
        guard let room = model.room else { return }
        for start in stride(from: 0, to: dishes.count, by: 8) {
            let some = Array(dishes[start..<min(dishes.count, start + 8)])
            let found = await Task.detached(priority: .userInitiated) { some.map { ($0.id, room.serving($0).totals) } }.value
            guard !Task.isCancelled else { return }
            weighed.merge(found) { _, new in new }
        }
    }
}

private struct PlateDishRow: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let dish: Cookbook.Dish
    let totals: PlanPlate.Totals?
    let book: Cookbook
    let say: PlateSay

    var body: some View {
        HStack(spacing: 14) {
            DishPhoto(dish: dish.id, book: book, size: 58).toolSign(dish, on: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text(say.dish(dish)).font(APEXFont.body(17, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text)
                Text(say.facts(dish, totals)).font(APEXFont.body(14, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft)
                ToolLine(dish: dish, isSigned: dish.photo == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            (Text("\(dish.score)").font(APEXFont.display(22, cap: 32)) + Text("/100").font(APEXFont.display(13, cap: 20)))
                .monospacedDigit()
                .foregroundStyle(light.glow)
            .accessibilityLabel(language.format("%d/100", dish.score) + ", " + language.text("time saving score"))
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(PlateColor.line).frame(height: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The ingredients of one dish of the plate.
struct PlateIngredients: View {
    @Environment(\.plateLight) private var light
    @State private var start: PlateServing?
    let dish: Cookbook.Dish
    let model: PlateModel
    let say: PlateSay
    let log: PlateView.Log
    let take: (MealPlan.Dish) -> Void

    var body: some View {
        ZStack {
            PlateBackdrop(light: light, stop: 0)
            if let start, let room = model.room {
                let dish = start.dish, meal = room.meal(of: dish)
                IngredientPage(
                    start: start, table: room.table, day: room.day, meal: meal, eats: model.eats, guest: room.guest, say: say, recipes: model.plan.recipes,
                    isAdded: model.logged[dish.id] != nil, changeWay: { model.choose($0) },
                    // The dish the plan already has here was taken knowingly.
                    have: model.planned?.dish == dish.id ? nil : { model.choose(appliances: $0) },
                    add: { serving in
                        if await log(serving.mine, meal, say.dish(dish, recipes: model.plan.recipes)) { model.added(serving, as: dish.id) }
                    },
                    eaten: { model.added($0, as: dish.id) },
                    take: model.isSingle && model.eats == .myself && meal == model.meal ? take : nil, isTonight: model.isTonight
                )
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if start == nil { start = model.serving(dish) } }
    }
}
