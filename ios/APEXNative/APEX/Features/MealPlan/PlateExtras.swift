import SwiftUI

/// A tip like a friend gives one, the one thing hardly anyone knows, and what the kitchen has.
struct PlateExtras: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let model: PlateModel
    let say: PlateSay
    @Binding var tip: Int
    let advantage: Int
    let open: (PlateView.Sheet) -> Void

    static let appliances = ["kettle", "microwave", "hob", "oven", "grill", "air_fryer", "rice_cooker", "blender"]
    static let names = [
        "kettle": "Kettle", "microwave": "Microwave", "hob": "Hob", "oven": "Oven", "grill": "Grill", "air_fryer": "Air fryer",
        "rice_cooker": "Rice cooker", "blender": "Blender",
    ]

    var body: some View {
        VStack(spacing: 12) {
            if let tips = say.words.tips[model.plan.answers.kitchens.first ?? ""], !tips.isEmpty {
                Button { tip += 1 } label: {
                    Text(tips[tip % tips.count])
                        .font(APEXFont.body(16, weight: .medium, cap: 34))
                        .foregroundStyle(PlateColor.text)
                        .multilineTextAlignment(.leading)
                        .contentTransition(.opacity)
                        .animation(APEXMotion.calm, value: tip)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 12)
                        // The low corner on the left is where the friend stands.
                        .background(.white.opacity(0.1), in: UnevenRoundedRectangle(topLeadingRadius: 21, bottomLeadingRadius: 6, bottomTrailingRadius: 21, topTrailingRadius: 21, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityHint(language.text("Next tip"))
                .accessibilityIdentifier("plate-tip")
            }
            let advantages = Guide.of(language.language).advantages
            if !advantages.isEmpty {
                let one = advantages[advantage % advantages.count]
                Button { open(.advantage) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("Unfair advantage")).font(APEXFont.body(13.5, weight: .bold, cap: 28)).foregroundStyle(light.tint)
                        GuideTitle(text: one.name, size: 20).foregroundStyle(PlateColor.text)
                        Text(one.hook).font(APEXFont.body(14.5, weight: .medium, cap: 32)).foregroundStyle(PlateColor.words)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(17)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                        shape.fill(LinearGradient(colors: [light.warm.opacity(0.3), light.deep.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        PlateEdge(shape: shape, top: 0.5)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("plate-advantage")
            }
            Button { open(.equipment) } label: {
                HStack(spacing: 5) {
                    Text(equipment)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).accessibilityHidden(true)
                }
            }
            .buttonStyle(PlateLink())
            .accessibilityIdentifier("plate-equipment")
        }
    }

    private var equipment: String {
        let has = Self.appliances.filter(model.plan.answers.kitchen.contains).compactMap { Self.names[$0] }
        guard !has.isEmpty else { return language.text("What is in your kitchen?") }
        let keepsCapital = language.language == .german || language.language == .swissGerman
        return language.format("Your kitchen has %@", say.list(has.map { keepsCapital ? language.text($0) : language.lowercased($0) }))
    }
}
