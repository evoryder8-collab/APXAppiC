import SwiftUI

/// Keeps the dinner in sight while someone goes through the kitchens further down. A tap leads back up to the plate.
struct PlateSmall: View {
    @State private var language = LanguageState.shared
    let dinner: PlateDinner
    let book: Cookbook
    let say: PlateSay
    var recipes: [MealPlan.Recipe] = []
    let goUp: () -> Void

    var body: some View {
        let dish = dinner.serving.dish, shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        Button(action: goUp) {
            HStack(spacing: 12) {
                DishPhoto(dish: dish.id, book: book, size: 62).toolSign(dish, on: 62, isAlone: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(say.dish(dish, recipes: recipes)).font(APEXFont.body(16, weight: .semibold, cap: 22)).foregroundStyle(PlateColor.text)
                    Text(say.factLines(dish, dinner.serving.totals).first ?? "").font(APEXFont.body(13.5, weight: .medium, cap: 20)).foregroundStyle(PlateColor.soft)
                }
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(dish.id)
                .transition(.opacity)
                Image(systemName: "chevron.up").font(.system(size: 13, weight: .bold)).foregroundStyle(PlateColor.soft).accessibilityHidden(true)
            }
            .padding(.leading, 8)
            .padding(.trailing, 18)
            .padding(.vertical, 6)
            .frame(minHeight: 74)
            .background {
                shape.fill(PlateColor.night.opacity(0.55)).background(.ultraThinMaterial, in: shape).shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                PlateEdge(shape: shape)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .animation(APEXMotion.calm, value: dish.id)
        .accessibilityHint(language.text("Back to the plate"))
        .accessibilityIdentifier("plate-small")
    }
}
