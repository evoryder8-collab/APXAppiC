import SwiftUI

/// Cook along: one page to scroll for someone who has never cooked. A tap is only needed where something goes on the stove, and the
/// page calls when it has to be turned or comes off.
struct CookAlong: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State private var stove = CookStove.shared
    @State private var table: CookTable?
    /// What is on the stove while this page shows another dish. Its calls still come.
    @State private var other: CookTable?
    @State private var asked: CookDinner?
    /// The batch whose boxes are being filled, in the place of the steps.
    @State private var boxes: String?
    /// The own share went into the day.
    let eaten: () -> Void

    /// Without a dinner it opens what is on the stove, or the places of these boxes.
    init(_ dinner: CookDinner? = nil, boxes: String? = nil, eaten: @escaping () -> Void = {}) {
        _asked = State(initialValue: dinner)
        _boxes = State(initialValue: boxes)
        self.eaten = eaten
    }

    private struct Shown: Equatable { let asked: String?, language: AppLanguage }

    var body: some View {
        let light = table?.light ?? PlateLight(nil), plan = session.mealPlan?.plan, batch = plan?.batches?.first { $0.id == boxes }
        ZStack(alignment: .topTrailing) {
            PlateBackdrop(light: light, stop: 1)
            if let plan, let batch, let (_, book, words) = session.planBook {
                PrepFill(batch: batch, plan: plan, book: book, words: words) { if stove.cooking == nil { dismiss() } else { boxes = nil } }
            } else if let table {
                CookScroll(table: table, other: other, back: { asked = nil }, fill: { if isInPlan($0) { boxes = $0 } else { dismiss() } }, eaten: eaten).id(table.dish.id)
            } else {
                MealPlanClose { dismiss() }.padding(.trailing, 18).padding(.top, 6)
            }
        }
        .foregroundStyle(PlateColor.text)
        .modifier(PlateRoomLight(light: light))
        .task(id: Shown(asked: asked?.meal.pot.dish, language: language.language)) { await open() }
        // The first tap of a second dish takes the stove.
        .onChange(of: stove.cooking?.pot.dish) { _, dish in if dish == table?.dish.id { other = nil } }
        // A call of the stove was tapped while this page is open, perhaps with another dish on it.
        .onChange(of: stove.wantsPage) { _, wants in
            guard wants else { return }
            asked = nil
            showCold()
            stove.wantsPage = false
        }
        // The boxes were here, and their pot is gone.
        .onChange(of: batch == nil) { _, isGone in if isGone, boxes != nil, table == nil { dismiss() } }
        .onChange(of: showsCalls) { stove.isPageOpen = $1 }
        // The hands are wet, and a dark screen shows no call.
        .onAppear { (UIApplication.shared.isIdleTimerDisabled, stove.isPageOpen) = (true, showsCalls) }
        .onDisappear { (UIApplication.shared.isIdleTimerDisabled, stove.isPageOpen) = (false, false) }
    }

    /// The places say nothing of a pan that is still on, so its alarm has to ring.
    private var showsCalls: Bool { boxes == nil || stove.cooking == nil }

    private func open() async {
        session.openStove()
        guard let (book, words) = await Cookbook.open(in: language.language) else { return dismiss() }
        await session.readPlanMenu()
        if asked == nil, table == nil, boxes == nil { showCold() }
        if let pot = boxes, !isInPlan(pot) { boxes = nil }
        let cooking = session.cookDinner
        // Nothing is on the heat, only boxes that cool.
        if cooking == nil, asked == nil, boxes != nil { return }
        let isSame = cooking.map { on in asked.map { $0.meal.isSame(on.meal) } ?? true } ?? false
        guard let dinner = isSame ? cooking : asked, let made = CookTable(dinner, book, words, session) else { return dismiss() }
        other = isSame ? nil : cooking.flatMap { CookTable($0, book, words, session) }
        table = made
    }

    /// A pot can leave the plan while somebody cooks it, on another device perhaps.
    private func isInPlan(_ batch: String) -> Bool { session.mealPlan?.plan?.batches?.contains { $0.id == batch } == true }

    /// The boxes come first when nothing cooks, or when they have to go into the cold.
    private func showCold() {
        boxes = stove.cooling.flatMap { stove.cooking == nil || $0.at <= CookClock.now ? $0.batch : nil }
    }
}

private struct CookScroll: View {
    private enum Ending: Equatable { case none, saving, failed, eaten(line: String?) }

    /// When the page last moved, by a finger or by itself.
    private final class Motion { var last = Date.distantPast }

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var stove = CookStove.shared
    /// The cards whose top went by the line where the eyes are.
    @State private var passed: Set<Int> = []
    @State private var room: CGFloat = 600
    @State private var motion = Motion()
    /// The card that wants the stove while another dish is still on it.
    @State private var asking: Int?
    @State private var ending = Ending.none
    /// The card the hands were on when a call took them away from it.
    @State private var left: Int?
    /// For a minute after a tap. Later the button would only be a danger to a clock that is right.
    @State private var mayTakeBack = false
    @AccessibilityFocusState private var heard: Int?
    let table: CookTable
    let other: CookTable?
    let back: () -> Void
    /// Off the stove and into the boxes of this batch.
    let fill: (String) -> Void
    let eaten: () -> Void

    private var last: Int { table.page.cards.count }
    private var place: Int { max(0, passed.count - 1) }
    /// The taps of this dish. What another one does on the stove is not its business.
    private var run: CookRun { stove.cooking.flatMap { $0.isSame(table.dinner.meal) ? $0.run : nil } ?? CookRun() }

    var body: some View {
        ScrollViewReader { page in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    head.padding(.bottom, 26)
                    if table.ahead > 0 {
                        VStack(alignment: .leading, spacing: 34) {
                            PlateLine(symbol: "moon.stars", text: table.say("ahead")).accessibilityAddTraits(.isHeader)
                            ForEach(0..<table.ahead, id: \.self) { card($0) }
                        }
                        .plateGlass(padding: 14, radius: 30)
                        .padding(.horizontal, -8)
                        .padding(.bottom, 44)
                    }
                    VStack(alignment: .leading, spacing: 52) {
                        ForEach(table.ahead..<last, id: \.self) { card($0) }
                        end.frame(minHeight: max(0, room - 40), alignment: .top).modifier(Passing(id: last, passed: $passed))
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .apexPageMargins()
                .padding(.top, 10)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minY } action: { [motion] _ in motion.last = .now }
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("cook-page")
            .onGeometryChange(for: CGFloat.self) { $0.size.height - $0.safeAreaInsets.top - $0.safeAreaInsets.bottom } action: { room = $0 }
            .plateFade(below: -4)
            .safeAreaInset(edge: .top, spacing: 0) { header { go(to: $0, page) } }
            .safeAreaInset(edge: .bottom, spacing: 0) { tray }
            .onChange(of: run) { old, new in follow(old, new, page) }
            .task(id: stove.cooking?.touched) {
                mayTakeBack = other == nil && stove.canTakeBack
                guard mayTakeBack, let touched = stove.cooking?.touched else { return }
                do { try await Task.sleep(for: .seconds(max(0, 60 - CookClock.now.timeIntervalSince(touched)))) } catch { return }
                withAnimation(APEXMotion.calm) { mayTakeBack = false }
            }
            .task { if !run.clocks.isEmpty { page.scrollTo(Passing.name(run.place(table.page)), anchor: .top) } }
        }
        .confirmationDialog(language.text("Something is still cooking"), isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } },
                            titleVisibility: .visible, presenting: asking) { card in
            Button(language.text("Back to what is cooking"), action: back)
            Button(language.text("Stop those clocks and start this"), role: .destructive) { session.startCooking(card, of: table.dinner) }
        } message: { _ in
            Text(language.format("I still have to call you for this: %@. If you start the new dish, those clocks stop.", other?.name ?? ""))
        }
    }

    // MARK: - Above the steps

    private func header(_ go: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            CookStrip(table: table, run: run, place: place, go: go)
            MealPlanClose { dismiss() }.accessibilityIdentifier("cook-close").padding(.trailing, 14).padding(.leading, 6)
        }
    }

    @ViewBuilder
    private var head: some View {
        PlateHead(title: table.name, hint: table.dinner.plates > 1 ? language.format(table.dinner.batch == nil ? "These amounts are for %d plates." : "These amounts are for %d boxes.", table.dinner.plates) : nil)
        PlateLine(text: language.text("How this works"), topic: "cook_along")
        PlateCautions(texts: table.warnings + (table.dish.raw == true ? [language.text("This one is eaten raw. Buy it very fresh, and made for that.")] : []))
    }

    // MARK: - The steps

    private func card(_ at: Int) -> some View {
        CookCard(table: table, at: at, run: run) { start(at) }
            .opacity(at > place ? 0.55 : 1)
            .animation(APEXMotion.calm, value: at > place)
            .accessibilityFocused($heard, equals: at)
            .modifier(Passing(id: at, passed: $passed))
    }

    private var end: some View {
        VStack(spacing: 16) {
            DishPhoto(dish: table.dish.id, book: table.book, size: min(300, room * 0.5)).shadow(color: .black.opacity(0.5), radius: 26, y: 16)
            GuideTitle(text: language.text(table.dinner.batch == nil ? "Enjoy your meal" : "Now fill the boxes"), size: 28).accessibilityAddTraits(.isHeader)
            PlateCautions(texts: table.warnings)
            if case .eaten(let line) = ending {
                if let line {
                    HStack(spacing: 9) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(PlateColor.good).accessibilityHidden(true)
                        Text(line)
                    }
                    .font(APEXFont.body(16, weight: .semibold, cap: 32))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("cook-eaten")
                }
                Button { dismiss() } label: { Text(language.text("Done")).frame(minHeight: 40) }
                    .buttonStyle(PlateButton(isWide: true))
                    .accessibilityIdentifier("cook-done")
            } else {
                if ending == .failed {
                    PlateLine(symbol: "exclamationmark.triangle", text: language.text("That could not be saved. Please try again."))
                        .accessibilityIdentifier("cook-failed")
                }
                if let batch = table.dinner.batch {
                    Button { box(batch) } label: { Text(language.text("Everything is off, fill the boxes")).frame(minHeight: 40) }
                        .buttonStyle(PlateButton(isWide: true))
                        .disabled(ending == .saving)
                        .accessibilityIdentifier("cook-fill")
                } else {
                    Button(action: eat) { Text(table.say(table.needsTaps ? "eat_off" : "eat")).frame(minHeight: 40) }
                        .buttonStyle(PlateButton(isWide: true))
                        .disabled(ending == .saving)
                        .accessibilityIdentifier("cook-eat")
                }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityFocused($heard, equals: last)
    }

    // MARK: - The bar at the bottom

    @ViewBuilder
    private var tray: some View {
        let shown = other ?? table, cooking = other == nil ? run : stove.cooking?.run ?? CookRun(), isOn = !cooking.openCalls(shown.page).isEmpty
        if isOn || place < last || mayTakeBack || stove.cooling != nil {
            VStack(alignment: .leading, spacing: 10) {
                if let cooling = stove.cooling {
                    BoxClock(cooling: cooling) { stove.cooled() }
                    Rectangle().fill(PlateColor.line).frame(height: 1)
                }
                if isOn {
                    if other != nil { Text(shown.name).font(APEXFont.body(14, weight: .bold, cap: 28)).foregroundStyle(PlateColor.soft) }
                    if let note = stove.note {
                        PlateLine(symbol: note == .refused ? "bell.slash" : "bell", text: language.text(note.rawValue), topic: "stove_calls")
                    }
                    CookTray(table: shown, run: cooking, isSpoken: true)
                } else if place == 0, run.clocks.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(table.say("scroll")).font(APEXFont.display(18, cap: 32))
                        if table.needsTaps { Text(table.say("scroll_why")).font(APEXFont.body(14.5, weight: .medium, cap: 28)).foregroundStyle(PlateColor.words) }
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text(table.say("calm")).font(APEXFont.body(15.5, weight: .semibold, cap: 30)).foregroundStyle(PlateColor.words)
                }
                if mayTakeBack {
                    Button { stove.takeBack() } label: {
                        Label(language.text("Undo"), systemImage: "arrow.uturn.backward").frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(APEXFont.body(15.5, weight: .semibold, cap: 30))
                    .foregroundStyle(PlateColor.soft)
                    .accessibilityIdentifier("cook-undo")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .modifier(CookGlass())
            .frame(maxWidth: 560)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cook-tray")
        }
    }

    // MARK: - What a tap does

    private func start(_ card: Int) {
        if let other, let on = stove.cooking, !on.run.openCalls(other.page).isEmpty { asking = card } else { session.startCooking(card, of: table.dinner) }
    }

    /// Goes on where the hands are needed next, also after an answer on the lock screen. Never while somebody is scrolling, and not
    /// once everything is off and the plate is on the table.
    private func follow(_ old: CookRun, _ new: CookRun, _ page: ScrollViewProxy) {
        guard ending == .none || ending == .failed else { return }
        var next = new.next(table.page, since: old, at: place)
        if new.clocks.count > old.clocks.count {
            (next, left) = (left ?? next, nil)
        } else if let next, place < next, new.clocks[place] == nil {
            left = place
        }
        guard let next else { return }
        let then = Date.now
        Task {
            // Long enough to see that the tap counted.
            try? await Task.sleep(for: .milliseconds(650))
            if motion.last < then { go(to: next, page) }
        }
    }

    private func go(to card: Int, _ page: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.7)) { page.scrollTo(Passing.name(card), anchor: .top) }
        heard = card
    }

    private func box(_ batch: String) {
        ending = .saving
        Task {
            do {
                try await session.fillBoxes(of: table.dinner, table.book)
                fill(batch)
            } catch {
                withAnimation(APEXMotion.calm) { ending = .failed }
            }
        }
    }

    private func eat() {
        ending = .saving
        Task {
            do {
                let isNew = try await session.eat(table.dinner, named: table.name, table.book, table.words)
                let line = isNew ? "Added. You can still change every amount in your day." : table.dinner.mine.isEmpty ? nil : "It was in your day already."
                withAnimation(APEXMotion.calm) { ending = .eaten(line: line.map(language.text)) }
                // No call is left that a dark screen could hide.
                UIApplication.shared.isIdleTimerDisabled = stove.cooking != nil
                if !table.dinner.mine.isEmpty { eaten() }
            } catch {
                withAnimation(APEXMotion.calm) { ending = .failed }
            }
        }
    }
}

/// Tells when the top of a card went by the line where the eyes are.
private struct Passing: ViewModifier {
    let id: Int
    @Binding var passed: Set<Int>

    /// Not the bare number, which the photos above the steps have as well: the page would go to those, which is its top.
    static func name(_ card: Int) -> String { "card-\(card)" }

    func body(content: Content) -> some View {
        content.id(Self.name(id)).onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < 190 } action: { isBy in
            if isBy { passed.insert(id) } else { passed.remove(id) }
        }
    }
}

/// Dark frosted glass that lies over the steps.
struct CookGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        content
            .background {
                shape.fill(.ultraThinMaterial).overlay { shape.fill(PlateColor.night.opacity(0.5)) }.shadow(color: .black.opacity(0.5), radius: 22, y: 10)
            }
            .overlay { PlateEdge(shape: shape, top: 0.4) }
    }
}
