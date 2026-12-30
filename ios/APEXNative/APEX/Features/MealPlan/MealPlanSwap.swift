import SwiftUI

/// Other dishes for one meal, the ones that fit best first. A tap takes one, and the rest of the plan stays.
struct MealPlanSwap: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State private var offers: [PlanDay.Offer]?
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let plan: MealPlan
    let spot: MealPlanFlow.Spot

    var body: some View {
        let names = MealPlanNames(plan, table.words)
        MealPlanPage(title: language.text("Take another dish"),
                     hint: plan.days[spot.day]?[spot.meal].map { language.format("In place of %@", names.dish($0.dish)) }) {
            if let offers {
                if offers.isEmpty {
                    Text(language.text("No other dish fits everything you told us. A second kitchen or a hidden food would open more."))
                        .font(APEXFont.body(16, cap: 32))
                        .foregroundStyle(PlateColor.words)
                        .mealPlanGlass()
                }
                LazyVStack(spacing: 12) {
                    ForEach(offers, id: \.planned.dish) { offer in
                        Button { take(offer) } label: { row(offer, names) }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("meal-plan-offer")
                    }
                }
            } else {
                ProgressView().tint(PlateColor.text).frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        .task {
            let (plan, spot, facts, book) = (plan, spot, table.facts, table.book)
            offers = await Task.detached(priority: .userInitiated) { PlanDay.alternatives(plan, spot.day, spot.meal, facts, book) }.value
        }
    }

    private func row(_ offer: PlanDay.Offer, _ names: MealPlanNames) -> some View {
        let minutes = MealPlanFlow.minutes(offer.planned, table.book).map(PlateSay(words: table.words).time)
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(names.dish(offer.planned.dish)).font(APEXFont.display(19, weight: .semibold, cap: 32)).foregroundStyle(PlateColor.text)
                Text([minutes, language.format("%d kcal", Int(offer.totals.kcal.rounded())), language.format("%d g protein", Int(offer.totals.protein.rounded()))]
                    .compactMap(\.?.unbroken).joined(separator: language.language == .japanese ? "、" : ", "))
                    .font(APEXFont.body(14, cap: 28))
                    .foregroundStyle(PlateColor.soft)
                if offer.hit == .cannot {
                    Text(language.text("A little off your numbers")).font(APEXFont.body(14, weight: .medium, cap: 28)).foregroundStyle(PlateColor.words)
                }
                MealPlanCaution(foods: offer.planned.foods, table: table)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            DishPhoto(dish: offer.planned.dish, book: table.book, size: 72)
        }
        .mealPlanGlass(padding: 16)
        .contentShape(Rectangle())
    }

    private func take(_ offer: PlanDay.Offer) {
        let spot = spot
        Task {
            if await desk.change(session, { MealPlanFlow.swapped($0, spot, to: offer.planned) }) { dismiss() }
        }
    }
}
