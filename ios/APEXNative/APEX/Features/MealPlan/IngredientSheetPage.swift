import SwiftUI

/// The foods of one dish with their grams. Everything can be changed, and "Fit the rest" moves what the person did not touch.
struct IngredientPage: View {
    let start: PlateServing
    let table: PlanTable
    let day: String
    let meal: String
    let eats: PlateEats
    /// The other one at the table, when both eat from one pot.
    var guest: PlanFacts?
    let say: PlateSay
    var recipes: [MealPlan.Recipe] = []
    let isAdded: Bool
    /// The plate this page belongs to takes the way of cooking over. Without one it is for this meal only.
    var changeWay: ((MealPlan.Way) -> Void)?
    /// Takes the tools at home when the person has a missing one after all. Without it the page only says what is missing.
    var have: (([String]) -> Void)?
    /// After every change.
    var changed: ((PlateServing) -> Void)?
    /// Comes back once the plate is in the day, or when that failed.
    let add: @MainActor (PlateServing) async -> Void
    /// Somebody cooked along, and the page they cooked from put the plate into the day.
    let eaten: (PlateServing) -> Void
    /// Puts the dish into the plan for this one meal.
    var take: ((MealPlan.Dish) -> Void)?
    var isTonight = true
    /// The page of the pot this meal comes out of, while nobody has cooked it.
    var openPot: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var language = LanguageState.shared
    @State private var now: PlateServing
    @State private var isFitted = false
    @State private var missing: Missing?
    /// The way the tools at home cook it, also one that was named here.
    @State private var dish: Cookbook.Dish
    @State private var isTakenAnyway = false
    /// On its way into the day. Nothing moves until it is there.
    @State private var isAdding = false
    @State private var cooks: CookDinner?
    /// Foods from the search or a scan, by the key they have on this plate.
    @State private var others: [String: Food] = [:]

    private struct Missing: Hashable { let food: String }

    init(start: PlateServing, table: PlanTable, day: String, meal: String, eats: PlateEats, guest: PlanFacts? = nil, say: PlateSay,
         recipes: [MealPlan.Recipe] = [], isAdded: Bool, changeWay: ((MealPlan.Way) -> Void)? = nil, have: (([String]) -> Void)? = nil,
         changed: ((PlateServing) -> Void)? = nil, add: @escaping @MainActor (PlateServing) async -> Void, eaten: @escaping (PlateServing) -> Void,
         take: ((MealPlan.Dish) -> Void)? = nil, isTonight: Bool = true, openPot: (() -> Void)? = nil) {
        (self.start, self.table, self.day, self.meal, self.eats, self.guest) = (start, table, day, meal, eats, guest)
        (self.say, self.recipes, self.isAdded, self.changeWay, self.changed) = (say, recipes, isAdded, changeWay, changed)
        (self.add, self.eaten, self.take, self.isTonight, self.have, self.openPot) = (add, eaten, take, isTonight, have, openPot)
        _now = State(initialValue: start)
        _dish = State(initialValue: start.dish)
    }

    /// A box holds what it holds. It was cooked and weighed before.
    private var isBox: Bool { start.planned.box != nil }
    /// A pot for two, a box and a plate that is in the day already show their grams and keep them.
    private var isFixed: Bool { isAdded || isBox || now.pot != nil }
    private var isOutside: Bool { !now.isPlannable(table.book) }

    var body: some View {
        PlatePage(title: say.dish(start.dish, recipes: recipes), kicker: say.meal(meal, for: eats)) {
            if !isBox {
                tools.padding(.bottom, 14)
                ways
            }
            IngredientGoals(serving: now).padding(.top, 16)
            verdict
            if let pot = now.pot { shares(pot) }
            foods
            let cautions = say.cautions(now)
            if !cautions.isEmpty { PlateCautions(texts: cautions).padding(.top, 14) }
            cooking
        } footer: { ends }
        .disabled(isAdding)
        .navigationDestination(item: $missing) { gone in
            IngredientMissing(name: name(gone.food), standIns: table.standIns(for: gone.food, in: now), table: table, say: say) { found in
                missing = nil
                replace(gone.food, with: found)
            }
        }
    }

    // MARK: - Above the foods

    @ViewBuilder
    private var tools: some View {
        if let missing = dish.missing, let have, !isTakenAnyway, !isAdded {
            NoToolCard(missing: missing, anyway: {
                if let take, !isOutside { take(now.chosen(isTonight: isTonight)) } else { withAnimation(APEXMotion.calm) { isTakenAnyway = true } }
            }, have: { new in
                let answers = table.plan.answers, all = Cookbook.appliances.filter { answers.appliances.contains($0) || new.contains($0) }
                if let known = table.book.findDish(dish.id) {
                    withAnimation(APEXMotion.calm) { dish = PlanTools.inKitchen(PlanEater.dishFor(known, answers, table.book), all, table.book) }
                }
                have(all)
            })
        } else {
            ToolLine(dish: dish, isSigned: true, opens: true)
        }
    }

    private var ways: some View {
        FlowLayout() {
            ForEach([(MealPlan.Way.original, "Original recipe"), (.tailored, "Goal tailored")], id: \.0) { way, name in
                Button(language.text(name)) { choose(way) }
                    .buttonStyle(PlateChip(isChosen: now.way == way))
                    .accessibilityAddTraits(now.way == way ? .isSelected : [])
                    .accessibilityIdentifier("ingredients-\(way.rawValue)")
            }
        }
        .disabled(isAdded)
        .sensoryFeedback(.selection, trigger: now.way)
    }

    private var verdict: some View {
        StackingRow(spacing: 12) {
            Text(say.verdict(now, eats, isFitted: isFitted))
                .font(APEXFont.body(16, weight: .semibold, cap: 34))
                .foregroundStyle(PlateColor.words)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("ingredients-verdict")
            if !now.hand.isEmpty, now.hit != .onGoal, !isFitted, !isFixed {
                Button(language.text("Fit the rest")) { change(now.fitAgain(table), isFitted: true) }
                    .buttonStyle(PlateChip(isChosen: true))
                    .accessibilityIdentifier("ingredients-fit")
                    .transition(.opacity)
            }
        }
        .frame(minHeight: 46)
        .padding(.top, 8)
        .animation(APEXMotion.calm, value: now.hit)
    }

    /// Shares of the pot in percent that add up to 100.
    @ViewBuilder
    private func shares(_ pot: PlateServing.Pot) -> some View {
        let whole = now.foods.first?.grams ?? 1, mine = Int((100 * (pot.mine.first?.grams ?? 0) / max(1, whole)).rounded())
        PlateLine(text: language.format("One pot. %1$d %% of it is yours, %2$d %% is for the other one.", mine, 100 - mine), topic: "both_of_us")
        PlateHeading(text: "In the pot")
    }

    // MARK: - The foods

    @ViewBuilder
    private var foods: some View {
        let known = now.foods.filter { now.book.foods[$0.food] != nil }, beside = known.filter { now.sides.contains($0.food) }
        let own = known.filter { !now.sides.contains($0.food) }, taste = own.filter { now.book.foods[$0.food]?.kind == .taste }
        rows(own.filter { now.book.foods[$0.food]?.kind != .taste }).padding(.top, 6)
        if !isFixed {
            Text(language.text("Tap a food you don’t have, and something else takes its place."))
                .font(APEXFont.body(14, weight: .medium, cap: 30))
                .foregroundStyle(PlateColor.soft)
                .padding(.top, 10)
        }
        if let first = beside.first.flatMap({ now.book.foods[$0.food] }) {
            PlateHeading(text: "Next to it")
            PlateLine(text: say.brings(first), topic: "next_to_it")
            rows(beside)
        }
        if !taste.isEmpty {
            PlateHeading(text: "For the taste")
            Text(say.tastes(taste.map { (name($0.food), $0.grams) }))
                .font(APEXFont.body(15, weight: .medium, cap: 32))
                .lineSpacing(3)
                .foregroundStyle(PlateColor.words)
        }
    }

    private func rows(_ portions: [MealPlan.Portion]) -> some View {
        VStack(spacing: 0) {
            ForEach(portions, id: \.food) { each in
                if let food = now.book.foods[each.food] {
                    IngredientRow(
                        name: name(each.food), about: say.about(each.food, food, each.grams), grams: each.grams, say: say, isFixed: isFixed,
                        isSet: now.hand.contains(each.food), why: now.why(each.food),
                        isLast: each.food == portions.last?.food, move: { step(each.food, $0) }, miss: { missing = Missing(food: each.food) }
                    )
                }
            }
        }
        .padding(.horizontal, 14)
        .modifier(PlateGlass(radius: 24))
    }

    // MARK: - Cooking

    @ViewBuilder
    private var cooking: some View {
        let steps = PlanTools.stepsFor(dish, now.planned, table.book)
        if let box = now.planned.box.flatMap({ MealPrep.find($0, in: table.plan) }) {
            if let heat = PrepSay.heat(box) {
                PlateHeading(text: "How to heat it")
                note(heat)
            } else if let openPot {
                Button(language.text("Open the pot"), action: openPot)
                    .buttonStyle(PlateButton(isMain: false, isWide: true))
                    .padding(.top, 22)
                    .accessibilityIdentifier("ingredients-pot")
            }
        } else if !steps.isEmpty {
            PlateHeading(text: "How to cook it")
            // Of the steps shown here, also after "I have one now".
            let raw = table.leftRaw(in: PlateServing(dish, now.planned, now.goal, now.book))
            if !raw.isEmpty {
                PlateCautions(texts: [language.format("These steps do not cook this through: %@. Unless it is already cooked, cook it through first.", say.list(raw.map(name)))])
            }
            // What finishes an earlier pot only has to get warm.
            if now.planned.from == nil {
                Button { cooks = dinner } label: { Label(say.words.cook["now"] ?? "", systemImage: "flame") }
                    .buttonStyle(PlateButton(isMain: false, isWide: true))
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("ingredients-cook")
                    .fullScreenCover(isPresented: Binding { cooks != nil } set: { if !$0 { cooks = nil } }) {
                        CookAlong(cooks) { eaten(now) }
                    }
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in IngredientStep(number: index + 1, line: say.step(step, name)) }
        } else if let how = say.words.how[dish.id] {
            PlateHeading(text: "How to cook it")
            note(how)
        }
        if PlanTools.isOvernight(steps) { note(language.text("Something soaks or rests overnight. Start the evening before.")) }
        if dish.raw == true { note(language.text("This one is eaten raw. Buy it very fresh, and made for that.")) }
        // The notes of the cookbook are English only.
        if language.language == .english, let text = dish.note, now.isAsWritten(table.book) { note(text) }
        if let url = dish.source.flatMap(URL.init), let host = url.host() {
            Button(language.format("Recipe from %@", host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)) { openURL(url) }
                .buttonStyle(PlateLink())
                .padding(.leading, -10)
                .accessibilityAddTraits(.isLink)
        }
    }

    private var dinner: CookDinner {
        let plan = table.plan
        let whole = now.pot == nil ? MealPlanFlow.pot(plan, .init(day: day, meal: meal), now.planned, table.facts, now.book) : (dish: now.planned, plates: 2)
        return CookDinner(
            meal: .init(day: day, meal: meal, pot: whole.dish, appliances: plan.answers.appliances, learned: CookStove.shared.learned, touched: .now),
            mine: eats == .guest ? [] : now.mine, plates: whole.plates
        )
    }

    private func note(_ text: String) -> some View {
        Text(text).font(APEXFont.body(15, weight: .medium, cap: 32)).lineSpacing(3).foregroundStyle(PlateColor.words).padding(.top, 10)
    }

    // MARK: - The end

    @ViewBuilder
    private var ends: some View {
        if isAdded {
            HStack(spacing: 9) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(PlateColor.good).accessibilityHidden(true)
                Text(language.text("Added. You can still change every amount in your day."))
            }
            .font(APEXFont.body(15, weight: .semibold, cap: 30))
            .foregroundStyle(PlateColor.text)
            .frame(minHeight: 52)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ingredients-added")
        } else if eats != .guest {
            Button(now.pot == nil ? say.add(now.foods.count, to: meal) : say.addPart(to: meal)) {
                isAdding = true
                Task {
                    await add(now)
                    isAdding = false
                }
            }
            .accessibilityIdentifier("ingredients-add")
        }
        if !isAdded, take != nil || changed != nil {
            if isOutside {
                Text(language.text("The plan does not know this food, so it only goes into your day."))
                    .font(APEXFont.body(14, weight: .medium, cap: 30))
                    .foregroundStyle(PlateColor.words)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ingredients-only-day")
            } else if let take {
                Button(language.text(isTonight ? "Take this one tonight" : "Take this one")) { take(now.chosen(isTonight: isTonight)) }
                    .buttonStyle(PlateButton(isMain: false, isWide: true))
                    .accessibilityIdentifier("ingredients-take")
            }
        }
    }

    // MARK: - Changing it

    private func name(_ key: String) -> String { others[key]?.localizedName(language.language) ?? say.words.foods[key] ?? key }

    private func change(_ next: PlateServing, isFitted: Bool = false) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.4)) { (now, self.isFitted) = (next, isFitted) }
        changed?(next)
    }

    private func step(_ key: String, _ direction: Double) {
        if let next = now.setByHand(key, by: direction) { change(next) }
    }

    private func choose(_ way: MealPlan.Way) {
        guard way != now.way else { return }
        changeWay?(way)
        guard now.pot != nil, let guest else { return change(now.fitAgain(table, way: way)) }
        change(table.with(way).serve(start.dish, day, meal, with: guest))
    }

    private func replace(_ key: String, with found: IngredientMissing.Found) {
        switch found {
        case .nothing: change(now.leaveOut(key, table), isFitted: true)
        case .food(let other): change(now.takeInstead(other, for: key, table), isFitted: true)
        case .label(let food, let label):
            let other = food.id.lowercased()
            others[other] = food
            change(now.takeInstead(other, label: label, for: key, table), isFitted: true)
        }
    }
}

/// The four numbers of this meal. The mark is the goal.
private struct IngredientGoals: View {
    let serving: PlateServing

    var body: some View {
        // Beside each other where they fit, so that the foods begin on the first screen.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { protein; carbs; fat; calories }
            VStack(spacing: 14) {
                HStack(spacing: 18) { protein; carbs }
                HStack(spacing: 18) { fat; calories }
            }
            VStack(spacing: 14) { protein; carbs; fat; calories }
        }
    }

    private var protein: some View { IngredientGoal(name: "Protein", unit: "%d g", now: serving.totals.protein, goal: serving.goal.protein) }
    private var carbs: some View { IngredientGoal(name: "Carbs", unit: "%d g", now: serving.totals.carbs, goal: serving.goal.carbs) }
    private var fat: some View { IngredientGoal(name: "Fat", unit: "%d g", now: serving.totals.fat, goal: serving.goal.fat) }
    private var calories: some View { IngredientGoal(name: "Calories", unit: "%d", now: serving.totals.kcal, goal: serving.goal.kcal) }
}

private struct IngredientGoal: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let name: String
    let unit: String
    let now: Double
    let goal: Double

    /// Where the goal stands on the bar, so that more than the goal shows too.
    private static let mark = 0.8

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(language.text(name)).font(APEXFont.body(13, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft).fixedSize()
            Text(language.format(unit, Int(now.rounded())).unbroken)
                .font(APEXFont.display(20, cap: 34))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText(value: now))
                .foregroundStyle(PlateColor.text)
                .fixedSize()
            GeometryReader { bar in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(LinearGradient(colors: [light.deep, light.warm], startPoint: .leading, endPoint: .trailing))
                        .frame(width: bar.size.width * min(1, now / max(1, goal) * Self.mark))
                    Capsule().fill(.white).frame(width: 2, height: 13).offset(x: bar.size.width * Self.mark - 1)
                }
                .frame(height: 7)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 13)
            .padding(.vertical, 2)
            Text(language.format("goal %@", language.format(unit, Int(goal.rounded()))).unbroken)
                .font(APEXFont.body(12.5, weight: .medium, cap: 28))
                .foregroundStyle(PlateColor.soft)
                .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct IngredientStep: View {
    @Environment(\.plateLight) private var light
    let number: Int
    let line: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(APEXFont.display(17, cap: 32)).monospacedDigit().foregroundStyle(light.tint).frame(minWidth: 18, alignment: .leading)
            Text(line).font(APEXFont.body(16, weight: .medium, cap: 34)).foregroundStyle(PlateColor.words)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Rectangle().fill(PlateColor.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}
