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
        let message = HydrationCompanionMutation.updating(changed, startedFrom: start, ownerID: phone.owner)
        await app.debugHandleWatchHydrationMutation(message)
        await app.debugDrainQueue(for: phone.owner)
        // The Watch waits for an answer of this time. The page itself is not the one it sent.
        XCTAssertTrue(HydrationPendingPreferencePolicy.phoneChangedLater(
            pendingRevision: message.createdAt, phoneRevision: app.data.hydrationPreferences?.updatedAt
        ))

        XCTAssertEqual(app.data.hydrationPreferences?.confirmationHaptics, changed.confirmationHaptics)
        XCTAssertEqual(app.data.hydrationPreferences?.showsPresetNames, known.showsPresetNames)
        let server: HydrationAccountPreferences = try held(tables, "hydration_preferences")
        XCTAssertEqual(server.confirmationHaptics, changed.confirmationHaptics)
        XCTAssertTrue(server.remindersEnabled)
        XCTAssertEqual(server.targetML, 3_100)

        // A Watch app of build 485 does not say what it started from, so its page counts as a whole.
        let older = try JSONEncoder().encode(HydrationCompanionMutation.updating(start, ownerID: phone.owner))
        XCTAssertFalse(String(decoding: older, as: UTF8.self).contains("startedFrom"))
        // The times count in whole seconds, and its page has to be the later one.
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

    /// The first read can lack the water settings that another device saved a moment ago.
    func testMadeUpWaterSettingsNeverReplaceStoredOnes() throws {
        let owner = UUID()
        let phone = APEXDebugFixture.dashboard(userID: owner)
        var server = phone
        server.hydrationPreferences = WatchHydrationPreferences.default.accountRow(ownerID: owner, existing: nil, now: "2027-01-01T10:00:00Z")
        let stored = server.hydrationPreferences
        var made = try XCTUnwrap(stored)
        made.targetML += 500
        var write = try OfflineOperation.upsert(made, table: "hydration_preferences", onConflict: "user_id")
        write.insertOnly = true
        server.applyQueuedNutrition([write], ownerID: owner, phone: phone)
        XCTAssertEqual(server.hydrationPreferences, stored)
        server.hydrationPreferences = nil
        server.applyQueuedNutrition([write], ownerID: owner, phone: phone)
        XCTAssertEqual(server.hydrationPreferences, made)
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

    /// Two changes on the Watch can arrive in the wrong order, and after a later change on another device.
    func testALateChangeFromTheWatchStillCounts() async throws {
        let (phone, tables, app, _) = try await phone()
        let page = WatchHydrationPreferences.default
        var first = page
        first.confirmationHaptics.toggle()
        var second = first
        second.remindersEnabled.toggle()
        func sent(_ page: WatchHydrationPreferences, from start: WatchHydrationPreferences, at time: String) throws -> HydrationCompanionMutation {
            var fields = try object(HydrationCompanionMutation.updating(page, startedFrom: start, ownerID: phone.owner))
            fields["createdAt"] = time
            return try JSONDecoder().decode(HydrationCompanionMutation.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        await app.debugHandleWatchHydrationMutation(try sent(second, from: first, at: "2027-01-01T10:05:00Z"))
        await app.debugHandleWatchHydrationMutation(try sent(first, from: page, at: "2027-01-01T10:00:00Z"))
        await app.debugDrainQueue(for: phone.owner)
        let server: HydrationAccountPreferences = try held(tables, "hydration_preferences")
        for row in [server, try XCTUnwrap(app.data.hydrationPreferences)] {
            XCTAssertEqual(row.confirmationHaptics, second.confirmationHaptics)
            XCTAssertEqual(row.remindersEnabled, second.remindersEnabled)
            XCTAssertEqual(row.updatedAt, "2027-01-01T10:05:00Z")
        }
        // Where both changed the same setting, the later one stays.
        app.data.hydrationPreferences?.reminderIntervalMinutes = 60
        var late = second
        late.reminderIntervalMinutes = 120
        await app.debugHandleWatchHydrationMutation(try sent(late, from: second, at: "2027-01-01T09:00:00Z"))
        XCTAssertEqual(app.data.hydrationPreferences?.reminderIntervalMinutes, 60)
        XCTAssertEqual(app.data.hydrationPreferences?.updatedAt, "2027-01-01T10:05:00Z")
        await app.signOut()
    }

    /// Of refused background saves only the newest is kept. It then also stands for what the older one changed.
    func testARefusedBackgroundSaveKeepsWhatTheOneBeforeItChanged() async throws {
        let store = OfflineStore(rootURL: FileManager.default.temporaryDirectory.appendingPathComponent("refused-\(UUID())"))
        let owner = UUID()
        let first = UserSettings(userID: owner, voiceOn: false, ticksOn: false, notificationsOn: false, guardianFactor: 1, addons: [:])
        var second = first, third = first
        second.addons["recovery_history"] = day("2026-12-31", ["sleep": 8])
        // The app was opened again in between and read the row of the server, without what was refused.
        third.ticksOn = true
        try await store.enqueue(.change(second, from: first, table: "settings", surfacePermanentFailure: false), for: owner)
        try await store.enqueue(.change(third, from: first, table: "settings", surfacePermanentFailure: false), for: owner)
        let writes = try await store.pendingOperations(for: owner)
        XCTAssertEqual(writes.count, 2)
        for order in [writes, writes.reversed()] {
            for write in order { try await store.recordFailure(write, reason: "refused", for: owner) }
            let kept = try await store.failedOperations(for: owner)
            XCTAssertEqual(kept.map(\.operation.id), [writes[1].id])
            XCTAssertEqual(kept.first?.operation.changes?.columns, ["ticks_on"])
            XCTAssertEqual(kept.first?.operation.changes?.addons, ["recovery_history/2026-12-31"])
            let row = try XCTUnwrap(kept.first).operation.row(over: nil as UserSettings?)
            XCTAssertEqual(row.addons["recovery_history"], second.addons["recovery_history"])
        }
    }

    /// tests/fixtures/row-changes.json holds the iPhone and the website (tests/sync.test.ts) to the same answers.
    func testTheIPhoneSendsWhatTheSharedCasesSay() throws {
        struct Case: Decodable {
            let why: String, before, after, server, saved: RowChanges.Fields, columns, addons: [String]
        }
        struct Fixture: Decodable { let cases: [Case] }
        let file = repository.appending(path: "tests/fixtures/row-changes.json")
        for one in try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: file)).cases {
            let changes = RowChanges(from: one.before, to: one.after)
            XCTAssertEqual([changes.columns, changes.addons], [one.columns, one.addons], one.why)
            let values = changes.values(of: one.after, over: one.server["addons"]?.objectValue ?? [:])
            XCTAssertEqual(one.server.merging(values) { $1 }, one.saved, one.why)
        }
    }

    /// A profile of the phone has no field for what is empty.
    func testWhatTheProfileLeavesOutWasEmptied() {
        let first = RowChanges(from: [:], to: ["body_fat_pct": .number(20), "body_fat_source": .string("self_estimate")])
        XCTAssertEqual(first.values(of: ["body_fat_pct": .number(20), "body_fat_source": .string("self_estimate")], over: [:]),
                       ["body_fat_pct": .number(20), "body_fat_source": .string("self_estimate"), "body_fat_measured_at": .null])
        let emptied = RowChanges(from: ["target_kcal": .number(2_000)], to: [:])
        XCTAssertEqual(emptied.values(of: [:], over: [:]), ["target_kcal": .null])
    }

    private let repository = (0 ..< 4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }

    /// A whole row would bring this phone's older values back over those of another device.
    func testEverySaveOfASharedRowSaysWhatItChanged() throws {
        let app = repository.appending(path: "ios/APEXNative/APEX")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        var saves = 0, whole: [String] = []
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for table in ["profile", "settings", "hydration_preferences"] {
                let parts = source.components(separatedBy: "table: \"\(table)\"")
                for (before, after) in zip(parts, parts.dropFirst()) {
                    saves += 1
                    // The app's own first water settings have nothing before them and never replace a stored row.
                    if before.components(separatedBy: "psert(").last?.contains("from: ") == true
                        || after.prefix(300).contains("insertOnly: true") { continue }
                    whole.append("\(file.lastPathComponent) \(table)")
                }
                let direct = "\\.from\\(\"\(table)\"\\)\\s*\\.upsert\\("
                if source.range(of: direct, options: .regularExpression) != nil { whole.append("\(file.lastPathComponent) \(table)") }
            }
        }
        XCTAssertGreaterThan(saves, 20)
        XCTAssertEqual(whole, [])
    }
}
