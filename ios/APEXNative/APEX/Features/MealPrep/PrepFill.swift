import SwiftUI

/// The pot is cooked: how much goes into each box, which ones go where, and the clock until they have to be in the cold.
struct PrepFill: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var name: CGFloat = 78
    @State private var language = LanguageState.shared
    @State private var stove = CookStove.shared
    @State private var weight = ""
    @State private var width: CGFloat = 340
    @State private var failed = false
    @FocusState private var isWeighing: Bool
    let batch: MealPlan.Batch
    let plan: MealPlan
    let book: Cookbook
    let words: Cookbook.Words
    let close: () -> Void

    private static let gap: CGFloat = 12, most = 30_000.0

    /// Nil once they are away.
    private var clock: CookStove.Cooling? { stove.cooling.flatMap { $0.batch == batch.id ? $0 : nil } }
    private var eaters: [String] { ["me"] + batch.portions.keys.filter { $0 != "me" }.sorted() }
    private var mine: [MealPlan.Batch.Box] { batch.boxes.filter { $0.of == "me" && $0.gone == nil } }
    private var weighed: Double? { clock?.weighed }

    var body: some View {
        let today = session.data.accountDay(), all = batch.boxes.count { $0.gone == nil }
        let days = PlanFacts(boxesOf: session.data).map { facts in
            Dictionary(MealPrep.prepDays(plan, from: today, facts, book).filter { $0.at.batch.id == batch.id }.map { ($0.at.box.id, $0.day) }) { first, _ in first }
        } ?? [:]
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 4) {
                    GuideTitle(text: language.text("Fill the boxes"), size: 27).accessibilityAddTraits(.isHeader).accessibilityIdentifier("prep-fill-title")
                    Text(weighed.map { language.format("Your pot holds %@", grams($0)) } ?? MealPlanNames(plan, words).dish(batch.dish))
                        .font(APEXFont.body(16, weight: .semibold, cap: 32))
                        .foregroundStyle(PlateColor.words)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 44) // the cross stands beside it
                panel
                boxes("fridge", days, today)
                boxes("freezer", days, today)
                if let over = PrepSay.over(batch, days, today, plan, book) {
                    PlateLine(symbol: "calendar.badge.exclamationmark", text: over).padding(18).modifier(PlateGlass()).accessibilityIdentifier("prep-over")
                }
                if let clock { BoxClock(cooling: clock).padding(18).frame(maxWidth: .infinity).modifier(PlateGlass()) }
                PlateLine(text: language.text("How this works"), topic: "fridge_or_freezer")
            }
            .frame(maxWidth: 560)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .apexPageMargins()
            .padding(.top, 28)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topTrailing) { MealPlanClose(action: close).padding(.trailing, 16).padding(.top, 20) }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .plateFade(below: 12)
        .accessibilityIdentifier("prep-fill")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isWeighing {
                PlateFooter {
                    if failed {
                        PlateLine(symbol: "exclamationmark.triangle", text: language.text("That could not be saved. Please try again."))
                            .accessibilityIdentifier("prep-failed")
                    }
                    Button(clock == nil ? language.text("Done") : PrepSay.away(all)) {
                        if clock != nil { stove.cooled() }
                        close()
                    }
                    .buttonStyle(PlateButton(isWide: true))
                    .accessibilityIdentifier("prep-away")
                    // Only while nobody ate from it: then the boxes go back into the pot.
                    if let clock, batch.boxes.allSatisfy({ $0.gone == nil }) {
                        Button(language.text("Not cooked yet")) { uncook(clock) }.buttonStyle(PlateLink()).accessibilityIdentifier("prep-uncook")
                    }
                }
            }
        }
        .onAppear { weight = weighed.map { String(Int($0)) } ?? "" }
    }

    // MARK: - How much

    private var panel: some View {
        let parts = MealPrep.fill(batch, book, weighed: weighed), fresh = MealPrep.keeps(batch, book).fresh
        return VStack(alignment: .leading, spacing: 14) {
            TileRow(spacing: 18) {
                ForEach(eaters, id: \.self) { id in
                    if let part = parts[id] {
                        VStack(spacing: 1) {
                            PlateNumber(text: part.grams.map(grams) ?? "1/\(max(1, Int((1 / max(part.part, 0.001)).rounded())))", value: Int(part.grams ?? 0))
                            Text(whose(id, isWeighed: part.grams != nil))
                                .font(APEXFont.body(13.5, weight: .medium, cap: 28))
                                .foregroundStyle(PlateColor.soft)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("prep-in-each")
            if clock != nil {
                Rectangle().fill(PlateColor.line).frame(height: 1)
                StackingRow(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.text("How much food is in the pot?")).font(APEXFont.body(16, weight: .semibold, cap: 32)).foregroundStyle(PlateColor.text)
                        Text(language.text("In grams, without the pot. No scale? Leave it empty.")).font(APEXFont.body(14, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        TextField("", text: $weight, prompt: Text(verbatim: "0").foregroundStyle(PlateColor.soft))
                            .keyboardType(.numberPad)
                            .focused($isWeighing)
                            .multilineTextAlignment(.trailing)
                            .font(APEXFont.display(20, cap: 32))
                            .monospacedDigit()
                            .frame(width: 84)
                            .accessibilityLabel(language.text("How much food is in the pot?"))
                            .accessibilityIdentifier("prep-weight")
                        Text(verbatim: "g").font(APEXFont.body(16, weight: .semibold, cap: 30)).foregroundStyle(PlateColor.soft)
                        if isWeighing { HideKeyboardButton { isWeighing = false }.accessibilityIdentifier("prep-weighed") }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(.white.opacity(0.08), in: Capsule())
                    .overlay { PlateEdge(shape: Capsule(), top: 0.36) }
                }
                .onChange(of: weight) { _, text in
                    let typed = Double(text.filter(\.isNumber)) ?? 0
                    stove.weigh(typed > 0 ? min(typed, Self.most) : nil)
                }
            }
            if !fresh.isEmpty {
                PlateLine(symbol: "leaf", text: language.format("Not in the boxes, but fresh on the day: %@", MealPlanNames(plan, words, foods: session.planFoods).list(fresh)))
                    .accessibilityIdentifier("prep-fresh")
            }
        }
        .padding(18)
        .modifier(PlateGlass())
    }

    private func grams(_ value: Double) -> String { PlateSay(words: words).grams(value) }

    private func whose(_ id: String, isWeighed: Bool) -> String {
        if eaters.count < 2 { return language.text(isWeighed ? "in each box" : "of the pot in each box") }
        if id == "me" { return language.text(isWeighed ? "in each of yours" : "of the pot in each of yours") }
        return language.text(isWeighed ? "in each of the others" : "of the pot in each of the others")
    }

    // MARK: - Where

    @ViewBuilder private func boxes(_ place: String, _ days: [String: String], _ today: String) -> some View {
        let here = mine.filter { $0.place == place }.sorted { (days[$0.id] ?? "9") < (days[$1.id] ?? "9") }
        if let until = here.map({ MealPrep.goodUntil($0, batch, book) }).min() {
            let row = max(2, min(4, Int((width + Self.gap) / (name + Self.gap)))), columns = place == "fridge" ? min(row, max(2, here.count)) : row
            let size = (width - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
            VStack(alignment: .leading, spacing: 10) {
                StackingRow(alignment: .firstTextBaseline, spacing: 10) {
                    Text(language.text(place == "fridge" ? "Fridge" : "Freezer")).font(APEXFont.display(20, cap: 34)).accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(place == "fridge" ? language.format("eat by %@", MealPlanNames.weekday(until)) : language.format("best before %@", PrepSay.date(until)))
                        .font(APEXFont.body(14.5, weight: .semibold, cap: 30))
                        .foregroundStyle(place == "fridge" ? PlateColor.soft : PlateColor.ice)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap, alignment: .top), count: columns), spacing: Self.gap) {
                    ForEach(here) { box in
                        VStack(spacing: 5) {
                            PrepBox(dish: batch.dish, book: book, look: place == "fridge" ? .fridge : .freezer, size: min(size, 170))
                            // In the fridge nothing waits for later: a box without a meal says until when it is good.
                            Text(days[box.id].map { MealPlanNames.day($0, today: today) }
                                ?? (place == "fridge" ? language.format("eat by %@", MealPlanNames.weekday(MealPrep.goodUntil(box, batch, book))) : language.text("Later")))
                                .font(APEXFont.body(14, weight: .semibold, cap: 28))
                            if eaters.count > 1 {
                                Text(language.format("%d boxes", eaters.count)).font(APEXFont.body(13, weight: .medium, cap: 26)).foregroundStyle(PlateColor.soft)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("prep-\(place)")
        }
    }

    private func uncook(_ clock: CookStove.Cooling) {
        failed = false
        Task {
            do {
                try await session.uncookPot(clock)
                close()
            } catch { failed = true }
        }
    }
}

/// One box: the whole dish in a rounded glass, like on its plate. In the freezer the glass has an edge of ice.
struct PrepBox: View {
    enum Look { case fridge, freezer, eaten, away, old }

    let dish: String
    let book: Cookbook
    let look: Look
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            switch look {
            case .eaten: DrawnTick(isOn: true, tint: PlateColor.good, size: size * 0.5)
            case .away: Image(systemName: "xmark").font(.system(size: size * 0.26, weight: .bold)).foregroundStyle(PlateColor.soft)
            case .fridge, .freezer, .old:
                DishPhoto(dish: dish, book: book, size: size * 0.86).shadow(color: .black.opacity(0.45), radius: size * 0.07, y: size * 0.05).opacity(look == .old ? 0.45 : 1)
            }
        }
        .frame(width: size, height: size)
        .background {
            shape.fill(LinearGradient(colors: [.white.opacity(look == .eaten || look == .away ? 0.05 : 0.2), .white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay {
            if look == .freezer {
                shape.strokeBorder(LinearGradient(colors: [PlateColor.ice, PlateColor.ice.opacity(0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                    .shadow(color: PlateColor.ice.opacity(0.5), radius: 5)
            } else {
                PlateEdge(shape: shape, top: 0.5)
            }
        }
        .accessibilityHidden(true) // its day and its place stand next to it
    }
}

/// The time until the boxes have to be in the cold, and then the call.
struct BoxClock: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    let cooling: CookStove.Cooling
    /// The page has its own button for "All boxes are away". A card brings both answers.
    var away: (() -> Void)?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let left = cooling.at.timeIntervalSince(CookClock.now), isDue = left <= 0
            VStack(alignment: .leading, spacing: 12) {
                if isDue {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("The boxes go into the cold now")).font(APEXFont.display(21, cap: 32)).foregroundStyle(PlateColor.text)
                        words(language.text("Lids on.") + " " + PrepSay.places(fridge: cooling.fridge, freezer: cooling.freezer))
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    StackingRow(alignment: .center, spacing: 16) {
                        Text(Duration.seconds(left.rounded(.up)).formatted(.time(pattern: .minuteSecond)))
                            .font(APEXFont.display(34, weight: .heavy, cap: 46))
                            .monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: Int(left.rounded(.up)))
                            .foregroundStyle(PlateColor.ice)
                            .fixedSize()
                            .accessibilityLabel(language.format("%d min", Int((left / 60).rounded(.up))))
                            .accessibilityIdentifier("box-clock")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text("Let the steam out, lids open.")).font(APEXFont.body(15.5, weight: .bold, cap: 30)).foregroundStyle(PlateColor.text)
                            words(language.text("Several shallow boxes, lids on when cool. I call you when they should go in the cold."))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if CookStove.shared.note == .refused { PlateLine(symbol: "bell.slash", text: language.text(CookCalls.Note.refused.rawValue), topic: "stove_calls") }
                }
                if isDue || away != nil {
                    StackingRow(spacing: 10) {
                        if let away {
                            Button { away() } label: { Text(PrepSay.away(cooling.fridge + cooling.freezer)).frame(minHeight: 40) }
                                .buttonStyle(PlateButton(isMain: isDue, isWide: true))
                                .accessibilityIdentifier("box-away")
                        }
                        if isDue {
                            Button { CookStove.shared.coolLater(CookClock.now) } label: { Text(language.text("Not yet")).frame(minHeight: 40) }
                                .buttonStyle(PlateButton(isMain: false, isWide: true))
                                .accessibilityIdentifier("box-later")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .sensoryFeedback(.warning, trigger: isDue) { _, due in due }
            .onChange(of: isDue, initial: true) { _, due in
                if due { UIAccessibility.post(notification: .announcement, argument: language.text("The boxes go into the cold now")) }
            }
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(APEXFont.body(15, weight: .medium, cap: 30)).foregroundStyle(PlateColor.words).fixedSize(horizontal: false, vertical: true)
    }
}
