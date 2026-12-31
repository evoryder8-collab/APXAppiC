import SwiftUI

/// A page of the dark room: its title, its words, and at the bottom what leads on. Inside a `PlateSheet`, "Close" stands in the bar above it.
/// One that opens by itself brings its own cross and the light of the kitchen.
struct PlatePage<Content: View, Footer: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var asksToDiscard = false
    let title: String
    var kicker: String?
    var hint: String?
    var opensAlone = false
    /// Something typed here would be gone, so a swipe does not close the page and the cross asks first.
    var isUnsaved = false
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        if opensAlone {
            page.foregroundStyle(PlateColor.text)
                .modifier(PlateRoomLight(light: light))
                .apexTaskSheet()
                .interactiveDismissDisabled(isUnsaved)
        } else {
            page.navigationBarTitleDisplayMode(.inline)
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: opensAlone ? 18 : 0) {
                HStack(alignment: .top, spacing: 12) {
                    PlateHead(title: title, kicker: kicker, hint: hint).padding(.bottom, opensAlone ? 0 : 14)
                    if opensAlone { cross }
                }
                content
            }
            .frame(maxWidth: 560, alignment: .leading)
            .apexPageMargins()
            .padding(.top, opensAlone ? 28 : 0)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .plateFade(below: opensAlone ? 12 : PlateFade.bar)
        .safeAreaInset(edge: .bottom, spacing: 0) { PlateFooter { footer } }
        .background { PlateBackdrop(light: light, stop: opensAlone ? 1 : 0) }
    }

    private var cross: some View {
        MealPlanClose { if isUnsaved { asksToDiscard = true } else { dismiss() } }
            .confirmationDialog(language.text("Discard unsaved changes?"), isPresented: $asksToDiscard, titleVisibility: .visible) {
                Button(language.text("Discard"), role: .destructive) { dismiss() }
                Button(language.text("Keep editing"), role: .cancel) {}
            }
    }
}

extension PlatePage where Footer == EmptyView {
    init(title: String, hint: String? = nil, opensAlone: Bool = false, @ViewBuilder content: () -> Content) {
        self.init(title: title, hint: hint, opensAlone: opensAlone, content: content) { EmptyView() }
    }
}

/// The dark glass every sheet of the plan stands on.
struct PlateSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var cooks: PlateCook?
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
        .environment(\.plateCook, $cooks)
        // Not from a page inside the stack: iOS 26 starts what opens there afresh as soon as that opens something itself.
        .fullScreenCover(item: $cooks) { CookAlong($0.dinner, eaten: $0.eaten) }
        .foregroundStyle(PlateColor.text)
        .presentationBackground { PlateBackdrop(light: light, stop: 0) }
    }
}

/// What somebody cooks along from a page of a `PlateSheet`. The sheet opens it.
struct PlateCook: Identifiable {
    let dinner: CookDinner
    let eaten: () -> Void
    var id: String { dinner.id }
}

extension EnvironmentValues {
    @Entry var plateCook: Binding<PlateCook?> = .constant(nil)
}

struct PlateHead: View {
    @Environment(\.plateLight) private var light
    let title: String
    var kicker: String?
    var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let kicker { Text(kicker).font(APEXFont.body(14.5, weight: .bold, cap: 30)).foregroundStyle(light.tint) }
            GuideTitle(text: title, size: title.count > 40 ? 23 : 28).accessibilityAddTraits(.isHeader)
            if let hint {
                Text(hint)
                    .font(APEXFont.body(16, weight: .medium, cap: 32))
                    .foregroundStyle(PlateColor.words)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The way on, always in reach. What scrolls below fades into the dark.
struct PlateFooter<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 10) { content }
            .buttonStyle(PlateButton(isWide: true))
            .frame(maxWidth: 560)
            .apexPageMargins()
            .padding(.top, 22)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background {
                // a fixed height: a share of it would grow with the keyboard and leave the buttons see-through
                VStack(spacing: 0) {
                    LinearGradient(colors: [PlateColor.night.opacity(0), PlateColor.night], startPoint: .top, endPoint: .bottom).frame(height: 30)
                    PlateColor.night
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
    }
}

/// What scrolls fades out under a header, the clock or the grip of a sheet, instead of running behind it.
struct PlateFade: ViewModifier {
    /// Under the bar of a `PlateSheet`: nothing stands behind "Close".
    static let bar: CGFloat = -5
    let gap: CGFloat

    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Color.black.ignoresSafeArea()
            }
            .padding(.top, gap)
        }
    }
}

extension View {
    func plateFade(below gap: CGFloat = 0) -> some View { modifier(PlateFade(gap: gap)) }

    func plateGlass(padding: CGFloat = 18, radius: CGFloat = 26) -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(padding).modifier(PlateGlass(radius: radius))
    }
}

/// One plain line that says what the plan just did. Where the guide has a page about it, a tap opens that page.
struct PlateLine: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var isOpen = false
    var symbol: String?
    let text: String
    var topic: String?
    /// For a line that goes away by itself. It would take the open page with it.
    var isRead: Binding<Bool>?

    var body: some View {
        if let topic {
            Button { isOpen = true } label: { line.padding(.vertical, 6).frame(minHeight: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint(language.text("Shows why"))
                .accessibilityIdentifier("plate-reason-\(topic)")
                .sheet(isPresented: $isOpen) { GuideView(topic: topic) }
                .onChange(of: isOpen) { isRead?.wrappedValue = $1 }
                .onDisappear { isRead?.wrappedValue = false }
        } else {
            line
        }
    }

    /// Without a symbol the arrow follows the words, so that the line can stand in the middle.
    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: symbol == nil ? 8 : 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(APEXFont.body(14, weight: .semibold, cap: 26))
                    .foregroundStyle(light.tint)
                    .frame(minWidth: 22)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(topic == nil ? APEXFont.body(15, weight: .medium, cap: 32) : APEXFont.body(14, weight: .semibold, cap: 34))
                .foregroundStyle(topic == nil ? PlateColor.words : PlateColor.soft)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: symbol == nil ? nil : .infinity, alignment: .leading)
            if topic != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PlateColor.soft)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// One line for each group of people a food on the plate could harm. Always in sight, never behind a tap.
struct PlateCautions: View {
    let texts: [String]

    var body: some View {
        if !texts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(texts, id: \.self) { text in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                        Text(text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("plate-caution")
                    .transition(.opacity)
                }
            }
            .font(APEXFont.body(13.5, weight: .medium, cap: 30))
            .foregroundStyle(PlateColor.soft)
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
        FlowLayout() {
            ForEach(options, id: \.value) { each in
                Button(language.text(each.name)) { choose(each.value) }
                    .buttonStyle(PlateChip(isChosen: each.value == chosen))
                    .accessibilityAddTraits(each.value == chosen ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
    }
}

/// What could not be saved, said on the page that lies on top: a message from a page underneath closes everything above it.
struct MealPlanMessage: ViewModifier {
    @Environment(MealPlanDesk.self) private var desk: MealPlanDesk?
    @State private var language = LanguageState.shared
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { desk?.pages.append(id) }
            .onDisappear { desk?.pages.removeAll { $0 == id } }
            .alert(language.text("Could not save your plan"),
                   isPresented: Binding(get: { desk?.failure != nil && desk?.pages.last == id }, set: { if !$0 { desk?.failure = nil } })) {
                Button(language.text("OK"), role: .cancel) {}
            } message: { Text(desk?.failure ?? "") }
    }
}

struct MealPlanClose: View {
    var symbol = "xmark"
    var label = "Close"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(PlateColor.text)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.1), in: Circle())
                .overlay { PlateEdge(shape: Circle(), top: 0.36) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LanguageState.shared.text(label))
    }
}

extension Text {
    /// The words of an empty field. The grey the system takes cannot be read in the dark room.
    @MainActor static func mealPlanHint(_ key: String) -> Text {
        Text(LanguageState.shared.text(key)).foregroundStyle(PlateColor.soft)
    }
}

/// A row that leads to a page of its own.
struct MealPlanRow: View {
    @Environment(\.plateLight) private var light
    let symbol: String
    let title: String
    var detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(APEXFont.body(18, weight: .semibold, cap: 28))
                    .foregroundStyle(light.glow)
                    .frame(width: 32) // the same for every symbol, so that the titles stand in one line
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(APEXFont.body(17, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text)
                    if let detail { Text(detail).font(APEXFont.body(14, cap: 30)).foregroundStyle(PlateColor.soft) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(PlateColor.soft)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The tick of the app, readable in the dark room.
struct MealPlanTick: View {
    let isOn: Bool
    let tint: Color

    var body: some View {
        DrawnTick(isOn: isOn, tint: tint)
            .background { Circle().strokeBorder(PlateColor.text.opacity(0.5), lineWidth: 1.5).opacity(isOn ? 0 : 1) }
    }
}

/// One answer of a list, with its explanation right under it.
struct MealPlanAnswer: View {
    let title: String
    var detail: String?
    let isOn: Bool
    let action: () -> Void
    @Environment(\.plateLight) private var light

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(APEXFont.body(17, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text)
                    if let detail { Text(detail).font(APEXFont.body(14, cap: 30)).foregroundStyle(PlateColor.soft) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                MealPlanTick(isOn: isOn, tint: light.warm)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
