import SwiftUI

/// What the app does by itself, to look up and to read. It opens on the whole guide, or on one page of it from the line
/// that led there. Back then leads to the whole guide.
struct GuideView: View {
    private enum Page: Hashable { case topic(String), advantage(String) }

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var path: [Page]
    @State private var query = ""
    /// The new pages as they were when the list came up, so a dot stays while the person looks around.
    @State private var new: Set<String> = []

    init(topic: String? = nil) {
        let known = topic.flatMap { Guide.of(LanguageState.shared.language).topic($0) }
        _path = State(initialValue: known.map { [.topic($0.id)] } ?? [])
    }

    private var guide: Guide { Guide.of(language.language) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { page in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if query.trimmingCharacters(in: .whitespaces).isEmpty { chapters(page) } else { results }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .apexPageMargins()
                    .padding(.vertical, 14)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: language.text("Search"))
            .modifier(chrome(language.text("How FITR MAX works")))
            .navigationDestination(for: Page.self) { page in
                ScrollView {
                    Group {
                        switch page {
                        case .topic(let id): if let topic = guide.topic(id) { topicPage(topic) }
                        case .advantage(let id): if let tip = guide.advantages.first(where: { $0.id == id }) { advantagePage(tip) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
                }
                // A page says its title large, so the bar stays empty.
                .modifier(chrome(""))
            }
        }
        .tint(GuideColor.tint)
        .onChange(of: path.isEmpty, initial: true) { _, showsList in
            guard showsList, let owner = session.profile?.userID else { return }
            new.formUnion(guide.new(for: owner, defaults: session.defaults))
            guide.visited(by: owner, defaults: session.defaults)
        }
    }

    private func chrome(_ title: String) -> some ViewModifier {
        GuideChrome(title: title, done: language.text("Done")) { dismiss() }
    }

    // MARK: - The list

    @ViewBuilder
    private func chapters(_ page: ScrollViewProxy) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(guide.chapters) { chapter in
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { page.scrollTo(chapter.id, anchor: .top) }
                } label: {
                    Text(chapter.title)
                        .font(APEXFont.body(14, weight: .bold, cap: 30))
                        .foregroundStyle(GuideColor.tint)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(GuideColor.tint.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("guide-chapter-\(chapter.id)")
            }
        }
        ForEach(guide.chapters) { chapter in
            header(chapter.title).id(chapter.id)
            ForEach(chapter.topics) { topicRow($0) }
        }
    }

    @ViewBuilder
    private var results: some View {
        let found = guide.search(query)
        if found.topics.isEmpty, found.advantages.isEmpty {
            Text(language.text("Nothing matches that search yet."))
                .font(APEXFont.body(16, weight: .medium))
                .foregroundStyle(GuideColor.soft)
                .padding(.vertical, 24)
        }
        ForEach(found.topics) { topicRow($0) }
        if !found.advantages.isEmpty, let topic = guide.topic(Guide.advantageTopic) {
            header(topic.title)
            ForEach(found.advantages) { advantageRow($0) }
        }
    }

    private func header(_ title: String) -> some View {
        GuideTitle(text: title, size: 26)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 20)
    }

    private func topicRow(_ topic: Guide.Topic) -> some View {
        NavigationLink(value: Page.topic(topic.id)) {
            GuideRow(symbol: topic.symbol, title: topic.title, text: topic.opening, isNew: new.contains(topic.id))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("guide-topic-\(topic.id)")
    }

    private func advantageRow(_ tip: Guide.Advantage) -> some View {
        NavigationLink(value: Page.advantage(tip.id)) { GuideRow(title: tip.name, text: tip.hook) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("guide-advantage-\(tip.id)")
    }

    // MARK: - One page

    private func topicPage(_ topic: Guide.Topic) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            GuideSymbol(name: topic.symbol, size: 64)
            GuideTitle(text: topic.title, size: 34).accessibilityAddTraits(.isHeader)
            GuideText(text: topic.text)
            if let story = topic.example(Guide.target(on: session.data.accountDay(), data: session.data, language: language.language)) {
                GuideStory(text: story).padding(.top, 6)
            }
            if topic.id == Guide.advantageTopic {
                VStack(spacing: 12) { ForEach(guide.advantages) { advantageRow($0) } }.padding(.top, 6)
            }
        }
    }

    private func advantagePage(_ tip: Guide.Advantage) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            GuideTitle(text: tip.name, size: 34).accessibilityAddTraits(.isHeader)
            Text(tip.hook)
                .font(APEXFont.display(20, weight: .semibold))
                .foregroundStyle(GuideColor.tint)
            GuideText(text: tip.text)
            part("What to do", tip.todo)
            if let get = tip.get { part("What you get", get) }
            if let more = tip.more { part("One more thing", more) }
            part("Careful", tip.careful)
        }
    }

    private func part(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(language.text(title))
                .font(APEXFont.display(18, cap: 34))
                .accessibilityAddTraits(.isHeader)
            GuideText(text: text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GuideGlass())
    }
}

/// The guide opens from light pages and from the dark plan, so its colours follow the scheme it finds.
enum GuideColor {
    static let tint = scheme(light: UIColor(APEXColor.violet), dark: UIColor(red: 0.74, green: 0.62, blue: 1, alpha: 1))
    static let soft = scheme(light: UIColor(APEXColor.secondaryInk), dark: UIColor(white: 1, alpha: 0.72))
    static let canvas = scheme(light: UIColor(APEXColor.canvas), dark: UIColor(red: 0.035, green: 0.03, blue: 0.075, alpha: 1))

    private static func scheme(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

struct GuideBackdrop: View {
    var body: some View {
        ZStack {
            GuideColor.canvas
            RadialGradient(colors: [APEXColor.violet.opacity(0.22), .clear], center: .topTrailing, startRadius: 0, endRadius: 440)
            RadialGradient(colors: [APEXColor.teal.opacity(0.16), .clear], center: .bottomLeading, startRadius: 0, endRadius: 400)
        }
        .ignoresSafeArea()
    }
}

/// `GlassCard` for both schemes: its white rim would shine on a dark page.
struct GuideGlass: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat = 24
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(padding)
            .background(.white.opacity(scheme == .dark ? 0 : 0.45), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.stroke(.white.opacity(scheme == .dark ? 0.12 : 0.82), lineWidth: 1) }
            .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.06), radius: 18, y: 9)
    }
}

/// A title at the largest size at which its longest word stays whole.
struct GuideTitle: View {
    let text: String
    let size: CGFloat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach([CGFloat(46), 36, 28, 22], id: \.self) { cap in
                WholeWordText(text: text).font(APEXFont.display(min(size, cap), cap: cap))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct GuideText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(APEXFont.body(17, weight: .medium, cap: 38))
            .lineSpacing(5)
            .foregroundStyle(GuideColor.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct GuideSymbol: View {
    let name: String
    let size: CGFloat

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(GuideColor.tint)
            .frame(width: size, height: size)
            .background(GuideColor.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The everyday case behind a page, set apart from the explanation.
struct GuideStory: View {
    @State private var language = LanguageState.shared
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(language.text("For example"))
                .font(APEXFont.body(13, weight: .bold, cap: 26))
                .foregroundStyle(GuideColor.tint)
            Text(text)
                .font(APEXFont.display(20, weight: .semibold, cap: 36))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GuideGlass(radius: 28, padding: 22))
        .accessibilityElement(children: .combine)
    }
}

/// A card that leads to a page.
struct GuideRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    var symbol: String?
    let title: String
    var text: String?
    var isNew = false

    var body: some View {
        HStack(spacing: 10) {
            StackingRow(spacing: 14) {
                if let symbol {
                    GuideSymbol(name: symbol, size: 44)
                        .overlay(alignment: .topTrailing) {
                            if isNew { Circle().fill(GuideColor.tint).frame(width: 10, height: 10).offset(x: 3, y: -3) }
                        }
                }
                VStack(alignment: .leading, spacing: 4) {
                    GuideTitle(text: title, size: 17)
                    if let text {
                        Text(text)
                            .font(APEXFont.body(14, weight: .medium, cap: 30))
                            .foregroundStyle(GuideColor.soft)
                            .lineLimit(textSize.isAccessibilitySize ? 8 : 5)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(GuideColor.soft)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .modifier(GuideGlass(radius: 22, padding: 14))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(isNew ? language.text("New") : "")
    }
}

/// The bar and the ground every page of the guide stands on.
private struct GuideChrome: ViewModifier {
    let title: String
    let done: String
    let close: () -> Void

    func body(content: Content) -> some View {
        content
            .background { GuideBackdrop() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(done, action: close).accessibilityIdentifier("guide-done")
                }
            }
    }
}

#if DEBUG
#Preview { GuideView().environment(AppSession(developerSandboxRole: .coach)) }
#Preview { GuideView(topic: "leftovers").environment(AppSession(developerSandboxRole: .coach)).preferredColorScheme(.dark) }
#endif
