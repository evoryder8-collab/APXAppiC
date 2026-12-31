import SwiftUI

/// One food: its name, what it comes to in the kitchen, and its grams between minus and plus.
struct IngredientRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let name: String
    let about: String
    let grams: Double
    let say: PlateSay
    let isFixed: Bool
    /// The person set these grams, so "Fit the rest" leaves them alone.
    let isSet: Bool
    /// Why this food is here, or why it has these grams.
    var why: MealPlan.Reason?
    let isLast: Bool
    let move: (Double) -> Void
    let miss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StackingRow(spacing: 10) {
                if isFixed {
                    label.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    amount
                } else {
                    Button(action: miss) { label.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityHint(language.text("I don’t have this"))
                        .accessibilityIdentifier("ingredients-food")
                    HStack(spacing: 0) {
                        stepper("minus", "Less: %@", -1)
                        amount.frame(minWidth: 58)
                        stepper("plus", "More: %@", 1)
                    }
                    .background(.white.opacity(0.1), in: Capsule())
                }
            }
            if let why { PlanReasonLine(reason: why, names: say.words) }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .overlay(alignment: .bottom) { if !isLast { Rectangle().fill(PlateColor.line).frame(height: 1) } }
        // "Fit the rest" moves many rows at once, and only the one under the finger may be felt.
        .sensoryFeedback(trigger: grams) { _, _ in isSet ? .selection : nil }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(APEXFont.body(16.5, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text)
            Text(about).font(APEXFont.body(13.5, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var amount: some View {
        Text(say.grams(grams))
            .font(APEXFont.display(17, cap: 30))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .contentTransition(reduceMotion ? .identity : .numericText(value: grams))
            .foregroundStyle(isSet ? light.tint : PlateColor.text)
            .accessibilityLabel("\(name), \(say.grams(grams))")
    }

    private func stepper(_ symbol: String, _ label: String, _ direction: Double) -> some View {
        Button { move(direction) } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(PlateColor.text).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(language.format(label, name))
        .accessibilityValue(say.grams(grams))
    }
}
