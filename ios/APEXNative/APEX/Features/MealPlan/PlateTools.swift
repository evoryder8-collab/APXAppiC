import SwiftUI

/// What the app says about the tools at home. The website says the same in src/components/plan/words.ts.
@MainActor
enum ToolSay {
    private static var language: LanguageState { .shared }

    /// "In your air fryer, no oven needed". Nil for a dish that is cooked the way it stands in the book.
    static func line(_ dish: Cookbook.Dish) -> String? {
        if let missing = dish.missing { return needs(missing) }
        return dish.madeWith.map(madeWith)
    }

    /// "Your kitchen has microwave, stove and oven", or only the names under a title that already says it.
    static func kitchen(_ has: [String], isNamed: Bool = true) -> String {
        let all = list(names(Cookbook.appliances.filter(has.contains)))
        return all.isEmpty ? language.text("What's in your kitchen?") : isNamed ? language.format("Your kitchen has %@", all) : all.prefix(1).uppercased() + all.dropFirst()
    }

    /// "Needs an oven and a blender". Only English puts a small word before each of them.
    static func needs(_ tools: [String]) -> String {
        let each = names(tools).map { language.language == .english ? ("ao".contains($0.prefix(1)) ? "an " : "a ") + $0 : $0 }
        return language.format("Needs %@", list(each))
    }

    static func lacking(_ tools: [String]) -> String { language.format("You said you have no %@", either(tools)) }

    static func haveNow(_ tools: [String]) -> String { language.text(tools.count > 1 ? "I have them now" : "I have one now") }

    /// `instead` says which tool does the work of a missing one. Each of them gets a line of its own.
    private static func madeWith(_ instead: [String: String]) -> String {
        let places = ["microwave": "In your microwave", "hob": "On your stove", "oven": "In your oven", "air_fryer": "In your air fryer", "rice_cooker": "In your rice cooker"]
        return Cookbook.appliances.compactMap { tool in
            let gone = Cookbook.appliances.filter { instead[$0] == tool }
            guard !gone.isEmpty, let place = places[tool] else { return nil }
            return language.format("%1$@, no %2$@ needed", language.text(place), either(gone))
        }.joined(separator: "\n")
    }

    private static func names(_ tools: [String]) -> [String] {
        let keepsCapital = language.language == .german || language.language == .swissGerman
        return tools.compactMap { PlateExtras.names[$0] }.map { keepsCapital ? language.text($0) : language.lowercased($0) }
    }

    private static func list(_ names: [String]) -> String { names.formatted(.list(type: .and).locale(language.language.locale)) }

    private static func either(_ tools: [String]) -> String {
        let names = names(tools)
        return names.dropFirst().reduce(names.first ?? "") { language.format("%1$@ or %2$@", $0, $1) }
    }
}

extension PlateColor {
    static let sign = Color(red: 1, green: 0.824, blue: 0.122)
    static let standIn = Color(red: 0.561, green: 0.89, blue: 0.706)
}

/// "What's in your kitchen?" All eight stand on the screen at once. On a very small phone, or with large letters, the page scrolls.
struct ToolQuestion: View {
    @State private var language = LanguageState.shared
    @Binding var has: [String]
    let hint: String

    var body: some View {
        ViewThatFits(in: .vertical) {
            page
            ScrollView { page }.scrollIndicators(.hidden)
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlateHead(title: language.text("What's in your kitchen?")).padding(.bottom, -8)
            Text(language.text(hint)).font(APEXFont.body(16, weight: .medium, cap: 32)).foregroundStyle(PlateColor.words)
            ToolTiles(has: $has).padding(.top, 16)
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
    }
}

/// The eight tools with their photo, two in a row, as high as the page has room for.
struct ToolTiles: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Binding var has: [String]
    /// Low enough for all eight on the smallest phone.
    var height: CGFloat = 66

    var body: some View {
        let all = Cookbook.appliances, perRow = textSize.isAccessibilitySize ? 1 : 2
        VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: all.count, by: perRow)), id: \.self) { start in
                HStack(spacing: 10) {
                    ForEach(all[start..<min(start + perRow, all.count)], id: \.self) { tool in
                        // Alone in its row a photo needs more height, or only a strip of it is seen.
                        ToolTile(tool: tool, isOn: has.contains(tool), height: perRow == 1 ? 139 : height) {
                            has = all.filter { ($0 == tool) != has.contains($0) }
                        }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: has)
    }
}

private struct ToolTile: View {
    @Environment(\.plateLight) private var light
    @Environment(\.displayScale) private var scale
    @State private var language = LanguageState.shared
    @State private var picture: CGImage?
    let tool: String
    let isOn: Bool
    let height: CGFloat
    let toggle: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button(action: toggle) {
            Color(red: 0.078, green: 0.09, blue: 0.122)
                .overlay {
                    if let picture { Image(decorative: picture, scale: scale).resizable().scaledToFill().opacity(isOn ? 1 : 0.42).transition(.opacity) }
                }
                .overlay(alignment: .bottom) {
                    Text(language.text(PlateExtras.names[tool] ?? tool))
                        .font(APEXFont.body(16, weight: .semibold, cap: 34))
                        .foregroundStyle(isOn ? .white : PlateColor.soft)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 13)
                        .padding(.top, 26)
                        .padding(.bottom, 9)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .top, endPoint: .bottom))
                }
                .overlay(alignment: .topTrailing) { tick.padding(9) }
                .clipShape(shape)
                .overlay { shape.strokeBorder(isOn ? light.tint : .white.opacity(0.2), lineWidth: isOn ? 1.5 : 1) }
                .contentShape(shape)
                .frame(minHeight: height, idealHeight: height, maxHeight: 139)
        }
        .buttonStyle(.plain)
        .animation(APEXMotion.calm, value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("tool-\(tool)")
        .task {
            let found = await PlatePhotos.shared.photo("tool-\(tool)", pixels: 640)
            withAnimation(APEXMotion.calm) { picture = found }
        }
    }

    private var tick: some View {
        Circle()
            .fill(isOn ? light.tint : PlateColor.night.opacity(0.4))
            .strokeBorder(.white.opacity(isOn ? 0 : 0.55), lineWidth: 1.5)
            .overlay { Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(PlateColor.onLight).opacity(isOn ? 1 : 0) }
            .frame(width: 27, height: 27)
    }
}

/// The yellow sign of a dish that needs a tool nobody here has. The words next to it say which one.
struct ToolSign: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .resizable()
            .scaledToFit()
            .symbolRenderingMode(.palette)
            .foregroundStyle(PlateColor.night, PlateColor.sign)
            // The dark rim keeps it apart from whatever lies on the plate.
            .background { Image(systemName: "triangle.fill").resizable().foregroundStyle(PlateColor.night).padding(-size * 0.08) }
            .frame(width: size, height: size)
    }
}

extension View {
    /// Puts the sign on the upper right edge of the plate in a photo this wide. `isAlone` where no words stand next to it, so a
    /// screen reader gets them from here.
    func toolSign(_ dish: Cookbook.Dish?, on photo: CGFloat, isAlone: Bool = false) -> some View {
        overlay(alignment: .topTrailing) {
            if let dish, dish.missing != nil, dish.photo != nil {
                ToolSign(size: photo < 100 ? 25 : max(32, photo * 0.13))
                    .offset(x: photo < 100 ? 5 : -photo * 0.07, y: photo < 100 ? -3 : photo * 0.04)
                    .accessibilityHidden(!isAlone)
                    .accessibilityLabel(isAlone ? ToolSay.line(dish) ?? "" : "")
                    .transition(.opacity)
            }
        }
    }
}

/// Says why the order of a list changed. Nothing where every dish can be cooked.
struct ToolOrder: View {
    let dishes: [Cookbook.Dish]

    var body: some View {
        if dishes.contains(where: { $0.lacks > 0 }) {
            Text(LanguageState.shared.text("What you can cook with your tools comes first."))
                .font(APEXFont.body(15, weight: .medium, cap: 32))
                .foregroundStyle(PlateColor.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Needs an oven", or which tool at home does the work instead. Nothing for any other dish.
struct ToolLine: View {
    /// Grows with the words next to it.
    @ScaledMetric(relativeTo: .body) private var signSize: CGFloat = 16
    @State private var isOpen = false
    let dish: Cookbook.Dish
    /// Where no photo carries the sign.
    var isSigned = false
    /// A tap opens the page of the guide. Not in a row that is a button itself.
    var opens = false

    var body: some View {
        if let text = ToolSay.line(dish) {
            if opens {
                Button { isOpen = true } label: { line(text).frame(minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint(LanguageState.shared.text("Shows why"))
                    .accessibilityIdentifier("tool-line")
                    .sheet(isPresented: $isOpen) { GuideView(topic: "your_tools") }
            } else {
                line(text)
            }
        }
    }

    private func line(_ text: String) -> some View {
        HStack(spacing: 6) {
            if isSigned, dish.missing != nil { ToolSign(size: min(30, signSize)).accessibilityHidden(true) }
            Text(text).font(APEXFont.body(14, weight: .semibold, cap: 32)).fixedSize(horizontal: false, vertical: true)
            if opens { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).accessibilityHidden(true) }
        }
        .foregroundStyle(dish.missing == nil ? PlateColor.standIn : PlateColor.sign)
    }
}

/// "You said you have no oven." The two ways on from there.
struct NoToolCard: View {
    @State private var language = LanguageState.shared
    let missing: [String]
    let anyway: () -> Void
    /// The person has these tools after all.
    let have: ([String]) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(ToolSay.lacking(missing)).font(APEXFont.body(17, weight: .bold, cap: 34)).foregroundStyle(PlateColor.text).accessibilityAddTraits(.isHeader)
                Text(language.text("So this dish never lands in your week by itself. You can still pick it."))
                    .font(APEXFont.body(14, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft)
            }
            .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { ways(inOneLine: true) }
                VStack(spacing: 9) { ways(inOneLine: false) }
            }
            .buttonStyle(PlateButton(isMain: false, isWide: true))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .modifier(PlateGlass(radius: 24))
        .overlay { shape.strokeBorder(PlateColor.sign.opacity(0.5), lineWidth: 1).allowsHitTesting(false) }
    }

    /// Next to each other each button is as wide as its words need.
    @ViewBuilder private func ways(inOneLine: Bool) -> some View {
        Button(action: anyway) { Text(language.text("Pick it anyway")).fixedSize(horizontal: inOneLine, vertical: true) }.accessibilityIdentifier("tool-anyway")
        Button { have(missing) } label: { Text(ToolSay.haveNow(missing)).fixedSize(horizontal: inOneLine, vertical: true) }.accessibilityIdentifier("tool-have")
    }
}

#if DEBUG
/// All of it on one phone, to look at. `isQuestion` shows the first screen of the setup, the other one a list and the card.
struct ToolLook: View {
    @State var has = MealPlan.Answers().appliances
    var isQuestion = true

    var body: some View {
        let book = Cookbook.shared!, light = PlateLight(book.kitchens.first { $0.id == "italian" })
        let shown = ["IT20", "GB132", "US107", "TR131", "IT150"].compactMap { id in book.dishes.first { $0.id == id } }.map { PlanTools.inKitchen($0, ["hob", "air_fryer"], book) }
        VStack(spacing: 0) {
            if isQuestion {
                Color.clear.frame(height: 60)
                ToolQuestion(has: $has, hint: "The usual things are ticked. Tap to change.").frame(maxHeight: .infinity)
                PlateSheetEnd {
                    Button(LanguageState.shared.text("That's my kitchen")) {}
                    Text(LanguageState.shared.text("Asked once. You can change it under the plate.")).font(APEXFont.body(13.5, weight: .medium, cap: 28)).foregroundStyle(PlateColor.soft).multilineTextAlignment(.center)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        NoToolCard(missing: ["oven"], anyway: {}, have: { _ in })
                        NoToolCard(missing: ["oven", "blender"], anyway: {}, have: { _ in })
                        ToolOrder(dishes: shown)
                        ForEach(shown) { dish in
                            HStack(spacing: 14) {
                                DishPhoto(dish: dish.id, book: book, size: 58).toolSign(dish, on: 58)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: dish.id).font(APEXFont.body(17, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text)
                                    ToolLine(dish: dish, isSigned: dish.photo == nil)
                                }
                            }
                        }
                        ToolLine(dish: shown[0], isSigned: true, opens: true)
                    }
                    .padding(20)
                }
            }
        }
        .background { PlateBackdrop(light: light) }
        .modifier(PlateRoomLight(light: light))
    }
}

#Preview("Question") { ToolLook() }
#Preview("Dishes") { ToolLook(isQuestion: false) }
#endif
