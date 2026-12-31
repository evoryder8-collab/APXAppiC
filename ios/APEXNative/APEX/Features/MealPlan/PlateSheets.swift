import SwiftUI

/// Everything that opens over the plate.
struct PlateSheets: View {
    let sheet: PlateView.Sheet
    let model: PlateModel
    let say: PlateSay
    @Binding var advantage: Int
    let log: PlateView.Log
    let take: (MealPlan.Dish) -> Void

    var body: some View {
        switch sheet {
        case .ingredients:
            if let dish = model.shown?.serving.dish {
                PlateSheet { PlateIngredients(dish: dish, model: model, say: say, log: log, take: take) }.apexTaskSheet()
            }
        case .dishes: PlateSheet { PlateDishes(model: model, say: say, log: log, take: take) }.apexTaskSheet()
        case .moods:
            PlateSheet {
                PlateMoods(moods: { await model.moods() }, plain: {
                    var next = model.simple
                    next.isOn = true
                    model.choose(simple: next)
                }) { mood in Task { await model.recommend(mood, seen: model.shown.map { [$0.serving.dish.id] } ?? []) } }
            }
            .apexTransientSheet(.fraction(0.76))
        case .eater: PlateSheet { PlateEater(model: model, say: say) }.apexTransientSheet(.fraction(0.76))
        case .equipment: PlateSheet { PlateEquipment(model: model) }.apexTransientSheet(.fraction(0.86))
        case .simple: PlateSheet { PlateSimpleParts(model: model, say: say) }.apexTaskSheet()
        case .advantage: PlateSheet { PlateAdvantage(index: $advantage) }.apexTaskSheet()
        }
    }
}

/// "Recommend me" asks one question with at most six answers. The ones that fit are worked out while the sheet comes up.
struct PlateMoods: View {
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State private var moods: [String] = []
    let find: () async -> [String]
    /// Without it nobody is asked for "Something plain".
    var plain: (() -> Void)?
    let choose: (String?) -> Void

    init(moods: @escaping () async -> [String], plain: (() -> Void)? = nil, choose: @escaping (String?) -> Void) { (find, self.plain, self.choose) = (moods, plain, choose) }

    private static let names = [
        "soup": "Soup", "fresh": "Something fresh", "grill": "From the grill", "hearty": "Something hearty", "sweet": "Something sweet",
        "savoury": "Something savoury",
    ]

    var body: some View {
        PlatePage(title: language.text("What do you feel like?"), kicker: language.text("Recommend me")) {
            VStack(spacing: 10) {
                Button(language.text("Surprise me")) { pick(nil) }
                    .buttonStyle(PlateAnswer(isMain: true))
                    .accessibilityIdentifier("plate-mood-any")
                if let plain {
                    Button(language.text("Something plain")) {
                        plain()
                        dismiss()
                    }
                    .buttonStyle(PlateAnswer())
                    .accessibilityIdentifier("plate-mood-plain")
                }
                ForEach(moods, id: \.self) { mood in
                    Button(language.text(Self.names[mood] ?? mood)) { pick(mood) }
                        .buttonStyle(PlateAnswer())
                        .accessibilityIdentifier("plate-mood-\(mood)")
                }
            }
        } footer: {}
        .task {
            let found = await find()
            withAnimation(APEXMotion.calm) { moods = found }
        }
    }

    private func pick(_ mood: String?) {
        choose(mood)
        dismiss()
    }
}

private struct PlateAnswer: ButtonStyle {
    @Environment(\.plateLight) private var light
    var isMain = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        configuration.label
            .font(APEXFont.body(19, weight: .semibold, cap: 34))
            .multilineTextAlignment(.leading)
            .foregroundStyle(isMain ? PlateColor.onLight : PlateColor.text)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background {
                shape.fill(isMain ? AnyShapeStyle(light.glow) : AnyShapeStyle(.white.opacity(0.09)))
                PlateEdge(shape: shape, top: isMain ? 0.7 : 0.38)
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct PlateEquipment: View {
    @State private var language = LanguageState.shared
    @State private var has: [String]
    let model: PlateModel

    init(model: PlateModel) {
        self.model = model
        _has = State(initialValue: model.plan.answers.appliances)
    }

    var body: some View {
        PlatePage(title: language.text("What's in your kitchen?")) {
            Text(language.text("Dishes you can cook with these come first. The others stay further down, with a small yellow sign."))
                .font(APEXFont.body(15, weight: .medium, cap: 32))
                .foregroundStyle(PlateColor.soft)
                .fixedSize(horizontal: false, vertical: true)
            ToolTiles(has: $has, height: 84).padding(.top, 14)
        } footer: {}
        // One new week is enough for five taps.
        .onDisappear { if Set(has) != Set(model.plan.answers.appliances) { model.choose(appliances: has) } }
    }
}

/// One of the fifteen things hardly anyone knows.
struct PlateAdvantage: View {
    @State private var language = LanguageState.shared
    @Binding var index: Int

    var body: some View {
        let all = Guide.of(language.language).advantages
        if !all.isEmpty {
            let tip = all[index % all.count]
            PlatePage(title: tip.name, kicker: language.text("Unfair advantage")) {
                Text(tip.text).font(APEXFont.body(17, weight: .medium, cap: 36)).lineSpacing(4).foregroundStyle(PlateColor.words)
                part("What to do", tip.todo)
                part("What you get", tip.get)
                part("One more thing", tip.more)
                part("Careful", tip.careful)
            } footer: {
                Button(language.text("Next tip")) { index += 1 }.buttonStyle(PlateButton(isMain: false, isWide: true))
            }
            .id(tip.id)
        }
    }

    @ViewBuilder
    private func part(_ title: String, _ text: String?) -> some View {
        if let text {
            PlateHeading(text: title)
            Text(text).font(APEXFont.body(16, weight: .medium, cap: 34)).lineSpacing(3).foregroundStyle(PlateColor.words)
        }
    }
}
