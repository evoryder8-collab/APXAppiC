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

    static func left(fridge: Int, freezer: Int) -> String {
        if freezer == 0 { return language.text("left in the fridge") }
        return fridge == 0 ? language.text("left in the freezer") : language.format("left, %1$d in the fridge and %2$d in the freezer", fridge, freezer)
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

    /// The word of the evening: which boxes to move, and whether to cook tomorrow.
    static func tonight(_ thaw: [MealPlan.BoxRef], _ freeze: [MealPlan.BoxRef], again: String?, on day: String, _ menu: PlanMenu) -> (title: String, body: String) {
        // Tonight's own box is eaten by then.
        func last(_ meal: String) -> (count: Int, day: String)? {
            let days = menu.plan.days.filter { each in
                each.key > day && each.value.values.contains { $0.box.flatMap { MealPrep.find($0, in: menu.plan) }.map { $0.batch.meal == meal && $0.box.gone == nil } == true }
            }.keys
            return days.max().map { (days.count, $0) }
        }
        var title: String?, body: [String] = []
        if let first = thaw.first.flatMap({ MealPrep.find($0, in: menu.plan) }) {
            let dishes = thaw.compactMap { MealPrep.find($0, in: menu.plan)?.batch.dish }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            title = language.format(thaw.count == 1 ? "Take tomorrow's box out: %@" : "Take tomorrow's boxes out: %@", language.list(dishes.map(MealPlanNames(menu.plan, menu.words).dish)))
            body.append(language.text("Freezer to fridge now, then you only warm it up tomorrow."))
            if let last = last(first.batch.meal) {
                body.append(last.count == 1 ? language.text("It is the last one.")
                    : language.format("%1$@ left, enough until %2$@.", PrepSay(meal: first.batch.meal).number(last.count), MealPlanNames.weekday(last.day)))
            }
        }
        if !freeze.isEmpty {
            let late = late(freeze.count)
            if title == nil { title = late.title } else { body.append(late.title + ".") }
            body.append(late.text)
        }
        if let again {
            if title == nil {
                title = language.text("Cook again tomorrow?")
                body.append(runsOut(last(again)?.day))
            } else { body.append(language.text("Cook again tomorrow?")) }
        }
        return (title ?? "", body.joined(separator: language.language == .japanese ? "" : " "))
    }

    /// Boxes nobody will eat in time.
    static func late(_ count: Int) -> (title: String, text: String) {
        (language.count(count, one: "One box will not be eaten in time", many: "%d boxes will not be eaten in time"),
         language.text(count == 1 ? "Put it in the freezer tonight, and it waits for you." : "Put them in the freezer tonight, and they wait for you."))
    }

    static func again(on day: String, today: String) -> String {
        if day == today { return language.text("Cook again today?") }
        if day == PlanNumbers.addDays(today, 1) { return language.text("Cook again tomorrow?") }
        return language.format("Cook again on %@?", MealPlanNames.weekday(day))
    }

    /// `until` is the last day that has a box.
    static func runsOut(_ until: String?) -> String {
        until.map { language.format("You run out on %@. One tap, and the shopping list is ready.", MealPlanNames.weekday($0)) }
            ?? language.text("No box is left. One tap, and the shopping list is ready.")
    }

    /// "31 March"
    static func date(_ day: String) -> String {
        guard let date = APEXDateMath.date(from: day) else { return day }
        return date.formatted(Date.FormatStyle(locale: language.language.locale, calendar: APEXDateMath.calendar, timeZone: .gmt).day().month(.wide))
    }
}
