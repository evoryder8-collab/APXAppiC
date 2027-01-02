import SwiftUI

/// The pot that waits to be cooked: what it takes, the way to the shop, and the way to the stove.
struct PrepPot: View {
    @Environment(AppSession.self) private var session
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var asksToDrop = false
    let batch: MealPlan.Batch
    let plan: MealPlan
    let book: Cookbook
    let words: Cookbook.Words
    /// Nil for a dish whose steps nobody wrote down.
    let dinner: CookDinner?
    let close: () -> Void
    let shop: () -> Void
    let cook: (CookDinner) -> Void
    let cooked: () -> Void
    let drop: () -> Void

    var body: some View {
        let today = session.data.accountDay(), names = MealPlanNames(plan, words, foods: session.planFoods), say = PlateSay(words: words), name = names.dish(batch.dish)
        let stove = Cooking.shared.flatMap { MealPrep.onStove(batch, plan, book, $0) }, count = batch.mine.count
        GeometryReader { room in
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 4) {
                        GuideTitle(text: name, size: name.count > 58 ? 20 : name.count > 30 ? 23 : 27).accessibilityAddTraits(.isHeader)
                        Text(language.format("%1$@ from one pot: %2$@", PrepSay(meal: batch.meal).number(count), MealPlanNames.day(batch.day, today: today)))
                            .font(APEXFont.body(16, weight: .semibold, cap: 32))
                            .foregroundStyle(light.tint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 44) // the cross stands beside it
                    DishPhoto(dish: batch.dish, book: book, size: min(room.size.width * 0.6, max(120, room.size.height * 0.28), 280))
                        .shadow(color: .black.opacity(0.5), radius: 24, y: 16)
                    if let stove {
                        VStack(spacing: 1) {
                            PlateNumber(text: say.time(stove.dish.work), value: stove.dish.work)
                            if stove.dish.wait > stove.dish.work + 10 {
                                Text(language.format("once, ready in %@", say.time(stove.dish.wait))).font(APEXFont.body(13.5, weight: .medium, cap: 28)).foregroundStyle(PlateColor.soft)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    PlateCautions(texts: book.cautions(of: (batch.portions["me"] ?? []).map(\.food)).compactMap { words.cautions?[$0] })
                    MealPlanRow(symbol: "basket", title: language.text("Shopping list"), detail: language.text("The whole pot is on it"), action: shop)
                        .plateGlass(padding: 16)
                        .accessibilityIdentifier("prep-shopping")
                    if let stove { foods(stove.foods, stove.fresh, names) }
                    Button(language.text("Not this one after all")) { asksToDrop = true }.buttonStyle(PlateLink()).accessibilityIdentifier("prep-drop")
                }
                .frame(maxWidth: 560)
                .apexPageMargins()
                .padding(.top, 28)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) { MealPlanClose(action: close).padding(.trailing, 16).padding(.top, 20) }
            }
            .scrollIndicators(.hidden)
            .plateFade(below: 12)
            .accessibilityIdentifier("prep-pot")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PlateFooter {
                if let dinner { Button(words.cook["now"] ?? "") { cook(dinner) }.accessibilityIdentifier("prep-cook-now") }
                Button(language.text("It's cooked"), action: cooked)
                    .buttonStyle(PlateButton(isMain: dinner == nil, isWide: true))
                    .accessibilityIdentifier("prep-cooked")
            }
        }
        .confirmationDialog(language.text("Take this pot out of the plan?"), isPresented: $asksToDrop, titleVisibility: .visible) {
            Button(language.text("Take it out"), role: .destructive, action: drop)
            Button(language.text("Keep it"), role: .cancel) {}
        } message: { Text(language.text(plan.answers.week == false ? "Its foods leave the shopping list." : "Its foods leave the shopping list, and other dishes come back into your week.")) }
    }

    /// For whoever cooks without the steps.
    private func foods(_ foods: [MealPlan.Portion], _ fresh: [String], _ names: MealPlanNames) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(language.text("Into the pot")).font(APEXFont.display(20, cap: 34)).accessibilityAddTraits(.isHeader)
            ForEach(foods, id: \.food) { each in
                StackingRow(alignment: .firstTextBaseline, spacing: 10) {
                    Text(names.food(each.food)).font(APEXFont.body(16, weight: .medium, cap: 32)).foregroundStyle(PlateColor.text).frame(maxWidth: .infinity, alignment: .leading)
                    Text(names.amount(each.food, each.grams, book)).font(APEXFont.body(15, weight: .semibold, cap: 30)).foregroundStyle(PlateColor.soft)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            if !fresh.isEmpty { PlateLine(symbol: "leaf", text: language.format("Not in the boxes, but fresh on the day: %@", names.list(fresh))) }
        }
        .plateGlass()
    }
}
