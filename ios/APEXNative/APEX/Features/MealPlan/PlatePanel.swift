import SwiftUI

/// What this stop saves, the slider, and for whom the plate is weighed.
struct PlatePanel: View {
    let model: PlateModel
    let openEater: () -> Void
    let move: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            PlateNumbers(score: model.shown?.serving.dish.score, stop: model.stop)
            PlateSlider(stop: model.stop, choose: move).padding(.top, 12)
            // The setup asked who eats a moment ago, and every new plan is weighed for the goal.
            if model.purpose == .setUp {
                Color.clear.frame(height: 12)
            } else {
                Rectangle().fill(PlateColor.line).frame(height: 1).padding(.top, 2)
                PlateForWhom(eats: model.eats, way: model.plan.answers.way, open: openEater)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .modifier(PlateGlass())
    }
}

/// The score and the minutes a day, rolling to their new value like a counter.
private struct PlateNumbers: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let score: Int?
    let stop: Int

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            VStack(spacing: 1) {
                PlateNumber(text: "\(score ?? 0)", value: score ?? 0, unit: "/100").opacity(score == nil ? 0 : 1)
                caption("time saving score")
            }
            .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 112)
            .accessibilityElement(children: .combine)
            if !textSize.isAccessibilitySize { Rectangle().fill(PlateColor.line).frame(width: 1).padding(.vertical, 3) }
            VStack(spacing: 1) {
                PlateNumber(text: language.format("%d min a day", PlateSlider.minutes[stop]), value: PlateSlider.minutes[stop])
                // All four stand here, so the slider below keeps its place when one takes a second line.
                ZStack(alignment: .top) {
                    ForEach(0..<4) { caption(PlateSlider.than[$0]).opacity($0 == stop ? 1 : 0).accessibilityHidden($0 != stop) }
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func caption(_ text: String) -> some View {
        Text(language.text(text))
            .font(APEXFont.body(12.5, weight: .medium, cap: 28))
            .foregroundStyle(PlateColor.soft)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PlateNumber: View {
    @Environment(\.plateLight) private var light
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    let value: Int
    var unit = ""

    var body: some View {
        // "20 min am Tag" is wider than "25 min a day", and a number is never cut off. Both numbers keep one height and one baseline.
        ZStack(alignment: Alignment(horizontal: .center, vertical: .lastTextBaseline)) {
            Text(verbatim: "0").font(APEXFont.display(27, cap: 40)).hidden()
            ViewThatFits(in: .horizontal) { ForEach([27.0, 22, 18], id: \.self) { number($0) } }
        }
    }

    private func number(_ size: CGFloat) -> some View {
        (Text(text).font(APEXFont.display(size, cap: size * 1.48)) + Text(unit).font(APEXFont.display(size * 0.6, cap: size * 0.9)))
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(reduceMotion ? .identity : .numericText(value: Double(value)))
            .foregroundStyle(light.glow)
            .animation(.snappy(duration: 0.42), value: value)
    }
}

/// The line that never moves: wherever the slider stands, the food fits.
private struct PlateForWhom: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let eats: PlateEats
    let way: MealPlan.Way
    let open: () -> Void

    private var line: String {
        switch (eats, way) {
        case (.myself, .tailored): "For you, goal tailored"
        case (.guest, .tailored): "For someone else, goal tailored"
        case (.both, .tailored): "For both of you, goal tailored"
        case (.myself, .original): "For you, original recipe"
        case (.guest, .original): "For someone else, original recipe"
        case (.both, .original): "For both of you, original recipe"
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 9) {
                Image(systemName: "checkmark.circle.fill")
                    .font(APEXFont.body(18, weight: .bold, cap: 30))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color(red: 0.02, green: 0.16, blue: 0.11), PlateColor.good)
                    .accessibilityHidden(true)
                Text(language.text(line)).font(APEXFont.body(15, weight: .semibold, cap: 32))
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(PlateColor.soft).accessibilityHidden(true)
            }
            .foregroundStyle(PlateColor.text)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("plate-for-whom")
    }
}
