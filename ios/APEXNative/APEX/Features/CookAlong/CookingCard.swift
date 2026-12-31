import SwiftUI

/// What is on the stove, how long, and the call with its answers. A tap leads back to the page. It stands above the next step, also for
/// someone who switched that card off, and in its place as long as a clock runs or a call waits.
struct CookingCard<Other: View>: View {
    private struct Shown: Equatable { let dish: String?, language: AppLanguage }

    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var stove = CookStove.shared
    @State private var table: CookTable?
    @State private var isOpen = false
    @ViewBuilder let other: Other

    var body: some View {
        VStack(spacing: 0) {
            if let cooking = stove.cooking, let table { card(cooking, table) }
            if !isCalling { other }
        }
        .task(id: session.data.profile?.userID) { session.openStove() }
        .task(id: Shown(dish: stove.cooking?.pot.dish, language: language.language)) {
            guard let dinner = session.cookDinner, let (book, words) = await Cookbook.open(in: language.language) else { return table = nil }
            table = CookTable(dinner, book, words, session)
        }
        // Here and not on the card, which is gone after "Let's eat" while the page still says that it is saved.
        .fullScreenCover(isPresented: $isOpen) { CookAlong() }
    }

    private var isCalling: Bool {
        guard let cooking = stove.cooking, let table else { return false }
        return !cooking.run.openCalls(table.page).isEmpty
    }

    private func card(_ cooking: CookStove.Meal, _ table: CookTable) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { isOpen = true } label: {
                HStack(spacing: 12) {
                    DishPhoto(dish: table.dish.id, book: table.book, size: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.text("What is cooking")).font(APEXFont.body(14, weight: .bold, cap: 28)).foregroundStyle(table.light.tint)
                        Text(table.name).font(APEXFont.display(20, cap: 32)).foregroundStyle(PlateColor.text)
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
            if isCalling { CookTray(table: table, run: cooking.run) }
        }
        .modifier(MealPlanWindow(light: table.light, dish: nil, book: table.book))
        .padding(.bottom, 15)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cooking-card")
    }
}
