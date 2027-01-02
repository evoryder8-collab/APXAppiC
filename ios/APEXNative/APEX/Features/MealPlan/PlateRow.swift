import SwiftUI

/// All dishes of the kitchen at this stop, beside each other. The slider says how much cooking, and here the person says which dish.
struct PlateRow: View {
    private static let photo: CGFloat = 78

    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let model: PlateModel
    let say: PlateSay
    let openLibrary: () -> Void

    var body: some View {
        let dishes = model.row, onPlate = model.shown?.serving.dish.id, others = dishes.count { $0.id != onPlate }
        if !model.library.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                StackingRow(spacing: 12) {
                    Text(others > 0 ? language.format(PlateSay.more[model.shown?.serving.dish.stop ?? model.stop], others) : "")
                        .font(APEXFont.body(15, weight: .semibold, cap: 30))
                        .foregroundStyle(PlateColor.words)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityHidden(others == 0)
                    Button(action: openLibrary) {
                        HStack(spacing: 5) {
                            Text(language.text("All dishes"))
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(PlateLink())
                    .accessibilityIdentifier("plate-more")
                }
                if others > 0 {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 10) { ForEach(dishes) { dish($0, isOn: $0.id == onPlate) } }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .accessibilityIdentifier("plate-row")
                    // Another stop or kitchen starts at its first dish.
                    .id("\(model.stop) \(model.plan.answers.kitchens)")
                }
            }
            .sensoryFeedback(.selection, trigger: onPlate)
        }
    }

    private func dish(_ dish: Cookbook.Dish, isOn: Bool) -> some View {
        Button { model.pick(dish) } label: {
            VStack(spacing: 5) {
                DishPhoto(dish: dish.id, book: model.book, size: Self.photo)
                    .overlay { Circle().strokeBorder(light.glow, lineWidth: 3).padding(-4).opacity(isOn ? 1 : 0) }
                    .toolSign(dish, on: Self.photo)
                    .padding(4)
                Text(say.dish(dish))
                    .font(APEXFont.body(12.5, weight: .semibold, cap: 20))
                    .foregroundStyle(PlateColor.text)
                    .lineLimit(3, reservesSpace: true)
                Text(say.time(dish.work)).font(APEXFont.body(12.5, weight: .medium, cap: 20)).foregroundStyle(PlateColor.soft).lineLimit(1)
            }
            .multilineTextAlignment(.center)
            .frame(width: 108)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("plate-row-\(dish.id)")
    }
}
