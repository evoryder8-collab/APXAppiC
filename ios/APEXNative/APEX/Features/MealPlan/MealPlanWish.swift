import SwiftUI

/// What somebody wants from the plan. Whoever cooks once is not handed a week.
enum MealPlanWish: Equatable {
    case one(String), pot(String), week

    var meal: String? {
        switch self {
        case .one(let meal), .pot(let meal): meal
        case .week: nil
        }
    }
}

/// "What would you like to cook?" One meal, one pot for days, or the whole week. The first two ask for which meal right there.
struct MealPlanWishes: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let facts: PlanFacts
    let today: String
    @Binding var wish: MealPlanWish?

    var body: some View {
        let meals = PlanGoal.inTime(facts).map(\.meal), pots = MealPrep.meals.filter(facts.enabled.contains), next = wish?.meal ?? MealPlanFlow.nextMain(today, facts)
        VStack(spacing: 12) {
            answer("fork.knife", "One meal", "Pick one dish and cook it once", "one", meals, MealPlanWish.one, next)
            if !pots.isEmpty {
                answer("square.stack.3d.up", "Cook once, eat for days", "Up to 7 meals from one pot, and nothing to remember", "pot", pots, MealPlanWish.pot, next)
            }
            answer("calendar", "My whole week", "Every meal planned, and it goes on by itself", "week", [], { _ in .week }, "")
        }
        .sensoryFeedback(.selection, trigger: wish)
    }

    private func answer(_ symbol: String, _ title: String, _ detail: String, _ name: String, _ meals: [String], _ make: @escaping (String) -> MealPlanWish, _ next: String) -> some View {
        let isOn = switch (wish, name) {
        case (.one, "one"), (.pot, "pot"), (.week, "week"): true
        default: false
        }
        return VStack(alignment: .leading, spacing: 12) {
            Button { choose(make(meals.contains(next) ? next : meals.last ?? "")) } label: {
                HStack(spacing: 14) {
                    Image(systemName: symbol)
                        .font(APEXFont.body(20, weight: .semibold, cap: 30))
                        .foregroundStyle(light.glow)
                        .frame(width: 34)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.text(title)).font(APEXFont.body(18, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text)
                        Text(language.text(detail)).font(APEXFont.body(14.5, cap: 30)).foregroundStyle(PlateColor.soft)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    MealPlanTick(isOn: isOn, tint: light.warm)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityIdentifier("meal-plan-wish-\(name)")
            if isOn, meals.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text(language.text("Which meal?")).font(APEXFont.body(15, weight: .semibold, cap: 30)).foregroundStyle(PlateColor.words)
                    FlowLayout {
                        ForEach(meals, id: \.self) { meal in
                            Button(language.text(MealBlocks.label(for: meal))) { choose(make(meal)) }
                                .buttonStyle(PlateChip(isChosen: wish?.meal == meal))
                                .accessibilityAddTraits(wish?.meal == meal ? .isSelected : [])
                                .accessibilityIdentifier("meal-plan-wish-\(meal)")
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .plateGlass(padding: 16)
    }

    private func choose(_ next: MealPlanWish) { withAnimation(reduceMotion ? nil : APEXMotion.calm) { wish = next } }
}
