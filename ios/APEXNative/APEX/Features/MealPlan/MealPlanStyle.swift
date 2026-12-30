import SwiftUI

/// A page of the plan that opens over another one: its title, the way out, and the light of the kitchen behind it.
struct MealPlanPage<Content: View, Footer: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var asksToDiscard = false
    let title: String
    var hint: String?
    /// Something typed here would be gone, so a swipe does not close the page and the cross asks first.
    var isUnsaved = false
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 12) {
                    MealPlanTitle(text: title, hint: hint)
                    Spacer(minLength: 0)
                    MealPlanClose { if isUnsaved { asksToDiscard = true } else { dismiss() } }
                        .confirmationDialog(language.text("Discard unsaved changes?"), isPresented: $asksToDiscard, titleVisibility: .visible) {
                            Button(language.text("Discard"), role: .destructive) { dismiss() }
                            Button(language.text("Keep editing"), role: .cancel) {}
                        }
                }
                content
            }
            .frame(maxWidth: 560, alignment: .leading)
            .apexPageMargins()
            .padding(.top, 28)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .mealPlanFade(below: 12)
        .background { PlateBackdrop(light: light) }
        .foregroundStyle(PlateColor.text)
        .modifier(PlateRoomLight(light: light))
        .apexTaskSheet()
        .interactiveDismissDisabled(isUnsaved)
    }
}

extension MealPlanPage where Footer == EmptyView {
    init(title: String, hint: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, hint: hint, content: content) { EmptyView() }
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

struct MealPlanTitle: View {
    let text: String
    var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(APEXFont.display(30, weight: .heavy, cap: 38))
                .accessibilityAddTraits(.isHeader)
            if let hint {
                Text(hint).font(APEXFont.body(16, cap: 32)).foregroundStyle(PlateColor.words)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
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

/// The way on, always in reach. What scrolls below fades into the dark.
struct MealPlanFooter<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 10) { content }
            .frame(maxWidth: 560)
            .apexPageMargins()
            .padding(.top, 22)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background {
                LinearGradient(colors: [PlateColor.night.opacity(0), PlateColor.night], startPoint: .top,
                               endPoint: UnitPoint(x: 0.5, y: 0.45))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func mealPlanGlass(padding: CGFloat = 18) -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(padding).modifier(PlateGlass())
    }

    /// What scrolls fades out under a header, the clock or the grip of a sheet, instead of running behind it.
    func mealPlanFade(below gap: CGFloat = 0) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Color.black.ignoresSafeArea()
            }
            .padding(.top, gap)
        }
    }
}

extension Text {
    /// The words of an empty field. The grey the system takes cannot be read in the dark room.
    @MainActor static func mealPlanHint(_ key: String) -> Text {
        Text(LanguageState.shared.text(key)).foregroundStyle(PlateColor.soft)
    }
}

/// One plain line that says what the plan just did. Where the guide has a page about it, a tap opens that page.
struct MealPlanLine: View {
    @Environment(\.plateLight) private var light
    @State private var isOpen = false
    let symbol: String
    let text: String
    var topic: String?

    var body: some View {
        if let topic {
            Button { isOpen = true } label: { line }
                .buttonStyle(.plain)
                .accessibilityHint(LanguageState.shared.text("Shows why"))
                .sheet(isPresented: $isOpen) { GuideView(topic: topic) }
        } else {
            line
        }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(APEXFont.body(15, weight: .semibold, cap: 26))
                .foregroundStyle(light.tint)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            Text(text)
                .font(APEXFont.body(15, weight: .medium, cap: 32))
                .foregroundStyle(PlateColor.words)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if topic != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PlateColor.soft)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: topic == nil ? nil : 44)
        .contentShape(Rectangle())
    }
}

struct MealPlanCaution: View {
    let foods: [MealPlan.Portion]
    let table: MealPlanDesk.Table

    var body: some View {
        ForEach(table.cautions(foods), id: \.self) {
            MealPlanLine(symbol: "exclamationmark.triangle", text: $0)
        }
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
