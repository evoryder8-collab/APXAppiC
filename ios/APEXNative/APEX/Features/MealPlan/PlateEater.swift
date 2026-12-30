import SwiftUI

/// "Who is this for?" The app knows the person, so it only ever asks about someone else, and only once.
struct PlateEater: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    /// The weight while the finger moves it. The plate follows once it has let go.
    @State private var kg: Double?
    let model: PlateModel
    let say: PlateSay

    var body: some View {
        let guest = model.guest
        PlatePage(title: language.text("Who is this for?")) {
            PlateChoice(options: [(PlateEats.myself, "Myself"), (.guest, "Someone else"), (.both, "Both of us")], chosen: model.eats) { model.choose($0) }
                .accessibilityIdentifier("plate-eats")
            if model.eats != .guest { meal("This meal", model.facts) }
            if model.eats == .myself {
                hint("Your goal comes from your profile. Change it there and every plate changes with it.").padding(.top, 10)
            } else {
                question("Who is it?") {
                    PlateChoice(options: [("female", "Woman"), ("male", "Man")], chosen: guest.sex) { change(\.sex, $0) }
                }
                question("Body weight", value: WeightUnit.current(session.data.settings).format(kilograms: kg ?? guest.kg)) {
                    Slider(value: Binding { kg ?? guest.kg } set: { kg = $0 }, in: 40...150, step: 1) { isMoving in
                        guard !isMoving, let now = kg else { return }
                        change(\.kg, now)
                        kg = nil
                    }
                    .frame(minHeight: 44)
                    .accessibilityLabel(language.text("Body weight"))
                    .accessibilityValue(WeightUnit.current(session.data.settings).format(kilograms: kg ?? guest.kg))
                }
                question("What do they want?") {
                    PlateChoice(options: [(Goal.recomp, "Lose fat"), (.maintain, "Keep weight"), (.bulk, "Build muscle")], chosen: guest.goal) { change(\.goal, $0) }
                }
                question("How much do they move?") {
                    PlateChoice(options: [(ActivityLevel.sedentary, "Little"), (.light, "Some"), (.moderate, "A lot")], chosen: guest.level) { change(\.level, $0) }
                }
                meal("Their meal", model.theirs).padding(.top, 8)
                PlateReasonLine(topic: "someone_else", text: language.text("You set this once. Their food does not go into your own day."))
            }
        } footer: {}
    }

    private func change<Value>(_ part: WritableKeyPath<MealPlan.Guest, Value>, _ value: Value) {
        var guest = model.guest
        guest[keyPath: part] = value
        model.choose(guest)
    }

    private func question(_ title: String, value: String? = nil, @ViewBuilder _ answers: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(language.text(title)).font(APEXFont.body(16, weight: .semibold, cap: 32)).foregroundStyle(PlateColor.words)
                Spacer(minLength: 12)
                if let value { Text(value).font(APEXFont.display(19, cap: 32)).monospacedDigit() }
            }
            answers()
        }
        .padding(.top, 20)
    }

    private func meal(_ title: String, _ facts: PlanFacts) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(language.text(title)).font(APEXFont.body(14, weight: .semibold, cap: 30)).foregroundStyle(PlateColor.soft)
            Text(say.numbers(PlanGoal.goalOf(model.day, model.meal, facts))).font(APEXFont.body(17, weight: .semibold, cap: 32)).foregroundStyle(PlateColor.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .modifier(PlateGlass(radius: 20))
        .padding(.top, 14)
        .accessibilityElement(children: .combine)
    }

    private func hint(_ text: String) -> some View {
        Text(language.text(text)).font(APEXFont.body(15, weight: .medium, cap: 32)).foregroundStyle(PlateColor.soft)
    }
}
