import SwiftUI

/// "Simple plate" under every kitchen, with the three parts the person picked. It stays when the kitchen changes and when the app
/// comes back.
struct SimplePick: Codable, Equatable, Sendable {
    var isOn = false
    /// Nil until they picked one: then it is what they eat most.
    var protein: String?
    var side: String?
    var green: String?
    /// Only salt, pepper and lemon, in every kitchen.
    var isPlain = false

    func kitchen(_ plan: MealPlan) -> String {
        let first = plan.answers.kitchens.first ?? "mixed"
        return isPlain && first != "pure" ? "plain" : first // Pure has only a few foods anyway
    }

    /// What lies on the plate. A part they cannot have gives way to the one they eat most.
    func choice(_ parts: PlanDay.SimpleParts, _ kitchen: String, _ stop: Int) -> SimplePlate.Choice? {
        func one(_ wish: String?, _ of: [String]) -> String? { wish.flatMap { of.contains($0) ? $0 : nil } ?? of.first }
        guard let protein = one(protein, parts.proteins), let side = one(side, parts.sides), let green = one(green, parts.greens) else { return nil }
        return .init(protein: protein, side: side, green: green, kitchen: kitchen, stop: stop)
    }
}

extension AppSession {
    var simplePick: SimplePick {
        get { planMark(.simplePlate).flatMap { try? JSONDecoder().decode(SimplePick.self, from: Data($0.utf8)) } ?? SimplePick() }
        set { setPlanMark(.simplePlate, (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) }) }
    }
}

/// "Thai dishes | Simple plate"
struct PlateSwitch: View {
    @State private var language = LanguageState.shared
    let kitchen: String
    let isSimple: Bool
    let choose: (Bool) -> Void

    var body: some View {
        // Two long names stand below each other instead of being cut.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { both }
            VStack(spacing: 0) { both }
        }
        .padding(3)
        .background {
            let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
            shape.fill(.black.opacity(0.34))
            PlateEdge(shape: shape, top: 0.3)
        }
        .sensoryFeedback(.selection, trigger: isSimple)
    }

    @ViewBuilder private var both: some View {
        half(language.format("%@ dishes", kitchen), false, "plate-switch-dishes")
        half(language.text("Simple plate"), true, "plate-switch-simple")
    }

    private func half(_ name: String, _ value: Bool, _ identifier: String) -> some View {
        let isChosen = isSimple == value
        return Button { choose(value) } label: {
            Text(name)
                .font(APEXFont.body(15, weight: .semibold, cap: 30))
                .foregroundStyle(isChosen ? PlateColor.onLight : PlateColor.text)
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                .frame(minHeight: 44)
                .background {
                    if isChosen {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(LinearGradient(colors: [.white, Color(red: 0.86, green: 0.88, blue: 0.91)], startPoint: .top, endPoint: .bottom))
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// What the plate brings, against the goal: "51 g protein" and "675 kcal, your goal is 674".
struct PlateWorth: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let serving: PlateServing
    let eats: PlateEats

    var body: some View {
        TileRow(spacing: 22) {
            figure("\(Int(serving.totals.protein.rounded()))", language.text("g protein"))
            figure(MealPlanNames.number(serving.totals.kcal), eats == .myself
                ? language.format("kcal, your goal is %@", MealPlanNames.number(serving.goal.kcal)) : language.text("kcal"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .modifier(PlateGlass(radius: 22))
    }

    private func figure(_ number: String, _ unit: String) -> some View {
        VStack(spacing: 0) {
            Text(number).font(APEXFont.display(26, cap: 38)).monospacedDigit().foregroundStyle(light.glow)
            Text(unit).font(APEXFont.body(13.5, weight: .medium, cap: 28)).foregroundStyle(PlateColor.soft)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// "Your simple plate": the three parts, picked once.
struct PlateSimpleParts: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var pick: SimplePick
    @State private var parts: PlanDay.SimpleParts?
    let model: PlateModel
    let say: PlateSay

    init(model: PlateModel, say: PlateSay) {
        (self.model, self.say) = (model, say)
        _pick = State(initialValue: model.simple)
    }

    var body: some View {
        PlatePage(title: language.text("Your simple plate"), hint: language.text("Pick once. It follows you into every kitchen.")) {
            if let parts, let now = pick.choice(parts, pick.kitchen(model.plan), model.stop) {
                group("Protein", parts.proteins, now, \.protein) { pick.protein = $0 }
                group("With", parts.sides, now, \.side) { pick.side = $0 }
                group("Green", parts.greens, now, \.green) { pick.green = $0 }
                seasoning
                (Text(language.text("Weighed for you.")).bold() + Text(" ") + Text(language.text("The grams change with your goal, whatever you pick.")))
                    .font(APEXFont.body(15, weight: .medium, cap: 32))
                    .foregroundStyle(PlateColor.words)
                    .fixedSize(horizontal: false, vertical: true)
                    .plateGlass(padding: 16, radius: 22)
                    .padding(.top, 20)
                PlateLine(text: language.text("How this works"), topic: "simple_plate")
            }
        } footer: {
            Button(language.text("Use this plate")) {
                pick.isOn = true
                model.choose(simple: pick)
                dismiss()
            }
            .accessibilityIdentifier("simple-use")
        }
        .task {
            guard let room = model.room else { return }
            let (pick, stop) = (pick, model.stop)
            parts = await Task.detached(priority: .userInitiated) { room.parts(pick, at: stop).all }.value
        }
    }

    @ViewBuilder
    private func group(
        _ title: String, _ all: [String], _ now: SimplePlate.Choice, _ part: WritableKeyPath<SimplePlate.Choice, String>, _ choose: @escaping (String) -> Void
    ) -> some View {
        PlateHeading(text: title)
        let tiles = ForEach(all, id: \.self) { each in
            PlateTile(name: name(each), dish: photographed(now, part, each), book: model.book, isChosen: now[keyPath: part] == each) { choose(each) }
                .accessibilityIdentifier("simple-\(each)")
        }
        // Beside each other where every name has room, else in two columns, and for the largest letters one below the other.
        if textSize.isAccessibilitySize {
            VStack(spacing: 8) { tiles }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) { tiles }
                LazyVGrid(columns: [GridItem(.flexible(minimum: 130), spacing: 8, alignment: .top), GridItem(.flexible(minimum: 130), alignment: .top)], spacing: 8) { tiles }
            }
        }
    }

    @ViewBuilder private var seasoning: some View {
        let kitchen = model.plan.answers.kitchens.first ?? "mixed"
        if kitchen != "pure", let styles = say.words.simple?.styles, let own = styles[kitchen], let plain = styles["plain"] {
            PlateHeading(text: "Seasoning")
            PlateChoice(options: [(false, first(own)), (true, first(plain))], chosen: pick.isPlain) { pick.isPlain = $0 }
        }
    }

    private func name(_ part: String) -> String { first(say.words.simple?.parts["\(part):\(model.stop)"] ?? say.words.simple?.parts[part] ?? part) }
    private func first(_ text: String) -> String { text.prefix(1).uppercased(with: language.language.locale) + text.dropFirst() }

    /// The whole plate with this part. Tinned salmon has no photo, so there the tile shows the salmon someone fries.
    private func photographed(_ choice: SimplePlate.Choice, _ part: WritableKeyPath<SimplePlate.Choice, String>, _ each: String) -> String? {
        [model.stop, 2, 1, 3].lazy.map { stop in
            var other = choice
            (other[keyPath: part], other.stop) = (each, stop)
            return other.id
        }.first { model.book.findDish($0)?.photo != nil }
    }
}

/// One photo with its name, to pick from a few.
struct PlateTile: View {
    @Environment(\.plateLight) private var light
    let name: String
    let dish: String?
    let book: Cookbook
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Button(action: choose) {
            VStack(spacing: 6) {
                if let dish { DishPhoto(dish: dish, book: book, size: 58) }
                // One word is never broken in two, so it sets how narrow a tile can be.
                Text(name.replacing(" ", with: "\n")).font(APEXFont.body(14, weight: .semibold, cap: 28)).multilineTextAlignment(.center).fixedSize()
            }
            .foregroundStyle(PlateColor.text)
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .top)
            .background {
                shape.fill(.white.opacity(isChosen ? 0.16 : 0.07))
                if isChosen { shape.strokeBorder(light.glow, lineWidth: 2).shadow(color: light.warm.opacity(0.7), radius: 7) } else { PlateEdge(shape: shape, top: 0.3) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isChosen) { _, now in now }
    }
}
