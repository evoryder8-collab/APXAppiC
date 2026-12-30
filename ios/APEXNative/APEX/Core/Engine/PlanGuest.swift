import Foundation

/// Someone at the table whom the app does not know. The same as src/lib/cookbook/guest.ts.
extension MealPlan.Guest {
    /// Whom the app starts from when it asks about someone else for the first time.
    static func someone(onPlate: Bool? = nil) -> Self {
        .init(id: UUID(), name: "", sex: "female", kg: 65, goal: .maintain, level: .light, onPlate: onPlate)
    }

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

extension [MealPlan.Guest] {
    /// Who eats dinner here every evening, so the shopping list counts them. Somebody picked on a plate is only remembered.
    var eatAlong: [MealPlan.Guest] { filter { $0.onPlate != true } }
}

extension PlanFacts {
    /// The guest in the form the engine knows. The training, the eaten meals and the target of the person themselves are not theirs.
    func of(_ guest: MealPlan.Guest) -> PlanFacts {
        PlanFacts(goal: guest.day, lowest: guest.sex == "female" ? 1200 : 1500, meals: meals, now: now, hidden: hidden)
    }
}
