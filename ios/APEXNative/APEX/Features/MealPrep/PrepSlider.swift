import SwiftUI

/// "How many dinners?" The knob carries the number. Where a dish ends earlier, the numbers beyond it are dim and the knob stops there.
struct PrepSlider: View {
    @Environment(\.plateLight) private var light
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    /// Where the finger holds the knob, from 0 on. Nil while nobody does.
    @State private var held: Double?
    let question: String
    let count: Int
    let most: Int
    let choose: (Int) -> Void

    private static let first = PrepModel.fewest, last = MealPrep.mostBoxes
    private static let knob: CGFloat = 46
    private var end: Double { Double(most - Self.first) }

    var body: some View {
        VStack(spacing: 6) {
            Text(question)
                .font(APEXFont.body(16, weight: .semibold, cap: 32))
                .foregroundStyle(PlateColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            GeometryReader { room in
                let run = room.size.width - Self.knob - 8, steps = Double(Self.last - Self.first), at = min(end, held ?? Double(count - Self.first))
                ZStack(alignment: .leading) {
                    Capsule().fill(.black.opacity(0.42))
                        .overlay { Capsule().strokeBorder(LinearGradient(colors: [.black.opacity(0.5), .white.opacity(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
                    Capsule()
                        .fill(LinearGradient(colors: [light.deep, light.warm], startPoint: .leading, endPoint: .trailing))
                        .overlay { PlateEdge(shape: Capsule(), top: 0.65) }
                        .shadow(color: light.warm.opacity(0.4), radius: 12)
                        .frame(width: Self.knob + run * at / steps)
                        .padding(4)
                    Circle()
                        .fill(LinearGradient(colors: [.white, Color(red: 0.81, green: 0.835, blue: 0.875)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: .black.opacity(0.5), radius: 5, y: 4)
                        .overlay {
                            Text(count, format: .number.locale(language.language.locale))
                                .font(APEXFont.display(24, cap: 28))
                                .monospacedDigit()
                                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(count)))
                                .foregroundStyle(PlateColor.onLight)
                        }
                        .frame(width: Self.knob, height: Self.knob)
                        .scaleEffect(held == nil ? 1 : 1.1)
                        .offset(x: 4 + run * at / steps)
                }
                .overlay { PlateSliderTouch(at: at, last: steps, run: run, inset: 4 + Self.knob / 2, move: move) }
            }
            .frame(height: Self.knob + 8)
            PlateStopNames(inset: 4 + Self.knob / 2) { ForEach(Self.first...Self.last, id: \.self) { number($0) } }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(question)
        .accessibilityValue("\(count)")
        .accessibilityAdjustableAction { direction in
            if direction == .increment { choose(min(most, count + 1)) } else if direction == .decrement { choose(max(Self.first, count - 1)) }
        }
        .accessibilityIdentifier("prep-slider")
    }

    private func number(_ each: Int) -> some View {
        Button { choose(min(most, each)) } label: {
            Text(each, format: .number.locale(language.language.locale))
                .font(APEXFont.body(16, weight: each == count ? .bold : .medium, cap: 28))
                .monospacedDigit()
                .foregroundStyle(each == count ? PlateColor.text : PlateColor.soft)
                .opacity(each > most ? 0.4 : 1)
                .frame(minWidth: 38, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func move(_ at: Double, _ isOver: Bool) {
        let at = min(end, at), next = Self.first + Int(at.rounded())
        withAnimation(isOver && !reduceMotion ? .easeOut(duration: 0.24) : nil) {
            held = isOver ? nil : at
            if next != count { choose(next) }
        }
    }
}
