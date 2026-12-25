import SwiftUI
import UIKit

enum APEXColor {
    static let ink = Color(red: 0.075, green: 0.073, blue: 0.11)
    static let secondaryInk = Color(red: 0.34, green: 0.35, blue: 0.42)
    static let canvas = Color(red: 0.974, green: 0.977, blue: 0.99)
    static let amber = Color(red: 1.0, green: 0.64, blue: 0.035)
    static let amberDeep = Color(red: 0.75, green: 0.29, blue: 0.02)
    static let teal = Color(red: 0.03, green: 0.73, blue: 0.64)
    static let cyan = Color(red: 0.12, green: 0.78, blue: 0.91)
    static let violet = Color(red: 0.51, green: 0.27, blue: 0.96)
    static let green = Color(red: 0.04, green: 0.72, blue: 0.47)
    static let danger = Color(red: 0.78, green: 0.10, blue: 0.12)
    static let whiteGlass = Color.white.opacity(0.72)
}

enum APEXFont {
    /* Every font in the app comes from here, and until now every one was a
       fixed point size, so a person who turns text size up in Accessibility
       settings saw no change anywhere. Scaling in this one place fixes all 874
       call sites at once, which is the reason the helper exists.

       The sizes are scaled against a text style rather than swapped for one,
       because the layouts are built around these specific sizes and a heading
       that jumps from 26pt to .largeTitle would reflow every screen. */
    private static func scaled(_ size: CGFloat, _ style: UIFont.TextStyle) -> CGFloat {
        UIFontMetrics(forTextStyle: style).scaledValue(for: size)
    }

    /// `cap` is the size at which the longest single word of a title still fits its line on a 375 point phone.
    /// 40 holds 13 letters inside a card; a longer word, or a title beside a button, gives its own. The numbers of a
    /// running workout or run are read from a distance and stay uncapped; its exercise names stop where a word would break.
    static func display(_ size: CGFloat, weight: Font.Weight = .bold, cap: CGFloat = 40) -> Font {
        .system(size: min(scaled(size, .title2), max(cap, size)), weight: weight, design: .rounded)
    }

    /* Monospaced text is mostly numbers in tight columns, so it scales against
       a caption, which grows more gently than body. A label of up to 11 points stops at 22: the longest word of
       one, "REGENERATIONSRHYTHMUS", would break inside a card on a 375 point phone. */
    static func mono(_ size: CGFloat, weight: Font.Weight = .semibold, cap: CGFloat? = nil) -> Font {
        .system(size: min(scaled(size, .caption1), cap ?? (size <= 11 ? 22 : .infinity)), weight: weight, design: .monospaced)
    }

    static func body(_ size: CGFloat = 16, weight: Font.Weight = .regular, cap: CGFloat = .infinity) -> Font {
        .system(size: min(scaled(size, .body), cap), weight: weight, design: .rounded)
    }
}

struct APEXBackground: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                APEXColor.canvas
                Circle()
                    .fill(APEXColor.amber.opacity(0.22))
                    .frame(width: proxy.size.width * 1.05)
                    .blur(radius: 72)
                    .offset(x: proxy.size.width * 0.36, y: -proxy.size.height * 0.31)
                Circle()
                    .fill(APEXColor.teal.opacity(0.17))
                    .frame(width: proxy.size.width * 1.1)
                    .blur(radius: 82)
                    .offset(x: -proxy.size.width * 0.45, y: proxy.size.height * 0.32)
                Circle()
                    .fill(APEXColor.violet.opacity(0.12))
                    .frame(width: proxy.size.width * 0.82)
                    .blur(radius: 86)
                    .offset(x: proxy.size.width * 0.42, y: proxy.size.height * 0.48)
            }
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
    }
}

struct GlassCard<Content: View>: View {
    var radius: CGFloat = 28
    var padding: CGFloat = 20
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(.ultraThinMaterial.opacity(0.94), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(.white.opacity(0.82), lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.07), radius: 24, y: 12)
    }
}

struct APEXMark: View {
    var size: CGFloat = 42

    var body: some View {
        Canvas { context, canvas in
            let width = canvas.width
            let height = canvas.height
            var left = Path()
            left.move(to: CGPoint(x: width * 0.10, y: height * 0.88))
            left.addLine(to: CGPoint(x: width * 0.48, y: height * 0.08))
            left.addLine(to: CGPoint(x: width * 0.59, y: height * 0.34))
            left.addLine(to: CGPoint(x: width * 0.31, y: height * 0.88))
            left.closeSubpath()

            var right = Path()
            right.move(to: CGPoint(x: width * 0.49, y: height * 0.08))
            right.addLine(to: CGPoint(x: width * 0.91, y: height * 0.88))
            right.addLine(to: CGPoint(x: width * 0.69, y: height * 0.88))
            right.addLine(to: CGPoint(x: width * 0.41, y: height * 0.35))
            right.closeSubpath()

            context.fill(left, with: .linearGradient(
                Gradient(colors: [APEXColor.violet, APEXColor.cyan]),
                startPoint: .zero,
                endPoint: CGPoint(x: width, y: height)
            ))
            context.fill(right, with: .linearGradient(
                Gradient(colors: [APEXColor.amber, APEXColor.teal]),
                startPoint: CGPoint(x: width, y: 0),
                endPoint: CGPoint(x: 0, y: height)
            ))
        }
        .frame(width: size, height: size)
        .accessibilityLabel(AppBrand.name)
    }
}

struct APEXTopBar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var profile: Profile?
    var onSettings: (() -> Void)?
    /* The bell appears only when there is something to read. An always-present
       empty bell trains people to stop looking at it. */
    var nudges: NudgeCenter?
    var onOpenNudges: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            APEXMark(size: 33)
            Text(verbatim: AppBrand.name)
                .font(APEXFont.display(20))
                .tracking(2)
                /* The wordmark never wraps. Adding icons to this bar once broke
                   it into "APE / X", which is the sort of thing that makes a
                   whole app look unfinished. */
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
            Spacer(minLength: 6)
            /* Dropped outright at accessibility text sizes rather than merely
               yielding. Squeezed to nothing it left an empty white capsule
               beside the logo, which reads as a rendering fault rather than as
               a name that did not fit. */
            if let name = PersonName.given(profile?.displayName), !dynamicTypeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    Text(name.uppercased())
                        .font(APEXFont.mono(10))
                        .tracking(2)
                        .lineLimit(1)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(.white.opacity(0.55), in: Capsule())
                    Color.clear.frame(width: 0, height: 0)
                }
                /* The name yields first when the bar is crowded: it is the one thing here
                   the user already knows. It shows whole or not at all, never as "CONS…". */
                .layoutPriority(-1)
            }
            if let nudges, !nudges.pending.isEmpty {
                Button(action: { onOpenNudges?() }) {
                    Image(systemName: nudges.unreadCount > 0 ? "bell.badge.fill" : "bell")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(nudges.unreadCount > 0 ? APEXColor.amber : APEXColor.secondaryInk)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LanguageState.shared.text("Reminders"))
            }
            Button(action: { onSettings?() }) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .foregroundStyle(APEXColor.secondaryInk)
            .accessibilityLabel(LanguageState.shared.text(.settings))
            .accessibilityIdentifier("portal.settings")
        }
        .padding(.horizontal, 20)
        .frame(height: 72)
        .background(.ultraThinMaterial.opacity(0.96), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.9), lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 20, y: 9)
    }
}

struct APEXPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var color: Color = APEXColor.amber

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // As large as a title, where the longest words still keep to one line of a narrow phone.
            .font(APEXFont.body(17, weight: .bold, cap: 40))
            .foregroundStyle(color == APEXColor.amber || color == APEXColor.teal || color == APEXColor.green || color == APEXColor.cyan ? APEXColor.ink : .white)
            .multilineTextAlignment(.center)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .shadow(color: color.opacity(0.3), radius: configuration.isPressed ? 5 : 16, y: 8)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// A birthdate ("1990-03-14") or a training time ("07:30") as a picker sees it. Both are worked on at GMT, so no
/// phone calendar, time zone or change of the clocks can move what is stored.
enum StoredDateKind {
    case birthdate, clockTime

    static let supportedAges = 19...100

    static func isSupported(birthdate: String, today: String = Date().apexDateKey) -> Bool {
        FitnessBrainTargets.validAgeFrom(birthdate: birthdate, asOf: today).map(supportedAges.contains) == true
    }

    /// The phone's own calendar, so a birthdate is picked in the years the person knows it by.
    static var pickerCalendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = .gmt
        return calendar
    }

    /// Where the wheels stand when nothing is stored yet.
    var startingPoint: Date {
        switch self {
        case .birthdate: APEXDateMath.calendar.date(byAdding: .year, value: -30, to: .now) ?? .now
        case .clockTime: date(from: "19:00") ?? .now
        }
    }

    func date(from stored: String) -> Date? {
        switch self {
        case .birthdate:
            FBDate.validDate(stored).flatMap { _ in APEXDateMath.date(from: stored) }
        case .clockTime:
            Self.time.date(from: stored)
        }
    }

    func stored(_ date: Date) -> String {
        switch self {
        case .birthdate: APEXDateMath.key(from: date)
        case .clockTime: Self.time.string(from: date)
        }
    }

    /// Everyone up to 100 can find their own day. Someone under 19 is told why it cannot be saved.
    static func birthdates(today: String = Date().apexDateKey) -> ClosedRange<Date> {
        let now = APEXDateMath.date(from: today) ?? .now
        let turning101 = APEXDateMath.calendar.date(byAdding: .year, value: -supportedAges.upperBound - 1, to: now) ?? now
        return (APEXDateMath.calendar.date(byAdding: .day, value: 1, to: turning101) ?? turning101)...now
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = APEXDateMath.calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

/// A stored day or time that opens a wheel picker.
struct StoredDateRow: View {
    @Environment(\.locale) private var locale
    @State private var language = LanguageState.shared
    @State private var choosing = false

    let title: String
    let kind: StoredDateKind
    let stored: String
    let identifier: String
    let onSave: (String) -> Void

    var body: some View {
        Button { choosing = true } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { name; Spacer(minLength: 0); value }
                VStack(alignment: .leading, spacing: 8) { name; value }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .sheet(isPresented: $choosing) {
            StoredDatePicker(title: title, kind: kind, picked: kind.date(from: stored) ?? kind.startingPoint, onSave: onSave)
                .modifier(DeveloperSandboxSheetClearance())
        }
    }

    private var name: some View {
        Text(language.text(title)).multilineTextAlignment(.leading)
    }

    private var value: some View {
        Text(shownValue)
            .font(APEXFont.mono(13))
            .foregroundStyle(APEXColor.violet)
            .padding(12)
            .frame(minHeight: 44)
            .background(.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var shownValue: String {
        guard let date = kind.date(from: stored) else { return language.text("Choose") }
        guard kind == .birthdate else { return stored }
        return date.formatted(Date.FormatStyle(
            date: .abbreviated, time: .omitted, locale: locale, calendar: StoredDateKind.pickerCalendar, timeZone: .gmt
        ))
    }
}

/// Nothing is saved until the person confirms, so one choice is one save.
private struct StoredDatePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared

    let title: String
    let kind: StoredDateKind
    @State var picked: Date
    let onSave: (String) -> Void

    private var canSave: Bool {
        kind != .birthdate || StoredDateKind.isSupported(birthdate: kind.stored(picked))
    }

    private var range: ClosedRange<Date> {
        kind == .birthdate ? StoredDateKind.birthdates() : .distantPast ... .distantFuture
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Text(language.text(title))
                        .font(APEXFont.display(21))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    DatePicker(
                        language.text(title), selection: $picked, in: range,
                        displayedComponents: kind == .birthdate ? .date : .hourAndMinute
                    )
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.calendar, StoredDateKind.pickerCalendar)
                    .environment(\.timeZone, .gmt)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    if !canSave { AgeLimitNotice() }
                    Button(language.text("Save")) {
                        onSave(kind.stored(picked))
                        dismiss()
                    }
                    .buttonStyle(APEXPrimaryButtonStyle())
                    .disabled(!canSave)
                    .accessibilityIdentifier("stored-date-save")
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("Cancel")) { dismiss() }
                }
            }
        }
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.fraction(0.65), .large])
    }
}

extension LanguageState {
    /// The spoken name of a plus or minus button: what it changes, then which way.
    func stepLabel(_ title: String, up: Bool) -> String {
        "\(text(title)), \(text(up ? "increase" : "decrease"))"
    }
}

/// Why a birthdate outside the supported ages cannot be used.
struct AgeLimitNotice: View {
    var body: some View {
        Label(LanguageState.shared.text("FITR MAX is made for ages 19 to 100."), systemImage: "info.circle")
            .font(APEXFont.body(13, weight: .semibold))
            .foregroundStyle(APEXColor.amberDeep)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("birthdate-age-limit")
    }
}

extension View {
    func apexPageMargins() -> some View {
        padding(.horizontal, 18)
    }

    /// The box drawn around a text field takes the tap too. By itself only the line of text does.
    /// A button stands beside such a box, never in it: the box took some of the taps on "Clear search".
    func tapFocusesField() -> some View {
        modifier(TapFocusesField())
    }
}

private struct TapFocusesField: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.focused($focused).contentShape(Rectangle()).onTapGesture { focused = true }
    }
}

/// Closes the number pad, which has no key for that. It stands in the field itself. A bar over the keyboard
/// (`placement: .keyboard`) is never used: iOS keeps counting its height once it is gone, and the next keyboard, on
/// whatever page it opens, then lies over the bottom of that page.
struct HideKeyboardButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "keyboard.chevron.compact.down")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(APEXColor.cyan)
                .frame(width: 34, height: 34)
                .background(APEXColor.cyan.opacity(0.10), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LanguageState.shared.text("Hide keyboard"))
    }
}

/// A number field that keeps what is typed. The system's own (`value:format:`) puts the last readable number back while
/// the phone is behind: "60" cleared and typed over with "42.5" became "62.5".
struct TypedNumberField: View {
    let title: String
    @Binding var value: Double
    let fraction: ClosedRange<Int>
    /// What an emptied field stands for. Without it the field goes back to the number it had.
    var emptied: Double?

    @Environment(\.locale) private var locale
    @State private var text = ""
    /// The number read from `text`. Any other value came from outside, for example from a stepper.
    @State private var typed: Double?
    /// The number an emptied field goes back to. Without it "150", deleted key by key, left the 1 behind.
    @State private var before = 0.0
    /// The field sends its text once more after the typing has ended, over the number that is shown by then.
    @State private var editing = false

    var body: some View {
        TextField(title, text: Binding(get: { text }, set: { next in
            guard editing, next != text else { return }
            text = next
            guard let number = next.isEmpty ? emptied ?? before : Double(typed: next) else { return }
            typed = number
            value = number
        }), onEditingChanged: { began in
            editing = began
            if !began { show() }
        })
            .onAppear(perform: show)
            .onChange(of: value) { _, next in if next != typed { show() } }
            // A stored 0 steps aside for the caret, so "350" typed before it is not 3500.
            .onChange(of: editing) { _, now in if now, value == 0 { text = "" } }
    }

    private func show() {
        text = TypedNumberStyle(fraction: fraction, locale: locale).format(value)
        typed = nil
        before = value
    }
}

/// The minus of a step control, as high as the plus beside it. The bare glyph is flat, and a system button
/// around it came out half as high as its neighbour.
struct MinusSymbol: View {
    var body: some View {
        Image(systemName: "plus").hidden().overlay { Image(systemName: "minus") }
    }
}
