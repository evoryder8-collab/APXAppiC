import SwiftUI

/// "Your plan is ready", with the next meal first: at five in the afternoon that is dinner.
struct MealPlanReady: View {
    @Environment(AppSession.self) private var session
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let plan: MealPlan
    let showCards: () -> Void
    let openWeek: () -> Void

    private static let starts = ["breakfast": "Start with breakfast", "lunch": "Start with lunch", "snack": "Start with your snack", "dinner": "Start with dinner"]

    var body: some View {
        let today = session.data.accountDay()
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PlateHead(title: language.text("Your plan is ready"),
                              hint: session.mealPlan?.allowed == false ? language.text("The other days are part of the paid plan.")
                                  : language.format("%d days, and it goes on by itself.", MealPlanFlow.daysAhead(plan, today: today).count))
                if let spot = MealPlanFlow.next(session.shownPlan(table.book) ?? plan, today: today, table.facts), let meal = session.plannedMeal(spot.meal, on: spot.day, table.book, table.words) {
                    first(meal, today)
                }
                MealPlanNotes(desk: desk, table: table, plan: plan)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .apexPageMargins()
            .padding(.top, 44)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .plateFade()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PlateFooter {
                Button(language.text("Show me how it works"), action: showCards)
                    .buttonStyle(PlateButton(isWide: true))
                    .accessibilityIdentifier("meal-plan-cards")
                Button(language.text("Go to my week"), action: openWeek)
                    .buttonStyle(PlateLink())
                    .accessibilityIdentifier("meal-plan-week")
            }
        }
    }

    private func first(_ meal: PlannedMeal, _ today: String) -> some View {
        let start = language.text(Self.starts[meal.meal] ?? "Start with your evening meal")
        return VStack(spacing: 14) {
            Text(meal.day == today ? start : MealPlanNames.day(meal.day, today: today) + ", " + language.text(MealBlocks.label(for: meal.meal)))
                .font(APEXFont.body(17, weight: .semibold, cap: 32))
                .foregroundStyle(light.tint)
            DishPhoto(dish: meal.dish, book: table.book, size: 210).shadow(color: .black.opacity(0.5), radius: 22, y: 16)
            Text(meal.name)
                .font(APEXFont.display(25, weight: .bold, cap: 36))
                .fixedSize(horizontal: false, vertical: true)
            MealPlanFigures(meal: meal)
            if let cooked = PlanTools.cooked(meal.dish, plan, table.book) { ToolLine(dish: cooked, isSigned: true, opens: true) }
            PlateCautions(texts: table.cautions(meal.portions))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .plateGlass(padding: 22)
        .accessibilityElement(children: .combine)
    }
}

/// Minutes, calories and protein of one meal, in the light of its kitchen.
struct MealPlanFigures: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let meal: PlannedMeal

    var body: some View {
        TileRow(spacing: 18) {
            if let minutes = meal.minutes { figure("\(minutes)", "min") }
            figure(MealPlanNames.number(Double(meal.kcal)), "kcal")
            figure(MealPlanNames.number(Double(meal.protein)), "g protein")
        }
    }

    private func figure(_ number: String, _ unit: String) -> some View {
        VStack(spacing: 0) {
            Text(number).font(APEXFont.display(30, weight: .heavy, cap: 40)).foregroundStyle(light.glow)
            Text(language.text(unit)).font(APEXFont.body(14, weight: .medium, cap: 28)).foregroundStyle(PlateColor.soft)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// What the plan could not do, and what it leaves to the person: one sentence for each, never a list of failures.
struct MealPlanNotes: View {
    @State private var language = LanguageState.shared
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let plan: MealPlan
    @Environment(AppSession.self) private var session

    var body: some View {
        let given = MealPlanLimitWords.most(desk.gaveWay, from: session.data.accountDay()), half = MealPlanFlow.halfADay(table.facts)
        if given != nil || half != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let given {
                    PlateLine(symbol: given.limit == .variety ? "arrow.triangle.2.circlepath" : "scalemass",
                                 text: MealPlanLimitWords.sentence(given, today: session.data.accountDay()), topic: "limits")
                }
                if let half {
                    PlateLine(symbol: "circle.lefthalf.filled", text: language.format("%@ is half your day. The rest is yours.", language.text(MealBlocks.label(for: half))))
                }
            }
            .plateGlass(padding: 14)
        }
    }
}
