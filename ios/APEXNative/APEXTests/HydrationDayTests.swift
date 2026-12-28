import XCTest
@testable import APEX

/// Water and supplement writes land on the day the screen shows, driven through a local sandbox session.
@MainActor
final class HydrationDayTests: XCTestCase {
    private let emptyDay = "2021-03-04"

    private func sandbox() throws -> (AppSession, AccountOperationLease) {
        let session = AppSession(developerSandboxRole: .coach)
        let operation = try XCTUnwrap(session.accountOperationLease())
        session.data.supplements = ["Creatine", "Magnesium"].enumerated().map { index, name in
            Supplement(id: UUID(), userID: operation.ownerID, name: name, dose: "", timing: "morning", clockTime: nil,
                       offsetMinutes: nil, groupLabel: "Morning", trainingDaysOnly: false, sortOrder: index)
        }
        return (session, operation)
    }

    private func date(_ day: String, hour: Int = 12) throws -> Date {
        let start = try XCTUnwrap(ISO8601DateFormatter.apexDateOnly.date(from: day))
        return try XCTUnwrap(Calendar.current.date(byAdding: .hour, value: hour, to: start))
    }

    private func ticked(_ session: AppSession, on day: String) -> Set<UUID> {
        Set(session.data.supplementLogs.filter { $0.date == day }.map(\.supplementID))
    }

    func testWatchDaySurvivesTravelAndFallsBackForOlderWatches() async throws {
        let (session, operation) = try sandbox()
        let owner = operation.ownerID
        let item = try XCTUnwrap(session.data.supplements.first)
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-16T11:15:00Z"))
        let zone = instant.apexDateKey == "2026-12-17" ? "Europe/Zurich" : "Pacific/Kiritimati"
        session.data.settings?.addons["time_zone"] = .string(zone)
        let accountDate = session.data.accountCalendarDate(at: instant)
        XCTAssertNotEqual(accountDate.apexDateKey, instant.apexDateKey)
        session.data.dailyLogs = []
        session.data.hydrationEvents = []
        try await session.logHydration(amountML: 500, on: accountDate, operation: operation)
        try await session.toggleSupplement(item, on: accountDate, operation: operation)

        let state = try XCTUnwrap(session.watchDaySnapshot(ownerID: owner, supportsAccountDay: true, now: instant))
        let received = try HydrationCompanionSnapshot.decode(state.water.encoded())
        let clock = CompanionDayClock(zoneID: received.zoneID)
        let day = clock.day(at: instant)
        XCTAssertEqual(day, accountDate.apexDateKey)
        XCTAssertEqual(received.localDate, day)
        XCTAssertEqual(received.totalML, 500)
        var watch = WatchSupplementState()
        XCTAssertTrue(watch.accept(state.supplements, ownerID: owner))
        XCTAssertTrue(watch.isTaken(itemID: item.id, day: day))
        XCTAssertEqual(watch.setTaken(itemID: item.id, taken: false, day: day)?.day, day)
        let widget = try HydrationWidgetState.decode(HydrationWidgetState(snapshot: received).encoded())
        XCTAssertEqual(widget.zoneID, zone)
        let tomorrow = clock.day(at: instant.addingTimeInterval(86_400))
        let reset = try XCTUnwrap(HydrationComplicationDayRollover.state(widget, for: tomorrow))
        XCTAssertEqual(reset.totalML, 0)
        XCTAssertEqual(reset.zoneID, zone)

        let old = try XCTUnwrap(session.watchDaySnapshot(ownerID: owner, supportsAccountDay: false, now: instant))
        XCTAssertEqual(old.water.localDate, instant.apexDateKey)
        XCTAssertEqual(old.supplements.day, instant.apexDateKey)
        XCTAssertNil(try HydrationCompanionSnapshot.decode(old.water.encoded()).zoneID)
    }

    func testWatchMealUsesTheWearersTimeAndExternalWaterUsesTheAccountDate() throws {
        let zurich = CompanionDayClock(zoneID: "Europe/Zurich")
        let bangkok = CompanionDayClock(zoneID: "Asia/Bangkok")
        let travel = try XCTUnwrap(bangkok.time(on: "2026-12-17", hour: 7))
        let breakfast = WatchMealMutation(ownerID: UUID(), day: zurich.day(at: travel), block: "breakfast",
                                          addedAt: travel, items: [], wearerZoneID: bangkok.zoneID)
        let replay = try JSONDecoder().decode(WatchMealMutation.self, from: JSONEncoder().encode(breakfast))
        XCTAssertEqual(WatchMealCompanion.finishedAt(replay, blockTime: "07:00"), travel)
        let night = try XCTUnwrap(bangkok.time(on: "2026-12-17", hour: 2))
        let snack = WatchMealMutation(ownerID: UUID(), day: zurich.day(at: night), block: "snack",
                                      addedAt: night, items: [], wearerZoneID: bangkok.zoneID)
        XCTAssertEqual(snack.day, "2026-12-16")
        XCTAssertEqual(WatchMealCompanion.finishedAt(snack, blockTime: "02:00"), night)
        let drink = HealthHydrationSample(id: UUID(), liters: 0.4, occurredAt: night, source: .external,
                                          kind: .external, paletteToken: "external", iconToken: "heart.fill", ownerID: nil)
        XCTAssertEqual(drink.hydrationDay(fallback: bangkok.day(at: night), accountClock: zurich), "2026-12-16")
    }

    func testWatchMealConfirmedJustAfterMidnightStaysOnFilingDayAndSupportsTravel() throws {
        let owner = UUID()
        let zurich = CompanionDayClock(zoneID: "Europe/Zurich")
        let confirmed = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-16T23:00:30Z")) // 00:00:30 Zurich on Dec 17
        let mutation = WatchMealMutation(ownerID: owner, day: "2026-12-16", block: "dinner",
                                         addedAt: confirmed, items: [], wearerZoneID: "Europe/Zurich")
        let stamped = WatchMealCompanion.finishedAt(mutation, blockTime: "19:00")
        XCTAssertLessThanOrEqual(stamped, confirmed, "a Watch meal confirmed after midnight must not be stamped 18 h in the future")
        XCTAssertEqual(zurich.day(at: stamped), "2026-12-16")
        XCTAssertEqual(zurich.calendar.component(.hour, from: stamped), 19)

        let workout = WorkoutSession(
            id: UUID(), userID: owner, date: "2026-12-16", programDayID: UUID(), isLite: false, isDeload: false,
            isEventRecovery: false, completed: true, qualityScore: 1,
            startedAt: "2026-12-16T16:30:00Z", completedAt: "2026-12-16T17:15:00Z", notes: ""
        )
        let meal = LoggedMeal(
            id: UUID(), userID: owner, localDate: "2026-12-16", mealSlot: "dinner", displayName: "Dinner",
            sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: stamped.ISO8601Format(),
            clientIdempotencyKey: "k", loggedAs: "custom", totalKcal: 600, totalProteinG: 40, totalCarbsG: 60, totalFatG: 20
        )
        let post = MealTimingEngine.postWorkoutNutrition(sessions: [workout], meals: [meal], timeZone: "Europe/Zurich")
        XCTAssertEqual(post.first?.mealID, meal.id, "recovery meal must still be matched after midnight confirmation")

        // Traveller: Settings Zurich, New York wearer logs 16:00 snack at 20:00 NY (02:00 Zurich next day).
        let late = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-17T01:00:00Z"))
        let travel = WatchMealMutation(ownerID: owner, day: zurich.day(at: late), block: "snack",
                                       addedAt: late, items: [], wearerZoneID: "America/New_York")
        let travelStamped = WatchMealCompanion.finishedAt(travel, blockTime: "16:00")
        XCTAssertEqual(zurich.day(at: travelStamped), travel.day, "traveller meal time stays on its Settings filing day")
        let travelWithAccount = WatchMealCompanion.finishedAt(travel, blockTime: "16:00", accountClock: zurich)
        XCTAssertEqual(zurich.day(at: travelWithAccount), travel.day)
        let bangkok = CompanionDayClock(zoneID: "Asia/Bangkok")
        let night = try XCTUnwrap(bangkok.time(on: "2026-12-17", hour: 2))
        let bkkSnack = WatchMealMutation(ownerID: owner, day: zurich.day(at: night), block: "snack",
                                         addedAt: night, items: [], wearerZoneID: bangkok.zoneID)
        XCTAssertEqual(WatchMealCompanion.finishedAt(bkkSnack, blockTime: "02:00", accountClock: zurich), night)
        // Yesterday's breakfast logged at 08:00 today stays on yesterday when accountClock is provided.
        let todayMorning = try XCTUnwrap(zurich.time(on: "2026-12-17", hour: 8))
        let yesterdayBreakfast = WatchMealMutation(ownerID: owner, day: "2026-12-16", block: "breakfast",
                                                   addedAt: todayMorning, items: [], wearerZoneID: "Europe/Zurich")
        let yesterdayStamped = WatchMealCompanion.finishedAt(yesterdayBreakfast, blockTime: "07:00", accountClock: zurich)
        XCTAssertEqual(zurich.day(at: yesterdayStamped), "2026-12-16")
        XCTAssertEqual(zurich.calendar.component(.hour, from: yesterdayStamped), 7)
    }

    func testWatchMealStampsStayOnFilingDayAcrossDSTAndExtremeTimeZones() throws {
        let owner = UUID()
        // LA wearer, Bucharest Settings on 29 Mar 2026 (Bucharest spring-forward DST, 23-hour day):
        // 14:30 LA skips 29 Mar Bucharest entirely (28 Mar 14:30 LA = 28 Mar 23:30 RO, 29 Mar 14:30 LA = 30 Mar 00:30 RO).
        let bucharest = CompanionDayClock(zoneID: "Europe/Bucharest")
        let la = CompanionDayClock(zoneID: "America/Los_Angeles")
        let confirmedAt = try XCTUnwrap(la.time(on: "2026-03-29", hour: 13, minute: 30))
        XCTAssertEqual(bucharest.day(at: confirmedAt), "2026-03-29")
        let dstSnack = WatchMealMutation(ownerID: owner, day: "2026-03-29", block: "snack",
                                         addedAt: confirmedAt, items: [], wearerZoneID: "America/Los_Angeles")
        let dstStamp = WatchMealCompanion.finishedAt(dstSnack, blockTime: "14:30", accountClock: bucharest)
        XCTAssertEqual(bucharest.day(at: dstStamp), "2026-03-29", "DST spring-forward meal must stay on its filing day")
        XCTAssertLessThanOrEqual(dstStamp, confirmedAt, "DST spring-forward meal must not jump into the future")

        // Zones 25 hours apart (Kiritimati UTC+14 vs Pago Pago UTC-11): every block time stays on its filing day.
        let pago = CompanionDayClock(zoneID: "Pacific/Pago_Pago")
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z"))
        for step in 0..<48 {
            let added = start.addingTimeInterval(Double(step) * 1_800 + 25)
            let day = pago.day(at: added.addingTimeInterval(-300))
            let addedDay = pago.day(at: added)
            for block in ["07:00", "12:30", "19:00", "23:30"] {
                let m = WatchMealMutation(ownerID: owner, day: day, block: "b", addedAt: added, items: [], wearerZoneID: "Pacific/Kiritimati")
                let stamp = WatchMealCompanion.finishedAt(m, blockTime: block, accountClock: pago)
                XCTAssertEqual(pago.day(at: stamp), day, "Kiritimati/Pago_Pago block \(block) fell off filing day \(day)")
                if addedDay > day {
                    XCTAssertLessThanOrEqual(stamp, added, "Post-midnight confirmation must not stamp in the future")
                }
            }
        }
    }

    func testZonelessWatchDrinkInAccountWindowFilesOnAccountDay() throws {
        let zurich = CompanionDayClock(zoneID: "Europe/Zurich")
        let at = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-16T19:00:00Z")) // 02:00 Bangkok Dec 17, 20:00 Zurich Dec 16
        let sample = HealthHydrationSample(id: UUID(), liters: 0.25, occurredAt: at, source: .apexWatch,
                                           kind: .water, paletteToken: "water", iconToken: "drop.fill", ownerID: nil)
        XCTAssertEqual(sample.hydrationDay(fallback: "2026-12-17", accountClock: zurich), "2026-12-16")
    }

    func testWatchPaceSkipsAChangedAccountDayEvenWhenTheReminderWasPlannedEarlier() throws {
        let zurich = CompanionDayClock(zoneID: "Europe/Zurich")
        let local = CompanionDayClock(zoneID: "America/New_York")
        var prefs = WatchHydrationPreferences.default
        prefs.remindersEnabled = true
        prefs.reminderIntervalMinutes = 90
        prefs.targetLiters = 3
        func reminder(_ hour: Int, lastDrink: Date? = nil) throws -> Date? {
            let now = try XCTUnwrap(local.time(on: "2026-12-16", hour: hour, minute: 5))
            return WatchHydrationReminderPolicy.nextReminderDate(
                now: now, liters: 0, lastDrinkAt: lastDrink, preferences: prefs,
                calendar: local.calendar, accountZone: zurich.calendar.timeZone
            )
        }
        XCTAssertNotNil(try reminder(17))
        XCTAssertNil(try reminder(17, lastDrink: local.time(on: "2026-12-16", hour: 17)))
        XCTAssertNil(try reminder(18))
    }

    func testFoodWaterAndBreakfastUseAccountTimeAcrossMidnight() throws {
        let clock = CompanionDayClock(zoneID: "Pacific/Kiritimati")
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-16T11:15:00Z"))
        var event = HealthHydrationSample(id: UUID(), liters: 0.5, occurredAt: now, source: .apexWatch,
                                          kind: .water, paletteToken: "aqua", iconToken: "drop.fill", ownerID: UUID())
        XCTAssertEqual(event.hydrationDay(fallback: "2026-12-16"), "2026-12-16")
        event.watchZoneID = clock.zoneID
        XCTAssertEqual(event.hydrationDay(fallback: "2026-12-16"), "2026-12-17")
        XCTAssertEqual(clock.foodWaterTime(on: "2026-12-17", now: now), now)
        XCTAssertNil(clock.foodWaterTime(on: "2026-12-18", now: now))
        let yesterday = try XCTUnwrap(clock.foodWaterTime(on: "2026-12-16", now: now))
        XCTAssertEqual(clock.day(at: yesterday), "2026-12-16")
        XCTAssertEqual(clock.calendar.component(.hour, from: yesterday), 12)
        let breakfast = WatchMealCompanion.finishedAt(addedAt: now, day: "2026-12-17",
                                                       blockTime: "07:00", calendar: clock.calendar)
        XCTAssertEqual(clock.day(at: breakfast), "2026-12-17")
        XCTAssertEqual(clock.calendar.component(.hour, from: breakfast), 7)
    }

    func testAccountDayDrivesWeightStepAndDrinkTimestampAcrossTheDateLine() async throws {
        let (session, operation) = try sandbox()
        for zone in ["Pacific/Kiritimati", "Pacific/Pago_Pago"] {
            session.data.settings?.addons["time_zone"] = .string(zone)
            let today = session.data.accountDay()
            guard today != Date().apexDateKey else { continue }
            session.data.dailyLogs = []
            try await session.stepBodyweight(by: 0.5, operation: operation)
            XCTAssertEqual(session.data.dailyLogs.compactMap { $0.weightKG == nil ? nil : $0.date }, [today])
            let now = Date()
            try await session.logHydration(amountML: 250, on: session.data.accountCalendarDate(at: now), operation: operation)
            let event = try XCTUnwrap(session.data.hydrationEvents?.first { $0.localDate == today && $0.amountML == 250 })
            let stamp = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp(event.occurredAt))
            XCTAssertEqual(session.data.accountDay(at: stamp), today)
            XCTAssertLessThan(abs(stamp.timeIntervalSince(now)), 5)
            let past = try date(emptyDay)
            try await session.logHydration(amountML: 200, on: past, operation: operation)
            let historical = try XCTUnwrap(session.data.hydrationEvents?.first { $0.localDate == emptyDay && $0.amountML == 200 })
            let noon = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp(historical.occurredAt))
            XCTAssertEqual(session.data.accountDay(at: noon), emptyDay)
            return
        }
        XCTFail("At least one account must be across the date line")
    }

    func testRemovingTheDaysOnlyDrinkLeavesNoWaterBehind() async throws {
        let (session, operation) = try sandbox()
        let day = try date(emptyDay)
        try await session.logHydration(amountML: 250, on: day, operation: operation)
        XCTAssertEqual(session.hydrationResolution(on: day).drinkML, 250)

        let drink = try XCTUnwrap(session.data.hydrationEvents?.first { $0.localDate == emptyDay })
        try await session.deleteHydrationEvent(drink, on: day, operation: operation)

        XCTAssertEqual(session.hydrationResolution(on: day).drinkML, 0)
        XCTAssertEqual(session.data.dailyLogs.first { $0.date == emptyDay }?.waterL, 0)

        // The next drink stands alone: the removed one does not return as a legacy entry.
        try await session.logHydration(amountML: 330, on: day, operation: operation)
        XCTAssertEqual(session.hydrationResolution(on: day).drinkML, 330)
        XCTAssertEqual(session.data.hydrationEvents?.filter { $0.localDate == emptyDay }.map(\.amountML), [330])
    }

    func testADrinkAddedWhileARemovalIsStillSavingDoesNotBringTheRemovedDrinkBack() async throws {
        let (session, operation) = try sandbox()
        let day = try date(emptyDay)
        try await session.logHydration(amountML: 250, on: day, operation: operation)
        let drink = try XCTUnwrap(session.data.hydrationEvents?.first { $0.localDate == emptyDay })

        // The next drink is added before the server has answered the removal.
        session.sandboxDeleteInFlight = { [weak session] in
            session?.sandboxDeleteInFlight = nil
            try? await session?.logHydration(amountML: 330, on: day, operation: operation)
        }
        try await session.deleteHydrationEvent(drink, on: day, operation: operation)

        XCTAssertEqual(session.hydrationResolution(on: day).drinkML, 330)
        XCTAssertEqual(session.data.hydrationEvents?.filter { $0.localDate == emptyDay }.map(\.amountML), [330])
        XCTAssertEqual(session.data.dailyLogs.first { $0.date == emptyDay }?.waterL, 0.33)
    }

    /// Health answers late: what the person did to the drink meanwhile stays.
    func testALateHealthAnswerBringsNoRemovedOrReducedDrinkBack() async throws {
        let (session, operation) = try sandbox()
        let day = try date(emptyDay)
        func rows() -> [Int] { (session.data.hydrationEvents ?? []).filter { $0.localDate == emptyDay }.map(\.amountML) }
        try await session.logHydration(amountML: 500, on: day, operation: operation)
        let logged = try XCTUnwrap(session.data.hydrationEvents?.first { $0.localDate == emptyDay })

        var stands = try await session.noteHealthSample(UUID(), of: logged, operation: operation)
        XCTAssertTrue(stands)
        XCTAssertNotNil(session.data.hydrationEvents?.first { $0.id == logged.id }?.healthKitSampleID)

        _ = try await session.adjustWater(deltaLiters: -0.2, on: day, operation: operation)
        XCTAssertEqual(rows(), [300])
        stands = try await session.noteHealthSample(UUID(), of: logged, operation: operation)
        XCTAssertTrue(stands)
        XCTAssertEqual(rows(), [300])
        XCTAssertNil(session.data.hydrationEvents?.first { $0.id == logged.id }?.healthKitSampleID)

        try await session.deleteHydrationEvent(logged, on: day, operation: operation)
        stands = try await session.noteHealthSample(UUID(), of: logged, operation: operation)
        XCTAssertFalse(stands, "its Health entry has to go as well")
        XCTAssertEqual(rows(), [])
        XCTAssertEqual(session.hydrationResolution(on: day).drinkML, 0)
    }

    private actor SlowServer {
        private var answers = false
        private(set) var drinks: [UUID: Int] = [:]
        private(set) var total: Double?
        func answer(_ answers: Bool = true) { self.answers = answers }
        func receive(_ write: OfflineOperation) async throws {
            while !answers { try await Task.sleep(for: .milliseconds(5)) }
            if write.table == "hydration_events" {
                if let id = write.recordID { drinks[id] = nil }
                if let row = try write.payload.map({ try JSONDecoder().decode(HydrationEvent.self, from: $0) }) { drinks[row.id] = row.amountML }
            } else if write.table == "daily_logs", let payload = write.payload {
                total = try JSONDecoder().decode(DailyLogWrite.self, from: payload).waterL ?? total
            }
        }
    }

    private func signedIn(to server: SlowServer) throws -> (AppSession, AccountOperationLease, OfflineStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
        }
        let owner = UUID()
        let store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        var fixture = APEXDebugFixture.dashboard(userID: owner)
        fixture.hydrationEvents = []
        fixture.dailyLogs = []
        // Without a profile no Avatar score is sent. A save that meets a sending already under way never waits.
        // The settings stay, because an account without either row saves nothing.
        fixture.profile = nil
        session.data = fixture
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { try await server.receive($0) }
        return (session, try XCTUnwrap(session.accountOperationLease()), store)
    }

    /// The queue as soon as it holds a write of this name.
    private func queue(of store: OfflineStore, for owner: UUID, with name: String) async throws -> [OfflineOperation] {
        let deadline = Date.now.addingTimeInterval(30)
        while Date.now < deadline {
            let queued = try await store.pendingOperations(for: owner)
            if queued.contains(where: { ($0.rpcFunction ?? $0.table) == name }) { return queued }
            try await Task.sleep(for: .milliseconds(5))
        }
        return []
    }

    /// A refresh can end and the app can be closed while the server is silent. Neither may meet half a change.
    func testAMinusOrARemovalIsQueuedInOneStepWithTheDayTotal() async throws {
        let server = SlowServer(), day = try date(emptyDay)
        let (session, operation, store) = try signedIn(to: server)
        await server.answer()
        for _ in 0 ..< 2 { try await session.logHydration(amountML: 200, on: day, operation: operation) }
        await session.debugDrainQueue(for: operation.ownerID)

        func afterARefresh(during change: @escaping @MainActor () async throws -> Void) async throws -> ([OfflineOperation], DashboardData) {
            var rows = session.data
            await server.answer(false)
            let tap = Task { try await change() }
            let queued = try await queue(of: store, for: operation.ownerID, with: "hydration_events")
            rows.applyQueuedNutrition(queued, ownerID: operation.ownerID, phone: session.data)
            await server.answer()
            try await tap.value
            await session.debugDrainQueue(for: operation.ownerID)
            return (queued, rows)
        }

        // The minus takes one drink away and lowers the other.
        let (reduced, rows) = try await afterARefresh {
            _ = try await session.adjustWater(deltaLiters: -0.25, on: day, operation: operation)
        }
        XCTAssertEqual(rows.hydrationEvents?.map(\.amountML), [150])
        XCTAssertEqual(rows.dailyLogs.first { $0.date == emptyDay }?.waterL, 0.15)
        XCTAssertEqual(session.data.hydrationEvents?.map(\.amountML), [150])
        // The server forgets the Health sample of the lowered drink; it belongs to the old amount.
        let lowered = try XCTUnwrap(reduced.first { $0.table == "hydration_events" && $0.kind == .upsert }?.payload)
        let sent = try XCTUnwrap(try JSONSerialization.jsonObject(with: lowered) as? [String: Any])
        XCTAssertTrue(sent["healthkit_sample_id"] is NSNull)

        let left = try XCTUnwrap(session.data.hydrationEvents?.first)
        let (_, empty) = try await afterARefresh {
            try await session.deleteHydrationEvent(left, on: day, operation: operation)
        }
        XCTAssertEqual(empty.hydrationEvents, [])
        XCTAssertEqual(empty.dailyLogs.first { $0.date == emptyDay }?.waterL, 0)
        let stored = await server.drinks, total = await server.total
        XCTAssertTrue(stored.isEmpty)
        XCTAssertEqual(total, 0)
    }

    /// A weak signal: a new meal waits three seconds, its foods wait for nothing, and the meal opens meanwhile.
    func testAMealStillOnItsWayOpensFromThePhone() async throws {
        let server = SlowServer()
        let (session, operation, store) = try signedIn(to: server)
        session.data.profile = APEXDebugFixture.dashboard(userID: operation.ownerID).profile
        let foods = session.data.foods.filter { UUID(uuidString: $0.id) != nil }.prefix(2)
        XCTAssertEqual(foods.count, 2)
        let draft = MealComposerDraft(
            id: UUID(), localDate: emptyDay, mealSlot: "breakfast", displayName: "Breakfast", finishedAt: try date(emptyDay),
            sourcePresetID: nil, sourcePlannedMealID: nil, replaceMealID: nil, loggedAs: "custom",
            items: foods.map { MealComposerItem(food: $0, quantity: 100, unit: "g") }
        )
        let saved = expectation(description: "the composer closes")
        Task {
            try await session.saveStructuredMeal(draft, operation: operation)
            saved.fulfill()
        }
        await fulfillment(of: [saved], timeout: 30)
        let queued = try await store.pendingOperations(for: operation.ownerID)
        let names = queued.map { $0.rpcFunction ?? $0.table }.filter { ["log_structured_meal", "food_preferences"].contains($0) }
        XCTAssertEqual(names, ["log_structured_meal", "food_preferences", "food_preferences"])

        let meal = try XCTUnwrap(session.data.loggedMeals.first { $0.id == draft.id })
        let opened = try await session.mealEditSnapshot(meal, operation: operation)
        XCTAssertEqual(opened.version, meal.clientIdempotencyKey)
        XCTAssertEqual(opened.entries.map(\.id), draft.items.map(\.id))
        await server.answer()
        await session.debugDrainQueue(for: operation.ownerID)
    }

    /// A weak signal: a save is safe on the phone, so its screen comes back, and the server still gets it.
    func testASaveGivesTheScreenBackWhileTheServerIsSlow() async throws {
        let server = SlowServer(), day = try date(emptyDay)
        let (session, operation, _) = try signedIn(to: server)
        let saved = expectation(description: "the save returned")
        Task {
            try await session.logHydration(amountML: 250, on: day, operation: operation)
            saved.fulfill()
        }
        await fulfillment(of: [saved], timeout: 30)
        XCTAssertGreaterThan(session.pendingSyncCount, 0)

        await server.answer()
        await session.debugDrainQueue(for: operation.ownerID)
        let stored = await server.drinks
        XCTAssertEqual(Array(stored.values), [250])
        XCTAssertEqual(session.pendingSyncCount, 0)
    }

    /// A weak signal: every tap on plus and minus counts at once, and the server ends with the same drinks.
    func testQuickWaterTapsCountBeforeTheServerAnswers() async throws {
        let server = SlowServer(), day = try date(emptyDay)
        let (session, operation, _) = try signedIn(to: server)

        let taps = [0.25, 0.25, 0.25, -0.1, -0.1, -0.2].map { litres in
            Task { _ = try await session.adjustWater(deltaLiters: litres, on: day, operation: operation) }
        }
        let deadline = Date.now.addingTimeInterval(5)
        while session.hydrationResolution(on: day).drinkML != 350, Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(session.hydrationResolution(on: day).drinkML, 350, "no tap waits for the server")

        await server.answer()
        for tap in taps { try await tap.value }
        await session.debugDrainQueue(for: operation.ownerID)
        XCTAssertEqual(session.hydrationResolution(on: day).drinkML, 350)
        let stored = await server.drinks, total = await server.total
        XCTAssertEqual(stored, Dictionary(uniqueKeysWithValues: (session.data.hydrationEvents ?? []).map { ($0.id, $0.amountML) }))
        XCTAssertEqual(try XCTUnwrap(total), 0.35, accuracy: 0.0005)
    }

    func testAfterMidnightTheAppIsOnTheNewDayUnlessTheUserBrowsedBack() async throws {
        let (session, operation) = try sandbox()
        let evening = try date("2031-05-10", hour: 21)
        let morning = try date("2031-05-11", hour: 7)
        session.browsingDate = evening
        session.followTodayAcrossMidnight(now: evening)
        XCTAssertEqual(session.browsingDate.apexDateKey, "2031-05-10")

        session.followTodayAcrossMidnight(now: morning)
        XCTAssertEqual(session.browsingDate.apexDateKey, "2031-05-11", "left on today, so it opens on the new day")

        // A morning drink and a supplement tick are saved to the new day.
        try await session.logHydration(amountML: 250, on: session.browsingDate, operation: operation)
        XCTAssertEqual(session.hydrationResolution(on: morning).drinkML, 250)
        XCTAssertEqual(session.hydrationResolution(on: evening).drinkML, 0)
        let supplement = try XCTUnwrap(session.activeSupplements.first)
        try await session.toggleSupplement(supplement, on: session.browsingDate, operation: operation)
        XCTAssertEqual(ticked(session, on: "2031-05-11"), [supplement.id])
        XCTAssertTrue(ticked(session, on: "2031-05-10").isEmpty)

        // A day the user deliberately browsed back to stays put over the next midnight.
        session.browsingDate = evening
        session.followTodayAcrossMidnight(now: try date("2031-05-12", hour: 7))
        XCTAssertEqual(session.browsingDate.apexDateKey, "2031-05-10")
    }

    func testAWorkoutOpenAcrossMidnightKeepsItsDayUntilItCloses() throws {
        let (session, _) = try sandbox()
        let evening = try date("2031-05-10", hour: 23)
        let afterMidnight = try date("2031-05-11", hour: 0)
        session.browsingDate = evening
        session.followTodayAcrossMidnight(now: evening)

        // The workout opens at 23:00 and is still open when the day changes.
        session.holdBrowsingDate(true, now: evening)
        session.followTodayAcrossMidnight(now: afterMidnight)
        XCTAssertEqual(session.browsingDate.apexDateKey, "2031-05-10", "the open workout keeps the day it was started on")

        // Closing it catches up with the day that began meanwhile.
        session.holdBrowsingDate(false, now: afterMidnight)
        XCTAssertEqual(session.browsingDate.apexDateKey, "2031-05-11")

        // The next midnight is followed as before.
        session.followTodayAcrossMidnight(now: try date("2031-05-12", hour: 7))
        XCTAssertEqual(session.browsingDate.apexDateKey, "2031-05-12")
    }

    func testReopeningTheAppTheNextMorningMovesOffYesterday() async throws {
        let (session, _) = try sandbox()
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: Date()))
        session.browsingDate = yesterday
        session.followTodayAcrossMidnight(now: yesterday)

        await session.onAppBecameActive()

        XCTAssertEqual(session.browsingDate.apexDateKey, Date().apexDateKey)
    }

    func testAGroupIsTickedAndClearedOnTheNamedDayOnly() async throws {
        let (session, operation) = try sandbox()
        let group = Array(session.activeSupplements.prefix(2))
        XCTAssertEqual(group.count, 2)
        let ids = Set(group.map(\.id))
        let today = Date()
        let browsed = try date(emptyDay)
        for supplement in group where !ticked(session, on: today.apexDateKey).contains(supplement.id) {
            try await session.toggleSupplement(supplement, on: today, operation: operation)
        }
        let todayBefore = ticked(session, on: today.apexDateKey)
        XCTAssertTrue(todayBefore.isSuperset(of: ids))

        // Nothing ticked on the browsed day: the group is ticked there.
        let all = group.map(\.id)
        var changed = try await session.setSupplements(all, taken: true, on: emptyDay, operation: operation)
        XCTAssertEqual(changed, all)
        XCTAssertEqual(ticked(session, on: emptyDay), ids)
        XCTAssertEqual(ticked(session, on: today.apexDateKey), todayBefore, "today's ticks are untouched")

        // One still open on the browsed day: the group completes it and names only that one, for Undo.
        try await session.toggleSupplement(group[0], on: browsed, operation: operation)
        changed = try await session.setSupplements(all, taken: true, on: emptyDay, operation: operation)
        XCTAssertEqual(changed, [group[0].id])
        XCTAssertEqual(ticked(session, on: emptyDay), ids)

        // Clearing is for that day and only that day.
        try await session.setSupplements(all, taken: false, on: emptyDay, operation: operation)
        XCTAssertTrue(ticked(session, on: emptyDay).isEmpty)
        XCTAssertEqual(ticked(session, on: today.apexDateKey), todayBefore)
    }

    func testThePhoneGaugeTheWatchAndTheScoreEngineGiveOneWaterTotalForADay() async throws {
        let (session, operation) = try sandbox()
        let day = try date(emptyDay)
        func watchTotal() -> Int {
            HydrationCompanionSnapshot.make(
                ownerID: operation.ownerID, date: emptyDay, events: session.data.hydrationEvents ?? [], presets: [],
                preferences: .default,
                legacyDrinkLiters: session.data.dailyLogs.first { $0.date == emptyDay }?.waterL ?? 0,
                revision: "\(emptyDay)T12:00:00.000Z"
            ).totalML
        }
        func scoreEngineTotal() -> Int? {
            FitnessBrainService.waterTotals(session.data, ownerID: operation.ownerID)[emptyDay]
        }

        try await session.logHydration(amountML: 2_400, on: day, operation: operation)
        let foods = try await session.searchFoods(query: "Oats", operation: operation)
        try await session.logFood(try XCTUnwrap(foods.first), amount: 100, unit: "g", mealSlot: "breakfast", date: day, operation: operation)
        // Food water logged after the food event last synced: the phone and the engine both count it.
        let entry = try XCTUnwrap(session.data.loggedFoodEntries.indices.last)
        session.data.loggedFoodEntries[entry].waterML = 349.6
        XCTAssertEqual(session.hydrationIntakeML(on: day), 2_750)
        XCTAssertEqual(scoreEngineTotal(), 2_750)

        // Once the food event holds it, the Watch receives the same figure.
        session.data.hydrationEvents?.removeAll { $0.localDate == emptyDay && $0.kind == .food }
        session.data.hydrationEvents?.append(HydrationEvent(
            id: UUID(), userID: operation.ownerID, clientIdempotencyKey: "food:\(emptyDay)", localDate: emptyDay,
            occurredAt: "\(emptyDay)T12:00:00Z", amountML: 350, kind: .food, paletteToken: "food", iconToken: "fork.knife",
            source: .food, healthKitSampleID: nil, createdAt: "\(emptyDay)T12:00:00Z", updatedAt: "\(emptyDay)T12:00:00Z"
        ))
        XCTAssertEqual(session.hydrationIntakeML(on: day), 2_750)
        XCTAssertEqual(watchTotal(), 2_750)
        XCTAssertEqual(scoreEngineTotal(), 2_750)

        // A very wet day is the same number everywhere, not capped on the phone alone.
        try await session.logHydration(amountML: 4_000, on: day, operation: operation)
        XCTAssertEqual(session.hydrationIntakeML(on: day), 6_750)
        XCTAssertEqual(watchTotal(), 6_750)
        XCTAssertEqual(scoreEngineTotal(), 6_750)
    }

    func testAMealLoggedOnTheWebsiteReachesTheWatchWhenFoodWaterGoesToHealth() async throws {
        let (session, operation) = try sandbox()
        let day = try date(emptyDay)
        func watchTotal() -> Int {
            HydrationCompanionSnapshot.make(
                ownerID: operation.ownerID, date: emptyDay, events: session.data.hydrationEvents ?? [], presets: [],
                preferences: .default,
                legacyDrinkLiters: session.data.dailyLogs.first { $0.date == emptyDay }?.waterL ?? 0,
                revision: "\(emptyDay)T12:00:00.000Z"
            ).totalML
        }
        func foodEventAmounts() -> [Int] {
            (session.data.hydrationEvents ?? []).filter { $0.localDate == emptyDay && $0.kind == .food }.map(\.amountML)
        }

        try await session.logHydration(amountML: 2_000, on: day, operation: operation)
        let foods = try await session.searchFoods(query: "Oats", operation: operation)
        try await session.logFood(try XCTUnwrap(foods.first), amount: 100, unit: "g", mealSlot: "breakfast", date: day, operation: operation)
        let entry = try XCTUnwrap(session.data.loggedFoodEntries.indices.last)
        session.data.loggedFoodEntries[entry].waterML = 500.5
        // As the website leaves the day: the meal is in the food log and the day has no food event.
        session.data.hydrationEvents?.removeAll { $0.localDate == emptyDay && $0.kind == .food }
        XCTAssertEqual(session.hydrationIntakeML(on: day), 2_501)

        await session.mirrorFoodWaterToHealth(on: day, operation: operation)
        XCTAssertEqual(foodEventAmounts(), [501])
        XCTAssertEqual(watchTotal(), 2_501, "the Watch shows the food water the phone shows")

        // Mirroring again adds no second food event and counts nothing twice.
        await session.mirrorFoodWaterToHealth(on: day, operation: operation)
        XCTAssertEqual(foodEventAmounts(), [501])
        XCTAssertEqual(watchTotal(), 2_501)
        XCTAssertEqual(session.hydrationIntakeML(on: day), 2_501)
    }

    func testTheGaugeAndTheScoreEngineRoundFoodWaterToTheSameMillilitre() async throws {
        let (session, operation) = try sandbox()
        let day = try date(emptyDay)
        func scoreEngineTotal() -> Int? {
            FitnessBrainService.waterTotals(session.data, ownerID: operation.ownerID)[emptyDay]
        }
        try await session.logHydration(amountML: 2_250, on: day, operation: operation)
        let foods = try await session.searchFoods(query: "Oats", operation: operation)
        try await session.logFood(try XCTUnwrap(foods.first), amount: 400, unit: "g", mealSlot: "breakfast", date: day, operation: operation)
        let entry = try XCTUnwrap(session.data.loggedFoodEntries.indices.last)
        XCTAssertEqual(session.data.loggedFoodEntries[entry].equivalentAmount, 400)

        // Food water ending on half a millilitre: the gauge rounds it up as the engine does, so a 2,751 ml goal is met on both.
        session.data.loggedFoodEntries[entry].waterML = 500.5
        XCTAssertEqual(scoreEngineTotal(), 2_751)
        XCTAssertEqual(session.hydrationIntakeML(on: day), 2_751)

        // A portion worked out from water per 100 g is rounded the way the engine rounds it.
        session.data.loggedFoodEntries[entry].waterML = nil
        session.data.loggedFoodEntries[entry].snapshotWaterML100 = 87.374
        XCTAssertEqual(scoreEngineTotal(), 2_600)
        XCTAssertEqual(session.hydrationIntakeML(on: day), 2_600)
    }

    private actor WaterWrites {
        var rows: [DailyLogWrite] = []
        func record(_ row: DailyLogWrite) { rows.append(row) }
    }

    func testRefiledWatchDrinkClearsPreviousDayAndAcceptsNextDrink() async throws {
        try await checkRefiledWatchDrink(extra: 0)
    }

    func testRefiledWatchDrinkPreservesWebsiteWaterOnPreviousDay() async throws {
        try await checkRefiledWatchDrink(extra: 1)
    }

    private func checkRefiledWatchDrink(extra: Double) async throws {
        for (oldDay, stamp) in [("2026-12-15", "2026-12-16T02:00:00Z"), ("2026-12-17", "2026-12-16T19:00:00Z")] {
            for viaHealth in [true, false] {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: root); EntitlementStore.shared.resetAccount() }
                let owner = UUID(), id = UUID()
                let session = AppSession(offlineStore: OfflineStore(rootURL: root))
                var fixture = APEXDebugFixture.dashboard(userID: owner)
                fixture.settings?.addons["time_zone"] = .string("Europe/Zurich")
                let event = HydrationEvent(id: id, userID: owner, clientIdempotencyKey: "healthkit:\(id.uuidString.lowercased())",
                    localDate: oldDay, occurredAt: stamp, amountML: 350, kind: .water, paletteToken: "water",
                    iconToken: "drop.fill", source: .watch, healthKitSampleID: id, createdAt: stamp, updatedAt: stamp)
                fixture.hydrationEvents = [event]
                fixture.dailyLogs = [DailyLog(id: UUID(), userID: owner, date: oldDay, kcal: nil, proteinG: nil,
                    fatG: nil, carbsG: nil, waterL: extra + 0.35, estimatedTDEE: nil, computedPAL: nil, activityMode: "quick", weightKG: nil)]
                session.data = fixture
                session.debugConfigureSignedInOwner(owner, enableHealthImport: true)
                let writes = WaterWrites()
                session.debugReplayOverride = { operation in
                    guard operation.table == "daily_logs", let payload = operation.payload else { return }
                    let row = try JSONDecoder().decode(DailyLogWrite.self, from: payload)
                    guard row.waterL != nil else { return }
                    XCTAssertEqual(row.userID, owner)
                    XCTAssertFalse(operation.surfacesPermanentFailure)
                    await writes.record(row)
                }
                let operation = try XCTUnwrap(session.accountOperationLease())
                func ingest(_ sampleID: UUID, _ time: String, _ liters: Double) async throws {
                    let sample = HealthHydrationSample(id: sampleID, liters: liters,
                        occurredAt: try XCTUnwrap(ISO8601DateFormatter().date(from: time)), source: .apexWatch,
                        kind: .water, paletteToken: "water", iconToken: "drop.fill", ownerID: owner)
                    let health = HealthSnapshot(date: oldDay, weightKG: nil, vo2Max: nil, restingHeartRate: nil,
                        dietaryWaterL: liters, importableDietaryWaterL: liters, hydrationSamples: [sample],
                        deletedHydrationSampleIDs: [], hydrationDeletionAnchorData: nil, steps: nil, activeEnergyKcal: nil,
                        exerciseMinutes: nil, sleepDurationHours: nil, heartRateVariabilityMS: nil, workouts: [])
                    await session.applyHealthSnapshot(health, operation: operation)
                }
                let original = try XCTUnwrap(ISO8601DateFormatter.apexDateOnly.date(from: oldDay))
                XCTAssertEqual(session.hydrationResolution(on: original).drinkML, 350)
                for _ in 0..<2 {
                    if viaHealth { try await ingest(id, stamp, 0.35) }
                    else { await session.debugHandleWatchHydrationMutation(.upserting(event)) }
                }
                func liters(_ day: String) -> Double? { session.data.dailyLogs.first { $0.date == day }?.waterL }
                let context = "from \(oldDay), Health \(viaHealth)"
                XCTAssertEqual(liters(oldDay), extra, context)
                XCTAssertEqual(liters("2026-12-16"), 0.35, context)
                await session.debugDrainQueue(for: owner)
                let sent = await writes.rows
                XCTAssertTrue(sent.contains { $0.date == oldDay && $0.waterL == extra }, context)
                XCTAssertTrue(sent.contains { $0.date == "2026-12-16" && $0.waterL == 0.35 }, context)
                if extra > 0 { continue }
                let next = UUID()
                try await ingest(next, oldDay + "T11:00:00Z", 0.25)
                XCTAssertEqual(liters(oldDay), 0.25, context)
                XCTAssertEqual(liters("2026-12-16"), 0.35, context)
                XCTAssertEqual(Set(session.data.hydrationEvents?.compactMap(\.healthKitSampleID) ?? []), [id, next], context)
                XCTAssertEqual(session.data.hydrationEvents?.count, 2, context)
            }
        }
    }

    func testWatchConnectivityDrinkReFilesOlderWatchDeviceDateOntoAccountDay() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("APEXWatchHydration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID()
        let store = OfflineStore(rootURL: root)
        let session = AppSession(offlineStore: store)
        var fixture = APEXDebugFixture.dashboard(userID: owner)
        fixture.settings?.addons["time_zone"] = .string("Europe/Zurich")
        fixture.hydrationEvents = []
        fixture.dailyLogs = []
        session.data = fixture
        session.debugConfigureSignedInOwner(owner)
        defer { EntitlementStore.shared.resetAccount() }
        session.debugReplayOverride = { _ in }

        // 02:00 Bangkok on 2026-12-17 = 20:00 Zurich on 2026-12-16.
        // An older Watch (build 466) stamps its own device date "2026-12-17" on the connectivity mutation.
        let bangkok = CompanionDayClock(zoneID: "Asia/Bangkok")
        let occurredAt = try XCTUnwrap(bangkok.time(on: "2026-12-17", hour: 2))
        let eventID = UUID()
        let oldWatchEvent = HydrationEvent(
            id: eventID, userID: owner, clientIdempotencyKey: "watch:\(eventID.uuidString.lowercased())",
            localDate: "2026-12-17", occurredAt: occurredAt.ISO8601Format(),
            amountML: 350, kind: .water, paletteToken: "water", iconToken: "drop.fill",
            source: .watch, healthKitSampleID: nil,
            createdAt: occurredAt.ISO8601Format(), updatedAt: occurredAt.ISO8601Format()
        )
        let mutation = HydrationCompanionMutation.upserting(oldWatchEvent)
        await session.debugHandleWatchHydrationMutation(mutation)

        let stored = try XCTUnwrap(session.data.hydrationEvents?.first { $0.id == eventID })
        XCTAssertEqual(stored.localDate, "2026-12-16", "466 Watch connectivity drink must be re-filed onto the account day")
        XCTAssertEqual(session.data.dailyLogs.first { $0.date == "2026-12-16" }?.waterL, 0.35)
        XCTAssertNil(session.data.dailyLogs.first { $0.date == "2026-12-17" })
    }

    private func watchDrink(_ owner: UUID, amountML: Int, on day: String) -> HydrationEvent {
        let id = UUID()
        return HydrationEvent(
            id: id, userID: owner, clientIdempotencyKey: "healthkit:\(id.uuidString.lowercased())",
            localDate: day, occurredAt: day + "T10:00:00Z", amountML: amountML, kind: .water,
            paletteToken: "water", iconToken: "drop.fill", source: .watch, healthKitSampleID: id,
            createdAt: day + "T10:00:00Z", updatedAt: day + "T10:00:00Z"
        )
    }

    private func account(_ owner: UUID, drinks: [HydrationEvent] = []) -> DashboardData {
        var fixture = APEXDebugFixture.dashboard(userID: owner)
        fixture.settings?.addons["time_zone"] = .string("Europe/Zurich")
        fixture.hydrationEvents = drinks
        fixture.dailyLogs = []
        return fixture
    }

    func testAWatchDrinkThatArrivesBeforeAccessIsConfirmedIsKeptForItsOwnerAndAddedOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); EntitlementStore.shared.resetAccount() }
        let owner = UUID(), other = UUID(), day = "2026-12-16"
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        session.debugReplayOverride = { _ in }
        let mutation = HydrationCompanionMutation.upserting(watchDrink(owner, amountML: 350, on: day))

        session.data = account(owner)
        session.debugConfigureSignedInOwner(owner)
        EntitlementStore.shared.resetAccount()
        // The Watch sends a drink twice: at once, and through the background transfer.
        for _ in 0..<2 { await session.debugHandleWatchHydrationMutation(mutation) }
        XCTAssertEqual(session.data.hydrationEvents, [], "Nothing is written before access is confirmed.")

        session.data = account(other)
        session.debugConfigureSignedInOwner(other)
        await session.debugRetryPendingWatchHydration()
        XCTAssertEqual(session.data.hydrationEvents, [], "Another account must never receive the drink.")

        session.data = account(owner)
        session.debugConfigureSignedInOwner(owner)
        await session.debugRetryPendingWatchHydration()
        XCTAssertEqual(session.data.hydrationEvents?.map(\.amountML), [350], "The drink was dropped.")
        XCTAssertEqual(session.data.dailyLogs.first { $0.date == day }?.waterL, 0.35)

        await session.debugRetryPendingWatchHydration()
        await session.debugHandleWatchHydrationMutation(mutation)
        XCTAssertEqual(session.data.hydrationEvents?.map(\.amountML), [350], "The drink was added twice.")
        XCTAssertEqual(session.data.dailyLogs.first { $0.date == day }?.waterL, 0.35)
    }

    func testAKeptWatchDrinkWhoseFirstTryWasCutOffIsTriedAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let owner = UUID(), day = "2026-12-16"
        let key = "apex.watch.hydration.pending-retry.\(owner.uuidString.lowercased())"
        defer {
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
            UserDefaults.standard.removeObject(forKey: key)
        }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        session.debugReplayOverride = { _ in }
        // What build 475 leaves behind when the app is closed during its only try.
        let mutation = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(HydrationCompanionMutation.upserting(watchDrink(owner, amountML: 350, on: day)))
        )
        UserDefaults.standard.set(
            try JSONSerialization.data(withJSONObject: [["mutation": mutation, "attempts": 1]]), forKey: key
        )
        session.data = account(owner)
        session.debugConfigureSignedInOwner(owner)

        await session.debugRetryPendingWatchHydration()
        XCTAssertEqual(session.data.hydrationEvents?.map(\.amountML), [350])
        XCTAssertNil(UserDefaults.standard.data(forKey: key), "A drink that was added leaves the list.")
    }

    func testAWatchDrinkWaitsForTheAccountsDayInsteadOfReplacingItsTotal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); EntitlementStore.shared.resetAccount() }
        let owner = UUID(), day = "2026-12-16"
        let session = AppSession(offlineStore: OfflineStore(rootURL: root))
        let writes = WaterWrites()
        session.debugReplayOverride = { operation in
            guard operation.table == "daily_logs", let payload = operation.payload else { return }
            await writes.record(try JSONDecoder().decode(DailyLogWrite.self, from: payload))
        }
        // Access is confirmed, but the account's own data is still on its way.
        session.data = .empty
        session.debugConfigureSignedInOwner(owner)
        await session.debugHandleWatchHydrationMutation(.upserting(watchDrink(owner, amountML: 250, on: day)))

        session.data = account(owner, drinks: [watchDrink(owner, amountML: 1_000, on: day)])
        await session.debugRetryPendingWatchHydration()
        await session.debugDrainQueue(for: owner)
        XCTAssertEqual(session.data.dailyLogs.first { $0.date == day }?.waterL, 1.25)
        let sent = await writes.rows
        XCTAssertEqual(Set(sent.compactMap(\.waterL)), [1.25], "The day's total was sent without the earlier litre.")
    }
}
