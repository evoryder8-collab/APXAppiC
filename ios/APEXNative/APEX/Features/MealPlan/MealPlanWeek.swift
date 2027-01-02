import SwiftUI

/// The plan day by day. Today stands open with its next meal, and everything else is one tap away.
struct MealPlanWeek: View {
    enum Page: Identifiable, Hashable {
        case foods(MealPlanFlow.Spot), swap(MealPlanFlow.Spot), simpler(MealPlanFlow.Spot), prep(PrepHome.Start), library, wholeWeek, shopping, settings
        var id: Self { self }

        /// Where an answer to "What would you like to cook?" leads.
        static func start(_ wish: MealPlanWish, _ today: String, _ facts: PlanFacts) -> Page {
            switch wish {
            case .one(let meal): .simpler(MealPlanFlow.nextTime(meal, today, facts))
            case .pot(let meal): .prep(.choose(meal: meal, dish: nil))
            case .week: .wholeWeek
            }
        }
    }

    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    /// The days the person opened or closed by hand, against what the page does by itself.
    @State private var turned: Set<String> = []
    @State private var openMeal: MealPlanFlow.Spot?
    @State private var page: Page?
    @State private var wish: MealPlanWish?
    /// The slider and the kitchens of a whole week nobody has made yet, and the plan it was started from.
    @State private var draft: (from: MealPlan, to: MealPlan)?
    /// A dish was just taken for this meal. Its day stands open once it is there.
    @State private var landing: MealPlanFlow.Spot?
    @State private var goesOnUntil: String?
    @State private var asksForSimple = false
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    /// With the boxes in their meals.
    let plan: MealPlan
    /// As it is saved.
    let raw: MealPlan
    let close: () -> Void

    init(desk: MealPlanDesk, table: MealPlanDesk.Table, plan: MealPlan, raw: MealPlan, first: Page? = nil, close: @escaping () -> Void) {
        (self.desk, self.table, self.plan, self.raw, self.close) = (desk, table, plan, raw, close)
        _page = State(initialValue: first)
    }

    private var today: String { session.data.accountDay() }
    /// While the plan is closed for this account, its first day stays open to read.
    private var isWhole: Bool { session.mealPlan?.allowed != false }
    /// Without it the page holds only what the person chose, and asks what comes next.
    private var hasWeek: Bool { raw.answers.week != false }

    var body: some View {
        // Boxes reach further than the plan does. A page of four weeks would only hold one dinner a day.
        let last = max(MealPlanFlow.daysAhead(raw, today: today).last ?? today, PlanNumbers.addDays(today, MealPlanFlow.week - 1))
        let days = MealPlanFlow.daysAhead(plan, today: today).filter { $0 <= last }, next = MealPlanFlow.next(plan, today: today, table.facts)
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                notes
                if isWhole {
                    if !hasWeek, days.isEmpty { wishes }
                    if hasWeek || !days.isEmpty || raw.batches?.contains(where: \.isWaiting) == true { shopping }
                    prep
                    library
                }
                ForEach(isWhole ? days : Array(days.prefix(1)), id: \.self) { day in
                    MealPlanDayCard(
                        table: table, plan: plan, day: day, isOpen: (day == days.first) != turned.contains(day), openMeal: openMeal ?? next,
                        toggle: { change { if turned.remove(day) == nil { turned.insert(day) } } },
                        pick: { spot in change { openMeal = spot } }, open: { page = $0 }
                    )
                    .id(day)
                    if day == days.first { MealPlanNotes(desk: desk, table: table, plan: plan) }
                }
                if !isWhole {
                    PlateLine(symbol: "lock", text: language.text("The other days are part of the paid plan."))
                        .plateGlass(padding: 14)
                } else if !hasWeek, !days.isEmpty {
                    wishes
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .apexPageMargins()
            .padding(.top, 14)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .plateFade()
        .accessibilityIdentifier("meal-plan-week-page")
        .opacity(desk.isPlanning ? 0 : 1)
        .accessibilityHidden(desk.isPlanning)
        .overlay { if desk.isPlanning { MealPlanWait(text: hasWeek || wish == .week ? "Making your week" : nil) } }
        .sheet(item: $page) { page in
            sheet(page).modifier(PlateRoomLight(light: light)).modifier(MealPlanMessage())
        }
        .onChange(of: session.dataRevision, initial: true) { look() }
        .onChange(of: plan) {
            look()
            guard let spot = landing, plan.days[spot.day]?[spot.meal] != nil else { return }
            (landing, openMeal) = (nil, spot)
            if spot.day == MealPlanFlow.daysAhead(plan, today: today).first { turned.remove(spot.day) } else { turned.insert(spot.day) }
            change { scroll.scrollTo(spot.day) } // no further than it needs, so the title stays whole where there is room
        }
        }
    }

    /// What this phone keeps next to the plan is no observed value, so it is read when something could have changed it.
    private func look() {
        goesOnUntil = session.planMark(.goesOn).flatMap { $0 == raw.days.filter { !$0.value.isEmpty }.keys.max() ? $0 : nil }
        asksForSimple = isWhole && session.planMark(.shortNight) != today && PlanFacts.shortNight(session.data) != nil
            && MealPlanFlow.asksForSimple(plan, today: today, table.facts, table.book)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            PlateHead(title: language.text(hasWeek ? "Your week" : "Your meals"))
            MealPlanClose(symbol: "slider.horizontal.3", label: "Your plan") { page = .settings }
                .accessibilityIdentifier("meal-plan-settings")
            MealPlanClose(action: close)
        }
    }

    // MARK: - What the plan did by itself

    @ViewBuilder private var notes: some View {
        let ahead = MealPlanFlow.aheadOf(plan, today: today, table.facts, table.book)
        if let back = MealPlanFlow.startsAgain(raw, today: today, table.facts) {
            VStack(alignment: .leading, spacing: 12) {
                PlateLine(symbol: "pause.circle", text: language.format("Your plan takes a break. It goes on by itself: %@.", MealPlanNames.day(back, today: today)))
                Button(language.text("Go on now")) {
                    let (today, facts, book) = (today, table.facts, table.book)
                    Task { await desk.plan(session) { MealPlanFlow.resumed($0, today: today, facts, book) } }
                }
                .buttonStyle(PlateButton())
            }
            .plateGlass()
        }
        if hasWeek, let goesOnUntil {
            HStack(alignment: .top, spacing: 6) {
                PlateLine(symbol: "calendar.badge.plus", text: language.format("The plan went on by itself, until %@.", MealPlanNames.weekday(goesOnUntil)), topic: "whole_week")
                Button {
                    session.setPlanMark(.goesOn, nil)
                    change { self.goesOnUntil = nil }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(PlateColor.soft).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("Close"))
            }
            .plateGlass(padding: 14)
        }
        if asksForSimple, let night = PlanFacts.shortNight(session.data) {
            VStack(alignment: .leading, spacing: 12) {
                PlateLine(symbol: "moon.zzz", text: language.text("Short night. Would you like the simplest dinner this evening?"), topic: "short_night")
                FlowLayout(spacing: 10) {
                    Button(language.text("Yes, keep it simple")) { simplify(night) }.buttonStyle(PlateButton())
                    Button(language.text("Leave it as it is")) { answered() }.buttonStyle(PlateButton(isMain: false))
                }
            }
            .plateGlass()
        }
        if !ahead.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ahead, id: \.dish) { PlateLine(symbol: "moon.stars", text: MealPlanNames(plan, table.words, foods: session.planFoods).tonight($0)) }
            }
            .plateGlass(padding: 14)
        }
    }

    private func simplify(_ night: MealPlan.Reason) {
        let (plan, today, facts, book) = (plan, today, table.facts, table.book)
        answered()
        Task {
            let offer = await Task.detached { PlanDay.tonight(plan, today, "dinner", stop: 0, facts, book, because: night) }.value
            if let offer { await desk.change(session) { MealPlanFlow.placed($0, .init(day: today, meal: "dinner"), offer.planned) } }
        }
    }

    private func answered() {
        session.setPlanMark(.shortNight, today)
        change { asksForSimple = false }
    }

    private var shopping: some View {
        let start = MealPlanFlow.listStart(raw, today: today), open = PlanShopping.openPacks(MealPlanFlow.forTheShop(raw, table.facts, table.book), today, table.book)
        let names = MealPlanNames(plan, table.words, foods: session.planFoods)
        return MealPlanRow(
            symbol: "basket", title: language.text("Shopping list"),
            detail: open.first.map { language.format("Still open: %@", names.pack($0, table.book)) }
                ?? (start == today ? language.text("Everything for the days you choose") : language.format("The list from %@", MealPlanNames.weekday(start)))
        ) { page = .shopping }
            .plateGlass(padding: 16)
            .accessibilityIdentifier("meal-plan-shopping")
    }

    /// The pot that waits, or the way to one while no boxes are left.
    @ViewBuilder private var prep: some View {
        let pot = raw.batches?.first(where: \.isWaiting), hasBoxes = raw.batches?.contains { $0.mine.contains { $0.gone == nil } } == true
        if let pot {
            MealPlanRow(symbol: "square.stack.3d.up", title: MealPlanNames(raw, table.words).dish(pot.dish), detail: language.format(
                "%1$@ from one pot: %2$@", PrepSay(meal: pot.meal).number(pot.mine.count), MealPlanNames.day(pot.day, today: today)
            )) { page = .prep(.pot(pot.id)) }
                .plateGlass(padding: 16)
                .accessibilityIdentifier("meal-plan-pot")
        } else if !hasBoxes, hasWeek { // without a week the question below leads there
            MealPlanRow(symbol: "square.stack.3d.up", title: language.text("Cook once, eat for days"),
                        detail: language.text("Up to 7 meals from one pot, and nothing to remember")) { page = .prep(.choose(meal: nil, dish: nil)) }
                .plateGlass(padding: 16)
                .accessibilityIdentifier("meal-plan-prep")
        }
    }

    private var library: some View {
        MealPlanRow(symbol: "books.vertical", title: language.text("All dishes"), detail: language.text("Every kitchen, for breakfast, lunch, dinner or a snack")) { page = .library }
            .plateGlass(padding: 16)
            .accessibilityIdentifier("meal-plan-library")
    }

    private var wishes: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(language.text("What would you like to cook?")).font(APEXFont.display(22, weight: .bold, cap: 34)).accessibilityAddTraits(.isHeader)
            MealPlanWishes(facts: table.facts, today: today, wish: $wish)
            if let wish {
                Button(language.text(wish == .week ? "Continue" : "Show me the dishes")) {
                    var next = raw
                    next.answers.week = true
                    (draft, page) = ((raw, next), .start(wish, today, table.facts))
                }
                    .buttonStyle(PlateButton(isWide: true))
                    .accessibilityIdentifier("meal-plan-wish-go")
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Pages

    @ViewBuilder private func sheet(_ page: Page) -> some View {
        switch page {
        case .foods(let spot):
            IngredientSheet(day: spot.day, meal: spot.meal, plan: plan, facts: table.facts, book: table.book, words: table.words,
                            save: replace, log: log, openPot: { self.page = .prep(.pot($0)) })
        case .simpler(let spot):
            PlateView(purpose: .single(day: spot.day, meal: spot.meal), plan: plan, facts: table.facts, book: table.book, words: table.words,
                      today: today, simple: simplePick, save: replace, log: log, done: { self.page = nil },
                      prep: { self.page = .prep(.choose(meal: $0, dish: $1)) })
                .apexTaskSheet()
        case .swap(let spot): MealPlanSwap(desk: desk, table: table, plan: plan, spot: spot)
        case .prep(let start): PrepHome(desk: desk, table: table, start: start)
        case .library:
            PlateSheet {
                PlateLibrary(MealPlanFlow.nextTime(MealPlanFlow.nextMain(today, table.facts), today, table.facts), plan: plan, facts: table.facts, book: table.book, words: table.words,
                             today: today, save: replace, log: log) { self.page = nil }
            }
            .apexTaskSheet()
        case .wholeWeek:
            PlateView(purpose: .setUp, plan: draft?.to ?? raw, facts: table.facts, book: table.book, words: table.words, today: today, save: { draft?.to = $0 }, log: log, done: makeWeek)
                .safeAreaPadding(.top, 20) // the grip of the sheet
                .apexTaskSheet()
        case .shopping: MealPlanShopping(desk: desk, table: table, plan: raw)
        case .settings: MealPlanSettings(desk: desk, table: table, plan: raw, close: close)
        }
    }

    private var simplePick: Binding<SimplePick> { Binding { session.simplePick } set: { session.simplePick = $0 } }

    private func replace(_ next: MealPlan) {
        let (opened, today, facts, book) = (plan, session.data.accountDay(), table.facts, table.book)
        landing = next.days.lazy.flatMap { day, meals in meals.map { (spot: MealPlanFlow.Spot(day: day, meal: $0.key), dish: $0.value.dish) } }
            .first { opened.days[$0.spot.day]?[$0.spot.meal]?.dish != $0.dish }?.spot
        Task {
            if PlanTools.keepsDishes(opened.answers, next.answers) {
                await desk.change(session) { PlanMerge.plan(from: opened, to: next, onto: $0, book: book) }
            } else { // a tool that is gone can leave meals behind that nobody here can cook
                await desk.plan(session) { MealPlanFlow.answered($0, from: opened, to: next, today: today, facts, book) }
            }
        }
    }

    /// From now on every meal is planned, around what is there already.
    private func makeWeek() {
        guard let draft else { return }
        let (today, facts, book) = (today, table.facts, table.book)
        page = nil
        Task {
            await desk.plan(session) { MealPlanFlow.answered($0, from: draft.from, to: draft.to, today: today, facts, book) }
            wish = nil
        }
    }

    private func log(_ portions: [MealPlan.Portion], _ meal: String, _ name: String, _ day: String) async -> Bool {
        await desk.log(session, portions, named: name, as: meal, on: day)
    }

    private func change(_ edit: () -> Void) { withAnimation(reduceMotion ? nil : .snappy(duration: 0.3), edit) }
}

/// One day: closed it says what is for dinner and how long the day takes, open it shows its meals.
struct MealPlanDayCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let table: MealPlanDesk.Table
    let plan: MealPlan
    let day: String
    let isOpen: Bool
    let openMeal: MealPlanFlow.Spot?
    let toggle: () -> Void
    let pick: (MealPlanFlow.Spot?) -> Void
    let open: (MealPlanWeek.Page) -> Void

    var body: some View {
        let today = session.data.accountDay(), spots = table.meals(plan, day)
        let main = spots.last { PlanLimits.isMain($0.meal, table.facts.enabled) } ?? spots.last
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(MealPlanNames.day(day, today: today))
                            .font(APEXFont.display(22, weight: .bold, cap: 34))
                            .foregroundStyle(PlateColor.text)
                        Text(isOpen ? facts(spots, today) : main.map(name) ?? "")
                            .font(APEXFont.body(15, cap: 30))
                            .foregroundStyle(PlateColor.soft)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !isOpen, let main, let dish = plan.days[day]?[main.meal]?.dish {
                        DishPhoto(dish: dish, book: table.book, size: 54).toolSign(PlanTools.cooked(dish, plan, table.book), on: 54, isAlone: true)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PlateColor.soft)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(language.text(isOpen ? "Expanded" : "Collapsed"))
            .accessibilityIdentifier("meal-plan-day-\(day)")
            if isOpen {
                ForEach(spots) { spot in
                    Rectangle().fill(PlateColor.line).frame(height: 1).padding(.vertical, 12)
                    MealPlanMealRow(table: table, plan: plan, spot: spot, isOpen: openMeal == spot,
                                    toggle: { pick(openMeal == spot ? MealPlanFlow.Spot(day: "", meal: "") : spot) }, open: open)
                }
            }
        }
        .plateGlass()
    }

    private func name(_ spot: MealPlanFlow.Spot) -> String {
        let names = MealPlanNames(plan, table.words, foods: session.planFoods)
        return switch table.there(plan, spot) {
        case .planned(let planned), .unknown(let planned): names.dish(planned.dish)
        case .usual(let usual): names.usual(usual)
        case nil: ""
        }
    }

    /// Minutes and calories of the day, for today of what is still to come.
    private func facts(_ spots: [MealPlanFlow.Spot], _ today: String) -> String {
        let left = spots.filter { day != today || PlanGoal.stillToCome(day, $0.meal, table.facts) }
        guard !left.isEmpty else { return language.text("All done for today.") }
        var minutes = 0, kcal = 0.0
        for spot in left {
            switch table.there(plan, spot) {
            case .planned(let planned), .unknown(let planned):
                minutes += session.plannedMeal(spot.meal, on: spot.day, table.book, table.words)?.minutes ?? 0
                kcal += PlanPlate.totals(planned.foods, table.book).kcal
            case .usual(let usual): kcal += usual.kcal
            case nil: break
            }
        }
        return language.format(day == today && left.count < spots.count ? "Still to come: %1$@ of cooking, %2$@ kcal" : "%1$@ of cooking, %2$@ kcal",
                               PlateSay(words: table.words).time(minutes).unbroken, MealPlanNames.number(kcal))
    }
}

/// One meal of a day. Open it says why it is there and what can be done with it.
struct MealPlanMealRow: View {
    @Environment(AppSession.self) private var session
    @Environment(MealPlanDesk.self) private var desk: MealPlanDesk?
    @Environment(\.plateLight) private var light
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let table: MealPlanDesk.Table
    let plan: MealPlan
    let spot: MealPlanFlow.Spot
    let isOpen: Bool
    let toggle: () -> Void
    let open: (MealPlanWeek.Page) -> Void

    var body: some View {
        switch table.there(plan, spot) {
        case .planned(let planned): if let meal = session.plannedMeal(spot.meal, on: spot.day, table.book, table.words) { row(planned, meal) }
        case .usual(let usual):
            quiet(names.usual(usual), figures(nil, Int(usual.kcal.rounded()), usual.protein)) {
                PlanReasonLine(reason: .init(kind: .yourHabit), names: table.words)
            }
        case .unknown(let planned):
            quiet(names.dish(planned.dish), nil) {
                PlateLine(symbol: "questionmark.circle", text: language.text("This phone does not know everything in here yet. The dish stays as it is."))
            }
        case nil: EmptyView()
        }
    }

    private func row(_ planned: MealPlan.Dish, _ meal: PlannedMeal) -> some View {
        let isPast = spot.day == session.data.accountDay() && !PlanGoal.stillToCome(spot.day, spot.meal, table.facts)
        return VStack(alignment: .leading, spacing: 12) {
            Button(action: toggle) { head(meal, isPast: isPast, isPast || isEaten || meal.from != nil ? nil : PlanTools.cooked(planned.dish, plan, table.book)) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityValue(language.text(isOpen ? "Expanded" : "Collapsed"))
                .accessibilityIdentifier("meal-plan-meal-\(spot.day)-\(spot.meal)")
            if isOpen {
                if !isPast { PlateCautions(texts: table.cautions(planned.foods)) }
                reasons(planned)
                if let box = meal.box { boxed(box) }
                actions(planned, meal.box, isPast: isPast)
            }
        }
        .opacity(isPast && !isOpen ? 0.6 : 1)
    }

    private var names: MealPlanNames { MealPlanNames(plan, table.words, foods: session.planFoods) }

    /// A meal the plan leaves alone, with the reason.
    private func quiet(_ name: String, _ figures: String?, @ViewBuilder _ line: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 14) {
                words(name, figures, size: 18)
                if isEaten { eatenTick }
            }
            .accessibilityElement(children: .combine)
            line()
        }
    }

    /// `cautions` stand in full below an open meal. A closed one only has a sign for them, so that the day stays easy to read.
    private func words(_ name: String, _ figures: String?, size: CGFloat, cautions: [String] = [], cooked: Cookbook.Dish? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(time).font(APEXFont.body(14, weight: .semibold, cap: 28)).foregroundStyle(light.tint)
            Text(name).font(APEXFont.display(size, weight: .semibold, cap: 32)).foregroundStyle(PlateColor.text)
            if let figures {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !cautions.isEmpty {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(light.tint)
                            .accessibilityLabel(cautions.joined(separator: " "))
                    }
                    Text(figures).foregroundStyle(PlateColor.soft)
                }
                .font(APEXFont.body(14, cap: 28))
            }
            if let cooked { ToolLine(dish: cooked, isSigned: cooked.photo == nil || textSize >= .accessibility1) }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var eatenTick: some View {
        DrawnTick(isOn: true, tint: PlateColor.good, size: 26).accessibilityRepresentation { Text(language.text("Eaten")) }
    }

    private func head(_ meal: PlannedMeal, isPast: Bool, _ cooked: Cookbook.Dish?) -> some View {
        let isBig = isOpen && !isPast && table.book.findDish(meal.dish)?.photo != nil
        return VStack(alignment: .leading, spacing: 10) {
            if isBig {
                DishPhoto(dish: meal.dish, book: table.book, size: 190)
                    .toolSign(cooked, on: 190)
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 14)
                    .frame(maxWidth: .infinity)
            }
            HStack(alignment: .center, spacing: 14) {
                words(meal.name, figures(meal.minutes, meal.kcal, meal.protein, from: meal.from), size: isOpen ? 21 : 18,
                      cautions: isOpen || isPast ? [] : table.cautions(meal.portions), cooked: cooked)
                if isEaten { eatenTick } else if !isBig, textSize < .accessibility1 {
                    DishPhoto(dish: meal.dish, book: table.book, size: 62).toolSign(cooked, on: 62)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var isEaten: Bool { table.facts.eaten.contains { $0.day == spot.day && $0.meal == spot.meal } }

    /// "Dinner, 18:30"
    private var time: String {
        [language.text(MealBlocks.label(for: spot.meal)), table.facts.meals.first { $0.meal == spot.meal }?.time].compactMap(\.self).joined(separator: ", ")
    }

    private func figures(_ minutes: Int?, _ kcal: Int, _ protein: Int, from: String? = nil) -> String {
        [from ?? minutes.map(PlateSay(words: table.words).time), language.format("%d kcal", kcal), language.format("%d g protein", protein)]
            .compactMap(\.?.unbroken).joined(separator: language.language == .japanese ? "、" : ", ")
    }

    @ViewBuilder private func reasons(_ planned: MealPlan.Dish) -> some View {
        let again = MealPlanFlow.again(plan, spot), whys = plan.reasons(planned)
        if again != nil || !whys.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if let again {
                    PlateLine(symbol: "square.stack.3d.up", text: language.format(
                        "One pot, two meals. The other half is for %1$@: %2$@.", MealPlanNames.weekday(again.day), language.text(MealBlocks.label(for: again.meal))
                    ), topic: "cook_twice")
                }
                ForEach(whys, id: \.self) { why in
                    PlanReasonLine(reason: why, names: table.words, amount: why.food.flatMap { food in why.grams.map { names.amount(food, $0, table.book) } })
                }
            }
        }
    }

    /// How to heat a box, or the pot it will come from.
    @ViewBuilder private func boxed(_ at: MealPrep.BoxAt) -> some View {
        if let heat = PrepSay.heat(at) {
            PlateLine(symbol: "flame", text: heat, topic: "fridge_or_freezer")
        } else {
            PlateLine(symbol: "square.stack.3d.up", text: language.format("%1$@ from one pot: %2$@", PrepSay(meal: at.batch.meal).number(at.batch.mine.count),
                                                                         MealPlanNames.day(at.batch.day, today: session.data.accountDay())), topic: "meal_prep")
        }
    }

    /// Who logs first and cooks afterwards still finds the recipe.
    private func actions(_ planned: MealPlan.Dish, _ at: MealPrep.BoxAt?, isPast: Bool) -> some View {
        let pot = at.flatMap { $0.box.place == "pot" ? $0.batch.id : nil }
        return FlowLayout(spacing: 10) {
            if let pot, !isPast {
                Button(language.text("Open the pot")) { open(.prep(.pot(pot))) }
                    .buttonStyle(PlateButton())
                    .accessibilityIdentifier("meal-plan-open-pot")
            }
            Button(language.text("Ingredients")) { open(.foods(spot)) }
                .buttonStyle(PlateButton(isMain: pot == nil && !isPast))
                .accessibilityIdentifier("meal-plan-foods")
            if !isPast {
                Button(language.text("Swap")) { open(.swap(spot)) }
                    .buttonStyle(PlateButton(isMain: false))
                    .accessibilityIdentifier("meal-plan-swap")
            }
            if !isPast, planned.from == nil, PlanLimits.isMain(spot.meal, table.facts.enabled) {
                Button(language.text(spot.day == session.data.accountDay() ? "Something else today" : "Something else that day")) { open(.simpler(spot)) }
                    .buttonStyle(PlateButton(isMain: false))
                    .accessibilityIdentifier("meal-plan-simpler")
            }
            if !isPast, plan.answers.week == false, planned.box == nil {
                Button(language.text("Take it out")) { Task { [spot] in await desk?.change(session) { MealPlanFlow.takenOut($0, spot) } } }
                    .buttonStyle(PlateButton(isMain: false))
                    .accessibilityIdentifier("meal-plan-take-out")
            }
        }
    }
}
