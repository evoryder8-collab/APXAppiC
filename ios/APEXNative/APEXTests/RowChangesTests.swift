import XCTest
@testable import APEX

/// The profile, the settings and the water settings are one row each for all devices of a person.
/// What is changed on one device never undoes what another one changed in the meantime.
@MainActor
final class RowChangesTests: XCTestCase {
    override func setUp() async throws { EntitlementStore.shared.resetAccount() }
    override func tearDown() async throws { EntitlementStore.shared.resetAccount() }

    private func object(_ value: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    /// A phone that shows its own copy of the rows, and the server that holds them.
    private func phone(onServer: Bool = true) async throws -> (StubPhone, StubTables, AppSession, AccountOperationLease) {
        let phone = try await StubPhone(signInAge: 60)
        var rows = APEXDebugFixture.dashboard(userID: phone.owner)
        rows.profile?.goal = .maintain
        rows.profile?.activityLevel = .light
        rows.profile?.updatedAt = "2026-12-30T08:00:00Z"
        rows.settings?.voiceOn = false
        rows.settings?.ticksOn = false
        rows.settings?.addons = ["recovery_history": day("2026-12-30", ["sleep": 7]), "theme": .string("dark")]
        rows.hydrationPreferences = WatchHydrationPreferences.default.accountRow(ownerID: phone.owner, existing: nil, now: "2026-12-30T08:00:00Z")
        let tables = StubTables(defaults: [:])
        if onServer {
            try change(tables, "profile", object(RemoteProfilePayload(rows.profile)), method: "POST")
            try change(tables, "settings", object(rows.settings), method: "POST")
            try change(tables, "hydration_preferences", object(rows.hydrationPreferences), method: "POST")
        }
        phone.server.keeps(tables)
        let app = phone.app()
        app.data = rows
        app.debugConfigureSignedInOwner(phone.owner)
        return (phone, tables, app, try XCTUnwrap(app.accountOperationLease()))
    }

    private func day(_ date: String, _ values: [String: Double]) -> JSONValue {
        .object([date: .object(values.mapValues { .number($0) })])
    }

    /// A write of another device, unknown to the phone.
    private func change(_ tables: StubTables, _ table: String, _ row: [String: Any], method: String = "PATCH") throws {
        let body = String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self)
        XCTAssertNotNil(tables.reply(path: "/rest/v1/\(table)", method: method, body: body))
    }

    private func held<Row: Decodable>(_ tables: StubTables, _ table: String) throws -> Row {
        try JSONDecoder().decode(Row.self, from: JSONSerialization.data(withJSONObject: XCTUnwrap(tables.rows(table).first)))
    }

    func testAnActivityLevelSetOnThePhoneKeepsTheGoalSetOnTheWebsite() async throws {
        let (phone, tables, app, operation) = try await phone()
        try change(tables, "profile", ["goal": "bulk"])
        try await app.setActivityLevel(.very, operation: operation)
        await app.debugDrainQueue(for: phone.owner)

        XCTAssertEqual(Set(try XCTUnwrap(tables.sent("profile").last).keys), ["activity_level", "updated_at"])
        let server: Profile = try held(tables, "profile")
        XCTAssertEqual(server.activityLevel, .very)
        XCTAssertEqual(server.goal, .bulk)
        await app.signOut()
    }

    func testASwitchOnThePhoneKeepsTheOtherSwitchesAndEveryDayOfTheWebsite() async throws {
        let (phone, tables, app, operation) = try await phone()
        try change(tables, "settings", ["voice_on": true, "addons": object([
            "recovery_history": JSONValue.object(["2026-12-30": .object(["sleep": .number(7)]), "2026-12-31": .object(["sleep": .number(8)])]),
            "set_on_the_website": .bool(true),
        ])])
        try await app.updateSettings({ settings in
            settings.ticksOn = true
            settings.addons["theme"] = nil
            settings.addons["recovery_history"] = .object(["2026-12-30": .object(["sleep": .number(7)]), "2027-01-01": .object(["sleep": .number(6)])])
        }, operation: operation)
        await app.debugDrainQueue(for: phone.owner)

        XCTAssertEqual(Set(try XCTUnwrap(tables.sent("settings").last).keys), ["ticks_on", "addons"])
        let server: UserSettings = try held(tables, "settings")
        XCTAssertTrue(server.ticksOn && server.voiceOn)
        XCTAssertEqual(server.addons["set_on_the_website"], .bool(true))
        XCTAssertNil(server.addons["theme"], "What the person took away stays away")
        XCTAssertEqual(server.addons["recovery_history"]?.objectValue?.keys.sorted(), ["2026-12-30", "2026-12-31", "2027-01-01"])
        await app.signOut()
    }

    /// The Watch sends its whole page of water settings, as it stood when the page opened.
    func testWaterSettingsFromTheWatchKeepWhatTheWebsiteChanged() async throws {
        let (phone, tables, app, _) = try await phone()
        try change(tables, "hydration_preferences", ["reminders_enabled": true, "target_ml": 3_100, "target_mode": "custom"])
        // The phone itself already knows one more change than the Watch.
        app.data.hydrationPreferences?.showsPresetNames.toggle()
        let known = try XCTUnwrap(app.data.hydrationPreferences)
        let start = WatchHydrationPreferences.default
        var changed = start
        changed.confirmationHaptics.toggle()
        await app.debugHandleWatchHydrationMutation(.updating(changed, startedFrom: start, ownerID: phone.owner))
        await app.debugDrainQueue(for: phone.owner)

        XCTAssertEqual(app.data.hydrationPreferences?.confirmationHaptics, changed.confirmationHaptics)
        XCTAssertEqual(app.data.hydrationPreferences?.showsPresetNames, known.showsPresetNames)
        let server: HydrationAccountPreferences = try held(tables, "hydration_preferences")
        XCTAssertEqual(server.confirmationHaptics, changed.confirmationHaptics)
        XCTAssertTrue(server.remindersEnabled)
        XCTAssertEqual(server.targetML, 3_100)

        // A Watch app of build 485 does not say what it started from, so its page counts as a whole.
        let older = try JSONEncoder().encode(HydrationCompanionMutation.updating(start, ownerID: phone.owner))
        XCTAssertFalse(String(decoding: older, as: UTF8.self).contains("startedFrom"))
        try await Task.sleep(for: .seconds(1.1))
        await app.debugHandleWatchHydrationMutation(.updating(start, ownerID: phone.owner))
        XCTAssertEqual(app.data.hydrationPreferences?.showsPresetNames, start.showsPresetNames)
        await app.signOut()
    }

    func testAnAccountWithoutTheRowGetsTheWholeRow() async throws {
        let (phone, tables, app, operation) = try await phone(onServer: false)
        try await app.updateSettings({ $0.ticksOn = true }, operation: operation)
        await app.debugDrainQueue(for: phone.owner)
        let server: UserSettings = try held(tables, "settings")
        XCTAssertEqual(server.ticksOn, true)
        XCTAssertEqual(server.addons["theme"], .string("dark"))
        await app.signOut()
    }

    /// The website keeps two answers beside a day of activity that the phone has no use for.
    func testADayOfActivityLeavesTheOtherDaysAsTheyAreStored() async throws {
        let (phone, tables, app, operation) = try await phone()
        let other: JSONValue = .object(["date": .string("2026-12-30"), "steps": .number(9_000), "selected_level": .string("very")])
        app.data.settings?.addons["watch_activity_history"] = .array([other])
        try change(tables, "settings", ["addons": object(["watch_activity_history": [other]])])
        await app.saveWearableActivity(WearableActivityRecord(
            date: "2026-12-29", steps: 4_000, activeCalories: 300, exerciseMinutes: 20, source: "manual", updatedAt: "2027-01-01T08:00:00Z"
        ), operation: operation)
        await app.debugDrainQueue(for: phone.owner)
        let server: UserSettings = try held(tables, "settings")
        for settings in [server, try XCTUnwrap(app.data.settings)] {
            let days = settings.addons["watch_activity_history"]?.arrayValue
            XCTAssertEqual(days?.compactMap { $0.objectValue?["date"]?.stringValue }, ["2026-12-29", "2026-12-30"])
            XCTAssertEqual(days?.last, other)
        }
        await app.signOut()
    }

    /// A change that still waits is laid over what was just read, so the screen shows both.
    func testAWaitingChangeIsLaidOverAFreshReadOfTheServer() throws {
        let owner = UUID()
        let phone = APEXDebugFixture.dashboard(userID: owner)
        var server = phone
        server.profile?.goal = phone.profile?.goal == .bulk ? .maintain : .bulk
        server.profile?.targetKcal = 2_345
        server.settings?.addons["set_on_the_website"] = .bool(true)
        let goal = server.profile?.goal
        var profile = try XCTUnwrap(phone.profile), settings = try XCTUnwrap(phone.settings)
        profile.weightKG += 1
        settings.voiceOn.toggle()
        let writes: [OfflineOperation] = [
            try .change(profile, from: try XCTUnwrap(phone.profile), table: "profile"),
            try .change(settings, from: try XCTUnwrap(phone.settings), table: "settings"),
        ]
        server.applyQueuedNutrition(writes, ownerID: owner, phone: phone)
        XCTAssertEqual(server.profile?.weightKG, profile.weightKG)
        XCTAssertEqual(server.profile?.goal, goal)
        XCTAssertEqual(server.profile?.targetKcal, 2_345)
        XCTAssertEqual(server.settings?.voiceOn, settings.voiceOn)
        XCTAssertEqual(server.settings?.addons["set_on_the_website"], .bool(true))
    }

    func testAQueueFromAnOlderBuildStillSendsItsWholeRow() async throws {
        let (phone, tables, app, _) = try await phone()
        var settings = try XCTUnwrap(app.data.settings)
        settings.ticksOn = true
        let whole = try OfflineOperation.upsert(settings, table: "settings", onConflict: "user_id")
        XCTAssertFalse(String(decoding: try OfflineOperation.encoded(whole), as: UTF8.self).contains("\"changes\""), "As an older build wrote it")
        try await phone.store.enqueue(whole, for: phone.owner)
        await app.debugDrainQueue(for: phone.owner)
        XCTAssertEqual(Set(try XCTUnwrap(tables.sent("settings").last).keys), Set(try object(settings).keys))

        // The list of a new build survives a restart.
        let change = try OfflineOperation.change(settings, from: try XCTUnwrap(app.data.settings), table: "settings")
        let store = OfflineStore(rootURL: phone.root.appendingPathComponent("restart"))
        try await store.enqueue(change, for: phone.owner)
        let waiting = try await store.pendingOperations(for: phone.owner)
        XCTAssertEqual(waiting.map(\.changes), [change.changes])
        XCTAssertEqual(change.changes?.columns, ["ticks_on"])
        await app.signOut()
    }

    /// Of refused background saves only the newest is kept. It then also stands for what the older one changed.
    func testARefusedBackgroundSaveKeepsWhatTheOneBeforeItChanged() async throws {
        let store = OfflineStore(rootURL: FileManager.default.temporaryDirectory.appendingPathComponent("refused-\(UUID())"))
        let owner = UUID()
        let first = UserSettings(userID: owner, voiceOn: false, ticksOn: false, notificationsOn: false, guardianFactor: 1, addons: [:])
        var second = first, third = first
        second.addons["recovery_history"] = day("2026-12-31", ["sleep": 8])
        third.addons = second.addons
        third.ticksOn = true
        try await store.enqueue(.change(second, from: first, table: "settings", surfacePermanentFailure: false), for: owner)
        try await store.enqueue(.change(third, from: second, table: "settings", surfacePermanentFailure: false), for: owner)
        let writes = try await store.pendingOperations(for: owner)
        XCTAssertEqual(writes.count, 2)
        for order in [writes, writes.reversed()] {
            for write in order { try await store.recordFailure(write, reason: "refused", for: owner) }
            let kept = try await store.failedOperations(for: owner)
            XCTAssertEqual(kept.map(\.operation.id), [writes[1].id])
            XCTAssertEqual(kept.first?.operation.changes?.columns, ["ticks_on"])
            XCTAssertEqual(kept.first?.operation.changes?.addons, ["recovery_history/2026-12-31"])
        }
    }

    func testListsTravelEntryByEntryAndSomeThingsOnlyTogether() throws {
        func addons(_ value: [String: JSONValue]) -> RowChanges.Fields { ["addons": .object(value)] }
        func sent(_ before: [String: JSONValue], _ after: [String: JSONValue], over stored: [String: JSONValue]) -> (names: [String], row: [String: JSONValue]?) {
            let changes = RowChanges(from: addons(before), to: addons(after))
            return (changes.addons, changes.values(of: addons(after), over: stored)["addons"]?.objectValue)
        }
        func blocks(_ values: [String: String]) -> JSONValue {
            .object(["version": .number(1), "blocks": .object(values.mapValues { .string($0) })])
        }
        let meals = sent(["meal_blocks": blocks(["lunch": "12:00", "dinner": "19:00"])],
                         ["meal_blocks": blocks(["lunch": "12:00", "dinner": "20:00"])],
                         over: ["meal_blocks": blocks(["lunch": "13:00", "dinner": "19:00", "snack": "16:00"])])
        XCTAssertEqual(meals.names, ["meal_blocks/blocks/dinner"])
        XCTAssertEqual(meals.row?["meal_blocks"], blocks(["lunch": "13:00", "dinner": "20:00", "snack": "16:00"]))

        func row(_ date: String, _ steps: Double) -> JSONValue { .object(["date": .string(date), "steps": .number(steps)]) }
        let walks = sent(["watch_activity_history": .array([row("2026-12-29", 1), row("2026-12-31", 3)])],
                         ["watch_activity_history": .array([row("2026-12-31", 4)])],
                         over: ["watch_activity_history": .array([row("2026-12-29", 1), row("2026-12-30", 2), row("2026-12-31", 3)])])
        XCTAssertEqual(walks.names, ["watch_activity_history/2026-12-29", "watch_activity_history/2026-12-31"])
        XCTAssertEqual(walks.row?["watch_activity_history"], .array([row("2026-12-30", 2), row("2026-12-31", 4)]))

        // A list the server does not have, and one without names, go as a whole: one dinner alone would be no meal plan.
        XCTAssertEqual(sent(["meal_blocks": blocks(["lunch": "12:00"])], ["meal_blocks": blocks(["lunch": "13:00"])], over: [:]).row?["meal_blocks"],
                       blocks(["lunch": "13:00"]))
        XCTAssertEqual(sent([:], ["recovery_history": day("2026-12-31", ["sleep": 8])], over: [:]).row,
                       ["recovery_history": day("2026-12-31", ["sleep": 8])])
        let unnamed = sent(["joint_checkins": .array([.number(1)])], ["joint_checkins": .array([.number(2)])], over: [:])
        XCTAssertEqual(unnamed.names, ["joint_checkins"])
        XCTAssertEqual(unnamed.row, ["joint_checkins": .array([.number(2)])])

        // A plan is one thing: two halves of two plans are no plan.
        let plan = sent(["training_induction": .object(["weeks": .number(8), "goal": .string("a")])],
                        ["training_induction": .object(["weeks": .number(12), "goal": .string("a")])],
                        over: ["training_induction": .object(["weeks": .number(6), "goal": .string("b")])])
        XCTAssertEqual(plan.row?["training_induction"], .object(["weeks": .number(12), "goal": .string("a")]))

        let apart = sent([:], [WearableWorkoutLinking.separationsKey: .object(["run": .array([.string("b")])])],
                         over: [WearableWorkoutLinking.separationsKey: .object(["run": .array([.string("a")]), "swim": .array([.string("c")])])])
        XCTAssertEqual(apart.row?[WearableWorkoutLinking.separationsKey],
                       .object(["run": .array([.string("a"), .string("b")]), "swim": .array([.string("c")])]))

        let fat = RowChanges(from: ["body_fat_pct": .number(20), "body_fat_source": .string("scale"), "body_fat_measured_at": .null],
                             to: ["body_fat_pct": .number(19), "body_fat_source": .string("scale"), "body_fat_measured_at": .null])
        XCTAssertEqual(fat.columns, ["body_fat_measured_at", "body_fat_pct", "body_fat_source"])
        let emptied = RowChanges(from: ["target_kcal": .number(2_000)], to: [:])
        XCTAssertEqual(emptied.values(of: [:], over: [:]), ["target_kcal": .null])
    }
}
