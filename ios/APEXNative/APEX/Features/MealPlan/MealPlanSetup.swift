import SwiftUI

/// The button that answers a question stands where the last one had its own. A second quick tap would answer the next question before
/// anybody has read it, so for half a second a new one takes no answer.
struct MealPlanFresh {
    private var since: ContinuousClock.Instant?

    mutating func appeared(at now: ContinuousClock.Instant = .now) { since = now }

    func takesAnswer(at now: ContinuousClock.Instant = .now) -> Bool { since.map { now - $0 >= .milliseconds(500) } ?? true }
}

/// The few questions before the first dinner. Whoever eats everything and eats alone answers each with one tap. Only a whole week ends
/// at the plate: for one meal or one pot the dishes come right after the last question.
struct MealPlanSetup: View {
    private enum Step { case wish, tools, diet, safety, table, plate }

    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var step = Step.wish
    @State private var wish: MealPlanWish?
    @State private var question = MealPlanFresh()
    /// The answer of the plan before this one is ticked.
    @State private var isKnown = false
    @State private var hasTicked = false
    let table: MealPlanDesk.Table
    @Binding var draft: MealPlan
    let log: PlateView.Log
    let make: (MealPlanWish) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch step {
                case .wish:
                    page {
                        VStack(alignment: .leading, spacing: 20) {
                            PlateHead(title: language.text("What would you like to cook?"))
                            MealPlanWishes(facts: table.facts, today: session.data.accountDay(), wish: $wish)
                            PlateLine(text: language.text("How this works"), topic: "what_to_cook")
                        }
                    } footer: { next().disabled(wish == nil) }
                case .tools:
                    ToolQuestion(has: Binding(get: { draft.answers.appliances }, set: { (draft.answers.appliances, hasTicked) = ($0, true) }),
                                 hint: isKnown ? "This is what you told us last time. Tap to change." : "The usual things are ticked. Tap to change.")
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            PlateFooter {
                                next("That's my kitchen")
                                if !isKnown {
                                    Text(language.text("Asked once. You can change it under the plate."))
                                        .font(APEXFont.body(14, cap: 30))
                                        .foregroundStyle(PlateColor.soft)
                                        .multilineTextAlignment(.center)
                                }
                            }
                        }
                case .diet:
                    page { MealPlanDietQuestion(answers: $draft.answers) } footer: { next() }
                case .safety:
                    MealPlanSafetyQuestion(leave: close) { move(1) }
                case .table:
                    page { MealPlanGuestQuestion(guests: $draft.answers.guests) } footer: { next() }
                case .plate:
                    PlateView(purpose: .setUp, plan: draft, facts: table.facts, book: table.book, words: table.words, today: session.data.accountDay(),
                              save: { draft = $0 }, log: log, done: { move(1) })
                }
            }
            .frame(maxHeight: .infinity)
            .plateFade()
            .id(step)
            .transition(.opacity)
        }
        .task {
            guard let had = await session.lastTools(), !hasTicked else { return }
            (draft.answers.appliances, isKnown) = (had, true)
        }
    }

    /// Who else eats is only asked for a dinner.
    private var steps: [Step] {
        let all: [Step] = [.wish, .tools, .diet, .safety]
        guard let wish, wish != .week else { return all + [.table, .plate] }
        return wish.meal == "dinner" ? all + [.table] : all
    }

    private var here: Int { steps.firstIndex(of: step) ?? 0 }

    private var header: some View {
        HStack(spacing: 14) {
            MealPlanClose(symbol: "chevron.left", label: "Back") { if step != .wish { move(-1) } else if question.takesAnswer() { close() } }
            HStack(spacing: 6) {
                ForEach(steps.indices, id: \.self) { Capsule().fill(PlateColor.text.opacity($0 <= here ? 0.95 : 0.22)).frame(height: 5) }
            }
            .accessibilityElement()
            .accessibilityLabel(language.format("Step %d of %d", here + 1, steps.count))
            MealPlanClose(action: close)
        }
        .frame(maxWidth: 560)
        .apexPageMargins()
        .padding(.vertical, 8)
    }

    private func page(@ViewBuilder _ content: () -> some View, @ViewBuilder footer: () -> some View) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: 560, alignment: .leading)
                .apexPageMargins()
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { PlateFooter(content: footer) }
    }

    private func next(_ text: String = "Continue") -> some View {
        Button(language.text(here == steps.count - 1 ? "Show me the dishes" : text)) { move(1) }
            .buttonStyle(PlateButton(isWide: true))
            .accessibilityIdentifier("meal-plan-next")
    }

    private func move(_ by: Int) {
        guard question.takesAnswer(), let wish else { return }
        guard steps.indices.contains(here + by) else { return make(wish) }
        let next = steps[here + by]
        question.appeared()
        withAnimation(reduceMotion ? nil : APEXMotion.calm) { step = next }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}

/// What the person eats, and what stays off the plate.
struct MealPlanDietQuestion: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var chooses = false
    @Binding var answers: MealPlan.Answers
    /// In the settings the page around it has the title.
    var isTitled = true

    static let diets: [(MealPlan.Diet, String)] = [
        (.everything, "Everything"), (.noPork, "No pork"), (.pescatarian, "Fish, but no meat"), (.vegetarian, "Vegetarian"), (.vegan, "Vegan"),
    ]
    /// In plain words, with where each one hides.
    static let allergens: [(id: String, name: String, hides: String)] = [
        ("gluten", "Gluten", "Wheat, rye, barley, oats, also in couscous and soy sauce"),
        ("milk", "Milk and lactose", "From cow, goat or sheep, also in whey, ghee and lactose-free milk"),
        ("egg", "Eggs", "Also in pasta and mayonnaise"),
        ("nuts", "Nuts", "Almonds, hazelnuts, walnuts, cashews, also in pesto and marzipan"),
        ("peanut", "Peanuts", "Also in satay sauce"),
        ("fish", "Fish", "Also in fish sauce and Worcestershire sauce"),
        ("crustacean", "Prawns and crab", "Also in curry paste with shrimp"),
        ("mollusc", "Mussels and squid", "Also in oyster sauce"),
        ("soy", "Soy", "Tofu, also in soy sauce"),
        ("sesame", "Sesame", "Also in hummus and tahini"),
        ("celery", "Celery", "Also in stock"),
        ("mustard", "Mustard", "Also in dressings and curry powder"),
        ("sulphite", "Sulphites", "Dried fruit and wine"),
        ("lupin", "Lupin", "In some breads"),
    ]

    /// Always in the same order, so whoever unticks a food and ticks it again keeps their week. One this app does not know stays.
    static func ticked(_ id: String, in leaveOut: [String]) -> [String] {
        let next = leaveOut.contains(id) ? leaveOut.filter { $0 != id } : leaveOut + [id]
        return Cookbook.allergens.filter(next.contains) + next.filter { !Cookbook.allergens.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if isTitled { PlateHead(title: language.text("What do you eat?")) }
            FlowLayout(spacing: 10) {
                ForEach(Self.diets, id: \.0) { diet, name in
                    chip(name, isOn: answers.diet == diet) { answers.diet = diet }
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                Text(language.text("Is there anything you leave out?"))
                    .font(APEXFont.display(21, cap: 34))
                    .accessibilityAddTraits(.isHeader)
                FlowLayout(spacing: 10) {
                    chip("Nothing", isOn: answers.leaveOut.isEmpty && !chooses) {
                        answers.leaveOut = []
                        show(false)
                    }
                    chip("Let me choose", isOn: !answers.leaveOut.isEmpty || chooses) { show(true) }
                }
                if chooses || !answers.leaveOut.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Self.allergens, id: \.id) { each in
                            let isOut = answers.leaveOut.contains(each.id)
                            MealPlanAnswer(title: language.text(each.name), detail: language.text(each.hides), isOn: isOut) {
                                answers.leaveOut = Self.ticked(each.id, in: answers.leaveOut)
                            }
                        }
                    }
                    .plateGlass()
                }
                Text(language.text("We check the ingredients we know. Products change. If a food can make you seriously ill, read the label every time."))
                    .font(APEXFont.body(14, cap: 30))
                    .foregroundStyle(PlateColor.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ name: String, isOn: Bool, _ choose: @escaping () -> Void) -> some View {
        Button(language.text(name), action: choose)
            .buttonStyle(PlateChip(isChosen: isOn))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func show(_ list: Bool) {
        withAnimation(reduceMotion ? nil : APEXMotion.calm) { chooses = list }
    }
}

/// Asked once. The answer lives in this screen only: it is never saved, sent or logged, and the picture the phone keeps for its
/// app switcher does not show it.
struct MealPlanSafetyQuestion: View {
    private struct Group: Identifiable {
        let id: Int
        let name: String
        let words: String
    }

    private static let groups = [
        Group(id: 0, name: "I am pregnant or breastfeeding",
              words: "Your needs change month by month right now, so we do not build a meal plan for you. Your midwife, doctor or a dietitian can. Logging and recipes stay open."),
        Group(id: 1, name: "I have, or had, an eating disorder",
              words: "Thank you for telling us. We will not build a plan with numbers for you. If food feels hard at the moment, a doctor or an eating disorder service can help."),
        Group(id: 2, name: "I use insulin",
              words: "A new way of eating can change how much insulin you need. Please plan this with your diabetes team first. Until then we keep to ideas and logging."),
        Group(id: 3, name: "I have kidney disease",
              words: "The protein targets in this app are not made for kidney disease. Your kidney team or a dietitian can give you your own number."),
        Group(id: 4, name: "My doctor gave me a diet", words: "Your doctor's plan comes first. We do not build a second one next to it."),
    ]

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var answer: Int?
    @State private var question = MealPlanFresh()
    let leave: () -> Void
    let next: () -> Void

    var body: some View {
        let group = scenePhase == .background || scenePhase == .inactive ? nil : answer.map { Self.groups[$0] }
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let group {
                    PlateHead(title: language.text("This is not for an app to plan"), hint: language.text(group.words))
                } else {
                    PlateHead(title: language.text("Does any of this apply to you?"), hint: language.text("We ask once and do not save your answer."))
                    VStack(spacing: 0) {
                        ForEach(Self.groups) { each in
                            MealPlanAnswer(title: language.text(each.name), isOn: false) { choose(each.id) }
                        }
                    }
                    .plateGlass()
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .apexPageMargins()
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PlateFooter {
                if group == nil {
                    Button(language.text("None of these")) { if question.takesAnswer() { next() } }
                        .buttonStyle(PlateButton(isWide: true))
                        .accessibilityIdentifier("meal-plan-none")
                } else {
                    Button(language.text("Back to my day")) { if question.takesAnswer() { leave() } }.buttonStyle(PlateButton(isWide: true))
                    Button(language.text("That does not apply to me")) { choose(nil) }.buttonStyle(PlateLink())
                }
            }
        }
        .onAppear { question.appeared() }
        .onDisappear { answer = nil }
    }

    private func choose(_ group: Int?) {
        guard question.takesAnswer() else { return }
        question.appeared()
        withAnimation(reduceMotion ? nil : APEXMotion.calm) { answer = group }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}

/// Who else sits at dinner. The app asks for nothing about the person themselves, and only this much about someone it does not know.
struct MealPlanGuestQuestion: View {
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @FocusState private var isTyping: Bool
    @Binding var guests: [MealPlan.Guest]
    var isTitled = true

    /// "Someone eats with me": whoever the plate remembers, or somebody the app starts from.
    static func together(_ guests: [MealPlan.Guest]) -> [MealPlan.Guest] {
        guests.isEmpty ? [.someone()] : guests.map {
            var known = $0
            known.onPlate = nil
            return known
        }
    }

    var body: some View {
        let together = guests.eatAlong
        VStack(alignment: .leading, spacing: 22) {
            if isTitled { PlateHead(title: language.text("Who else eats dinner?")) }
            VStack(spacing: 0) {
                MealPlanAnswer(title: language.text("Just me"), isOn: together.isEmpty) { change { guests.removeAll { $0.onPlate != true } } }
                MealPlanAnswer(title: language.text("Someone eats with me"), detail: language.text("One dish, and each of you gets the right amount"),
                               isOn: !together.isEmpty) {
                    if together.isEmpty { change { guests = Self.together(guests) } }
                }
            }
            .plateGlass()
            if let guest = $guests.first(where: { $0.wrappedValue.onPlate != true }) { form(guest) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func form(_ guest: Binding<MealPlan.Guest>) -> some View {
        let unit = WeightUnit.current(session.data.settings)
        return VStack(alignment: .leading, spacing: 18) {
            TextField(language.text("Name, if you like"), text: Binding(get: { guest.wrappedValue.name }, set: { guest.wrappedValue.name = String($0.prefix(40)) }),
                      prompt: .mealPlanHint("Name, if you like"))
                .font(APEXFont.body(17, cap: 34))
                .textContentType(.givenName)
                .submitLabel(.done)
                .mealPlanField()
            HStack(spacing: 10) {
                choice("Woman", isOn: guest.wrappedValue.sex == "female") { guest.wrappedValue.sex = "female" }
                choice("Man", isOn: guest.wrappedValue.sex == "male") { guest.wrappedValue.sex = "male" }
            }
            StackingRow(spacing: 12) {
                Text(language.text("Weight")).font(APEXFont.body(17, weight: .semibold, cap: 34)).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    TypedNumberField(title: language.text("Weight"), value: Binding(
                        get: { unit.shownValue(fromKilograms: guest.wrappedValue.kg) },
                        set: { guest.wrappedValue.kg = min(250, max(35, unit.kilograms(fromValue: $0))) }
                    ), fraction: 0...1)
                        .font(APEXFont.body(17, weight: .semibold, cap: 34))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .focused($isTyping)
                        .frame(minWidth: 60)
                    Text(unit.suffix).font(APEXFont.body(17, cap: 34)).foregroundStyle(PlateColor.soft)
                    if isTyping { HideKeyboardButton { isTyping = false } }
                }
                .mealPlanField()
                .frame(maxWidth: 220)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(language.text("What do they want?")).font(APEXFont.body(17, weight: .semibold, cap: 34))
                FlowLayout(spacing: 10) {
                    choice("Lose fat", isOn: guest.wrappedValue.goal == .recomp) { guest.wrappedValue.goal = .recomp }
                    choice("Stay as they are", isOn: guest.wrappedValue.goal == .maintain) { guest.wrappedValue.goal = .maintain }
                    choice("Build muscle", isOn: guest.wrappedValue.goal == .bulk) { guest.wrappedValue.goal = .bulk }
                }
            }
            MenuChoice(title: language.text("How much do they move?"), selection: guest.level) {
                ForEach(ActivityLevel.allCases, id: \.self) { Text(language.text($0.title)).tag($0) }
            }
            .padding(.vertical, 6) // a menu whose words take two lines still says it is one line high
            Text(language.text("Only for adults. This stays in your plan and nowhere else."))
                .font(APEXFont.body(14, cap: 30))
                .foregroundStyle(PlateColor.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .plateGlass()
    }

    private func choice(_ name: String, isOn: Bool, _ choose: @escaping () -> Void) -> some View {
        Button(language.text(name), action: choose)
            .buttonStyle(PlateChip(isChosen: isOn))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func change(_ edit: () -> Void) { withAnimation(reduceMotion ? nil : APEXMotion.calm, edit) }
}

extension View {
    /// The box of a text field in the dark room.
    func mealPlanField() -> some View {
        padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { PlateEdge(shape: RoundedRectangle(cornerRadius: 16, style: .continuous), top: 0.24) }
            .tapFocusesField()
    }
}
