import SwiftUI

/// The door to the meal plan on the Simple page and under Nutrition, and once a plan runs the next meal of it. Without a daily
/// target, or for someone under 19, there is no plan and no card.
struct MealPlanCard: View {
    enum Place { case simple, nutrition }

    private struct Inputs: Equatable {
        let revision: UInt64
        let language: AppLanguage
        let isRead: Bool
    }

    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var desk = MealPlanDesk()
    @State private var isAway = false
    @State private var isOpen = false
    let place: Place
    /// The day the page shows. The card is about now, so another day has none.
    let date: Date
    /// The distance to what stands above, which goes when there is no card.
    let gap: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            if let stored = session.mealPlan, let table = desk.table, session.coachClientPolicy.canUseNutrition,
               date.apexDateKey == session.data.accountDay() {
                Group {
                    if let plan = stored.plan {
                        VStack(spacing: 15) {
                            // Without the Simple page they stand here.
                            if place == .simple || session.interfaceMode != .simple {
                                BoxesCard(desk: desk, table: table, plan: plan, light: light(plan.answers.kitchens.first, table))
                            }
                            running(plan, table)
                        }
                    } else if stored.isKnown, !stored.needsNewerApp, !isAway {
                        door(stored, table)
                    } else if place == .nutrition {
                        row(table)
                    }
                }
                .padding(.top, gap)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: Inputs(revision: session.dataRevision, language: language.language, isRead: session.mealPlan != nil)) {
            isAway = session.planMark(.cardAway) != nil
            await desk.look(session)
        }
        .fullScreenCover(isPresented: $isOpen) { MealPlanHome() }
    }

    private func door(_ stored: StoredPlan, _ table: MealPlanDesk.Table) -> some View {
        let goal = table.facts.goal, kitchen = MealPlan.draft(for: goal, in: language.language, seed: 1).answers.kitchens.first
        // The main dinner of the kitchen. Breakfasts and lunches have photos too.
        let dish = kitchen.flatMap { kitchen in table.book.dishes.first { $0.photo == "\(kitchen)-1" }?.id }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                Text(language.format("Your day is %1$@ kcal with %2$@ g protein. Let's make it easy to eat.",
                                     MealPlanNames.number(goal.kcal), MealPlanNames.number(goal.protein)))
                    .font(APEXFont.display(23, weight: .bold, cap: 32))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    session.setPlanMark(.cardAway, "yes")
                    withAnimation(reduceMotion ? nil : .snappy) { isAway = true }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(PlateColor.soft)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, -10)
                .padding(.trailing, -12)
                .accessibilityLabel(language.text("Put this card away"))
                .accessibilityIdentifier("meal-plan-card-away")
            }
            Text(language.text("One meal, one pot for days or your whole week"))
                .font(APEXFont.body(16, weight: .medium, cap: 30))
                .foregroundStyle(PlateColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, hasRoom ? 60 : 0)
            Text(language.text(stored.allowed ? "Part of the paid plan. Free during the beta." : "Part of the paid plan. Your first day is free to see."))
                .font(APEXFont.body(15, cap: 28))
                .foregroundStyle(PlateColor.words)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, hasRoom ? 110 : 0)
            Button(language.text("Make it easy")) { isOpen = true }
                .buttonStyle(PlateButton())
                .accessibilityIdentifier("meal-plan-door")
        }
        .modifier(MealPlanWindow(light: light(kitchen, table), dish: hasRoom ? dish : nil, book: table.book))
    }

    private func running(_ plan: MealPlan, _ table: MealPlanDesk.Table) -> some View {
        let today = session.data.accountDay(), next = MealPlanFlow.next(session.shownPlan(table.book) ?? plan, today: today, table.facts)
        let meal = next.flatMap { session.plannedMeal($0.meal, on: $0.day, table.book, table.words) }, hasWeek = plan.answers.week != false
        return Button { isOpen = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                if let meal {
                    Text(line(meal, today, table)).font(APEXFont.body(15, weight: .semibold, cap: 28)).foregroundStyle(PlateColor.words)
                    Text(meal.name).font(APEXFont.display(23, weight: .bold, cap: 32))
                        .padding(.trailing, hasRoom ? 100 : 0)
                    Text([meal.from ?? meal.minutes.map(PlateSay(words: table.words).time), language.format("%d kcal", meal.kcal), language.format("%d g protein", meal.protein)]
                        .compactMap(\.?.unbroken).joined(separator: language.language == .japanese ? "、" : ", "))
                        .font(APEXFont.body(15, cap: 28))
                        .foregroundStyle(PlateColor.words)
                        .padding(.trailing, hasRoom ? 100 : 0)
                } else if !hasWeek {
                    Text(language.text("What would you like to cook?")).font(APEXFont.display(23, weight: .bold, cap: 32))
                    Text(language.text("One meal, one pot for days or your whole week")).font(APEXFont.body(15, cap: 28)).foregroundStyle(PlateColor.words)
                }
                Label(language.text(hasWeek ? "Your week" : "Your meals"), systemImage: "calendar")
                    .font(APEXFont.body(15, weight: .semibold, cap: 28))
                    .foregroundStyle(light(plan.answers.kitchens.first, table).tint)
                    .padding(.top, 6)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(MealPlanWindow(light: light(plan.answers.kitchens.first, table), dish: hasRoom ? meal?.dish : nil, book: table.book))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("meal-plan-next")
    }

    /// The way in for whoever put the card away, and for a plan this phone cannot show yet: the page behind it says why.
    private func row(_ table: MealPlanDesk.Table) -> some View {
        Button { isOpen = true } label: {
            GlassCard(radius: 24, padding: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "fork.knife").font(APEXFont.body(17, weight: .semibold, cap: 28)).foregroundStyle(APEXColor.teal).accessibilityHidden(true)
                    Text(language.text("Meal plan")).font(APEXFont.body(17, weight: .semibold, cap: 32)).foregroundStyle(APEXColor.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(APEXColor.secondaryInk).accessibilityHidden(true)
                }
                .frame(minHeight: 28)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("meal-plan-row")
    }

    private var hasRoom: Bool { textSize < .accessibility1 }

    /// "Dinner, 18:30", with the day in front when it is not today.
    private func line(_ meal: PlannedMeal, _ today: String, _ table: MealPlanDesk.Table) -> String {
        [meal.day == today ? nil : MealPlanNames.day(meal.day, today: today), language.text(MealBlocks.label(for: meal.meal)),
         table.facts.meals.first { $0.meal == meal.meal }?.time].compactMap(\.self).joined(separator: ", ")
    }

    private func light(_ kitchen: String?, _ table: MealPlanDesk.Table) -> PlateLight { PlateLight(table.book.kitchens.first { $0.id == kitchen }) }
}

/// A window from the light app into the dark room of the plan, with a dinner standing in its corner.
struct MealPlanWindow: ViewModifier {
    let light: PlateLight
    let dish: String?
    let book: Cookbook

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        content
            .foregroundStyle(PlateColor.text)
            .padding(20)
            .background(alignment: .bottomTrailing) {
                if let dish {
                    DishPhoto(dish: dish, book: book, size: 150).shadow(color: .black.opacity(0.55), radius: 18, y: 12).offset(x: 34, y: 34)
                }
            }
            .background {
                ZStack {
                    PlateColor.night
                    LinearGradient(colors: [light.warm.opacity(0.55), light.deep.opacity(0.3), light.deep.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .clipShape(shape)
            .overlay { PlateEdge(shape: shape, top: 0.5) }
            .shadow(color: light.deep.opacity(0.28), radius: 20, y: 12)
            .environment(\.plateLight, light)
            .environment(\.colorScheme, .dark)
    }
}
