import os
import XCTest
@testable import APEX

/// The merge and the record without an app around them. The website runs the same merge cases in tests/meal-plan-store.test.ts.
final class PlanRecordTests: XCTestCase {
    private struct Shared: Decodable {
        struct Case: Decodable { let name: String; let base: JSONValue?; let mine, theirs, merged: JSONValue }
        let start: JSONValue
        let meals: [String: JSONValue]
        let cases: [Case]
    }
    private let book = Cookbook.shared!
    private var shared: Shared!

    override func setUpWithError() throws { shared = try Self.read(Shared.self) }

    private static func read<Value: Decodable>(_ type: Value.Type) throws -> Value {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "merge-cases", withExtension: "json", subdirectory: "cookbook"))
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    /// Sets fields by path, the way merge-cases.json describes them.
    private func filled(_ plan: JSONValue, _ fields: JSONValue = .object([:])) -> JSONValue {
        func set(_ path: ArraySlice<String>, _ value: JSONValue, in place: JSONValue?) -> JSONValue {
            guard let key = path.first else { return value }
            var fields = place?.objectValue ?? [:]
            fields[key] = path.count == 1 && value == .null ? nil : set(path.dropFirst(), value, in: fields[key])
            return .object(fields)
        }
        func named(_ value: JSONValue) -> JSONValue {
            switch value {
            case let .string(name) where name.hasPrefix("@"): shared.meals[String(name.dropFirst())]!
            case let .array(list): .array(list.map(named))
            case let .object(fields): .object(fields.mapValues(named))
            default: value
            }
        }
        let next = (fields.objectValue ?? [:]).reduce(plan) { plan, field in
            set(field.key.split(separator: ".").map(String.init)[...], field.value, in: plan)
        }
        guard case var .object(plain) = named(next) else { return next }
        plain["days"] = .object((plain["days"]?.objectValue ?? [:]).filter { $0.value != .object([:]) })
        return .object(plain)
    }

    private func holdsNuts(_ meal: MealPlan.Dish) -> Bool {
        book.dishes.first { $0.id == meal.dish }?.contains.contains("nuts") == true
            || meal.foods.contains { book.foods[$0.food]?.tags.contains("nuts") == true }
    }

    private func start() throws -> MealPlan { try XCTUnwrap(PlanRecord.read(filled(shared.start))) }

    func testTheSharedCasesMergeAsOnTheWebsite() throws {
        XCTAssertGreaterThanOrEqual(shared.cases.count, 20)
        let raw = try Self.read(JSONValue.self)
        for (index, each) in shared.cases.enumerated() {
            // An optional cannot tell "base": null from no base at all.
            let unknownBase = raw["cases"]?.arrayValue?[index]["base"] == .null
            let base = filled(filled(shared.start), each.base ?? .object([:]))
            XCTAssertEqual(PlanMerge.plan(base: unknownBase ? nil : base, mine: filled(base, each.mine),
                                          theirs: filled(base, each.theirs), book: book),
                           filled(base, each.merged), each.name)
        }
    }

    func testNoDishOfTheCookbookThatHoldsNutsComesBack() throws {
        var mine = try start(), theirs = mine
        mine.days = Dictionary(uniqueKeysWithValues: book.dishes.map {
            ($0.id, ["lunch": .init(dish: $0.id, foods: $0.foods, way: .original)])
        })
        theirs.answers.leaveOut = ["nuts"]
        let merged = PlanMerge.plan(base: PlanRecord.json(try start()), mine: try XCTUnwrap(PlanRecord.json(mine)),
                                    theirs: try XCTUnwrap(PlanRecord.json(theirs)), book: book)
        let kept = try XCTUnwrap(PlanRecord.read(merged)).days.values.flatMap(\.values)
        let holding = mine.days.values.flatMap(\.values).filter(holdsNuts)
        XCTAssertGreaterThan(holding.count, 100)
        XCTAssertEqual(kept.filter(holdsNuts).map(\.dish), [])
        XCTAssertEqual(kept.count, book.dishes.count - holding.count, "Only those with nuts go.")
    }

    func testAnOpenScreenKeepsWhatAnotherDeviceChangedMeanwhile() throws {
        let opened = try start(), meals = opened.days.flatMap { day, meals in meals.keys.map { (day, $0) } }.sorted { $0.0 + $0.1 < $1.0 + $1.1 }
        let (one, two) = (meals[0], try XCTUnwrap(meals.last)), other = book.dishes[3], third = book.dishes[7]
        var next = opened, now = opened
        next.days[one.0]?[one.1] = .init(dish: other.id, foods: other.foods, way: .original)
        now.days[two.0]?[two.1] = .init(dish: third.id, foods: third.foods, way: .original)
        now.answers.stop = 3
        let kept = PlanMerge.plan(from: opened, to: next, onto: now, book: book)
        XCTAssertEqual(kept.days[one.0]?[one.1]?.dish, other.id)
        XCTAssertEqual(kept.days[two.0]?[two.1]?.dish, third.id)
        XCTAssertEqual(kept.answers.stop, 3)
        XCTAssertEqual(PlanMerge.plan(from: opened, to: next, onto: opened, book: book), next)
        // The next tap comes before the screen has drawn the last one.
        var after = next
        after.days[one.0]?[one.1] = .init(dish: third.id, foods: third.foods, way: .original)
        XCTAssertEqual(PlanMerge.plan(from: opened, to: after, onto: next, book: book).days, after.days)
        now.answers.leaveOut = ["nuts"]
        XCTAssertEqual(PlanMerge.plan(from: opened, to: next, onto: now, book: book).answers.leaveOut, ["nuts"], "An allergy from the other phone is never lost")
    }

    func testFieldsOfANewerAppGoThroughAChangeMadeHere() throws {
        let raw = filled(filled(shared.start), .object([
            "later": .string("kept"), "answers.later": .bool(true),
            "days.2026-12-30.dinner.later": .number(1), "days.2026-12-31.lunch.later": .number(2),
        ]))
        let record = PlanRecord(row: PlanRow(id: UUID(), revision: 4, plan: raw))
        XCTAssertEqual(record.changed(today: "2026-12-30") { $0! }.unsent?.plan, raw, "Nothing changed, so nothing is rewritten.")
        XCTAssertEqual(record.changed(today: "2026-12-30") { _ in nil }, record, "No answer changes nothing.")

        let changed = try XCTUnwrap(record.changed(today: "2026-12-30") {
            var plan = $0!
            plan.answers.stop = 4
            plan.days["2026-12-30"]?["dinner"]?.foods[0].grams += 10
            let dinner = plan.days["2026-12-31"]?["dinner"]
            plan.days["2026-12-31"]?["lunch"] = dinner
            return plan
        }.unsent)
        XCTAssertEqual(changed.id, record.row?.id)
        XCTAssertEqual(changed.plan["later"], .string("kept"))
        XCTAssertEqual(changed.plan["answers"]?["later"], .bool(true))
        XCTAssertEqual(changed.plan["answers"]?["stop"], .number(4))
        XCTAssertEqual(changed.plan["days"]?["2026-12-30"]?["dinner"]?["later"], .number(1))
        XCTAssertNil(changed.plan["days"]?["2026-12-31"]?["lunch"]?["later"], "Another dish does not take over what belonged to the last one.")
    }

    func testAPlanOfANewerAppIsKeptAndNeitherShownNorChanged() throws {
        for fields: JSONValue in [.object(["v": .number(2)]), .object(["answers.diet": .string("no_salt")])] {
            let row = PlanRow(id: UUID(), revision: 9, plan: filled(shared.start, fields))
            let record = PlanRecord(row: row)
            XCTAssertEqual(record.shown, StoredPlan(plan: nil, needsNewerApp: true))
            XCTAssertEqual(record.changed(today: "2026-12-30") { _ in XCTFail("Nothing to edit."); return MealPlan(madeFor: .init(kcal: 1, protein: 1, carbs: 1, fat: 1), seed: 1) }, record)
            XCTAssertEqual(record.ended(), record)

            // A change waits here while the other phone moved to a newer app.
            let old = PlanRecord(row: PlanRow(id: row.id, revision: 8, plan: filled(shared.start)))
                .changed(today: "2026-12-30") { var plan = $0!; plan.seed = 99; return plan }
            let answered = old.answered(.refused(row), to: try XCTUnwrap(old.unsent), book: book)
            XCTAssertEqual(answered.unsent, old.unsent)
            XCTAssertEqual(answered.ahead, row)
            XCTAssertTrue(answered.shown.needsNewerApp)
        }
    }

    func testAnAllergyWaitingHereGoesOverToThePlanThatRunsNow() throws {
        let boxes = MealPlan.Batch(id: "a", dish: "RO103", meal: "lunch", day: "2026-12-30", portions: [:],
                                   boxes: [.init(id: "b", of: "me", place: "fridge")])
        let here = PlanRecord(row: PlanRow(id: UUID(), revision: 1, plan: filled(shared.start)))
            .changed(today: "2026-12-30") { var plan = $0!; plan.answers.leaveOut.append("nuts"); plan.seed = 99; plan.batches = [boxes]; return plan }
        let theirs = PlanRow(id: UUID(), revision: 1, plan: filled(shared.start))
        let after = here.answered(.refused(theirs), to: try XCTUnwrap(here.unsent), book: book)
        let plan = try XCTUnwrap(after.shown.plan)
        XCTAssertEqual(after.unsent?.id, theirs.id)
        XCTAssertEqual(plan.answers.leaveOut, ["nuts"])
        XCTAssertEqual(plan.batches, [boxes], "What was cooked is in the fridge, whichever plan runs.")
        XCTAssertEqual(plan.seed, 7)
        XCTAssertEqual(plan.days.values.flatMap(\.values).filter(holdsNuts), [])

        XCTAssertEqual(here.answered(.refused(theirs), to: try XCTUnwrap(here.unsent), book: nil), here, "Without the cookbook it waits.")
    }

    func testOnlyEightWeeksStayAndTheListsWithThem() throws {
        let day = MealPlan.Dish(dish: "AR136", foods: [], way: .original)
        func pot(_ id: String, _ day: String, _ gone: [String?]) -> MealPlan.Batch {
            .init(id: id, dish: "RO103", meal: "lunch", day: day, portions: [:], boxes: gone.enumerated().map { index, on in
                .init(id: "\(id)\(index)", of: "me", place: "freezer", gone: on.map { .init(day: $0, how: "eaten") })
            })
        }
        let changed = PlanRecord().changed(today: "2026-12-30") { _ in
            var plan = MealPlan(madeFor: .init(kcal: 2_000, protein: 130, carbs: 210, fat: 65), seed: 7)
            for key in ["2026-11-03", "2026-11-04", "2027-01-02"] { (plan.days[key], plan.bought[key]) = (["dinner": day], ["onion"]) }
            plan.batches = [
                pot("old, one left", "2026-09-01", ["2026-09-02", nil]), pot("thirty days", "2026-11-20", ["2026-11-22", "2026-11-30"]),
                pot("one day more", "2026-11-20", ["2026-11-29", "2026-11-22"]),
            ]
            return plan
        }
        XCTAssertEqual(changed.shown.plan?.batches?.map(\.id), ["old, one left", "thirty days"], "Boxes stay thirty days after the last one is gone.")
        XCTAssertEqual(changed.shown.plan?.days.keys.sorted(), ["2026-11-04", "2027-01-02"])
        XCTAssertEqual(changed.shown.plan?.bought.keys.sorted(), ["2026-11-04", "2027-01-02"])
    }

    func testARowReadBeforeThisPhoneMovedOnIsNotTakenOver() throws {
        let id = UUID(), plan = filled(shared.start)
        let first = PlanRow(id: id, revision: 1, plan: plan), second = PlanRow(id: id, revision: 2, plan: plan)
        XCTAssertEqual(PlanRecord(row: first).adopting(.init(row: second), before: first).row, second)
        XCTAssertEqual(PlanRecord(row: second).adopting(.init(row: first), before: first).row, second)
        XCTAssertNil(PlanRecord(row: nil, ending: [id]).adopting(.init(row: first), before: nil).row)
        XCTAssertNil(PlanRecord(row: second).adopting(.init(row: nil), before: second).row, "Ended on the other phone.")
    }

    func testADashboardSavedByAnOlderAppStillOpens() throws {
        var data = APEXDebugFixture.dashboard()
        data.foundMealPlan = FoundMealPlan(row: PlanRow(id: UUID(), revision: 1, plan: filled(shared.start)))
        let written = try JSONEncoder().encode(data)
        XCTAssertEqual(try JSONDecoder().decode(DashboardData.self, from: written).foundMealPlan, data.foundMealPlan)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: written) as? [String: Any])
        XCTAssertNotNil(old.removeValue(forKey: "foundMealPlan"))
        let opened = try JSONDecoder().decode(DashboardData.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(opened.foundMealPlan)
        XCTAssertEqual(opened.workoutSessions.count, data.workoutSessions.count)
    }
}

/// Answers like save_meal_plan and end_meal_plan. tests/meal-plans-db-integration.sql holds the real ones to the same rules.
final class StubPlans: Sendable {
    struct State { var row: PlanRow?; var tools: [String]?; var ended: Set<UUID> = []; var closed = false; var saves = 0 }
    let state = OSAllocatedUnfairLock(initialState: State())
    var row: PlanRow? { state.withLock { $0.row } }

    func reply(_ path: String, on server: StubServer) -> StubServer.Reply? {
        @Sendable func json(_ value: some Encodable & SendableMetatype) -> StubServer.Reply { .json(200, String(decoding: try! JSONEncoder().encode(value), as: UTF8.self)) }
        func sent<Value: Decodable>(_ type: Value.Type) -> Value {
            let line = server.seen.last { $0.hasPrefix("POST \(path)?") }!
            return try! JSONDecoder().decode(type, from: Data(line.drop { $0 != "{" }.utf8))
        }
        struct Save: Decodable { let p_id: UUID; let p_revision: Int; let p_plan: JSONValue }
        struct Answer: Encodable { let accepted: Bool; let row: PlanRow? }
        return switch path.split(separator: "/").last {
        // Asked for the tools of the last plan, the server also looks at those that ended.
        case "meal_plans" where server.seen.last { $0.hasPrefix("GET \(path)?") }?.contains("appliances") == true:
            json(state.withLock(\.tools).map { [["tools": $0]] } ?? [])
        case "meal_plans": json(row.map { [$0] } ?? [])
        case "meal_plan_my_access": json(["allowed": !state.withLock(\.closed), "paid_only": false])
        case "end_meal_plan": {
            let id = sent([String: UUID].self)["p_id"]!
            state.withLock { $0.ended.insert(id); if $0.row?.id == id { $0.row = nil } }
            return .json(204, "")
        }()
        case "save_meal_plan": {
            let save = sent(Save.self)
            return state.withLock {
                if $0.closed { return .json(400, #"{"code":"P0001","message":"premium_required"}"#) }
                let fits = $0.row.map { $0.id == save.p_id && $0.revision == save.p_revision } ?? !$0.ended.contains(save.p_id)
                if fits {
                    $0.saves += 1
                    $0.row = PlanRow(id: save.p_id, revision: save.p_revision + 1, plan: save.p_plan)
                }
                return json(Answer(accepted: fits, row: $0.row))
            }
        }()
        default: nil
        }
    }
}

/// The plan in the running app: kept, sent, merged and ended.
@MainActor
final class MealPlanStoreTests: XCTestCase {
    override func setUp() async throws { EntitlementStore.shared.resetAccount() }
    override func tearDown() async throws { EntitlementStore.shared.resetAccount() }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(8)
        while Date.now < end, !condition() { try? await Task.sleep(for: .milliseconds(40)) }
        return condition()
    }

    private let plans = StubPlans()
    private let today = Date().apexDateKey
    private func plan(_ dish: String, seed: Int = 7) -> MealPlan {
        var plan = MealPlan(madeFor: .init(kcal: 2_000, protein: 130, carbs: 210, fat: 65), seed: seed)
        plan.days = [today: ["dinner": meal(dish)]]
        return plan
    }
    private func meal(_ id: String) -> MealPlan.Dish {
        .init(dish: id, foods: Cookbook.shared!.dishes.first { $0.id == id }!.foods, way: .original)
    }

    private func connect(_ phone: StubPhone) throws {
        try phone.serverAnswers(APEXDebugFixture.dashboard(userID: phone.owner)) { [plans, server = phone.server] path, _ in
            plans.reply(path, on: server)
        }
    }

    private func start(_ phone: StubPhone) async throws -> AppSession {
        let app = phone.app()
        // These tests are about what is saved, so the plan does not go on by itself here.
        app.planTending = Task {}
        await app.bootstrap()
        let read = await eventually { app.mealPlan != nil }
        XCTAssertTrue(read, "The saved plan is there without a connection.")
        return app
    }

    func testWhoeverComesBackFindsTheirToolsTicked() async throws {
        let phone = try await StubPhone(signInAge: 600), app = try await start(phone)
        var tools = await app.lastTools()
        XCTAssertNil(tools, "Without a connection the usual five stay ticked.")
        try connect(phone)
        tools = await app.lastTools()
        XCTAssertNil(tools, "The first plan has none before it.")
        plans.state.withLock { $0.tools = ["rice_cooker", "a new one", "hob"] }
        tools = await app.lastTools()
        XCTAssertEqual(tools, ["hob", "rice_cooker"], "In the order of the question, and only what this app knows.")
        let asked = try XCTUnwrap(phone.server.seen.last { $0.hasPrefix("GET /rest/v1/meal_plans?") })
        XCTAssertFalse(asked.contains("ended"), "An ended plan counts too.")
    }

    func testAPlanMadeOfflineSurvivesARestartAndReachesTheServer() async throws {
        let phone = try await StubPhone(signInAge: 600)
        var app = try await start(phone)
        XCTAssertEqual(app.mealPlan, StoredPlan())
        let wanted = plan("AR136")
        try await app.changeMealPlan { _ in wanted }
        XCTAssertEqual(app.mealPlan, StoredPlan(plan: wanted, waiting: true))

        app = try await start(phone)
        XCTAssertEqual(app.mealPlan, StoredPlan(plan: wanted, waiting: true), "Closing the app loses nothing.")

        try connect(phone)
        let returned = Task { await app.onAppBecameActive() }
        let sent = await eventually { app.mealPlan?.waiting == false }
        XCTAssertTrue(sent)
        XCTAssertEqual(plans.row.flatMap { PlanRecord.read($0.plan) }, wanted)
        XCTAssertEqual(plans.row?.revision, 1)
        let known = await eventually { app.mealPlan?.isKnown == true }
        XCTAssertTrue(known, "Without a connection nobody knew whether there was a plan.")

        try await app.changeMealPlan { var plan = $0!; plan.bought["2026-12-30"] = ["onion"]; return plan }
        let again = await eventually { self.plans.row?.revision == 2 && app.mealPlan?.waiting == false }
        XCTAssertTrue(again, "A change with a connection goes out at once.")
        returned.cancel()

        try await app.endMealPlan()
        XCTAssertEqual(app.mealPlan?.plan, nil)
        let ended = await eventually { self.plans.row == nil && app.mealPlan?.waiting == false }
        XCTAssertTrue(ended)
        await app.signOut()
        XCTAssertNil(app.mealPlan, "Nobody signed in, nothing to see.")
    }

    /// She adds a nut allergy on her new phone. Her old one was offline, comes back and saves.
    func testANutAllergyOfTheNewPhoneSurvivesTheOldOne() async throws {
        let withNuts = try XCTUnwrap(Cookbook.shared?.dishes.first { $0.contains.contains("nuts") && $0.diet == nil }?.id)
        let id = UUID(), old = plan("AR136")
        var new = old
        new.answers.leaveOut = ["nuts"]
        let phone = try await StubPhone(signInAge: 600)
        try await phone.store.saveMealPlan(
            PlanRecord(row: PlanRow(id: id, revision: 1, plan: try XCTUnwrap(PlanRecord.json(old)))), for: phone.owner)
        let app = try await start(phone)
        let nutMeal = meal(withNuts)
        try await app.changeMealPlan { [today] in var plan = $0!; plan.days[today]?["lunch"] = nutMeal; plan.seed = 99; return plan }

        let newer = PlanRow(id: id, revision: 2, plan: try XCTUnwrap(PlanRecord.json(new)))
        plans.state.withLock { $0.row = newer }
        try connect(phone)
        let returned = Task { await app.onAppBecameActive() }
        let settled = await eventually { app.mealPlan?.waiting == false }
        returned.cancel()
        XCTAssertTrue(settled)
        for plan in [app.mealPlan?.plan, plans.row.flatMap { PlanRecord.read($0.plan) }] {
            XCTAssertEqual(plan?.answers.leaveOut, ["nuts"])
            XCTAssertEqual(plan?.days[today]?.keys.sorted(), ["dinner"], "The meal with nuts does not come back.")
            XCTAssertEqual(plan?.seed, 99, "The rest of the change does.")
        }
        XCTAssertEqual(plans.row?.revision, 3)
        await app.signOut()
    }

    /// Boxes come with a later build, and other apps may know more than this one. What they wrote has to come back out.
    func testBoxesAndWhateverOnlyANewerAppKnowsComeThroughLoadChangeAndSave() async throws {
        let boxes = try JSONDecoder().decode(JSONValue.self, from: Data(#"""
        [{"id":"a","dish":"RO103","meal":"lunch","day":"\#(today)","later":1,"portions":{"me":[["rice_dry",75]]},
          "boxes":[{"id":"b","of":"me","place":"freezer","later":2},{"id":"c","of":"me","place":"a cool bag","gone":{"day":"\#(today)","how":"given away"}}]}]
        """#.utf8))
        var raw = try XCTUnwrap(PlanRecord.json(plan("AR136"))?.objectValue)
        let dinner = try XCTUnwrap(raw["days"]?[today]?["dinner"]?.objectValue).merging(["later": .array([.bool(true)])]) { $1 }
        (raw["later"], raw["batches"]) = (.string("kept"), boxes)
        raw["days"] = .object([today: .object(["dinner": .object(dinner)])])
        plans.state.withLock { [raw] in $0.row = PlanRow(id: UUID(), revision: 1, plan: .object(raw)) }
        let phone = try await StubPhone(signInAge: 600)
        try connect(phone)
        let app = try await start(phone), book = Cookbook.shared!, tomorrow = PlanNumbers.addDays(today, 1)
        let arrived = await eventually { app.mealPlan?.plan != nil }
        XCTAssertTrue(arrived)

        try await app.changeMealPlan { [today] in
            var plan = $0!
            plan.answers.stop = 1
            plan.answers.kitchens = ["italian"]
            plan.days[today]?["dinner"]?.hand = ["salt"]
            let facts = PlanFacts(goal: .init(kcal: 2_600, protein: 160, carbs: 300, fat: 80), lowest: 1_500, meals: [.init(meal: "dinner", time: "19:00")])
            return PlanWeek.fillPlan(PlanWeek.clearPlan(plan, from: today), from: today, days: 2, facts, book).plan
        }
        let saved = await eventually { self.plans.row?.revision == 2 }
        XCTAssertTrue(saved)
        let stored = plans.row?.plan
        XCTAssertNotNil(stored?["days"]?[tomorrow]?["dinner"], "The week was filled.")
        XCTAssertEqual(stored?["days"]?[today]?["dinner"]?["hand"], .array([.string("salt")]))
        XCTAssertEqual(stored?["days"]?[today]?["dinner"]?["later"], .array([.bool(true)]))
        XCTAssertEqual(stored?["later"], .string("kept"))
        XCTAssertEqual(stored?["batches"], boxes)
        await app.signOut()
    }

    func testAChangeOfTheOtherPhoneArrivesAndAClosedGateKeepsWhatWaits() async throws {
        let theirs = plan("AR136"), row = PlanRow(id: UUID(), revision: 5, plan: try XCTUnwrap(PlanRecord.json(theirs)))
        plans.state.withLock { $0.row = row; $0.closed = true }
        let phone = try await StubPhone(signInAge: 600)
        try connect(phone)
        let app = try await start(phone)
        let arrived = await eventually { app.mealPlan == StoredPlan(plan: theirs, allowed: false, isKnown: true) }
        XCTAssertTrue(arrived, "Shown: \(String(describing: app.mealPlan))")

        try await app.changeMealPlan { var plan = $0!; plan.seed = 99; return plan }
        let asked = await eventually { phone.server.seen.contains { $0.contains("rpc/save_meal_plan") } }
        XCTAssertTrue(asked)
        XCTAssertEqual(app.mealPlan?.waiting, true)
        XCTAssertEqual(app.mealPlan?.plan?.seed, 99)
        XCTAssertEqual(plans.row, row)
        await app.signOut()
    }

    /// Both keep the plan up to today by themselves. With different meals in mind they would correct each other without end.
    func testAPlanTheWebsiteBroughtUpToTodayIsNotCorrectedUntilThisPhoneLearnsSomething() async throws {
        let theirs = plan("AR136"), id = UUID(), book = try XCTUnwrap(Cookbook.shared)
        plans.state.withLock { $0.row = PlanRow(id: id, revision: 5, plan: PlanRecord.json(theirs)!) }
        let phone = try await StubPhone(signInAge: 600)
        try connect(phone)
        let app = try await start(phone)
        let arrived = await eventually { app.mealPlan?.plan == theirs && !app.isRefreshing }
        XCTAssertTrue(arrived)
        var facts = PlanFacts(goal: theirs.madeFor, lowest: 1200, meals: [.init(meal: "dinner", time: "19:00")], now: "09:00")

        let first = try await app.tendMealPlan(facts, book)
        XCTAssertNotEqual(first?.plan, theirs, "Without a difference this test proves nothing.")
        XCTAssertEqual(app.mealPlan?.plan, first?.plan)
        let sent = await eventually { app.mealPlan?.waiting == false && self.plans.state.withLock(\.saves) == 1 }
        XCTAssertTrue(sent)

        // The website answers with its own view of the week.
        let answer = plan("AR136", seed: 8)
        try plans.state.withLock { $0.row = PlanRow(id: id, revision: 7, plan: try XCTUnwrap(PlanRecord.json(answer))) }
        try await app.refreshDashboard(expectedUserID: phone.owner)
        XCTAssertEqual(app.mealPlan?.plan, answer)
        // A look of this phone that changes nothing does not make the plan its own.
        try await app.changeMealPlan { _ in nil }
        facts.now = "09:01"
        let looked = try await app.tendMealPlan(facts, book)
        XCTAssertEqual(app.mealPlan?.plan, answer)
        if let looked { XCTAssertEqual(looked.plan, answer, "What made room in a plan nobody sees must not be told.") }
        XCTAssertEqual(app.mealPlan?.waiting, false)

        // A new target is something the website may not know yet.
        facts.goal.kcal += 300
        let last = try await app.tendMealPlan(facts, book)
        XCTAssertNotEqual(app.mealPlan?.plan, answer)
        XCTAssertEqual(app.mealPlan?.plan, last?.plan)
        await app.signOut()
    }

    func testAServerThatDoesNotKnowMealPlansTakesNothingAway() async throws {
        let kept = plan("AR136"), phone = try await StubPhone(signInAge: 600)
        try await phone.store.saveMealPlan(
            PlanRecord(row: PlanRow(id: UUID(), revision: 1, plan: try XCTUnwrap(PlanRecord.json(kept)))), for: phone.owner)
        let missing = StubServer.Reply.json(404, #"{"code":"PGRST205","message":"Could not find the table in the schema cache"}"#)
        try phone.serverAnswers(APEXDebugFixture.dashboard(userID: phone.owner)) { path, _ in path.contains("meal_plan") ? missing : nil }
        let app = try await start(phone)
        await app.refresh()
        XCTAssertTrue(phone.server.seen.contains { $0.hasPrefix("GET /rest/v1/meal_plans") })
        XCTAssertEqual(app.mealPlan, StoredPlan(plan: kept))
        await app.signOut()
    }

    /// She changes her answers, and while the new week is put together the plan is ended on her other phone.
    func testAPlanEndedWhileItWasBeingChangedStaysEnded() async throws {
        let phone = try await StubPhone(signInAge: 600), app = try await start(phone), desk = MealPlanDesk(), old = plan("AR136")
        try await app.changeMealPlan { _ in old }
        let gate = DispatchSemaphore(value: 0)
        let change = Task { await desk.plan(app) { plan in gate.wait(); return .init(plan: plan) } }
        let isThinking = await eventually { desk.isPlanning }
        XCTAssertTrue(isThinking)
        try await app.endMealPlan()
        gate.signal()
        _ = await change.value
        XCTAssertNil(app.mealPlan?.plan)
        await desk.change(app) { $0 }
        XCTAssertNil(app.mealPlan?.plan)
        await app.signOut()
    }

    /// The plan has another dish for this evening than the one that was open on the plate.
    func testWhatIsLoggedHasTheNameOfTheDishThatWasOpenAndEveryFoodOfIt() async throws {
        let phone = try await StubPhone(signInAge: 600), app = try await start(phone), old = plan("AR136")
        let (book, words) = (try XCTUnwrap(Cookbook.shared), try XCTUnwrap(Cookbook.words(.english)))
        try await app.changeMealPlan { _ in old }
        let shelf = Food(id: UUID().uuidString.lowercased(), ownerUserID: nil, name: "From the shelf", namesI18n: [:], source: "open_food_facts",
                         nutritionBasis: "per_100g", preparationState: "as_sold", kcal100: 350, protein100: 12, carbs100: 70, fat100: 2, confidence: "complete")
        app.keepPlanFood(shelf)
        app.data.foods = [] // what a server load does to a food that nobody has logged yet
        let day = app.data.accountDay(), before = Set(app.data.loggedMeals.map(\.id))
        try await app.logPlannedMeal([.init("pasta_dry", 80), .init(shelf.id, 50)], named: "Sunday pasta", as: "dinner", on: day, book, words)
        let logged = try XCTUnwrap(app.data.loggedMeals.first { !before.contains($0.id) })
        XCTAssertEqual(logged.displayName, "Sunday pasta")
        let foods = app.data.loggedFoodEntries.filter { $0.mealID == logged.id }.map(\.snapshotName)
        XCTAssertTrue(foods.count == 2 && foods.contains("From the shelf"), "\(foods)")
        await app.signOut()
    }

    /// Two people, one phone. The second one gets neither the plan nor the "there is none" of the first.
    func testTheNextAccountOnThisPhoneStartsWithoutAnAnswer() async throws {
        let first = plan("AR136"), next = UUID(), phone = try await StubPhone(signInAge: 600)
        let row = PlanRow(id: UUID(), revision: 1, plan: try XCTUnwrap(PlanRecord.json(first)))
        plans.state.withLock { $0.row = row }
        try connect(phone)
        let app = try await start(phone)
        let arrived = await eventually { app.mealPlan == StoredPlan(plan: first, isKnown: true) }
        XCTAssertTrue(arrived)
        await app.signOut()
        XCTAssertNil(app.mealPlan)

        let access = AccountAccessEnvelope(userID: next, state: .granted, expiresAt: nil, updatedAt: nil, serverNow: Date().ISO8601Format(),
                                           sponsoredSeatActive: false, minimumBuild: 0, updateRequired: false, webBetaCodesEnabled: false)
        let signedIn = StubServer.Reply.json(200, #"{"access_token":"next","token_type":"bearer","expires_in":3600,"expires_at":4102444800,"refresh_token":"r","user":{"id":"\#(next.uuidString.lowercased())","app_metadata":{},"user_metadata":{},"aud":"authenticated","created_at":"2026-12-01T00:00:00Z","updated_at":"2026-12-01T00:00:00Z"}}"#)
        let silent = StubServer.Reply.json(404, #"{"code":"PGRST205","message":"Could not find the table in the schema cache"}"#)
        try phone.serverAnswers(APEXDebugFixture.dashboard(userID: next), access: access, token: signedIn) { path, _ in
            path.contains("meal_plan") ? silent : nil
        }
        await app.signIn(email: "next@example.com", password: "test")
        XCTAssertEqual(app.data.profile?.userID, next)
        let read = await eventually { app.mealPlan != nil }
        XCTAssertTrue(read)
        XCTAssertEqual(app.mealPlan, StoredPlan(), "No plan of the first account, and no answer yet for this one.")

        plans.state.withLock { $0.row = nil }
        try phone.serverAnswers(APEXDebugFixture.dashboard(userID: next), access: access, token: signedIn) { [plans, server = phone.server] path, _ in
            plans.reply(path, on: server)
        }
        await app.refresh()
        let known = await eventually { app.mealPlan == StoredPlan(isKnown: true) }
        XCTAssertTrue(known, "Shown: \(String(describing: app.mealPlan))")
        await app.signOut()
    }

    func testDeletingTheAccountOnThisPhoneTakesThePlanAlong() async throws {
        let phone = try await StubPhone(signInAge: 600)
        let record = PlanRecord(row: PlanRow(id: UUID(), revision: 1, plan: try XCTUnwrap(PlanRecord.json(plan("AR136")))))
        try await phone.store.saveMealPlan(record, for: phone.owner)
        let kept = try await phone.store.loadMealPlan(for: phone.owner), other = try await phone.store.loadMealPlan(for: UUID())
        XCTAssertEqual(kept, record)
        XCTAssertEqual(other, PlanRecord(), "Another account of this phone sees nothing.")
        try await phone.store.eraseAccount(phone.owner)
        let left = try await phone.store.loadMealPlan(for: phone.owner)
        XCTAssertEqual(left, PlanRecord())
    }
}
