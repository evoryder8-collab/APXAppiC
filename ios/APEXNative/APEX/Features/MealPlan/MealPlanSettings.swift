import SwiftUI

/// Everything about the plan that can be changed, and the two ways to stop it: for a while, or for good.
struct MealPlanSettings: View {
    private enum Page: String, Identifiable { case cooking, tools, diet, guests, recipes, guide; var id: Self { self } }

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var page: Page?
    @State private var asksToEnd = false
    @State private var prep: PrepHome.Start?
    /// Changed answers, until their page closes. One new week is enough for five taps.
    @State private var changed: MealPlan?
    /// The plan as it was when a page opened, so what another device changes meanwhile stays.
    @State private var opened: MealPlan?
    /// What the last answers did to a pot nobody has cooked yet.
    @State private var gone: [String] = []
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let plan: MealPlan
    let close: () -> Void

    var body: some View {
        let answers = plan.answers, names = MealPlanNames(plan, table.words, foods: session.planFoods), away = PlanLearn.learnSwaps(plan)
        PlatePage(title: language.text("Your plan"), opensAlone: true) {
            ForEach(gone, id: \.self) { PlateLine(symbol: "square.stack.3d.up", text: $0).plateGlass(padding: 16).accessibilityIdentifier("meal-plan-pot-gone") }
            VStack(spacing: 14) {
                MealPlanRow(symbol: "frying.pan", title: language.text("How you cook"),
                            detail: answers.kitchens.compactMap { table.words.kitchens[$0] }.formatted(.list(type: .and).locale(language.language.locale))) { page = .cooking }
                    .accessibilityIdentifier("meal-plan-cooking")
                MealPlanRow(symbol: "oven", title: language.text("What's in your kitchen?"), detail: ToolSay.kitchen(answers.appliances, isNamed: false)) { page = .tools }
                    .accessibilityIdentifier("meal-plan-tools")
                MealPlanRow(symbol: "carrot", title: language.text("What you eat"), detail: language.text(diet(answers))) { page = .diet }
                MealPlanRow(symbol: "person.2", title: language.text("Who else eats dinner?"),
                            detail: answers.guests.eatAlong.first.map { $0.name.isEmpty ? language.text("Someone eats with me") : $0.name } ?? language.text("Just me")) { page = .guests }
                MealPlanRow(symbol: "book.closed", title: language.text("Your own recipes"),
                            detail: plan.recipes.isEmpty ? language.text("Fitted to you like every other dish") : names.recipes) { page = .recipes }
                    .accessibilityIdentifier("meal-plan-recipes")
                MealPlanRow(symbol: "questionmark.circle", title: language.text("How the plan works")) { page = .guide }
                MealPlanSourcesRow()
            }
            .plateGlass()

            if !away.foods.isEmpty || !away.dishes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    PlateLine(symbol: "arrow.uturn.backward", text: language.text("You swapped these away twice, so they stay away."), topic: "swapped_away")
                    ForEach(away.foods, id: \.self) { food in back(names.food(food)) { MealPlanFlow.broughtBack($0, food: food) } }
                    ForEach(away.dishes, id: \.self) { dish in back(names.dish(dish)) { MealPlanFlow.broughtBack($0, dish: dish) } }
                }
                .plateGlass()
            }

            if answers.week != false {
                stop("Take a break", "Holidays, a wedding, a full fridge. The plan goes on by itself afterwards.") {
                    Button(language.text("3 days")) { pause(3) }.buttonStyle(PlateButton(isMain: false))
                    Button(language.text("1 week")) { pause(7) }.buttonStyle(PlateButton(isMain: false))
                }
                stop("No full week?", "Then the app stops filling your days. What you chose yourself and your boxes stay.") {
                    Button(language.text("Only what I choose"), action: endWeek).buttonStyle(PlateButton(isMain: false)).accessibilityIdentifier("meal-plan-no-week")
                }
            }

            Button(language.text("End this plan"), role: .destructive) { asksToEnd = true }
                .buttonStyle(PlateLink())
                .frame(maxWidth: .infinity)
        }
        .sheet(item: $page, onDismiss: apply) { page in
            sheet(page).modifier(PlateRoomLight(light: light)).modifier(MealPlanMessage())
        }
        .onChange(of: page) { if page != nil { (opened, gone) = (plan, []) } }
        .confirmationDialog(language.text("End this plan?"), isPresented: $asksToEnd, titleVisibility: .visible) {
            Button(language.text("End this plan"), role: .destructive) {
                Task { if await desk.end(session) { close() } }
            }
            Button(language.text("Keep it"), role: .cancel) {}
        } message: {
            Text([language.text("Your answers, the coming days and your own recipes go with it. What you logged stays."),
                  isKeepingBoxes ? language.text("I no longer count your boxes then.") : nil].compactMap(\.self).joined(separator: " "))
        }
    }

    private func stop(_ title: String, _ text: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(language.text(title)).font(APEXFont.display(21, cap: 34)).accessibilityAddTraits(.isHeader)
            Text(language.text(text))
                .font(APEXFont.body(15, cap: 30))
                .foregroundStyle(PlateColor.words)
                .fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 10) { buttons() }
        }
        .plateGlass()
    }

    private var isKeepingBoxes: Bool { plan.batches?.contains { $0.boxes.contains { $0.gone == nil } } == true }

    private func back(_ name: String, _ edit: @escaping @MainActor @Sendable (MealPlan) -> MealPlan) -> some View {
        StackingRow(spacing: 12) {
            Text(name).font(APEXFont.body(16, weight: .semibold, cap: 32)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(language.text("Bring it back")) { Task { await desk.change(session, edit) } }.buttonStyle(PlateLink())
        }
    }

    @ViewBuilder private func sheet(_ page: Page) -> some View {
        let answers = Binding(get: { (changed ?? plan).answers }, set: { next in
            var now = changed ?? plan
            now.answers = next
            changed = now
        })
        switch page {
        case .cooking:
            PlateView(purpose: .change, plan: changed ?? plan, facts: table.facts, book: table.book, words: table.words,
                      today: session.data.accountDay(), simple: Binding { session.simplePick } set: { session.simplePick = $0 },
                      save: {
                          changed = $0
                          // The slider's last move is told once the page is gone, after `onDismiss`.
                          if self.page == nil { apply() }
                      },
                      log: { await desk.log(session, $0, named: $2, as: $1, on: $3) }, done: { self.page = nil },
                      prep: { prep = .choose(meal: $0, dish: $1) })
                .sheet(item: $prep) { PrepHome(desk: desk, table: table, start: $0).modifier(MealPlanMessage()) }
                .apexTaskSheet()
        case .tools:
            PlatePage(title: language.text("What's in your kitchen?"),
                      hint: language.text("Dishes you can cook with these come first. The others stay further down, with a small yellow sign."), opensAlone: true) {
                ToolTiles(has: answers.appliances, height: 104)
            }
        case .diet: PlatePage(title: language.text("What you eat"), opensAlone: true) { MealPlanDietQuestion(answers: answers, isTitled: false) }
        case .guests: PlatePage(title: language.text("Who else eats dinner?"), opensAlone: true) { MealPlanGuestQuestion(guests: answers.guests, isTitled: false) }
        case .recipes: MealPlanRecipes(desk: desk, table: table, plan: plan)
        case .guide: GuideView()
        }
    }

    private func apply() {
        guard let next = changed, let opened else { return }
        changed = nil
        let (today, facts, book) = (session.data.accountDay(), table.facts, table.book)
        guard next.answers != plan.answers else {
            // "Eat this tonight" changes one meal and no answer.
            if next.days != opened.days { Task { await desk.change(session) { PlanMerge.plan(from: opened, to: next, onto: $0, book: book) } } }
            return
        }
        Task {
            let before = session.mealPlan?.plan
            guard await desk.plan(session, { MealPlanFlow.answered($0, from: opened, to: next, today: today, facts, book) }),
                  let before, let now = session.mealPlan?.plan else { return }
            gone = PrepSay.gone(before, now, book, table.words, foods: session.planFoods)
            if !gone.isEmpty { UIAccessibility.post(notification: .announcement, argument: gone.joined(separator: " ")) }
        }
    }

    private func pause(_ days: Int) {
        let (today, facts, book) = (session.data.accountDay(), table.facts, table.book)
        Task {
            if await desk.plan(session, { MealPlanFlow.paused($0, today: today, days: days, facts, book) }) { dismiss() }
        }
    }

    private func endWeek() {
        let (today, facts, book) = (session.data.accountDay(), table.facts, table.book)
        Task {
            if await desk.plan(session, {
                var answers = $0.answers
                answers.week = false
                return MealPlanFlow.answered($0, answers, today: today, facts, book)
            }) { dismiss() }
        }
    }

    private func diet(_ answers: MealPlan.Answers) -> String {
        let name = MealPlanDietQuestion.diets.first { $0.0 == answers.diet }?.1 ?? "Everything"
        return answers.leaveOut.isEmpty ? name : "With what you leave out"
    }
}
