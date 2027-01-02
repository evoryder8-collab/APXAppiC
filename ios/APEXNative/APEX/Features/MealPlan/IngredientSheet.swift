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
    let log: PlateView.Log
    /// Opens the page of a pot, by its batch.
    let openPot: (String) -> Void

    @State private var opened: (table: PlanTable, serving: PlateServing)?
    @State private var isAdded = false

    var body: some View {
        let light = PlateLight(book.kitchens.first { $0.id == opened?.serving.dish.kitchen })
        PlateSheet {
            ZStack {
                PlateBackdrop(light: light, stop: 0)
                if let opened {
                    IngredientPage(
                        start: opened.serving, table: opened.table, day: day, meal: meal, eats: .myself, say: PlateSay(words: words), recipes: plan.recipes,
                        isAdded: isAdded,
                        changed: opened.serving.planned.box == nil ? { serving in keep { Self.put(serving, day, meal, into: &$0, facts, book) } } : nil,
                        add: { serving in isAdded = await log(serving.mine, meal, PlateSay(words: words).dish(serving.dish, recipes: plan.recipes), day) },
                        eaten: { _ in isAdded = true },
                        openPot: opened.serving.planned.box.map { box in { openPot(box.batch) } }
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
                return table.servePlanned(planned, day, meal).map { (table, $0) }
            }.value
            isAdded = opened.map { facts.hasEaten($0.serving.mine, day, meal) } ?? false
        }
    }

    private func keep(_ edit: (inout MealPlan) -> Void) {
        var next = plan
        edit(&next)
        if next != plan { save(next) }
    }

    /// Writes a changed plate back. One with a food from outside the cookbook stays out of the plan.
    /// A food that was swapped away is remembered: twice, and it stops coming.
    static func put(_ serving: PlateServing, _ day: String, _ meal: String, into plan: inout MealPlan, _ facts: PlanFacts, _ book: Cookbook) {
        var next = serving.planned
        guard let before = plan.days[day]?[meal], before.dish == next.dish, serving.isPlannable(book) else { return }
        // Chosen for this meal, so new answers may not put another dish here.
        if before.mine == true || before.way != next.way { next.mine = true }
        // Setting a table takes a moment, and a step of some grams swaps nothing away.
        if before.instead != next.instead || PlanPlate.takenOff(before) != PlanPlate.takenOff(next) {
            plan.swaps += PlanTable(plan, facts, book).swappedAway(day, meal, next)
        }
        plan.days[day]?[meal] = next
    }
}
