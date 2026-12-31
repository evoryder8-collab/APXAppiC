import SwiftUI

/// What is on the stove, how long, and the call with its answers. A tap leads back to the page. It stands above the next step, also for
/// someone who switched that card off, and in its place as long as a clock runs or a call waits.
struct CookingCard<Other: View>: View {
    private struct Shown: Equatable { let dish: String?, language: AppLanguage }
    private enum Page: Identifiable, Hashable { case stove, boxes(String); var id: Self { self } }

    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var stove = CookStove.shared
    @State private var table: CookTable?
    /// The dish in the boxes that cool.
    @State private var boxed: (dish: Cookbook.Dish, name: String, book: Cookbook)?
    @State private var page: Page?
    @ViewBuilder let other: Other

    var body: some View {
        VStack(spacing: 0) {
            if let cooking = stove.cooking, let table { card(cooking, table) }
            if let cooling = stove.cooling, let boxed { card(cooling, boxed.dish, boxed.name, boxed.book) }
            if !isCalling { other }
        }
        .task(id: session.data.profile?.userID) { session.openStove() }
        .task(id: Shown(dish: stove.cooking?.pot.dish, language: language.language)) {
            guard let dinner = session.cookDinner, let (book, words) = await Cookbook.open(in: language.language) else { return table = nil }
            table = CookTable(dinner, book, words, session)
        }
        .task(id: Shown(dish: stove.cooling?.dish, language: language.language)) {
            guard let id = stove.cooling?.dish, let (book, words) = await Cookbook.open(in: language.language), let dish = book.findDish(id) else { return boxed = nil }
            boxed = (dish, words.dish(id) ?? "", book)
        }
        // Here and not on the card, which is gone after "Let's eat" while the page still says that it is saved.
        .fullScreenCover(item: $page) { page in
            if case .boxes(let batch) = page { CookAlong(boxes: batch) } else { CookAlong() }
        }
    }

    private var isCalling: Bool {
        guard let cooking = stove.cooking, let table else { return false }
        return !cooking.run.openCalls(table.page).isEmpty
    }

    private func card(_ cooking: CookStove.Meal, _ table: CookTable) -> some View {
        window(table.dish, table.name, title: "What is cooking", opens: .stove, table.book, table.light) { if isCalling { CookTray(table: table, run: cooking.run) } }
            .accessibilityIdentifier("cooking-card")
    }

    private func card(_ cooling: CookStove.Cooling, _ dish: Cookbook.Dish, _ name: String, _ book: Cookbook) -> some View {
        window(dish, name, title: "Your boxes", opens: .boxes(cooling.batch), book, PlateLight(book.kitchens.first { $0.id == dish.kitchen })) {
            BoxClock(cooling: cooling) { stove.cooled() }
        }
            .accessibilityIdentifier("cooling-card")
    }

    private func window(_ dish: Cookbook.Dish, _ name: String, title: String, opens: Page, _ book: Cookbook, _ light: PlateLight,
                        @ViewBuilder clock: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { page = opens } label: {
                HStack(spacing: 12) {
                    DishPhoto(dish: dish.id, book: book, size: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.text(title)).font(APEXFont.body(14, weight: .bold, cap: 28)).foregroundStyle(light.tint)
                        Text(name).font(APEXFont.display(20, cap: 32)).foregroundStyle(PlateColor.text)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(PlateColor.soft).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("cooking-card-open")
            clock()
        }
        .modifier(MealPlanWindow(light: light, dish: nil, book: book))
        .padding(.bottom, 15)
        .accessibilityElement(children: .contain)
    }
}
