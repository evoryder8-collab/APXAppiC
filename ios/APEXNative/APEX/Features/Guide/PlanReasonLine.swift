import SwiftUI

/// The one plain line under a plan that says why it looks the way it does, "Half a tin of chickpeas is still open", and
/// opens the page behind it.
struct PlanReasonLine: View {
    @State private var language = LanguageState.shared
    let reason: MealPlan.Reason
    /// The cookbook's names in the language of the app. The screen that lists the dishes has them already.
    let names: Cookbook.Words?
    /// A kitchen measure, "Half a tin", in place of the grams.
    var amount: String?

    var body: some View {
        let guide = Guide.of(language.language)
        if let topic = guide.topic(for: reason.kind), let line = guide.moment(for: reason, names: names, amount: amount) {
            PlateLine(symbol: topic.symbol, text: line, topic: topic.id)
        }
    }
}

#if DEBUG
#Preview {
    let words = Cookbook.words(.english)
    VStack(spacing: 4) {
        PlanReasonLine(reason: .init(kind: .leftover, food: "chickpeas"), names: words, amount: "Half a tin")
        PlanReasonLine(reason: .init(kind: .trainingDay, part: "before"), names: words)
        PlanReasonLine(reason: .init(kind: .swappedAway, food: "chickpeas"), names: words)
    }
    .padding()
    .environment(AppSession(developerSandboxRole: .coach))
}
#endif
