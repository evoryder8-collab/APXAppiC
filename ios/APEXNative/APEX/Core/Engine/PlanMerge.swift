import Foundation

/// Two phones changed the same plan. The same rules as src/lib/cookbook/mergePlan.ts, and shared/cookbook/merge-cases.json
/// holds both to them. It works on the plan as it was stored, so fields this app does not know go through like every other.
enum PlanMerge {
    private typealias Value = JSONValue
    private typealias Rule = (_ base: Value?, _ mine: Value?, _ theirs: Value?) -> Value?

    private static let stricter = MealPlan.Diet.allCases.map(\.rawValue)

    /// `base` is the plan both sides started from.
    static func plan(base: JSONValue?, mine: JSONValue, theirs: JSONValue, book: Cookbook) -> JSONValue {
        let answers = eachField { key in
            switch key {
            case "leaveOut": unite()
            case "diet": strictest
            case "guests": unite(by: id)
            default: pick
            }
        }(base?["answers"], mine["answers"], theirs["answers"])
        // One device adds peanuts to a recipe while the other gives it a new name. Both stay, or nobody would know about the peanuts.
        let recipe = eachField { key in
            key == "foods" ? unite(by: { $0.arrayValue?.first ?? $0 }) : key == "unknown" ? unite() : pick
        }
        let recipes = unite(by: id, recipe)(base?["recipes"], mine["recipes"], theirs["recipes"])
        let (iAnswered, theyAnswered) = (mine["answers"] != base?["answers"], theirs["answers"] != base?["answers"])
        let meal: Rule = { before, mineMeal, theirMeal in
            let isTheirs = theirMeal != before && said(before, theirMeal, theyAnswered) > said(before, mineMeal, iAnswered)
            guard let chosen = isTheirs ? theirMeal : pick(before, mineMeal, theirMeal) else { return nil }
            let held = [(before, base), (mineMeal, mine), (theirMeal, theirs)]
            return [chosen, mineMeal, theirMeal].compactMap(\.self).first { each in
                let planned = held.filter { $0.0 == each }.map { Answers($0.1?["answers"]) }
                return mayStay(each, planned: planned, answers: Answers(answers), recipes: recipes, book: book)
            }
        }
        return eachField { key in
            switch key {
            case "answers": { _, _, _ in answers }
            // The meals may come from both sides. With the other side's target, a device that has a new one weighs them all.
            case "madeFor": { _, mine, theirs in theirs ?? mine }
            case "recipes": { _, _, _ in recipes }
            case "swaps": unite()
            case "bought": eachField { _ in unite() }
            case "batches": unite(by: id, eachField { $0 == "boxes" ? unite(by: id, box) : pick })
            case "days": { before, mineDays, theirDays in
                eachField { _ in eachField { _ in meal } }(before, mineDays, theirDays)?.objectValue
                    .map { .object($0.filter { $0.value != .object([:]) }) }
            }
            default: pick
            }
        }(base, mine, theirs) ?? theirs
    }

    /// A screen hands back the whole plan it was opened with, changed. What another device changed in the meantime stays.
    static func plan(from opened: MealPlan, to next: MealPlan, onto now: MealPlan, book: Cookbook) -> MealPlan {
        guard now != opened, let base = PlanRecord.json(opened), let mine = PlanRecord.json(next), let theirs = PlanRecord.json(now) else { return next }
        return PlanRecord.read(plan(base: base, mine: mine, theirs: theirs, book: book)) ?? next
    }

    /// What only one side changed is taken from that side. When both did, mine is the later save.
    private static func pick(_ base: Value?, _ mine: Value?, _ theirs: Value?) -> Value? { mine == base ? theirs : mine }

    /// What a person set in a meal: the dish they chose, how it is cooked, what they replaced or took off, and the grams they set.
    private static func byHand(_ meal: Value?) -> Value? {
        guard let meal else { return nil }
        let hand = meal["hand"]?.arrayValue ?? []
        let set = (meal["foods"]?.arrayValue ?? []).filter { $0.arrayValue?.first.map(hand.contains) == true }
        guard meal["mine"] != nil || !set.isEmpty else { return nil }
        return .array([meal["dish"] ?? .null, meal["way"] ?? .null, meal["instead"] ?? .object([:]), .array(hand), .array(set)])
    }

    /// How much a person had to do with what one side did to a meal: 3 they chose it, 2 they took it away, 1 their new answers brought
    /// it, 0 the plan weighed or filled it by itself, which every device does after a big lunch or on a new day.
    private static func said(_ before: Value?, _ now: Value?, _ isAnswered: Bool) -> Int {
        let chosen = byHand(now)
        return chosen != nil && chosen != byHand(before) ? 3 : before != nil && now == nil ? 2 : isAnswered ? 1 : 0
    }

    private static func eachField(_ rule: @escaping (String) -> Rule) -> Rule {
        { base, mine, theirs in
            let keys = Set((mine?.objectValue ?? [:]).keys).union((theirs?.objectValue ?? [:]).keys)
            return .object(Dictionary(uniqueKeysWithValues: keys.compactMap { key in
                rule(key)(base?[key], mine?[key], theirs?[key]).map { (key, $0) }
            }))
        }
    }

    private static func id(_ entry: Value) -> Value { .string(entry["id"]?.stringValue?.lowercased() ?? "") }

    /// When both sides changed a box, it is gone if either says so.
    private static func box(_ base: Value?, _ mine: Value?, _ theirs: Value?) -> Value? {
        mine != base && theirs != base && mine?["gone"] == nil && theirs?["gone"] != nil ? theirs : pick(base, mine, theirs)
    }

    /// A list both sides changed keeps the entries of both. `rule` is for an entry both have.
    private static func unite(by key: @escaping (Value) -> Value = { $0 }, _ rule: @escaping Rule = pick) -> Rule {
        { base, mine, theirs in
            if mine == base { return theirs }
            if theirs == base { return mine }
            func twin(_ list: Value?, _ entry: Value) -> Value? { list?.arrayValue?.first { key($0) == key(entry) } }
            let kept = (theirs?.arrayValue ?? []).map { entry in
                twin(mine, entry).flatMap { rule(twin(base, entry), $0, entry) } ?? entry
            }
            return .array(kept + (mine?.arrayValue ?? []).filter { twin(theirs, $0) == nil })
        }
    }

    private static func strictest(_ base: Value?, _ mine: Value?, _ theirs: Value?) -> Value? {
        if mine == base { return theirs }
        if theirs == base { return mine }
        return rank(mine?.stringValue) >= rank(theirs?.stringValue) ? mine : theirs
    }

    private static func rank(_ diet: String?) -> Int { diet.flatMap(stricter.firstIndex) ?? -1 }

    private struct Answers {
        let diet: String
        let leaveOut: [String]

        init(_ answers: Value?) {
            diet = answers?["diet"]?.stringValue ?? "everything"
            leaveOut = answers?["leaveOut"]?.arrayValue?.compactMap(\.stringValue) ?? []
        }
    }

    /// `planned` are the answers everyone who holds this meal had. What the merge adds to them, the meal must prove to fit:
    /// unknown counts as "contains it". For the rest the plan may have replaced a food, so there only known foods can speak against it.
    private static func mayStay(_ meal: Value, planned: [Answers], answers: Answers, recipes: Value?, book: Cookbook) -> Bool {
        let name = meal["dish"]?.stringValue ?? ""
        let own = name.hasPrefix("own:")
        let recipe = own ? recipes?.arrayValue?.first { id($0).stringValue == name.dropFirst(4).lowercased() } : nil
        if own, recipe == nil { return false }
        if recipe?["unknown"]?.arrayValue?.isEmpty == false, !answers.leaveOut.isEmpty || answers.diet != "everything" { return false }
        let keys = (meal["foods"]?.arrayValue ?? []).compactMap { $0.arrayValue?.first?.stringValue }
            + (meal["sides"]?.arrayValue ?? []).compactMap(\.stringValue)
        let foods = keys.map { book.foods[$0] }
        if foods.contains(where: { PlanEater.isLeftOut(answers.leaveOut, $0?.tags ?? []) }) { return false }
        let added = answers.leaveOut.filter { each in planned.contains { !$0.leaveOut.contains(each) } }
        let isStricter = planned.contains { rank($0.diet) < rank(answers.diet) }
        if added.isEmpty, !isStricter { return true }
        if !own {
            guard let dish = book.dishes.first(where: { $0.id == name }), !PlanEater.isLeftOut(added, dish.contains) else { return false }
            if isStricter, answers.diet == "vegan" && dish.diet != "vegan" || answers.diet == "vegetarian" && dish.diet == nil { return false }
        }
        return foods.allSatisfy { food in food.map { !(isStricter && forbids(answers.diet, $0)) } ?? false }
    }

    private static func forbids(_ diet: String, _ food: Cookbook.Ingredient) -> Bool {
        func has(_ tags: String...) -> Bool { tags.contains(where: food.tags.contains) }
        if diet == "everything" { return false }
        if diet == "no_pork" { return has("pork") }
        return has("meat", "beef", "pork") || diet != "pescatarian" && has("fish", "crustacean", "mollusc")
            || diet == "vegan" && (food.animal == true || has("milk", "egg", "honey"))
    }
}

extension JSONValue {
    subscript(key: String) -> JSONValue? { objectValue?[key] }
}
