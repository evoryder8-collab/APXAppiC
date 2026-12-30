import XCTest
@testable import APEX

/// The numbers are those of `guestDay` in src/lib/cookbook/guest.ts, so a dinner for two is the same on both screens.
final class PlanGuestTests: XCTestCase {
    private func day(_ sex: String, _ kg: Double, _ goal: Goal, _ level: ActivityLevel) -> [Double] {
        let day = MealPlan.Guest(id: UUID(), name: "", sex: sex, kg: kg, goal: goal, level: level).day
        return [day.kcal, day.protein, day.carbs, day.fat]
    }

    func testAGuestGetsTheDayTheWebsiteGives() {
        XCTAssertEqual(day("female", 60, .maintain, .light), [1810, 105, 223, 55])
        XCTAssertEqual(day("female", 60, .recomp, .light), [1593, 117, 182, 44])
        XCTAssertEqual(day("female", 60, .bulk, .moderate), [2183, 108, 284, 68])
        XCTAssertEqual(day("female", 95, .recomp, .moderate), [2273, 199, 218, 67])
        XCTAssertEqual(day("male", 60, .maintain, .light), [2150, 105, 284, 66])
        XCTAssertEqual(day("male", 95, .recomp, .moderate), [2610, 200, 288, 73])
        XCTAssertEqual(day("male", 82, .bulk, .very), [3292, 156, 437, 102])
    }

    /// 45 kg is under a healthy weight at the middle height, so losing fat turns into keeping the weight.
    func testAVeryLightGuestIsNotSentIntoADeficit() {
        XCTAssertEqual(day("female", 45, .recomp, .sedentary), [1400, 72, 181, 43])
        XCTAssertEqual(day("male", 45, .recomp, .sedentary), [1697, 72, 235, 52])
    }

    func testAGuestTakesNothingOfThePersonThemselves() {
        let mine = PlanFacts(goal: .init(kcal: 3000, protein: 180, carbs: 350, fat: 90), goals: ["2027-01-04": .init(kcal: 1, protein: 1, carbs: 1, fat: 1)],
                             lowest: 1500, meals: [.init(meal: "dinner", time: "19:00")], training: ["2027-01-04": "18:00"], now: "12:00", hidden: ["egg"],
                             eaten: [.init(day: "2027-01-04", meal: "lunch", sum: .init(kcal: 1, protein: 1, carbs: 1, fat: 1), foods: [])])
        let guest = MealPlan.Guest(id: UUID(), name: "", sex: "female", kg: 60, goal: .maintain, level: .light), theirs = mine.of(guest)
        XCTAssertEqual(theirs, PlanFacts(goal: guest.day, lowest: 1200, meals: mine.meals, now: "12:00", hidden: ["egg"]))
    }
}
