import SwiftUI

/// Everything that opens over the plate.
struct PlateSheets: View {
    let sheet: PlateView.Sheet
    let model: PlateModel
    let say: PlateSay
    @Binding var advantage: Int
    let log: ([MealPlan.Portion], _ meal: String) -> Void
    let take: (MealPlan.Dish) -> Void

    var body: some View {
        switch sheet {
        case .ingredients:
            if let dish = model.shown?.serving.dish {
                PlateSheet { PlateIngredients(dish: dish, model: model, say: say, log: log, take: take) }.apexTaskSheet()
            }
        case .dishes: PlateSheet { PlateDishes(model: model, say: say, log: log, take: take) }.apexTaskSheet()
        case .moods: PlateSheet { PlateMoods(model: model) }.apexTransientSheet(.fraction(0.76))
        case .eater: PlateSheet { PlateEater(model: model, say: say) }.apexTransientSheet(.fraction(0.76))
        case .equipment: PlateSheet { PlateEquipment(model: model) }.apexTransientSheet()
        case .advantage: PlateSheet { PlateAdvantage(index: $advantage) }.apexTaskSheet()
        }
    }
}

/// The dark glass every sheet of the plan stands on.
struct PlateSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(language.text("Close")) { dismiss() }.accessibilityIdentifier("plate-close")
                    }
                }
        }
        .foregroundStyle(PlateColor.text)
        .presentationBackground { PlateBackdrop(light: light, stop: 0) }
    }
}

/// A page inside of one: its name large, its words, and at the bottom what leads on.
struct PlatePage<Content: View, Footer: View>: View {
    let title: String
    var kicker: String?
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PlateHead(title: title, kicker: kicker)
                content
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .modifier(PlateUnderBar())
        .safeAreaInset(edge: .bottom, spacing: 0) { PlateSheetEnd { footer } }
        .navigationBarTitleDisplayMode(.inline)
        .background { PlatePageGround() }
    }
}

/// What scrolls fades out before it reaches the buttons at the top, so nothing stands behind "Close".
struct PlateUnderBar: ViewModifier {
    func body(content: Content) -> some View {
        content.mask {
            GeometryReader { room in
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: UnitPoint(x: 0.5, y: 0.8), endPoint: .bottom).frame(height: room.safeAreaInsets.top + 8)
                    Color.black
                }
                .ignoresSafeArea()
            }
        }
    }
}

struct PlateHead: View {
    @Environment(\.plateLight) private var light
    let title: String
    var kicker: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let kicker { Text(kicker).font(APEXFont.body(14.5, weight: .bold, cap: 30)).foregroundStyle(light.tint) }
            GuideTitle(text: title, size: title.count > 40 ? 23 : 28).accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 14)
    }
}

/// A pushed page is as dark as the first one. A navigation stack would lay its own black behind it.
struct PlatePageGround: View {
    @Environment(\.plateLight) private var light

    var body: some View { PlateBackdrop(light: light, stop: 0) }
}

/// The buttons at the bottom, above whatever scrolls beneath them.
struct PlateSheetEnd<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 9) { content }
            .buttonStyle(PlateButton(isWide: true))
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background {
                LinearGradient(colors: [PlateColor.night.opacity(0), PlateColor.night], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
    }
}

struct PlateHeading: View {
    @State private var language = LanguageState.shared
    let text: String

    var body: some View {
        Text(language.text(text)).font(APEXFont.display(19, cap: 34)).accessibilityAddTraits(.isHeader).padding(.top, 22).padding(.bottom, 4)
    }
}

/// One question with a few answers beside each other.
struct PlateChoice<Value: Hashable>: View {
    @State private var language = LanguageState.shared
    let options: [(value: Value, name: String)]
    let chosen: Value
    let choose: (Value) -> Void

    var body: some View {
        PlateWrap(isCentred: false) {
            ForEach(options, id: \.value) { each in
                Button(language.text(each.name)) { choose(each.value) }
                    .buttonStyle(PlateChip(isChosen: each.value == chosen))
                    .accessibilityAddTraits(each.value == chosen ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
    }
}

// MARK: - The small ones

/// "Recommend me" asks one question with at most five answers. The ones that fit are worked out while the sheet comes up.
struct PlateMoods: View {
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State private var moods: [String] = []
    let model: PlateModel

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
                ForEach(moods, id: \.self) { mood in
                    Button(language.text(Self.names[mood] ?? mood)) { pick(mood) }
                        .buttonStyle(PlateAnswer())
                        .accessibilityIdentifier("plate-mood-\(mood)")
                }
            }
        } footer: {}
        .task {
            let found = await model.moods()
            withAnimation(APEXMotion.calm) { moods = found }
        }
    }

    private func pick(_ mood: String?) {
        Task { await model.recommend(mood, seen: model.shown.map { [$0.serving.dish.id] } ?? []) }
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
    let model: PlateModel

    var body: some View {
        let has = model.plan.answers.appliances
        PlatePage(title: language.text("What is in your kitchen?")) {
            PlateWrap(isCentred: false) {
                ForEach(Cookbook.appliances, id: \.self) { each in
                    Button(language.text(PlateExtras.names[each] ?? each)) {
                        model.choose(appliances: has.contains(each) ? has.filter { $0 != each } : has + [each])
                    }
                    .buttonStyle(PlateChip(isChosen: has.contains(each)))
                    .accessibilityAddTraits(has.contains(each) ? .isSelected : [])
                    .accessibilityIdentifier("plate-has-\(each)")
                }
            }
            .sensoryFeedback(.selection, trigger: has)
            Text(language.text("Dishes that need something else stay away."))
                .font(APEXFont.body(15, weight: .medium, cap: 32))
                .foregroundStyle(PlateColor.soft)
                .padding(.top, 14)
        } footer: {}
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
