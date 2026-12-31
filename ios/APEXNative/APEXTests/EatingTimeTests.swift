import XCTest
@testable import APEX

/// tests/fixtures/eating-time.json holds the iPhone and the website (tests/eating-time.test.ts) to the same answers.
@MainActor
final class EatingTimeTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Minutes: Decodable { let kind: String; let kcal: Double; let drink: Bool?; let at: [String: Int] }
        struct Pace: Decodable { let typed: [[Double]]; let pace: Double }
        struct Drink: Decodable { let foods: [[JSONValue]]; let drink: Bool }
        struct Recovery: Decodable {
            let why: String, kind: String, kcal: Double, finishedAfter: Double, typed: JSONValue, gap: Int, score: Int
        }
        struct Joined: Decodable { let one: JSONValue, other: JSONValue, both: JSONValue, pace: Double }
        let meal: UUID, minutes: [Minutes], pace: [Pace], drinks: [Drink], recovery: [Recovery], joined: Joined
    }

    private let owner = UUID()
    private let day = "2026-07-25"

    private func fixture() throws -> Fixture {
        let root = (0 ..< 4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: root.appending(path: "tests/fixtures/eating-time.json")))
    }

    private func moment(_ time: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: "\(day)T\(time)Z")) }

    private func meal(_ id: UUID = UUID(), kind: String = "lunch", kcal: Double = 500, at finished: Date) -> LoggedMeal {
        LoggedMeal(
            id: id, userID: owner, localDate: day, mealSlot: kind == "post_workout" ? "snack" : kind, displayName: "Meal",
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: finished.ISO8601Format(),
            clientIdempotencyKey: "k|apex-meal-block=\(kind)", loggedAs: "custom",
            totalKcal: kcal, totalProteinG: 30, totalCarbsG: 50, totalFatG: 15
        )
    }

    private func workout() -> WorkoutSession {
        WorkoutSession(
            id: UUID(), userID: owner, date: day, programDayID: UUID(), isLite: false, isDeload: false, isEventRecovery: false,
            completed: true, qualityScore: 1, startedAt: "\(day)T16:00:00Z", completedAt: "\(day)T17:00:00Z", notes: ""
        )
    }

    func testAMealTakesAsLongAsTheRuleSays() throws {
        for row in try fixture().minutes {
            for (pace, minutes) in row.at {
                let meal = EatingTime.Meal(kind: row.kind, kcal: row.kcal, drink: row.drink ?? false)
                XCTAssertEqual(EatingTime.eatingMinutes(meal, pace: try XCTUnwrap(Double(pace))), minutes, "\(row.kind) \(row.kcal) \(pace)")
            }
        }
        for row in try fixture().drinks {
            XCTAssertEqual(EatingTime.isDrink(row.foods.map { ($0[0].stringValue ?? "", $0[1].numberValue ?? 0) }), row.drink, "\(row.foods)")
        }
    }

    func testOneToThreeTypedStartsTeachThePace() throws {
        for row in try fixture().pace {
            let typed = row.typed.map { EatingTime.Typed(at: "", base: $0[0], minutes: Int($0[1])) }
            XCTAssertEqual(EatingTime.learnedPace(typed), row.pace, accuracy: 0.0001, "\(row.typed)")
        }
    }

    func testTheRecoveryScoreCountsToAboutWhenTheMealStarted() throws {
        let cases = try fixture(), trained = try moment("17:00:00")
        for row in cases.recovery {
            let eaten = meal(cases.meal, kind: row.kind, kcal: row.kcal, at: trained.addingTimeInterval(row.finishedAfter * 60))
            let relation = try XCTUnwrap(MealTimingEngine.postWorkoutNutrition(
                sessions: [workout()], meals: [eaten], timeZone: "UTC", eatingTimes: row.typed
            ).first)
            XCTAssertEqual(relation.gapMinutes, row.gap, row.why)
            XCTAssertEqual(relation.timingScore, row.score, row.why)
            let analysis = MealTimingEngine.analyze(
                meals: [eaten], entries: [], sessions: [workout()], timeZone: "UTC", eatingTimes: row.typed
            )
            XCTAssertEqual(analysis.recoveryTimingScore, row.score, row.why)
        }
    }

    func testTheWaitBeforeTrainingStillCountsFromTheFinish() throws {
        let lunch = meal(at: try moment("14:00:00"))
        let typed = EatingTime.stored([lunch.id.uuidString.lowercased(): .init(at: "\(day)T14:10:00", base: 13.3, minutes: 60)])
        let analysis = MealTimingEngine.analyze(
            meals: [lunch], entries: [], sessions: [workout()], timeZone: "UTC", eatingTimes: typed
        )
        XCTAssertEqual(analysis.workoutRelations.first?.waitedMinutes, 120)
    }

    func testTwoDevicesKeepWhatWasTypedOnEither() throws {
        let joined = try fixture().joined, both = EatingTime.readEatingTimes(joined.both)
        XCTAssertEqual(both.count, 4)
        XCTAssertEqual(EatingTime.joinEatingTimes(joined.one, joined.other), both)
        XCTAssertEqual(EatingTime.joinEatingTimes(joined.other, joined.one), both)
        XCTAssertEqual(EatingTime.paceOn(both, day: day), joined.pace)

        // An older copy of the settings went over the server's: the next load puts the starts back, and writes nothing twice.
        let repaired = try XCTUnwrap(EatingTime.keepingEatingTimes(["units": .string("metric")], held: joined.one))
        XCTAssertEqual(repaired["units"], .string("metric"))
        XCTAssertEqual(EatingTime.readEatingTimes(repaired[EatingTime.key]), EatingTime.readEatingTimes(joined.one))
        XCTAssertNil(EatingTime.keepingEatingTimes([EatingTime.key: joined.both], held: joined.one))
        XCTAssertNil(EatingTime.keepingEatingTimes([:], held: nil))
        XCTAssertEqual(EatingTime.readEatingTimes(.string("x")), [:])
        XCTAssertEqual(EatingTime.readEatingTimes(.object(["a": .object(["at": .string("soon"), "base": .number(1), "minutes": .number(1)])])), [:])
    }

    func testAStartHasToLieBeforeTheFinishAcrossMidnightToo() throws {
        let finish = try moment("12:30:40")
        XCTAssertEqual(EatingTime.minutesEating(from: try moment("12:05:00"), to: finish), 25)
        XCTAssertEqual(EatingTime.minutesEating(from: try moment("23:50:00"), to: try moment("00:20:00")), 30)
        for start in ["12:30:00", "12:31:00", "08:29:00"] {
            XCTAssertNil(EatingTime.minutesEating(from: try moment(start), to: finish), start)
        }
    }

    // MARK: - A phone without a connection

    func testATypedStartIsKeptWithTheSettingsAndAGuessNever() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
        }
        let store = OfflineStore(rootURL: root), session = AppSession(offlineStore: store)
        session.data = APEXDebugFixture.dashboard(userID: owner)
        session.data.loggedMeals = [meal(at: try moment("12:30:00"))]
        session.data.settings?.addons["a_later_builds_key"] = .bool(true)
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in throw URLError(.notConnectedToInternet) }
        let operation = try XCTUnwrap(session.accountOperationLease())
        let id = try XCTUnwrap(session.data.loggedMeals.first?.id), name = id.uuidString.lowercased()
        func times() -> EatingTime.Times { EatingTime.readEatingTimes(session.data.settings?.addons[EatingTime.key]) }

        try await session.keepEatingTime(of: id, minutes: nil, operation: operation)
        XCTAssertNil(session.data.settings?.addons[EatingTime.key], "Nothing was typed")

        try await session.keepEatingTime(of: id, minutes: 27, operation: operation)
        let typed = try XCTUnwrap(times()[name])
        XCTAssertEqual(typed.minutes, 27)
        XCTAssertEqual(typed.base, 13.3)
        XCTAssertEqual(EatingTime.mealMinutes(session.data.loggedMeals[0], entries: [], times: times()), 27)
        XCTAssertEqual(session.data.loggedMeals[0].loggedAt, try moment("12:30:00").ISO8601Format(), "The finish stays what was typed")

        let queued = try await store.pendingOperations(for: owner).last { $0.table == "settings" }
        let row = try JSONDecoder().decode(UserSettings.self, from: try XCTUnwrap(queued?.payload))
        XCTAssertEqual(EatingTime.readEatingTimes(row.addons[EatingTime.key])[name], typed)
        XCTAssertEqual(row.addons["a_later_builds_key"], .bool(true), "A build keeps the keys it does not know")

        try await session.keepEatingTime(of: id, minutes: 27, operation: operation)
        XCTAssertEqual(times()[name], typed, "The same start again teaches nothing twice")
        try await session.keepEatingTime(of: id, minutes: nil, operation: operation)
        XCTAssertEqual(times()[name]?.minutes, 0, "A start that no longer fits gives way to the guess")
        XCTAssertEqual(EatingTime.paceOn(times(), day: "2099-01-01"), 1)
    }

    func testTheSentenceNamesTheMinutesTheNextSuchMealIsGiven() throws {
        let eaten = EatingTime.Meal(kind: "lunch", kcal: 500, drink: false), first = meal(at: try moment("12:30:00"))
        XCTAssertEqual(EatingTime.nextMinutes([:], meal: eaten, minutes: 27), 20)
        let times = EatingTime.savingEatingTime([:], meal: first, entries: [], at: "\(day)T12:31:00", minutes: 27)
        XCTAssertEqual(EatingTime.mealMinutes(meal(at: try moment("12:30:00")), entries: [], times: times), 20)
    }
}
