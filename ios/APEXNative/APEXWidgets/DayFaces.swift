import SwiftUI
import WidgetKit
#if !APEX_WIDGETS
@testable import APEX
#endif

extension Font {
    /// The letters of the app, in a size that follows the person's text size.
    static func rounded(_ style: TextStyle, _ weight: Weight) -> Font { .system(style, design: .rounded).weight(weight) }
}

extension NextStepDay.Kind {
    var icon: String {
        switch self {
        case .meal: "fork.knife"
        case .supplements: "sparkles"
        case .workout: "figure.strengthtraining.traditional"
        case .water: "drop.fill"
        case .done, .nothing: "checkmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .meal: APEXColor.amber
        case .supplements: APEXColor.violet
        case .workout: APEXColor.teal
        case .water: APEXColor.cyan
        case .done, .nothing: APEXColor.green
        }
    }
}

// MARK: The next step

struct NextStepFace: View {
    @Environment(\.widgetFamily) private var family
    let face: WidgetDay.Face?

    /// Water has its own page here, and so does a day on which the card has nothing to say.
    private var moment: NextStepDay.Moment? {
        face?.moment.flatMap { [.water, .nothing].contains($0.kind) ? nil : $0 }
    }

    var body: some View {
        if let face {
            switch family {
            case .accessoryRectangular: NextStepLine(moment: moment, water: face.water).containerBackground(.clear, for: .widget)
            case .systemMedium: medium(face)
            default:
                Group {
                    // The answer about a glass belongs to the widget that offered the glass.
                    if let answer = face.answer, !answer.isWater || moment == nil { AnswerPage(answer: answer) }
                    else if let moment { StepPage(moment: moment) }
                    else { WaterPage(water: face.water, answer: nil) }
                }
                .modifier(Glow(color: moment?.kind.color ?? APEXColor.cyan))
            }
        } else {
            OpenAppPage()
        }
    }

    private func medium(_ face: WidgetDay.Face) -> some View {
        Group {
            if moment == nil, face.answer?.isSaved != false {
                WaterPage(water: face.water, answer: face.answer)
            } else {
                HStack(spacing: 18) {
                    Group {
                        if let answer = face.answer { AnswerPage(answer: answer) } else if let moment { StepPage(moment: moment) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    WaterPage(water: face.water, answer: face.answer, isColumn: true).fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .modifier(Glow(color: face.answer?.isWater == true ? APEXColor.cyan : moment?.kind.color ?? APEXColor.cyan, second: APEXColor.cyan))
    }
}

private struct StepPage: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var size
    let moment: NextStepDay.Moment

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // At large text the small page has room for the sign or for the name of the step.
            Eyebrow(icon: moment.kind.icon, words: moment.eyebrow, color: moment.kind.color,
                    isSign: family == .systemSmall && size >= .xxLarge)
            // What the yes is about comes first, so the calories go before the name is cut. The button always stays.
            ViewThatFits(in: .vertical) {
                words(.headline, lines: nil, detail: true)
                words(.subheadline, lines: nil, detail: true)
                words(.subheadline, lines: nil, detail: false)
                words(.footnote, lines: nil, detail: false)
                words(.caption2, lines: nil, detail: false)
                words(.subheadline, lines: 3, detail: false)
                words(.subheadline, lines: 2, detail: false)
                words(.subheadline, lines: 1, detail: false)
            }
            .padding(.top, 5)
            .privacySensitive()
            .invalidatableContent()
            Spacer(minLength: 6)
            if let yes = moment.yes, let offer = moment.offer {
                YesButton(words: yes, topic: offer, color: moment.kind.color, isQuiet: !moment.isDue)
            }
        }
    }

    private func words(_ style: Font.TextStyle, lines: Int?, detail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(moment.title)
                .font(.rounded(style, .bold))
                .lineLimit(lines)
            if detail, let detail = moment.detail {
                Text(detail)
                    .font(.rounded(.footnote, .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(moment.yes == nil ? 3 : 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What became of the tap. The whole page repeats the same answer, so a second tap on the old place of the button
/// changes nothing.
private struct AnswerPage: View {
    @Environment(\.widgetRenderingMode) private var mode
    let answer: WidgetDay.Answer

    private var color: Color { answer.isSaved ? APEXColor.green : APEXColor.amber }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: answer.isSaved ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.rounded(.title2, .bold))
                    .foregroundStyle(color)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                Spacer(minLength: 4)
                UndoButton(answer: answer)
            }
            ViewThatFits(in: .vertical) {
                ForEach([Font.TextStyle.headline, .subheadline, .footnote, .caption], id: \.self) { style in
                    Text(answer.words).font(.rounded(style, .bold)).fixedSize(horizontal: false, vertical: true)
                }
                // The first sentence says what became of it.
                Text(answer.words.prefix { !".。".contains($0) }).font(.rounded(.subheadline, .bold))
            }
            .privacySensitive()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background {
            if answer.isSaved {
                Button(intent: WidgetAnswer(answer.topic)) { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: Water

struct WaterFace: View {
    @Environment(\.widgetFamily) private var family
    let face: WidgetDay.Face?

    var body: some View {
        if let face {
            if family == .accessoryCircular {
                WaterRing(water: face.water).containerBackground(.clear, for: .widget)
            } else {
                Group {
                    if let answer = face.answer, answer.isWater, !answer.isSaved { AnswerPage(answer: answer) }
                    else { WaterPage(water: face.water, answer: face.answer) }
                }
                .modifier(Glow(color: APEXColor.cyan))
            }
        } else {
            OpenAppPage()
        }
    }
}

private struct WaterPage: View {
    let water: WidgetDay.Water
    let answer: WidgetDay.Answer?
    /// Beside the next step, where that says the rest.
    var isColumn = false

    /// The glass that was just drunk. Its button stays the old one for as long as it is shown.
    private var drunk: WidgetDay.Answer? { answer.flatMap { $0.isWater && $0.isSaved ? $0 : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(icon: "drop.fill", words: water.title, color: APEXColor.cyan)
            Text(water.drunk)
                .font(.rounded(.title, .heavy))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(water.drunkML)))
                .lineLimit(1)
                .padding(.top, 2)
                .invalidatableContent()
            Text(water.target)
                .font(.rounded(.footnote, .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            // At the largest text the number says it alone.
            ViewThatFits(in: .vertical) {
                WaterBar(share: water.share).padding(.top, 6).padding(.bottom, 6)
                Color.clear.frame(height: 4)
            }
            Spacer(minLength: 0)
            YesButton(words: water.yes, topic: drunk?.topic ?? water.offer, color: APEXColor.cyan, isQuiet: isColumn)
                .opacity(drunk == nil ? 1 : 0.5)
        }
        .overlay(alignment: .topTrailing) {
            // Nothing below it moves.
            if !isColumn, let drunk { UndoButton(answer: drunk).padding(.leading, 70).offset(y: -6) }
        }
        .privacySensitive()
    }
}

private struct WaterBar: View {
    let share: Double

    var body: some View {
        Capsule().fill(.primary.opacity(0.12))
            .overlay(alignment: .leading) {
                GeometryReader { bar in
                    Capsule()
                        .fill(APEXColor.cyan.gradient)
                        .frame(width: share == 0 ? 0 : max(bar.size.height, bar.size.width * share))
                }
            }
            .frame(height: 7)
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}

// MARK: Lock screen. Never a food, a weight or a name

struct NextStepLine: View {
    let moment: NextStepDay.Moment?
    let water: WidgetDay.Water

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let moment {
                Image(systemName: moment.kind.icon).widgetAccentable().accessibilityHidden(true)
                fitting(.vertical, moment.eyebrow.dotsStay)
            } else {
                Label(water.title, systemImage: "drop.fill").widgetAccentable()
                fitting(.horizontal, "\(water.drunk) \(water.target)").lineLimit(1)
                ProgressView(value: water.share)
            }
        }
        .font(.rounded(.headline, .semibold))
        .privacySensitive()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func fitting(_ axis: Axis.Set, _ words: String) -> some View {
        ViewThatFits(in: axis) {
            ForEach([Font.TextStyle.headline, .subheadline, .footnote, .caption2], id: \.self) { Text(words).font(.rounded($0, .semibold)) }
        }
    }
}

struct WaterRing: View {
    let water: WidgetDay.Water

    var body: some View {
        Gauge(value: water.share) {
            Image(systemName: "drop.fill")
        } currentValueLabel: {
            Image(systemName: "drop.fill")
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
        .privacySensitive()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(water.title)
        .accessibilityValue("\(water.drunk) \(water.target)")
    }
}

// MARK: Parts

private extension String {
    /// A dot between two words stays at the end of its line.
    var dotsStay: String { replacingOccurrences(of: " · ", with: "\u{00A0}· ") }
}

private struct OpenAppPage: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            Image(systemName: "arrow.up.forward.app")
                .font(.title2)
                .accessibilityLabel(Text("Open FITR MAX"))
                .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            Text("Open FITR MAX")
                .font(.rounded(.headline, .semibold))
                .containerBackground(.clear, for: .widget)
        default:
            VStack(alignment: .leading) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(.title, weight: .bold))
                    .foregroundStyle(APEXColor.teal)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                Spacer()
                Text("Open FITR MAX").font(.rounded(.headline, .bold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Glow(color: APEXColor.teal))
        }
    }
}

private struct Eyebrow: View {
    let icon: String
    let words: String
    let color: Color
    var isSign = false

    var body: some View {
        // One line leaves the step below it the room for its whole name.
        ViewThatFits(in: .horizontal) {
            if isSign {
                Image(systemName: icon).font(.rounded(.caption, .bold)).foregroundStyle(color).widgetAccentable()
            } else {
                line(.caption, sign: true)
                line(.caption2, sign: true)
                line(.caption2, sign: false)
                line(.caption2, sign: false, lines: 3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
    }

    private func line(_ style: Font.TextStyle, sign: Bool, lines: Int = 1) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if sign { Image(systemName: icon).foregroundStyle(color).widgetAccentable() }
            Text(words.dotsStay).foregroundStyle(.secondary).lineLimit(lines)
        }
        .font(.rounded(style, .bold))
    }
}

private struct UndoButton: View {
    let answer: WidgetDay.Answer

    var body: some View {
        if let undo = answer.undo {
            Button(intent: WidgetAnswer(undo, undo: true)) {
                ViewThatFits(in: .horizontal) {
                    Text(answer.undoWord).font(.rounded(.footnote, .bold)).lineLimit(1)
                    Text(answer.undoWord).font(.rounded(.caption, .bold)).lineLimit(1)
                    Image(systemName: "arrow.uturn.backward").font(.rounded(.footnote, .bold))
                }
                .padding(.horizontal, 11)
                .frame(minHeight: 34)
                .background(.primary.opacity(0.13), in: Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(answer.undoWord)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct YesButton: View {
    @Environment(\.widgetRenderingMode) private var mode
    let words: String
    let topic: Data
    let color: Color
    /// A step that is still to come, and the glass beside another step, do not shine.
    let isQuiet: Bool

    var body: some View {
        // A tinted home screen paints everything in one colour, and dark words on a full button would be gone.
        let isPlain = isQuiet || mode != .fullColor
        Button(intent: WidgetAnswer(topic)) {
            // A button whose word is cut does not say what it does.
            ViewThatFits(in: .horizontal) {
                ForEach([Font.TextStyle.subheadline, .footnote, .caption, .caption2], id: \.self) { style in
                    Text(words).font(.rounded(style, .bold)).lineLimit(1)
                }
            }
            .foregroundStyle(isPlain ? Color.primary : color == APEXColor.violet ? .white : APEXColor.ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background {
                if isPlain { Capsule().fill(.primary.opacity(0.13)) } else { Capsule().fill(color.gradient) }
            }
        }
        .buttonStyle(.plain)
    }
}

/// Light from two corners that thins out by itself. Eased in steps, because a plain gradient ends in a visible edge.
struct Glow: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let color: Color
    var second: Color?

    func body(content: Content) -> some View {
        content.containerBackground(for: .widget) {
            ZStack {
                scheme == .dark ? APEXColor.ink : APEXColor.canvas
                light(color, from: .topLeading)
                light(second ?? color, from: .bottomTrailing)
            }
        }
    }

    private func light(_ color: Color, from corner: UnitPoint) -> some View {
        GeometryReader { page in
            RadialGradient(stops: Self.stops(color, scheme == .dark ? 0.42 : 0.26), center: corner, startRadius: 0,
                           endRadius: max(page.size.width, page.size.height) * 0.9)
        }
    }

    static func stops(_ color: Color, _ strength: Double) -> [Gradient.Stop] {
        (0...8).map { step in
            let way = Double(step) / 8, left = 1 - way
            return Gradient.Stop(color: color.opacity(strength * left * left * left), location: way)
        }
    }
}
