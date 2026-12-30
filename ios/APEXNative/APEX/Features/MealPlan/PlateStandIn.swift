import SwiftUI

// Stands in for the plate (PlateView, IngredientSheet, DishPhoto and the look they share) until both parts are merged. Then this
// file goes. The look, the guest's day and the label of a scanned food are copies of what the plate brings.

struct PlateView: View {
    enum Purpose: Equatable {
        case setUp
        case change
        case single(day: String, meal: String)
    }
    let purpose: Purpose
    let plan: MealPlan
    let facts: PlanFacts
    let book: Cookbook
    let words: Cookbook.Words
    let save: (MealPlan) -> Void
    let log: ([MealPlan.Portion], _ meal: String) -> Void
    let done: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(verbatim: "How simple should cooking be?").font(APEXFont.display(30, cap: 40))
                ForEach(Array(["Almost none", "Quick", "Normal", "I like cooking"].enumerated()), id: \.offset) { stop, name in
                    Button(name) { choose(stop) }
                        .buttonStyle(PlateChip(isChosen: plan.answers.stop == stop))
                        .accessibilityIdentifier("plate-stop-\(stop)")
                }
                Button(purpose == .setUp ? "Make my week" : "Done", action: done)
                    .buttonStyle(PlateButton(isWide: true))
                    .accessibilityIdentifier("plate-done")
            }
            .foregroundStyle(PlateColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }

    private func choose(_ stop: Int) {
        var next = plan
        if case .single(let day, let meal) = purpose {
            guard let offer = PlanDay.tonight(plan, day, meal, stop: stop, facts, book) else { return }
            next.days[day, default: [:]][meal] = offer.planned
        } else {
            next.answers.stop = stop
        }
        save(next)
    }
}

/// The foods of one planned meal with their grams, how to cook it, and one tap that puts them into the day.
struct IngredientSheet: View {
    let day: String
    let meal: String
    let plan: MealPlan
    let facts: PlanFacts
    let book: Cookbook
    let words: Cookbook.Words
    let save: (MealPlan) -> Void
    let log: ([MealPlan.Portion], _ meal: String) -> Void

    var body: some View {
        let foods = plan.days[day]?[meal]?.foods ?? []
        List(Array(foods.enumerated()), id: \.offset) { _, each in
            LabeledContent(words.foods[each.food] ?? each.food, value: "\(Int(each.grams)) g")
        }
        .safeAreaInset(edge: .bottom) {
            Button("Add all \(foods.count) foods") { log(foods, meal) }
                .buttonStyle(PlateButton(isWide: true))
                .padding()
        }
    }
}

/// The plan is a dark room at any time of day.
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

/// Amounts the way a kitchen says them.
@MainActor
struct PlateSay {
    let words: Cookbook.Words
    var language = LanguageState.shared

    func grams(_ grams: Double) -> String { language.format("%d g", Int(grams.rounded())).unbroken }

    func time(_ minutes: Int) -> String {
        minutes < 60 ? language.format("%d min", minutes) : language.format("%d h %d min", minutes / 60, minutes % 60)
    }

    func measure(_ key: String, _ food: Cookbook.Ingredient, _ grams: Double) -> String? {
        PlanPlate.measure(food, grams).map { count, unit in
            let whole = Int(count), part = [0.25: "¼", 0.5: "½", 0.75: "¾"][count - Double(whole)] ?? "", names = words.units[unit] ?? ["", ""]
            return "\(whole == 0 ? "" : String(whole))\(part) \(count > 1 ? names[1] : names[0])".unbroken
        }
    }
}

struct DishPhoto: View {
    let dish: String
    let book: Cookbook
    let size: CGFloat

    var body: some View {
        if let name = book.dishes.first(where: { $0.id == dish })?.photo {
            ZStack {
                #if DEBUG
                if let folder = ProcessInfo.processInfo.environment["MEAL_PHOTOS"], let photo = UIImage(contentsOfFile: "\(folder)/\(name).avif") {
                    Image(uiImage: photo).resizable()
                }
                #endif
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}

/// The two colours of a kitchen, which light everything around its plate.
struct PlateLight: Equatable, Sendable {
    let warm: Color
    let deep: Color
    /// For words: the warm colour, light enough to read on the dark.
    let tint: Color

    init(_ kitchen: Cookbook.Kitchen?) {
        let colours = (kitchen?.light ?? []).compactMap(Self.parts)
        let (warm, deep) = colours.count == 2 ? (colours[0], colours[1]) : (SIMD3(0.31, 0.82, 1), SIMD3(0.31, 0.49, 1))
        (self.warm, self.deep) = (Self.colour(warm), Self.colour(deep))
        tint = Self.colour(warm * 0.72 + SIMD3(repeating: 0.28))
    }

    /// Buttons, numbers and whatever is chosen.
    var glow: LinearGradient { LinearGradient(colors: [warm, deep], startPoint: .topLeading, endPoint: .bottomTrailing) }

    private static func parts(_ hex: String) -> SIMD3<Double>? {
        UInt32(hex.dropFirst(), radix: 16).map { SIMD3(Double($0 >> 16 & 255), Double($0 >> 8 & 255), Double($0 & 255)) / 255 }
    }

    private static func colour(_ parts: SIMD3<Double>) -> Color { Color(red: parts.x, green: parts.y, blue: parts.z) }
}

extension EnvironmentValues {
    @Entry var plateLight = PlateLight(nil)
}

/// The plan is a dark room at any time of day, so these do not follow the scheme.
enum PlateColor {
    static let night = Color(red: 0.039, green: 0.047, blue: 0.067)
    static let text = Color(red: 0.957, green: 0.965, blue: 0.98)
    static let words = Color(red: 0.875, green: 0.894, blue: 0.925)
    static let soft = Color(red: 0.706, green: 0.737, blue: 0.788)
    static let line = Color.white.opacity(0.14)
    /// On the light of a kitchen.
    static let onLight = Color(red: 0.051, green: 0.059, blue: 0.075)
    static let good = Color(red: 0.22, green: 0.83, blue: 0.604)
}

/// The dark room with the light of the kitchen in it, more of it the more is cooked.
struct PlateBackdrop: View {
    let light: PlateLight
    var stop = 1

    var body: some View {
        ZStack {
            PlateColor.night
            LinearGradient(stops: [
                .init(color: light.warm.opacity(0.62), location: 0), .init(color: light.deep.opacity(0.36), location: 0.34), .init(color: light.deep.opacity(0), location: 0.7),
            ], startPoint: UnitPoint(x: 0.2, y: 0), endPoint: UnitPoint(x: 0.8, y: 1))
            .opacity(0.42 + Double(stop) * 0.12)
        }
        .animation(.easeInOut(duration: 0.8), value: light)
        .animation(.easeInOut(duration: 0.8), value: stop)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A sheet of dark glass with a thin edge that catches the light at the top.
struct PlateGlass: ViewModifier {
    var radius: CGFloat = 26

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(LinearGradient(colors: [.white.opacity(0.11), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.36), radius: 20, y: 14)
            }
            .overlay { PlateEdge(shape: shape, top: 0.36) }
    }
}

struct PlateEdge<Edge: InsettableShape>: View {
    let shape: Edge
    var top = 0.42

    var body: some View {
        shape.strokeBorder(LinearGradient(colors: [.white.opacity(top), .white.opacity(0.14)], startPoint: .top, endPoint: .center), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

/// The one button that leads on carries the light of the kitchen. Every other one is glass.
struct PlateButton: ButtonStyle {
    @Environment(\.plateLight) private var light
    @Environment(\.isEnabled) private var isEnabled
    var isMain = true
    var isWide = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(APEXFont.body(16, weight: .semibold, cap: 30))
            .multilineTextAlignment(.center)
            .foregroundStyle(isMain ? PlateColor.onLight : PlateColor.text)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: isWide ? 52 : 46)
            .background {
                let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
                if isMain {
                    shape.fill(light.glow).shadow(color: light.deep.opacity(0.36), radius: 13, y: 7)
                } else {
                    shape.fill(.white.opacity(0.1))
                }
                PlateEdge(shape: shape, top: isMain ? 0.7 : 0.42)
            }
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .opacity(isEnabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Words that lead somewhere, without a button around them.
struct PlateLink: ButtonStyle {
    @Environment(\.plateLight) private var light

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(APEXFont.body(15, weight: .semibold, cap: 32))
            .multilineTextAlignment(.center)
            .foregroundStyle(light.tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// One of a few answers.
struct PlateChip: ButtonStyle {
    @Environment(\.plateLight) private var light
    let isChosen: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(APEXFont.body(15.5, weight: isChosen ? .semibold : .medium, cap: 32))
            .multilineTextAlignment(.center)
            .foregroundStyle(isChosen ? PlateColor.onLight : PlateColor.text)
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background {
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                shape.fill(isChosen ? AnyShapeStyle(light.glow) : AnyShapeStyle(.white.opacity(0.08)))
                    .shadow(color: light.deep.opacity(isChosen ? 0.36 : 0), radius: 13, y: 7)
                PlateEdge(shape: shape, top: isChosen ? 0.7 : 0.3)
            }
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// Someone at the table whom the app does not know. The same as src/lib/cookbook/guest.ts.
extension MealPlan.Guest {
    /// The middle of the adults. The app asks for neither, and together they move a dinner by less than one step of a food.
    private static let age = 32.0
    private var height: Double { sex == "female" ? 166 : 179 }

    /// Their day by the rules of everyone's target, with the same lowest energy.
    var day: MealPlan.DayGoal {
        let factor = switch goal {
        case .recomp: 0.88
        case .maintain: 1.0
        case .bulk: 1.07
        }
        let burn = (10 * kg + 6.25 * height - 5 * Self.age + (sex == "female" ? -161 : 5)) * level.multiplier
        let allowed = NutritionGoalPreset(goal: goal, label: "", factor: factor, explanation: "", caution: "")
            .applied(weightKG: kg, heightCM: height, sex: sex, burn: burn)
        let kcal = Int((burn * allowed.factor).rounded())
        let each = EnergyEngine.macroTargets(weightKG: kg, level: level, goal: allowed.energyGoal, targetCalories: kcal)
        return .init(kcal: Double(kcal), protein: Double(each.proteinG), carbs: Double(each.carbsG), fat: Double(each.fatG))
    }
}

extension PlanFacts {
    /// The guest in the form the engine knows. The training, the eaten meals and the target of the person themselves are not theirs.
    func of(_ guest: MealPlan.Guest) -> PlanFacts {
        PlanFacts(goal: guest.day, lowest: guest.sex == "female" ? 1200 : 1500, meals: meals, now: now, hidden: hidden)
    }
}

extension PlanPlate.OtherFood {
    /// A food from the search or a scan, as something a dish can be weighed with. Nil when its label is not complete.
    init?(_ row: Food) {
        guard row.nutritionBasis == "per_100g", let id = UUID(uuidString: row.id), let kcal = row.kcal100, let protein = row.protein100,
              let carbs = row.carbs100, let fat = row.fat100 else { return nil }
        self.init(id: id, kcal: kcal, protein: protein, carbs: carbs, fat: fat, salt: row.salt100 ?? 0, fibre: row.fibre100 ?? 0,
                  sugar: row.sugar100, saturated: row.saturatedFat100, source: row.source)
    }
}

extension Cookbook {
    /// The one of the engine comes with the other warnings.
    func cautions(of foods: [String]) -> [String] {
        foods.contains { self.foods[$0]?.tags.contains("favism") == true } ? ["broad_beans"] : []
    }
}
