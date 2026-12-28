import SwiftUI

/// The few movements of the app. Objects move flat and upright, settle once and stop.
enum APEXMotion {
    /// The line of a tick.
    static let tick = Animation.easeOut(duration: 0.22)
    /// A number, a medal or a badge arriving.
    static let land = Animation.spring(duration: 0.55, bounce: 0.15)
    /// One pass of light.
    static let gleam = Animation.easeInOut(duration: 0.9)
    /// Every fade, and what Reduce Motion gets in place of the others.
    static let calm = Animation.easeOut(duration: 0.2)
}

/// The ring of a row that fills and draws its own check once the save came back.
struct DrawnTick: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isOn: Bool
    var tint = APEXColor.green
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().strokeBorder(APEXColor.secondaryInk.opacity(0.45), lineWidth: 2)
            Circle().fill(tint).opacity(isOn ? 1 : 0).animation(APEXMotion.calm, value: isOn)
            Check()
                .trim(from: 0, to: isOn || reduceMotion ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round, lineJoin: .round))
                .padding(size * 0.28)
                .opacity(isOn ? 1 : 0)
                .animation(reduceMotion || !isOn ? APEXMotion.calm : APEXMotion.tick.delay(0.06), value: isOn)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Check: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.14))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.14))
            }
        }
    }
}

/// A hint that lies in the page beside the thing it is about, with one way to follow it and one to close it.
struct TipRow: View {
    @State private var language = LanguageState.shared
    /// Both already in the person's language.
    let text: String
    var action: (title: String, perform: () -> Void)?
    let close: () -> Void

    var body: some View {
        StackingRow(spacing: 10, from: .xxxLarge) {
            Label(text, systemImage: "lightbulb")
                .font(APEXFont.body(14, weight: .medium))
                .foregroundStyle(APEXColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                Button(action.title, action: action.perform)
                    .font(APEXFont.body(14, weight: .bold))
                    .foregroundStyle(APEXColor.violet)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("tip-action")
            }
            Button(language.text("Close"), systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .foregroundStyle(APEXColor.secondaryInk)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("tip-close")
        }
        .padding(.leading, 14)
        .background(APEXColor.violet.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tip")
    }
}
