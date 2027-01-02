import Foundation

/// One person's meal plan, stored as one document. The same shape as `MealPlan` in src/lib/cookbook/types.ts.
struct MealPlan: Codable, Equatable, Sendable {
    enum Diet: String, Codable, CaseIterable, Sendable {
        case everything, noPork = "no_pork", pescatarian, vegetarian, vegan
    }

    enum Way: String, Codable, Sendable { case tailored, original }

    /// Someone other than the person whose account this is. The only one the app ever asks about.
    struct Guest: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var sex: String
        var kg: Double
        var goal: Goal
        var level: ActivityLevel
        /// Picked on a plate as "Someone else": remembered, but not at every dinner (`eatAlong`).
        var onPlate: Bool?
    }

    struct Answers: Codable, Equatable, Sendable {
        var diet: Diet = .everything
        var leaveOut: [String] = []
        var stop = 0
        /// The first counts most.
        var kitchens: [String] = []
        var way: Way = .tailored
        var appliances: [String] = ["kettle", "microwave", "hob", "oven", "blender"]
        var guests: [Guest] = []
        /// False for whoever plans no week: only what they choose is in the plan, and the app fills no meal by itself.
        var week: Bool?
    }

    struct Portion: Codable, Hashable, Sendable {
        var food: String
        var grams: Double

        init(_ food: String, _ grams: Double) { (self.food, self.grams) = (food, grams) }

        init(from decoder: Decoder) throws {
            var pair = try decoder.unkeyedContainer()
            food = try pair.decode(String.self)
            grams = try pair.decode(Double.self)
        }

        func encode(to encoder: Encoder) throws {
            var pair = encoder.unkeyedContainer()
            try pair.encode(food)
            try pair.encode(grams)
        }
    }

    /// Why the plan did something by itself. Every kind has a page in the guide.
    struct Reason: Codable, Hashable, Sendable {
        enum Kind: String, Codable, CaseIterable, Sendable {
            case leftover, cookTwice = "cook_twice", trainingDay = "training_day", shortNight = "short_night"
            case tonightOnly = "tonight_only", biggerEarlier = "bigger_earlier", smallerEarlier = "smaller_earlier"
            case yourHand = "your_hand", yourHabit = "your_habit", lessSalt = "less_salt", plainChicken = "plain_chicken"
            case secondKitchen = "second_kitchen", swappedAway = "swapped_away", goalMoved = "goal_moved"
        }

        var kind: Kind
        var food: String?
        var grams: Double?
        var day: String?
        var part: String?
        var minutes: Int?
        var kitchen: String?
    }

    struct Dish: Codable, Equatable, Sendable {
        /// A cookbook id, or `own:<uuid>` for a recipe of the person.
        var dish: String
        /// What lies next to the dish comes last.
        var foods: [Portion]
        var sides: [String]?
        var way: Way
        /// Cooked on this day, eaten again today.
        var from: String?
        /// Foods whose grams the person set. Gone from `foods` means taken off the plate.
        var hand: [String]?
        /// Old food to new food. Whoever weighs the dish puts the new one in the place of the old one, and the steps name it.
        var instead: [String: String]?
        /// The person chose this dish or changed what is in it, so nothing replaces it.
        var mine: Bool?
        var why: [Reason]?
        /// The box it comes out of. Only in what `MealPrep.withBoxes` gives back, and never saved.
        var box: BoxRef?
    }

    /// Where a box is found in the plan.
    struct BoxRef: Codable, Hashable, Sendable {
        var batch: String
        var id: String
    }

    struct Swap: Codable, Equatable, Sendable {
        var day: String
        var meal: String
        var dish: String
        var food: String?
    }

    struct Recipe: Codable, Equatable, Identifiable, Sendable {
        /// Kept as it was written: a planned dish names it as `own:<id>`, and a UUID would come back in capitals.
        var id: String
        var name: String
        var serves: Double
        var meal: String
        var foods: [Portion]
        /// Pasted lines nobody found a food for, as they were typed. Only there when there are any.
        var unknown: [String]?
    }

    /// A dish cooked once for several days (docs/MEAL-PREP.md). No count is stored, every number comes from the boxes. What a later
    /// app may add a value to is text here, because one unknown value would make the whole plan unreadable.
    struct Batch: Codable, Equatable, Identifiable, Sendable {
        struct Box: Codable, Equatable, Identifiable, Sendable {
            struct Gone: Codable, Equatable, Sendable {
                var day: String
                /// `eaten` or `away`.
                var how: String
                /// When it was eaten in another meal than the batch is for.
                var meal: String?
            }

            var id: String
            /// `me` or a guest's id.
            var of: String
            /// `fridge` or `freezer`, and `pot` until it is cooked.
            var place: String
            /// The day it moved from the freezer to the fridge.
            var thawed: String?
            var gone: Gone?
        }

        var id: String
        var dish: String
        var meal: String
        /// Cooked on, or to be cooked on.
        var day: String
        var instead: [String: String]?
        /// One box of each eater: `me` or a guest's id.
        var portions: [String: [Portion]]
        var boxes: [Box]
    }

    struct DayGoal: Codable, Hashable, Sendable {
        var kcal: Double
        var protein: Double
        var carbs: Double
        var fat: Double
    }

    var v = 1
    var answers = Answers()
    var madeFor: DayGoal
    var seed: Int
    /// Day key, then the kind of the meal block.
    var days: [String: [String: Dish]] = [:]
    var swaps: [Swap] = []
    var recipes: [Recipe] = []
    /// Foods crossed off the shopping list, by the first day the list is for.
    var bought: [String: [String]] = [:]
    /// What was cooked ahead, see MealPrep.
    var batches: [Batch]?
}
