import Foundation

/// The sentences of meal prep. A breakfast, a lunch and a dinner each have their own, because most languages bend the word.
@MainActor
struct PrepSay {
    let meal: String

    private static var language: LanguageState { .shared }
    private var language: LanguageState { .shared }

    private func pick(_ breakfast: String, _ lunch: String, _ dinner: String) -> String { meal == "breakfast" ? breakfast : meal == "lunch" ? lunch : dinner }

    var howMany: String { language.text(pick("How many breakfasts?", "How many lunches?", "How many dinners?")) }
    var each: String { language.text(pick("of work per breakfast", "of work per lunch", "of work per dinner")) }
    var yours: String { language.text(pick("Your breakfasts", "Your lunches", "Your dinners")) }
    func number(_ count: Int) -> String {
        language.count(count, one: pick("one breakfast", "one lunch", "one dinner"), many: pick("%d breakfasts", "%d lunches", "%d dinners"))
    }

    static func once(_ count: Int) -> String { count > 5 ? language.text("Cook once, eat all week") : language.format("Cook once, eat %d times", count) }

    /// Why the slider ends before seven: a reason of keeping.json, or the meat a week may have.
    static func stops(_ why: String, at count: Int) -> String {
        language.format([
            "mushy": "It turns mushy in the freezer, so %d is the most.", "splits": "The sauce splits in the freezer, so %d is the most.",
            "rubbery": "The egg turns rubbery in the freezer, so %d is the most.",
            "red_meat": "With more, it is too much red meat for one week. So %d is the most.",
            "processed_meat": "With more, it is too much sausage and ham for one week. So %d is the most.",
        ][why] ?? "It does not keep in the freezer, so %d is the most.", count)
    }

    /// "3 go in the fridge, 3 in the freezer"
    static func places(fridge: Int, freezer: Int) -> String {
        if freezer == 0 { return language.format("All %d go in the fridge", fridge) }
        if fridge == 0 { return language.format("All %d go in the freezer", freezer) }
        return fridge == 1 ? language.format("1 goes in the fridge, %d in the freezer", freezer) : language.format("%1$d go in the fridge, %2$d in the freezer", fridge, freezer)
    }

    static func places(_ boxes: some Sequence<MealPlan.Batch.Box>) -> String {
        let here = boxes.filter { $0.gone == nil }, fridge = here.count { $0.place == "fridge" }
        return places(fridge: fridge, freezer: here.count - fridge)
    }

    /// "Cook this on Sunday"
    static func cook(on day: String, today: String) -> String {
        if day == today { return language.text("Cook this today") }
        if day == PlanNumbers.addDays(today, 1) { return language.text("Cook this tomorrow") }
        return language.format("Cook this on %@", MealPlanNames.weekday(day))
    }

    static func away(_ count: Int) -> String { language.count(count, one: "The box is away", many: "All %d boxes are away") }

    /// Where a planned meal comes from, in the place of its minutes. On its own day a pot is cooked, so there the minutes stand.
    static func from(_ at: MealPrep.BoxAt) -> String? {
        switch at.box.place {
        case "freezer": language.text("From the freezer")
        case "fridge": language.text("From the fridge")
        default: nil
        }
    }

    static func heat(_ at: MealPrep.BoxAt) -> String {
        let heat = language.text("Heat it until it steams all through, 70 °C for 2 minutes, and only once.")
        return at.box.place == "freezer" ? language.text("Heat it from frozen, it only takes twice as long.") + " " + heat : heat
    }

    /// "31 March"
    static func date(_ day: String) -> String {
        guard let date = APEXDateMath.date(from: day) else { return day }
        return date.formatted(Date.FormatStyle(locale: language.language.locale, calendar: APEXDateMath.calendar, timeZone: .gmt).day().month(.wide))
    }
}
