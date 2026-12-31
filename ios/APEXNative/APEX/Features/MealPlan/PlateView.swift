import SwiftUI

/// The heart of the meal plan: one real dinner, a slider for how simple cooking should be, and thirty kitchens. Values in, callbacks
/// out: it never touches the session, the network or the server.
struct PlateView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    enum Purpose: Equatable {
        /// Last screen before the first plan.
        case setUp
        /// The answers of a running plan.
        case change
        /// One meal of the plan, "Tonight only".
        case single(day: String, meal: String)
    }

    enum Sheet: Identifiable {
        case ingredients, dishes, moods, eater, equipment, advantage
        var id: Self { self }
    }

    /// Puts a plate into the food log as this meal, under the name of its dish. False when that did not work.
    typealias Log = @MainActor (_ portions: [MealPlan.Portion], _ meal: String, _ name: String) async -> Bool

    let purpose: Purpose
    let plan: MealPlan
    let facts: PlanFacts
    let book: Cookbook
    let words: Cookbook.Words
    /// The day of the account, which is not always the one of the phone.
    let today: String
    /// After every choice of the person, the plan with the choice in it.
    let save: (MealPlan) -> Void
    /// "Add all 9 foods to dinner"
    let log: Log
    let done: () -> Void

    @State private var model: PlateModel
    @State private var sheet: Sheet?
    @State private var tip = 0
    @State private var advantage = 0
    /// Nothing may lie over the slider, so the way out of a running plan shows itself once the page has moved a little.
    @State private var isSliderClear = false
    @State private var isPlateGone = false
    @State private var language = LanguageState.shared

    init(purpose: Purpose, plan: MealPlan, facts: PlanFacts, book: Cookbook, words: Cookbook.Words, today: String, save: @escaping (MealPlan) -> Void,
         log: @escaping Log, done: @escaping () -> Void) {
        (self.purpose, self.plan, self.facts, self.book, self.words, self.today) = (purpose, plan, facts, book, words, today)
        (self.save, self.log, self.done) = (save, log, done)
        _model = State(initialValue: PlateModel(purpose, plan, facts, book, today: today, save: save))
    }

    private var say: PlateSay { PlateSay(words: words) }
    /// Below the grip where the plate is a sheet of its own.
    private var top: CGFloat { purpose == .setUp ? 4 : 24 }

    var body: some View {
        GeometryReader { room in
            // On a short phone the plate gives way, so the slider that changes it is in sight.
            // In the setup the button is always there, and the plate leaves it room above the first kitchens.
            let size = min(room.size.width * 0.9, room.size.height * 0.36, max(168, room.size.height - (purpose == .setUp ? 560 : 420)), 420)
            ScrollViewReader { page in
                ScrollView {
                    VStack(spacing: 0) {
                        PlateDish(model: model, say: say, size: size, open: { sheet = $0 }, take: take)
                            .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -size } action: { isPlateGone = $0 }
                        PlatePanel(model: model, openEater: { sheet = .eater }) { move(to: $0) }
                            .padding(.top, 4)
                            .onGeometryChange(for: Bool.self) { [height = room.size.height] in
                                $0.frame(in: .scrollView).maxY < height - PlateFooter.height
                            } action: { isSliderClear = $0 }
                        PlateKitchens(kitchens: book.kitchens, words: words, chosen: model.plan.answers.kitchens) { choose($0) }
                            .padding(.top, 14)
                        PlateExtras(model: model, say: say, tip: $tip, advantage: advantage, open: { sheet = $0 })
                            .padding(.top, 14)
                    }
                    .frame(maxWidth: 560)
                    .apexPageMargins()
                    .padding(.top, top)
                    .padding(.bottom, PlateFooter.height + 12)
                    .frame(maxWidth: .infinity)
                    .id("page")
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("plate")
                .overlay(alignment: .top) {
                    if isPlateGone, let dinner = model.shown {
                        PlateSmall(dinner: dinner, book: book, say: say, recipes: model.plan.recipes) {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.45)) { page.scrollTo("page", anchor: .top) }
                        }
                        .frame(maxWidth: 560)
                        .apexPageMargins()
                        .padding(.top, top)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? APEXMotion.calm : .snappy(duration: 0.34), value: isPlateGone)
            }
        }
        .overlay(alignment: .bottom) {
            if isSliderClear || purpose == .setUp {
                PlateFooter(text: purpose == .setUp ? "Make my week" : "Done", done: finish)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? APEXMotion.calm : .snappy(duration: 0.34), value: isSliderClear)
        .background { PlateBackdrop(light: model.light, stop: model.stop) }
        .foregroundStyle(PlateColor.text)
        .modifier(PlateRoomLight(light: model.light))
        .sheet(item: $sheet) { sheet in
            PlateSheets(sheet: sheet, model: model, say: say, advantage: $advantage, log: log, take: take)
                .modifier(PlateRoomLight(light: model.light))
                .modifier(MealPlanMessage())
        }
        .task { model.open() }
        .onChange(of: plan) { _, next in model.adopt(next, save: save) }
        .onDisappear { model.rest() }
    }

    private func move(to stop: Int) {
        model.move(to: stop)
        tip += 1
    }

    private func choose(_ kitchens: [String]) {
        model.choose(kitchens: kitchens)
        tip = 0
    }

    private func take(_ dish: MealPlan.Dish) {
        sheet = nil
        model.take(dish)
        done()
    }

    private func finish() {
        model.rest()
        done()
    }
}

/// The plan is a dark room at any time of day, on a phone in light mode too, and everything in it takes the light of its kitchen.
struct PlateRoomLight: ViewModifier {
    let light: PlateLight

    func body(content: Content) -> some View {
        content
            .environment(\.plateLight, light)
            .tint(light.tint)
            .environment(\.colorScheme, .dark)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .preferredColorScheme(.dark)
    }
}

/// The way on. It stays in reach while someone goes through the kitchens.
private struct PlateFooter: View {
    static let height: CGFloat = 82
    let text: String
    let done: () -> Void
    @State private var language = LanguageState.shared

    var body: some View {
        Button(language.text(text), action: done)
        .accessibilityIdentifier("plate-done")
        .buttonStyle(PlateButton(isWide: true))
        .frame(maxWidth: 560)
        .apexPageMargins()
        .padding(.top, 22)
        .padding(.bottom, 8)
        .background {
            LinearGradient(colors: [PlateColor.night.opacity(0), PlateColor.night.opacity(0.92)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45))
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }
}
