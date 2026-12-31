import SwiftUI

/// What to buy for the days someone chooses, in the order of a walk through the shop. A tap crosses a food off.
struct MealPlanShopping: View {
    @Environment(AppSession.self) private var session
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var count: Int?
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let plan: MealPlan

    static let aisles: [(PlanShopping.Aisle, String)] = [
        (.produce, "Fruit and vegetables"), (.meatFish, "Meat and fish"), (.dairyEggs, "Milk, cheese and eggs"), (.bread, "Bread"),
        (.dryTins, "Dry goods and tins"), (.saucesSpices, "Oil, spices and sauces"),
    ]

    var body: some View {
        let today = session.data.accountDay(), start = MealPlanFlow.listStart(plan, today: today), days = Self.days(plan, from: start)
        let until = min(count ?? days.count, days.count), names = MealPlanNames(plan, table.words, foods: session.planFoods)
        let shop = MealPlanFlow.forTheShop(plan, list: start, table.facts, table.book)
        let items = PlanShopping.shoppingList(shop, from: start, days: until, table.book).filter { table.book.foods[$0.food] != nil }
        let crossed = Set(plan.bought[start] ?? []), buy = items.filter { $0.buy > 0 }, open = PlanShopping.openPacks(shop, start, table.book)
        let isWhole = !days.prefix(until).contains { plan.days[$0]?.values.contains { MealPlanFlow.isUnknown($0, plan, table.book) } == true }
        MealPlanPage(title: language.text("Shopping list"), hint: hint(buy, crossed)) {
            VStack(alignment: .leading, spacing: 10) {
                Text(language.text("How far should it reach?")).font(APEXFont.body(16, weight: .semibold, cap: 32))
                FlowLayout(spacing: 8) {
                    ForEach(Array(days.enumerated()), id: \.element) { index, day in
                        Button(MealPlanNames.short(day, today: today)) { count = index + 1 }
                            .buttonStyle(PlateChip(isChosen: index < until))
                            .accessibilityLabel(MealPlanNames.day(day, today: today))
                            .accessibilityAddTraits(index == until - 1 ? .isSelected : [])
                    }
                }
                if start < today {
                    StackingRow(spacing: 8) {
                        Text(language.format("The list from %@", MealPlanNames.weekday(start))).font(APEXFont.body(14, cap: 30)).foregroundStyle(PlateColor.soft)
                        Button(language.text("New list from today")) { Task { await desk.change(session) { MealPlanFlow.newList($0, today: today) } } }
                            .buttonStyle(PlateLink())
                    }
                }
            }
            if !open.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(open, id: \.food) { MealPlanLine(symbol: "shippingbox", text: language.format("Still open: %@", names.pack($0, table.book)), topic: "leftovers") }
                }
                .mealPlanGlass(padding: 16)
            }
            if !plan.answers.guests.eatAlong.isEmpty {
                MealPlanLine(symbol: "person.2", text: language.text("Dinner is counted for both of you."), topic: "both_of_us")
            }
            if !isWhole {
                MealPlanLine(symbol: "exclamationmark.circle", text: language.text("This phone does not know every food of these days yet, so the list may miss one."))
            }
            ForEach(Self.aisles, id: \.0) { aisle, name in
                let here = buy.filter { $0.aisle == aisle }
                if !here.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(language.text(name)).font(APEXFont.display(20, cap: 32)).accessibilityAddTraits(.isHeader)
                        ForEach(here, id: \.food) { item in
                            row(names.food(item.food), names.basket(item, table.book), isOn: crossed.contains(item.food)) {
                                Task { await desk.change(session) { MealPlanFlow.crossed($0, item.food, on: start) } }
                            }
                        }
                    }
                    .mealPlanGlass()
                }
            }
            let home = items.filter { $0.buy <= 0 && $0.aisle != .saucesSpices }, cupboard = items.filter { $0.buy <= 0 && $0.aisle == .saucesSpices }
            if !home.isEmpty {
                MealPlanLine(symbol: "house", text: language.format("Enough at home: %@", names.list(home.map(\.food))))
            }
            if !cupboard.isEmpty {
                MealPlanLine(symbol: "cabinet", text: language.format("Should still be in your cupboard: %@", names.list(cupboard.map(\.food))))
            }
            ForEach(table.meals(plan, start).compactMap { if case .usual(let usual) = table.there(plan, $0) { usual } else { nil } }) {
                MealPlanLine(symbol: "repeat", text: language.format("Not on this list, because you always eat it: %@", names.usual($0)), topic: "habit")
            }
        } footer: {
            let left = buy.filter { !crossed.contains($0.food) }
            if !left.isEmpty {
                MealPlanFooter {
                    ShareLink(item: Self.text(left, names, table.book)) { Text(language.text("Share the list")) }
                        .buttonStyle(PlateButton(isWide: true))
                }
            }
        }
        .accessibilityIdentifier("meal-plan-list")
    }

    private func hint(_ buy: [PlanShopping.Item], _ crossed: Set<String>) -> String {
        let left = buy.count { !crossed.contains($0.food) }
        return left == 0 ? language.text("Everything is in the basket.") : language.count(left, one: "One food still to get", many: "%d foods still to get")
    }

    private func row(_ name: String, _ amount: String, isOn: Bool, _ cross: @escaping () -> Void) -> some View {
        Button(action: cross) {
            HStack(spacing: 14) {
                MealPlanTick(isOn: isOn, tint: light.warm)
                StackingRow(spacing: 8) {
                    Text(name).font(APEXFont.body(17, weight: .medium, cap: 34)).strikethrough(isOn)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(amount).font(APEXFont.body(15, weight: .semibold, cap: 30)).foregroundStyle(PlateColor.soft)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(PlateColor.text)
            .opacity(isOn ? 0.5 : 1)
            .padding(.vertical, 6)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(amount)")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("meal-plan-item")
    }

    /// The planned days a list can reach, a week at most.
    static func days(_ plan: MealPlan, from start: String) -> [String] {
        let last = MealPlanFlow.daysAhead(plan, today: start).last ?? start
        return (0..<MealPlanFlow.week).map { PlanNumbers.addDays(start, $0) }.filter { $0 <= last }
    }

    /// The list as a message: aisle by aisle, without what is in the basket.
    static func text(_ items: [PlanShopping.Item], _ names: MealPlanNames, _ book: Cookbook) -> String {
        aisles.compactMap { aisle, name in
            let here = items.filter { $0.aisle == aisle }
            guard !here.isEmpty else { return nil }
            return ([LanguageState.shared.text(name)] + here.map { "- \(names.food($0.food)), \(names.basket($0, book))" }).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}
