import XCTest
@testable import APEX

/// tests/fixtures/eating-time.json holds the iPhone and the website (tests/eating-time.test.ts) to the same answers.
@MainActor
final class EatingTimeTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Minutes: Decodable { let kind: String; let kcal: Double; let drink: Bool?; let at: [String: Int] }
        struct Pace: Decodable { let typed: [[Double]]; let pace: Double }
        struct Food: Decodable { let name: String, basis: String, protein: Double, carbs: Double, sugar: Double?, salt: Double? }
        struct Drink: Decodable { let why: String, foods: [Food], drink: Bool }
        struct Recovery: Decodable {
            let why: String, kind: String, kcal: Double, finishedAfter: Double, typed: JSONValue, gap: Int, score: Int
        }
        struct Corrected: Decodable { let typed: JSONValue, kind: String, kcal: Double, minutes: Int, next: Int }
        struct Joined: Decodable { let one: JSONValue, other: JSONValue, both: JSONValue, pace: Double }
        let meal: UUID, minutes: [Minutes], pace: [Pace], drinks: [Drink], recovery: [Recovery], corrected: Corrected, joined: Joined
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
            let foods = row.foods.map { EatingTime.Food(name: $0.name, basis: $0.basis, protein: $0.protein, carbs: $0.carbs, sugar: $0.sugar, salt: $0.salt) }
            XCTAssertEqual(EatingTime.isDrink(foods), row.drink, row.why)
        }
    }

    func testOneToThreeTypedStartsTeachThePace() throws {
        for row in try fixture().pace {
            let typed = row.typed.map { EatingTime.Typed(at: "", since: "", base: $0[0], minutes: Int($0[1])) }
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
        let typed = EatingTime.stored([lunch.id.uuidString.lowercased(): .init(at: "\(day)T14:10:00Z", since: "\(day)T14:10:00", base: 13.3, minutes: 60)])
        let analysis = MealTimingEngine.analyze(
            meals: [lunch], entries: [], sessions: [workout()], timeZone: "UTC", eatingTimes: typed
        )
        XCTAssertEqual(analysis.workoutRelations.first?.waitedMinutes, 120)
    }

    func testTwoDevicesKeepWhatWasTypedOnEither() throws {
        let joined = try fixture().joined, both = EatingTime.readEatingTimes(joined.both)
        XCTAssertEqual(both.count, 5)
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
        let day = JSONValue.string("2026-07-20T12:00:00")
        for broken: [String: JSONValue] in [["at": .string("soon"), "since": day], ["at": day, "since": .string("2026-07-2xT12:00")], ["at": day]] {
            let time = broken.merging(["base": .number(1), "minutes": .number(1)]) { $1 }
            XCTAssertEqual(EatingTime.readEatingTimes(.object(["a": .object(time)])), [:], "\(broken)")
        }
    }

    func testAStartHasToLieBeforeTheFinishAcrossMidnightToo() throws {
        let finish = try moment("12:30:40")
        XCTAssertEqual(EatingTime.minutesEating(from: try moment("12:05:00"), to: finish), 25)
        XCTAssertEqual(EatingTime.minutesEating(from: try moment("23:50:00"), to: try moment("00:20:00")), 30)
        for start in ["12:30:00", "12:31:00", "08:29:00"] {
            XCTAssertNil(EatingTime.minutesEating(from: try moment(start), to: finish), start)
        }
    }

    func testCorrectingAnOldMealLeavesTheDaysInBetweenTheirLesson() throws {
        // Monday's dinner took 50 minutes. On Friday its start is moved by five.
        let monday = meal(kind: "dinner", kcal: 900, at: try moment("18:00:00")), id = monday.id.uuidString.lowercased()
        let typed = EatingTime.savingEatingTime(
            [:], meal: monday, entries: [], at: "2026-07-20T18:10:00Z", since: "2026-07-20T20:10:00", minutes: 50
        )
        let corrected = EatingTime.savingEatingTime(
            typed, meal: monday, entries: [], at: "2026-07-24T18:00:00Z", since: "2026-07-24T20:00:00", minutes: 55
        )
        XCTAssertEqual(corrected[id], .init(at: "2026-07-24T18:00:00Z", since: "2026-07-20T20:10:00", base: 25, minutes: 55))
        XCTAssertEqual(EatingTime.paceOn(typed, day: "2026-07-22"), 1.5)
        XCTAssertEqual(EatingTime.paceOn(corrected, day: "2026-07-22"), 1.6, accuracy: 0.0001, "Wednesday counts with the corrected pace")
        XCTAssertEqual(EatingTime.paceOn(corrected, day: "2026-07-19"), 1, "And the day before Monday as it always did")

        // A start that was taken back and typed anew is a new lesson.
        let gone = EatingTime.savingEatingTime(
            typed, meal: monday, entries: [], at: "2026-07-24T18:00:00Z", since: "2026-07-24T20:00:00", minutes: nil
        )
        XCTAssertEqual(gone[id], .init(at: "2026-07-20T18:10:00Z", since: "2026-07-20T20:10:00", base: 0, minutes: 0))
        let anew = EatingTime.savingEatingTime(
            gone, meal: monday, entries: [], at: "2026-07-25T18:00:00Z", since: "2026-07-25T20:00:00", minutes: 50
        )
        XCTAssertEqual(anew[id]?.since, "2026-07-25T20:00:00")

        // The same length of a bigger meal is a change too, or the join would keep the older one.
        let bigger = meal(monday.id, kind: "dinner", kcal: 1_200, at: try moment("18:00:00"))
        XCTAssertEqual(EatingTime.savingEatingTime(
            typed, meal: bigger, entries: [], at: "2026-07-24T18:00:00Z", since: "2026-07-24T20:00:00", minutes: 50
        )[id]?.at, "2026-07-24T18:00:00Z")
    }

    func testTheSentenceNamesTheMinutesTheNextSuchMealIsGiven() throws {
        let eaten = EatingTime.Meal(kind: "lunch", kcal: 500, drink: false), first = meal(at: try moment("12:30:00"))
        XCTAssertEqual(EatingTime.nextMinutes([:], id: "", meal: eaten, minutes: 27), 20)
        let times = EatingTime.savingEatingTime(
            [:], meal: first, entries: [], at: "\(day)T12:31:00Z", since: "\(day)T12:31:00", minutes: 27
        )
        XCTAssertEqual(EatingTime.mealMinutes(meal(at: try moment("12:30:00")), entries: [], times: times), 20)

        let cases = try fixture(), again = cases.corrected, typed = EatingTime.readEatingTimes(again.typed)
        let old = meal(cases.meal, kind: again.kind, kcal: again.kcal, at: try moment("12:30:00"))
        XCTAssertEqual(EatingTime.nextMinutes(
            typed, id: old.id.uuidString.lowercased(), meal: .init(kind: again.kind, kcal: again.kcal, drink: false), minutes: again.minutes
        ), again.next)
        let saved = EatingTime.savingEatingTime(
            typed, meal: old, entries: [], at: "\(day)T12:31:00Z", since: "\(day)T12:31:00", minutes: again.minutes
        )
        XCTAssertEqual(EatingTime.mealMinutes(
            meal(kind: again.kind, kcal: again.kcal, at: try moment("12:30:00")), entries: [], times: saved
        ), again.next)
    }

    // MARK: - A phone without a connection

    /// As after a load from the server, and then the connection is gone.
    private func phone() throws -> (AppSession, OfflineStore, AccountOperationLease) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
        }
        let store = OfflineStore(rootURL: root), session = AppSession(offlineStore: store)
        session.data = APEXDebugFixture.dashboard(userID: owner)
        session.data.loggedMeals = [meal(at: try moment("12:30:00"))]
        session.debugReplayOverride = { _ in throw URLError(.notConnectedToInternet) }
        session.debugConfigureSignedInOwner(owner, enableHealthImport: true)
        return (session, store, try XCTUnwrap(session.accountOperationLease()))
    }

    private func times(_ session: AppSession) -> EatingTime.Times {
        EatingTime.readEatingTimes(session.data.settings?.addons[EatingTime.key])
    }

    func testATypedStartIsKeptWithTheSettingsAndAGuessNever() async throws {
        let (session, store, operation) = try phone()
        session.data.settings?.addons["a_later_builds_key"] = .bool(true)
        let lunch = session.data.loggedMeals[0], name = lunch.id.uuidString.lowercased()

        try await session.keepEatingTime(of: lunch, minutes: nil, operation: operation)
        XCTAssertNil(session.data.settings?.addons[EatingTime.key], "Nothing was typed")

        try await session.keepEatingTime(of: lunch, minutes: 27, operation: operation)
        let typed = try XCTUnwrap(times(session)[name])
        XCTAssertEqual(typed.minutes, 27)
        XCTAssertEqual(typed.base, 13.3)
        XCTAssertEqual(typed.at.last, "Z", "Two phones in two time zones agree which start is the later one")
        XCTAssertEqual(EatingTime.mealMinutes(session.data.loggedMeals[0], entries: [], times: times(session)), 27)
        XCTAssertEqual(session.data.loggedMeals[0].loggedAt, try moment("12:30:00").ISO8601Format(), "The finish stays what was typed")

        let queued = try await store.pendingOperations(for: owner).last { $0.table == "settings" }
        let row = try JSONDecoder().decode(UserSettings.self, from: try XCTUnwrap(queued?.payload))
        XCTAssertEqual(EatingTime.readEatingTimes(row.addons[EatingTime.key])[name], typed)
        XCTAssertEqual(row.addons["a_later_builds_key"], .bool(true), "A build keeps the keys it does not know")

        try await session.keepEatingTime(of: lunch, minutes: 27, operation: operation)
        XCTAssertEqual(times(session)[name], typed, "The same start again teaches nothing twice")
        try await session.keepEatingTime(of: lunch, minutes: nil, operation: operation)
        XCTAssertEqual(times(session)[name]?.minutes, 0, "A start that no longer fits gives way to the guess")
        XCTAssertEqual(EatingTime.paceOn(times(session), day: "2099-01-01"), 1)
    }

    func testADeletedMealTeachesNothingAnyMore() async throws {
        let (session, store, operation) = try phone(), lunch = session.data.loggedMeals[0]
        try await session.keepEatingTime(of: lunch, minutes: 240, operation: operation)
        XCTAssertEqual(EatingTime.paceOn(times(session), day: "2099-01-01"), 1.75)

        try await session.deleteLoggedMeal(lunch, operation: operation)
        XCTAssertEqual(session.data.loggedMeals, [])
        XCTAssertEqual(times(session)[lunch.id.uuidString.lowercased()]?.minutes, 0)
        XCTAssertEqual(EatingTime.paceOn(times(session), day: "2099-01-01"), 1)
        let queued = try await store.pendingOperations(for: owner).last { $0.table == "settings" }
        let row = try JSONDecoder().decode(UserSettings.self, from: try XCTUnwrap(queued?.payload))
        XCTAssertEqual(EatingTime.paceOn(EatingTime.readEatingTimes(row.addons[EatingTime.key]), day: "2099-01-01"), 1)
    }

    /// The phone saves this meal's block beside the slot, because the server knows no recovery slot.
    func testAMealAfterTrainingStaysOneWhenItsFinishIsMoved() async throws {
        let (session, _, operation) = try phone(), finished = Date.now.addingTimeInterval(-3_600)
        let food = LoggedFoodEntry(
            id: UUID(), mealID: UUID(), userID: owner, foodID: nil, sortOrder: 0, snapshotName: "Rice", snapshotBrand: nil,
            snapshotPreparationState: "cooked", snapshotNutritionBasis: "per_100g", snapshotKcal100: 130, snapshotProtein100: 3,
            snapshotCarbs100: 28, snapshotFat100: 0, quantity: 300, unit: "g", equivalentAmount: 300, kcal: 390, proteinG: 9, carbsG: 84, fatG: 0
        )
        let draft = MealComposerDraft(
            id: UUID(), localDate: finished.apexDateKey, mealSlot: "post_workout", displayName: "Nach dem Training", finishedAt: finished,
            sourcePresetID: nil, sourcePlannedMealID: nil, replaceMealID: nil, loggedAs: "custom", items: [MealComposerItem(entry: food)]
        )
        try await session.saveStructuredMeal(draft, operation: operation)
        try await session.updateLoggedMealFinishedAt(draft.id, to: finished.addingTimeInterval(-600), operation: operation)
        let moved = try XCTUnwrap(session.data.loggedMeals.first { $0.id == draft.id })
        XCTAssertEqual(moved.loggedAt.prefix(16), finished.addingTimeInterval(-600).ISO8601Format().prefix(16))
        XCTAssertEqual(MealBlocks.kind(for: moved), "post_workout")
    }

    /// After a start the phone shows its own copy of the settings, which may be older than the server's row.
    func testAStartTypedOverAnOldCopyWaitsForTheServersRow() async throws {
        let phone = try await StubPhone(signInAge: 600), app = phone.app()
        addTeardownBlock { @MainActor in EntitlementStore.shared.resetAccount() }
        await app.bootstrap()
        let finished = try moment("12:30:00"), name = "00000000-0000-4000-8000-0000000000ff"
        let lunch = LoggedMeal(
            id: try XCTUnwrap(UUID(uuidString: name)), userID: phone.owner, localDate: day, mealSlot: "lunch", displayName: "Lunch",
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: finished.ISO8601Format(), clientIdempotencyKey: "lunch",
            loggedAs: "custom", totalKcal: 500, totalProteinG: 30, totalCarbsG: 50, totalFatG: 15
        )
        try await app.keepEatingTime(of: lunch, minutes: 27, operation: try XCTUnwrap(app.accountOperationLease()))
        let queued = try await phone.store.pendingOperations(for: phone.owner).filter {
            $0.table == "settings" && $0.payload.map { String(decoding: $0, as: UTF8.self).contains(name) } == true
        }
        XCTAssertEqual(queued.count, 0, "The old row must not go over what was set on another device")
        XCTAssertEqual(times(app)[name]?.minutes, 27)
        let kept = try await phone.store.loadDashboard(for: phone.owner)
        XCTAssertEqual(EatingTime.readEatingTimes(kept?.settings?.addons[EatingTime.key])[name]?.minutes, 27, "Also after a restart")

        var server = APEXDebugFixture.dashboard(userID: phone.owner)
        let website = EatingTime.Typed(at: "2026-07-24T12:00:00Z", since: "2026-07-24T14:00:00", base: 10, minutes: 20)
        server.settings?.addons["set_on_the_website"] = .bool(true)
        server.settings?.addons[EatingTime.key] = EatingTime.stored(["website": website])
        try phone.serverAnswers(server)
        await app.refresh()
        XCTAssertEqual(app.data.settings?.addons["set_on_the_website"], .bool(true))
        XCTAssertEqual(times(app)["website"], website)
        XCTAssertEqual(times(app)[name]?.minutes, 27)

        let end = Date.now.addingTimeInterval(8)
        func sent() -> Bool {
            phone.server.seen.contains {
                $0.hasPrefix("PATCH /rest/v1/settings") && $0.contains(name) && $0.contains("set_on_the_website")
            }
        }
        while !sent(), Date.now < end { try? await Task.sleep(for: .milliseconds(40)) }
        XCTAssertTrue(sent(), "The server's own row goes back with the start in it")
        XCTAssertEqual(phone.server.seen.filter {
            $0.hasPrefix("PATCH /rest/v1/settings") && $0.contains(#""addons""#) && !$0.contains("set_on_the_website")
        }, [])
        await app.signOut()
    }
}
