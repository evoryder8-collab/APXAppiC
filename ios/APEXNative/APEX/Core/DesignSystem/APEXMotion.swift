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

/// The ring of a row that fills and draws its own check once the save came back: 0.3 seconds in all.
/// Taking it back is a plain fade.
struct DrawnTick: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isOn: Bool
    var tint = APEXColor.green
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().strokeBorder(APEXColor.secondaryInk.opacity(0.45), lineWidth: max(1.5, size * 0.06))
                .opacity(isOn ? 0 : 1)
            Circle().fill(tint.gradient)
                .overlay {
                    Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.08)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: size * 0.035)
                }
                .shadow(color: tint.opacity(0.4), radius: size * 0.16, y: size * 0.06)
                .opacity(isOn ? 1 : 0)
        }
        .animation(isOn && !reduceMotion ? .easeOut(duration: 0.1) : APEXMotion.calm, value: isOn)
        .overlay {
            Check()
                .trim(from: 0, to: isOn || reduceMotion ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round, lineJoin: .round))
                .padding(size * 0.28)
                // Switched off, the line fades as it stands and is taken back unseen.
                .animation(isOn ? APEXMotion.tick.delay(0.06) : .linear(duration: 0.01).delay(0.2), value: isOn)
                .opacity(isOn ? 1 : 0)
                .animation(isOn && !reduceMotion ? .linear(duration: 0.06) : APEXMotion.calm, value: isOn)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Check: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.04))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.12))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.14))
            }
        }
    }
}

/// A hint that lies in the page beside the thing it is about, with one way to follow it and one to close it.
/// It is a line of text on the page, not a card: no shadow, no filled button.
struct TipRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var isReading = false
    /// Both already in the person's language.
    let text: String
    var action: (title: String, perform: () -> Void)?
    /// The page of the guide with the whole story.
    var topic: String?
    let close: () -> Void

    var body: some View {
        // At the largest sizes the close button stays at the top, beside the bulb, and the words take the full width.
        let isLarge = textSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            HStack(spacing: 0) {
                bulb
                if isLarge {
                    Spacer()
                    closeButton
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(text)
                    .font(APEXFont.body(14, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                if let action {
                    Button(action.title, action: action.perform)
                        .font(APEXFont.body(14, weight: .bold))
                        .foregroundStyle(APEXColor.violet)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                        .accessibilityIdentifier("tip-action")
                }
                if let page = topic.flatMap(Guide.of(language.language).topic) {
                    Button { isReading = true } label: { Text("\(page.title) \(Image(systemName: "chevron.right"))") }
                        .font(APEXFont.body(13, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                        .accessibilityLabel(page.title)
                        .accessibilityHint(language.text("Shows why"))
                        .accessibilityIdentifier("tip-topic")
                        .sheet(isPresented: $isReading) { GuideView(topic: page.id) }
                }
            }
            .padding(.vertical, isLarge ? 0 : 13)
            // The 44 points of a button already hold the air under it.
            .padding(.bottom, (action == nil && topic == nil) || isLarge ? 0 : -10)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isLarge { closeButton }
        }
        .buttonStyle(.plain)
        .padding(.leading, 14)
        .padding(.bottom, isLarge ? 14 : 0)
        .background(.white.opacity(0.42), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tip")
    }

    private var bulb: some View {
        Image(systemName: "lightbulb.fill")
            .font(APEXFont.body(15, weight: .semibold, cap: 28))
            .foregroundStyle(APEXColor.amber)
            .frame(minWidth: 20, minHeight: 44)
            .accessibilityHidden(true)
    }

    private var closeButton: some View {
        Button(language.text("Close"), systemImage: "xmark", action: close)
            .labelStyle(.iconOnly)
            .font(APEXFont.body(13, weight: .semibold, cap: 22))
            .foregroundStyle(APEXColor.secondaryInk)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .accessibilityIdentifier("tip-close")
    }
}
