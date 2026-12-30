import SwiftUI

/// Five cards to swipe once a new meal plan is ready, in the way of `PlanBriefingDeck`: what there is to eat today, how to
/// get to the rest, and what the plan does by itself.
struct GuideCards: View {
    /// One meal of today, in the words of the screen that made the plan.
    struct Meal: Identifiable, Hashable {
        let id: String
        let name: String
        var time: String?
        let dish: String
        let kcal: Int
        let protein: Int
    }

    private enum Card: Hashable { case meals, topic(String), clever }
    private static let cards: [Card] = [.meals] + topics.map(Card.topic) + [.clever]
    static let topics = ["predefined_list", "whole_week", "swap"]
    static let clever = ["leftovers", "cook_twice", "bigger_meal", "your_hand", "training_day"]

    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var page = 0
    @State private var nudge: CGFloat = 0
    @State private var reading: Guide.Topic?

    let meals: [Meal]
    let onDismiss: () -> Void
    let onOpenPlan: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            TabView(selection: $page) {
                ForEach(Array(Self.cards.enumerated()), id: \.offset) { index, card in
                    ScrollView {
                        content(card)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                    }
                    .scrollIndicators(.hidden)
                    // What goes on below fades out above the dots instead of ending in a hard line.
                    .mask {
                        VStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 18)
                        }
                    }
                    .offset(x: index == 0 ? nudge : 0)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            dots
            next
        }
        .background { GuideBackdrop() }
        .sheet(item: $reading) { GuideView(topic: $0.id) }
        .task {
            // The first card moves a little, so nobody has to be told that it swipes.
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(550))
            withAnimation(.easeInOut(duration: 0.28)) { nudge = -14 }
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeInOut(duration: 0.32)) { nudge = 0 }
        }
    }

    private var isLast: Bool { page == Self.cards.count - 1 }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(language.text("Plan essentials"))
                    .font(APEXFont.display(20, cap: 28))
                    .accessibilityAddTraits(.isHeader)
                Text(language.text("Five quick cards before you begin"))
                    .font(APEXFont.body(13, weight: .semibold, cap: 22))
                    .foregroundStyle(GuideColor.soft)
            }
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("Close plan briefing"))
            .accessibilityIdentifier("guide-cards-close")
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(Self.cards.indices, id: \.self) { index in
                Capsule()
                    .fill(GuideColor.tint.opacity(index == page ? 1 : 0.25))
                    .frame(width: index == page ? 30 : 7, height: 7)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(language.format("Slide %d of %d", page + 1, Self.cards.count))
        .padding(.top, 6)
    }

    private var next: some View {
        Button {
            if isLast { onOpenPlan() } else { withAnimation(reduceMotion ? nil : .snappy) { page += 1 } }
        } label: {
            HStack(spacing: 8) {
                Text(language.text(isLast ? "Open my plan" : "Next tip"))
                Image(systemName: "arrow.right")
            }
            .font(APEXFont.body(16, weight: .bold, cap: 34))
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.white)
            .background(APEXColor.violet.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .accessibilityIdentifier("guide-cards-next")
    }

    // MARK: - The cards

    @ViewBuilder
    private func content(_ card: Card) -> some View {
        let guide = Guide.of(language.language)
        switch card {
        case .meals:
            VStack(alignment: .leading, spacing: 16) {
                GuideTitle(text: language.text("Today’s meals"), size: 34).accessibilityAddTraits(.isHeader)
                Text(numbers(kcal: meals.reduce(0) { $0 + $1.kcal }, protein: meals.reduce(0) { $0 + $1.protein }))
                    .font(APEXFont.display(20, weight: .semibold, cap: 32))
                    .foregroundStyle(GuideColor.tint)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(meals) { meal in
                        if meal != meals.first { Divider() }
                        mealRow(meal)
                    }
                }
                .modifier(GuideGlass(radius: 26, padding: 16))
            }
        case .topic(let id):
            if let topic = guide.topic(id) {
                VStack(alignment: .leading, spacing: 18) {
                    GuideSymbol(name: topic.symbol, size: 64)
                    GuideTitle(text: topic.title, size: 34).accessibilityAddTraits(.isHeader)
                    GuideText(text: topic.text)
                    if let story = topic.example(Guide.target(on: session.data.accountDay(), data: session.data, language: language.language)) {
                        GuideStory(text: story)
                    }
                }
            }
        case .clever:
            VStack(alignment: .leading, spacing: 12) {
                GuideTitle(text: guide.chapters.first { $0.id == "clever" }?.title ?? "", size: 34).accessibilityAddTraits(.isHeader)
                Text(language.text("Read more any time in Settings, under How FITR MAX works.")
                    .replacingOccurrences(of: AppBrand.name, with: AppBrand.name.unbroken))
                    .font(APEXFont.body(14, weight: .medium, cap: 30))
                    .foregroundStyle(GuideColor.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
                ForEach(Self.clever.compactMap(guide.topic)) { topic in
                    Button { reading = topic } label: { GuideRow(symbol: topic.symbol, title: topic.title) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("guide-cards-\(topic.id)")
                }
            }
        }
    }

    private func mealRow(_ meal: Meal) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text([meal.name, meal.time].compactMap(\.self).joined(separator: " · "))
                .font(APEXFont.body(13, weight: .bold, cap: 26))
                .foregroundStyle(GuideColor.tint)
            Text(meal.dish)
                .font(APEXFont.display(18, cap: 32))
            Text(numbers(kcal: meal.kcal, protein: meal.protein))
                .font(APEXFont.body(14, weight: .semibold, cap: 28))
                .foregroundStyle(GuideColor.soft)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func numbers(kcal: Int, protein: Int) -> String {
        [language.format("%d kcal", kcal), "\(language.text("Protein")) \(language.format("%d g", protein))"]
            .map(\.unbroken).joined(separator: " · ")
    }
}

#if DEBUG
#Preview {
    GuideCards(meals: [
        .init(id: "breakfast", name: "Breakfast", time: "07:30", dish: "Oats with skyr and blueberries", kcal: 520, protein: 34),
        .init(id: "lunch", name: "Lunch", time: "12:30", dish: "Couscous with sardines and tomato", kcal: 680, protein: 42),
        .init(id: "dinner", name: "Dinner", time: "19:00", dish: "Lentil stew with feta", kcal: 740, protein: 45),
    ], onDismiss: {}, onOpenPlan: {})
        .environment(AppSession(developerSandboxRole: .coach))
}
#endif
