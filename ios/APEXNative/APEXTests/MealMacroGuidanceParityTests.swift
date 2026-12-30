/*
 * Golden parity for MealMacroGuidance against src/lib/mealMacroGuidance.ts,
 * across every macro, persona, goal and threshold boundary.
 */
import XCTest
@testable import APEX

private struct MacroFixture: Decodable {
    let cases: [MacroCase]
    let energyTargets: [String]
}

private struct MacroCase: Decodable {
    let macro: String
    let persona: String
    let goal: String
    let value: Double
    let target: Double
    let expected: Expected
}

private struct Expected: Decodable {
    let state: String
    let completion: Double
    let overBy: Double
    let upperGuide: Double
}

final class MealMacroGuidanceParityTests: XCTestCase {
    private static let fixture: MacroFixture = {
        guard let url = Bundle(for: MealMacroGuidanceParityTests.self)
            .url(forResource: "macro-guidance-parity", withExtension: "json"),
            let data = try? Data(contentsOf: url) else {
            fatalError("macro-guidance-parity.json missing from the test bundle")
        }
        return try! JSONDecoder().decode(MacroFixture.self, from: data)
    }()

    /// Website twin: 'every goal, level and plan length gives the targets the iPhone gives'. Both read this table.
    func testEveryTargetMatchesTheTableTheWebsiteReads() throws {
        let today = Date().apexDateKey
        let year = try XCTUnwrap(Int(today.prefix(4)))
        XCTAssertEqual(Self.fixture.energyTargets.count, 476)
        for row in Self.fixture.energyTargets {
            let cell = row.split(separator: " ").map(String.init)
            let (sex, fat, bmr, plan) = (cell[0], Double(cell[4]), Double(cell[5]), cell[8] == "-" ? nil : cell[8])
            let id = UUID(), birthdate = "\(year - (try XCTUnwrap(Int(cell[1]))))-01-01"
            let weight = try XCTUnwrap(Double(cell[2])), height = try XCTUnwrap(Double(cell[3]))
            let settings = UserSettings(
                userID: id, voiceOn: false, ticksOn: false, notificationsOn: false, guardianFactor: 1,
                addons: bmr.map { ["custom_bmr": .number($0), "custom_bmr_source": .string("indirect_calorimetry")] } ?? [:]
            )
            let shown = EnergyEngine.targets(
                profile: Profile(
                    id: id, userID: id, persona: .iulian, profileKind: .standard, bespokeProtocolID: nil, displayName: "",
                    sex: sex, weightKG: weight, bodyFatPercent: fat, bodyFatSource: fat == nil ? nil : .dexa,
                    bodyFatMeasuredAt: nil, customBMR: nil, heightCM: height, birthdate: birthdate,
                    activityLevel: try XCTUnwrap(ActivityLevel(rawValue: cell[6])), goal: try XCTUnwrap(Goal(rawValue: cell[7])),
                    targetKcal: nil, targetProteinG: nil, targetFatG: nil, targetCarbsG: nil, trainingTime: "07:00",
                    baselineDate: "2026-01-01", profileNote: "", seedVersion: 1, calibrationK: 1, calibrationHistory: [],
                    updatedAt: "2026-01-01T00:00:00Z"
                ),
                logs: [], catalog: [],
                planContext: plan.map { NutritionPlanContext(trainingGoal: $0, planWeeks: Int(cell[9]) ?? 0) },
                settings: settings
            )
            let notes = (shown.reviewReasons.contains(.lowBodyWeight) ? "B" : "")
                + (shown.reviewReasons.contains(.lowCalorieTarget) ? "L" : "")
                + (shown.reviewReasons.contains(.proteinLimit) ? "P" : "")
            XCTAssertEqual(
                [shown.tdee, shown.targetCalories, shown.proteinG, shown.fatG, shown.carbsG].map(String.init) + [notes.isEmpty ? "-" : notes],
                Array(cell[10...15]), row
            )

            let scored = FBProfile(
                userID: id.uuidString, persona: .iulian, sex: sex, weightKG: weight, bodyFatPct: fat, customBMR: bmr,
                heightCM: height, birthdate: birthdate, activityLevel: try XCTUnwrap(FBActivityLevel(rawValue: cell[6])),
                goal: try XCTUnwrap(FBGoal(rawValue: cell[7])), baselineDate: "", bodyFatSource: fat == nil ? nil : "dexa"
            )
            let avatar = FitnessBrainTargets.computeTargets(scored, asOf: today, trainingGoal: plan, planWeeks: Int(cell[9]))
            XCTAssertEqual(
                [avatar.kcal, avatar.proteinG, avatar.fatG, avatar.carbsG].map { String(Int($0)) }, Array(cell[16...]), "Avatar: " + row
            )
        }
    }

    func testEveryCaseMatchesTheWeb() {
        for scenario in Self.fixture.cases {
            guard let macro = MealMacroGuidance.Macro(rawValue: scenario.macro) else {
                return XCTFail("unknown macro \(scenario.macro)")
            }
            let status = MealMacroGuidance.status(
                value: scenario.value, target: scenario.target,
                macro: macro, persona: scenario.persona, goal: scenario.goal
            )
            let label = "\(scenario.persona)/\(scenario.goal)/\(scenario.macro) \(scenario.value) of \(scenario.target)"
            XCTAssertEqual(status.state.rawValue, scenario.expected.state, label)
            XCTAssertEqual(status.completion, scenario.expected.completion, accuracy: 0.0001, label)
            XCTAssertEqual(status.overBy, scenario.expected.overBy, accuracy: 0.0001, label)
            XCTAssertEqual(Double(status.upperGuide), scenario.expected.upperGuide, accuracy: 0.0001, label)
        }
    }

    /// A guide is a distribution hint, so the same meal reads differently
    /// depending on what the person is actually trying to do.
    func testTheSameMealReadsDifferentlyByGoal() {
        let recomp = MealMacroGuidance.status(
            value: 52, target: 40, macro: .carbs, persona: "constantine", goal: "recomp"
        )
        let bulk = MealMacroGuidance.status(
            value: 52, target: 40, macro: .carbs, persona: "june", goal: "bulk"
        )
        XCTAssertEqual(recomp.state, .high, "a tight recomp calls 52 g against a 40 g guide high")
        XCTAssertEqual(bulk.state, .above, "a deliberate bulk allows the same meal a wider range")
        XCTAssertGreaterThan(bulk.upperGuide, recomp.upperGuide)
    }

    /// Never over by a negative amount, and never divided by zero.
    func testDegenerateTargetsAreSafe() {
        let zero = MealMacroGuidance.status(value: 10, target: 0, macro: .fat, persona: "matthew", goal: "maintain")
        XCTAssertTrue(zero.completion.isFinite)
        XCTAssertGreaterThanOrEqual(zero.overBy, 0)
        let under = MealMacroGuidance.status(value: 0, target: 40, macro: .protein, persona: "matthew", goal: "maintain")
        XCTAssertEqual(under.overBy, 0)
        XCTAssertEqual(under.state, .below)
    }
}
