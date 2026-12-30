import Foundation

/// One honest sentence about a limit the week could not keep, and one about what would help.
@MainActor
enum MealPlanLimitWords {
    typealias GaveWay = PlanLimits.GaveWay

    /// What matters most to a person first. A dish that comes back is only a wish, so it comes last.
    private static let order: [PlanLimits.Limit] = [
        .noDish, .lowest, .protein, .kcal, .mealProtein, .saltWeek, .saltDay, .processedMeat, .redMeat, .saturated, .freeSugar, .greens, .fibre,
        .sameDish, .variety,
    ]

    /// The one to talk about. A day that is over needs no advice.
    static func most(_ all: [GaveWay], from today: String) -> GaveWay? {
        all.filter { ($0.day ?? today) >= today }.min { (order.firstIndex(of: $0.limit) ?? 0, $0.day ?? "") < (order.firstIndex(of: $1.limit) ?? 0, $1.day ?? "") }
    }

    static func sentence(_ gaveWay: GaveWay, today: String) -> String {
        let language = LanguageState.shared, day = MealPlanNames.day(gaveWay.day ?? today, today: today)
        let what = switch gaveWay.limit {
        case .noDish:
            gaveWay.meal.map { language.format("%1$@, %2$@: no dish fits everything you told us.", day, language.text(MealBlocks.label(for: $0))) }
                ?? language.text("For one meal no dish fits everything you told us.")
        case .variety: language.text("This kitchen has few dishes this simple, so one comes back.")
        case .sameDish: language.text("One dish comes more often than we would like.")
        case .saltWeek: language.text("This week has a little more salt than we aim for.")
        case .processedMeat: language.text("This week has more ham and sausage than we aim for.")
        case .redMeat: language.text("This week has more red meat than we aim for.")
        case .saturated: language.text("This week has more saturated fat than we aim for.")
        default: language.format(Self.ofADay(gaveWay), day)
        }
        return ([what] + gaveWay.helps.prefix(1).map { language.text(help($0)) }).joined(separator: language.language == .japanese ? "" : " ")
    }

    private static func ofADay(_ gaveWay: GaveWay) -> String {
        switch gaveWay.limit {
        case .kcal: gaveWay.amount > gaveWay.aim ? "%@: a little more than your calories." : "%@: a little under your calories."
        case .lowest: "%@: less energy than you need. Eat something more that day."
        case .protein: "%@: a little short on protein."
        case .mealProtein: "%@: one meal has little protein."
        case .fibre: "%@: less fibre than we aim for."
        case .greens: "%@: fewer vegetables than we aim for."
        case .saltDay: "%@: more salt than we aim for."
        default: "%@: more sugar than we aim for."
        }
    }

    static func help(_ help: PlanLimits.Help) -> String {
        switch help {
        case .goalTailored: "Amounts fitted to your goal would help."
        case .anotherMeal: "One more meal in your day would help."
        case .proteinPowder: "A scoop of protein powder would help."
        case .anotherKitchen: "A second kitchen would help."
        case .cookMore: "One step more cooking would help."
        case .moreAppliances: "One more thing to cook with would help."
        case .unhide: "Showing a hidden food again would help."
        }
    }
}
