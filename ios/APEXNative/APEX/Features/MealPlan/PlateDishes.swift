import SwiftUI

/// "All dishes": the whole cookbook for one meal of one day. The kitchens chosen here are only for looking, except in a plan
/// without a week, which keeps them with the dish. Names, minutes and scores stand there at once, and the plates are weighed behind them.
struct PlateLibrary: View {
    @State private var language = LanguageState.shared
    @State private var model: PlateModel
    @State private var weighed: [String: PlanPlate.Totals] = [:]
    @State private var opened: Cookbook.Dish?
    /// The day they asked for. Without one it is the next time the chosen meal is eaten.
    @State private var wanted: String?
    let plan: MealPlan
    let say: PlateSay
    /// The stop on the slider this was opened from. Its dishes come first.
    let first: Int?
    let save: (MealPlan) -> Void
    let log: PlateView.Log
    /// A dish was taken.
    let done: () -> Void

    init(_ spot: MealPlanFlow.Spot, plan: MealPlan, facts: PlanFacts, book: Cookbook, words: Cookbook.Words, today: String, kitchens: [String]? = nil, first: Int? = nil,
         save: @escaping (MealPlan) -> Void, log: @escaping PlateView.Log, done: @escaping () -> Void) {
        (self.plan, say, self.first, self.save, self.log, self.done) = (plan, PlateSay(words: words), first, save, log, done)
        _model = State(initialValue: PlateModel(.single(day: spot.day, meal: spot.meal), plan, facts, book, today: today, kitchens: kitchens ?? plan.answers.kitchens, save: save))
        _wanted = State(initialValue: spot.day > MealPlanFlow.nextTime(spot.meal, today, facts).day ? spot.day : nil)
    }

    private var stops: [Int] { first.map { first in [first] + (0...3).filter { $0 != first } } ?? Array(0...3) }

    var body: some View {
        let dishes = model.library, light = PlateLight(model.book.kitchens.first { $0.id == model.plan.answers.kitchens.first })
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PlateHead(title: language.text("All dishes"), hint: dishes.isEmpty ? nil : language.format("Choose from %d dishes", dishes.count))
                PlateKitchens(kitchens: model.book.kitchens, words: say.words, chosen: model.plan.answers.kitchens) { model.choose(kitchens: $0) }
                    .padding(.top, 14)
                meals.padding(.top, 10)
                if model.room != nil, dishes.isEmpty {
                    PlateLine(text: language.text("Nothing in this kitchen fits what you eat. Another kitchen has more.")).padding(.top, 24)
                }
                ForEach(stops, id: \.self) { stop in
                    let rows = dishes.filter { $0.stop == stop }
                    if !rows.isEmpty {
                        PlateHeading(text: PlateSlider.names[stop])
                        ForEach(rows) { dish in
                            Button { opened = dish } label: {
                                PlateDishRow(dish: dish, totals: weighed[dish.id], book: model.book, say: say, isPlanned: dish.id == model.planned?.dish)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("plate-dish-\(dish.id)")
                        }
                    }
                }
                PlateLine(text: language.text("How this works"), topic: "all_dishes").padding(.top, 20)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .plateFade(below: PlateFade.bar)
        .navigationBarTitleDisplayMode(.inline)
        .background { PlateBackdrop(light: light, stop: 0) }
        .accessibilityIdentifier("plate-library")
        .navigationDestination(isPresented: Binding { opened != nil } set: { if !$0 { opened = nil } }) {
            if let opened {
                PlateIngredients(dish: opened, model: model, say: say, log: log, take: take)
            }
        }
        .environment(\.plateLight, light)
        .task { model.open() }
        .task(id: Weighing(answers: model.room?.table.plan.answers, day: model.room?.day, meal: model.room?.meal)) { await weigh(dishes) }
        .onChange(of: plan) { _, next in model.adopt(next, save: save) }
    }

    /// Breakfast, lunch, dinner or a snack, and for which day.
    private var meals: some View {
        VStack(spacing: 10) {
            FlowLayout(isCentred: true) {
                ForEach(PlanGoal.inTime(model.facts).map(\.meal), id: \.self) { meal in
                    Button(language.text(MealBlocks.label(for: meal))) {
                        // A meal that is over today is looked for tomorrow.
                        let next = MealPlanFlow.nextTime(meal, model.today, model.facts).day
                        model.turn(to: .init(day: max(next, wanted ?? next), meal: meal))
                    }
                    .buttonStyle(PlateChip(isChosen: meal == model.meal))
                    .accessibilityAddTraits(meal == model.meal ? .isSelected : [])
                    .accessibilityIdentifier("library-\(meal)")
                }
            }
            .sensoryFeedback(.selection, trigger: model.meal)
            HStack(spacing: 10) {
                Text(language.text("Which day?")).font(APEXFont.body(15, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft)
                Menu {
                    ForEach(days, id: \.self) { day in
                        Button {
                            wanted = day
                            model.turn(to: .init(day: day, meal: model.meal))
                        } label: {
                            if day == model.day { Label(name(day), systemImage: "checkmark") } else { Text(name(day)) }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(name(model.day))
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(PlateChip(isChosen: false))
                .accessibilityIdentifier("library-day")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var days: [String] {
        let start = MealPlanFlow.nextTime(model.meal, model.today, model.facts).day
        return Set((0..<7).map { PlanNumbers.addDays(model.today, $0) }.filter { $0 >= start } + [model.day]).sorted()
    }

    private func name(_ day: String) -> String { MealPlanNames.day(day, today: model.today) }

    private func take(_ dish: MealPlan.Dish) {
        model.take(dish, at: first ?? plan.answers.stop)
        done()
    }

    private struct Weighing: Equatable {
        let answers: MealPlan.Answers?
        let day: String?
        let meal: String?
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

struct PlateDishRow: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let dish: Cookbook.Dish
    let totals: PlanPlate.Totals?
    let book: Cookbook
    let say: PlateSay
    /// It stands in the plan for this meal already.
    var isPlanned = false

    var body: some View {
        HStack(spacing: 14) {
            DishPhoto(dish: dish.id, book: book, size: 58).toolSign(dish, on: 58)
                .overlay(alignment: .bottomTrailing) { if isPlanned { MealPlanTick(isOn: true, tint: light.warm) } }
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
        .accessibilityAddTraits(isPlanned ? .isSelected : [])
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
                let dish = start.dish
                IngredientPage(
                    start: start, table: room.table, day: room.day, meal: room.meal, eats: model.eats, guest: room.guest, say: say, recipes: model.plan.recipes,
                    isAdded: model.logged[dish.id] != nil, changeWay: { model.choose($0) },
                    // The dish the plan already has here was taken knowingly.
                    have: model.planned?.dish == dish.id ? nil : { model.choose(appliances: $0) },
                    add: { serving in
                        if await log(serving.mine, room.meal, say.dish(dish, recipes: model.plan.recipes), room.day) { model.added(serving, as: dish.id) }
                    },
                    eaten: { model.added($0, as: dish.id) },
                    take: model.isSingle && model.eats == .myself && start.planned.box == nil && !MealPlanFlow.isInBreak(model.plan, room.day, today: model.today, model.facts) ? take : nil, isTonight: model.isTonight
                )
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if start == nil { start = model.serving(dish) } }
    }
}
