import SwiftUI

/// Other dishes for one meal, the ones that fit best first. A tap takes one, and the rest of the plan stays.
struct MealPlanSwap: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @Environment(\.plateLight) private var light
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var offers: [PlanDay.Offer]?
    /// A dish that lacks a tool, until the person says what they want to do.
    @State private var asks: Asked?
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let plan: MealPlan
    let spot: MealPlanFlow.Spot

    private struct Asked: Identifiable {
        let offer: PlanDay.Offer
        let missing: [String]
        var id: String { offer.planned.dish }
    }

    var body: some View {
        let names = MealPlanNames(plan, table.words)
        PlatePage(title: language.text("Take another dish"),
                  hint: plan.days[spot.day]?[spot.meal].map { language.format("In place of %@", names.dish($0.dish)) }, opensAlone: true) {
            if let offers {
                if offers.isEmpty {
                    Text(language.text("No other dish fits everything you told us. A second kitchen or a hidden food would open more."))
                        .font(APEXFont.body(16, cap: 32))
                        .foregroundStyle(PlateColor.words)
                        .plateGlass()
                }
                ToolOrder(dishes: offers.compactMap { PlanTools.cooked($0.planned.dish, plan, table.book) })
                LazyVStack(spacing: 12) {
                    ForEach(offers, id: \.planned.dish) { offer in
                        Button {
                            if let missing = offer.missing { asks = Asked(offer: offer, missing: missing) } else { take(offer) }
                        } label: { row(offer, names) }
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
        .sheet(item: $asks) { asked in
            PlateSheet {
                PlatePage(title: names.dish(asked.id)) {
                    NoToolCard(missing: asked.missing, anyway: { take(asked.offer) }, have: { take(asked.offer, with: $0) })
                } footer: {}
            }
            // Half a page ends before the second answer on the smallest phone.
            .apexTransientSheet(textSize.isAccessibilitySize ? .large : .fraction(0.66))
            .modifier(PlateRoomLight(light: light))
            .modifier(MealPlanMessage())
        }
        .task {
            let (plan, spot, facts, book) = (plan, spot, table.facts, table.book)
            offers = await Task.detached(priority: .userInitiated) { PlanDay.alternatives(plan, spot.day, spot.meal, facts, book) }.value
        }
    }

    private func row(_ offer: PlanDay.Offer, _ names: MealPlanNames) -> some View {
        let cooked = PlanTools.cooked(offer.planned.dish, plan, table.book)
        let minutes = MealPlanFlow.minutes(offer.planned, plan, table.book).map(PlateSay(words: table.words).time)
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(names.dish(offer.planned.dish)).font(APEXFont.display(19, weight: .semibold, cap: 32)).foregroundStyle(PlateColor.text)
                Text([minutes, language.format("%d kcal", Int(offer.totals.kcal.rounded())), language.format("%d g protein", Int(offer.totals.protein.rounded()))]
                    .compactMap(\.?.unbroken).joined(separator: language.language == .japanese ? "、" : ", "))
                    .font(APEXFont.body(14, cap: 28))
                    .foregroundStyle(PlateColor.soft)
                if let cooked { ToolLine(dish: cooked, isSigned: cooked.photo == nil) }
                if offer.hit == .cannot {
                    Text(language.text("A little off your numbers")).font(APEXFont.body(14, weight: .medium, cap: 28)).foregroundStyle(PlateColor.words)
                }
                PlateCautions(texts: table.cautions(offer.planned.foods))
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            DishPhoto(dish: offer.planned.dish, book: table.book, size: 72).toolSign(cooked, on: 72)
        }
        .plateGlass(padding: 16)
        .contentShape(Rectangle())
    }

    /// `tools` are at home after all. The rest of the week stays as it is with one more.
    private func take(_ offer: PlanDay.Offer, with tools: [String] = []) {
        let spot = spot
        asks = nil
        Task {
            if await desk.change(session, {
                var next = MealPlanFlow.swapped($0, spot, to: offer.planned)
                next.answers.appliances += tools.filter { !next.answers.appliances.contains($0) }
                return next
            }) { dismiss() }
        }
    }
}
