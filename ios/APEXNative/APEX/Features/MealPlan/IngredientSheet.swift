import SwiftUI

/// One planned meal, gram by gram. What is changed here is kept in the plan.
struct IngredientSheet: View {
    let day: String
    let meal: String
    let plan: MealPlan
    let facts: PlanFacts
    let book: Cookbook
    let words: Cookbook.Words
    let save: (MealPlan) -> Void
    let log: ([MealPlan.Portion], _ meal: String) -> Void

    @State private var opened: (table: PlanTable, serving: PlateServing)?
    @State private var isAdded = false

    var body: some View {
        let light = PlateLight(book.kitchens.first { $0.id == opened?.serving.dish.kitchen })
        PlateSheet {
            ZStack {
                PlatePageGround()
                if let opened {
                    IngredientPage(
                        start: opened.serving, table: opened.table, day: day, meal: meal, eats: .myself, say: PlateSay(words: words), recipes: plan.recipes,
                        isAdded: isAdded, changeWay: { way in keep { $0.answers.way = way } },
                        changed: { serving, gone in keep { Self.put(serving, gone: gone, day, meal, into: &$0, book) } },
                        add: { serving in
                            log(serving.mine, meal)
                            isAdded = true
                        }
                    )
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .modifier(PlateRoomLight(light: light))
        .apexTaskSheet()
        .task {
            guard opened == nil, let planned = plan.days[day]?[meal] else { return }
            let (plan, facts, book, day, meal) = (plan, facts, book, day, meal)
            opened = await Task.detached(priority: .userInitiated) {
                let table = PlanTable(plan, facts, book)
                return table.serving(planned, day, meal).map { (table, $0) }
            }.value
        }
    }

    private func keep(_ edit: (inout MealPlan) -> Void) {
        var next = plan
        edit(&next)
        if next != plan { save(next) }
    }

    /// Writes a changed plate back. The plan holds foods of the cookbook only, so one with a searched or scanned food stays out of it.
    /// `gone` is the food that was swapped away: twice, and it stops coming.
    static func put(_ serving: PlateServing, gone: String?, _ day: String, _ meal: String, into plan: inout MealPlan, _ book: Cookbook) {
        guard var dish = plan.days[day]?[meal], serving.foods.allSatisfy({ book.foods[$0.food] != nil }) else { return }
        (dish.foods, dish.way) = (serving.foods, serving.way)
        dish.sides = serving.sides.isEmpty ? nil : serving.sides
        dish.hand = serving.hand.isEmpty ? nil : serving.hand
        plan.days[day]?[meal] = dish
        if let gone { plan.swaps.append(.init(day: day, meal: meal, dish: dish.dish, food: gone)) }
    }
}
