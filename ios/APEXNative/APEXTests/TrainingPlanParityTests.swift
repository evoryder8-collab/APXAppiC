import XCTest
@testable import APEX

/*
 * The native planner must prescribe exactly what the web planner prescribes.
 *
 * Each fixture carries a whole seeded programme plus the shape that bends it
 * (an event window, a marked deload, a layoff), and the session the TypeScript
 * produced for that date. Regenerate with:
 *
 *   node --experimental-strip-types ios/APEXNative/Tools/generate-plan-fixtures.mts
 */
final class TrainingPlanParityTests: XCTestCase {
    private struct Fixture: Decodable {
        let user_id: UUID
        let cases: [Case]
    }

    private struct Case: Decodable {
        let name: String
        let input: Input
        let expected: Expected
    }

    private struct Input: Decodable {
        let persona: String
        let slug: String
        let date: String
        let lite: Bool
        let programs: [Program]
        let program_days: [ProgramDay]
        let exercises: [Exercise]
        let events: [EventRecord]
        let deload_marks: [DeloadMark]
        let workout_sessions: [WorkoutSession]
        let baseline_date: String
        let protocol_start: String?
    }

    private struct Expected: Decodable {
        let program_day_name: String?
        let day_type: String?
        let warmup: String
        let warmup_duration: Int
        let badges: [String]
        let is_deload: Bool
        let is_event_day: Bool
        let is_recovery_micro: Bool
        let taper_factor: Double
        let legs_blocked: Bool
        let layoff_deload: Bool
        let exercises: [Row]
    }

    private struct Row: Decodable {
        let name: String
        let planned_sets: Int
        let rep_min: Int
        let rep_max: Int
        let rep_unit: String
        let rest_sec: Int
        let optional: Bool
        let swapped: Bool
        let notes: String
    }

    private static let founders: [String: (id: String, protocolID: ProfileIntegrityPolicy.ProtocolID)] = [
        "constantine": ("9a0fffbc-bb02-40ac-834a-d4e339b32574", .constantineV85),
        "june": ("f1cc8158-0480-47c9-a2f1-bd03890182f9", .juneV84),
    ]

    private static func decodeFixture(ownedBy founder: String? = nil) -> Fixture {
        guard let url = Bundle(for: TrainingPlanParityTests.self)
            .url(forResource: "plan-parity", withExtension: "json"),
            var json = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("plan-parity.json missing from test bundle")
        }
        if let id = founder.flatMap({ founders[$0]?.id }) {
            json = json.replacingOccurrences(of: fixture.user_id.uuidString.lowercased(), with: id)
        }
        return try! JSONDecoder().decode(Fixture.self, from: Data(json.utf8))
    }

    /// As generated: every row belongs to one placeholder account, which is a standard account.
    private static let fixture = decodeFixture()

    /* A founder's rules apply only on that founder's verified account, so each scenario is
       replayed as the founder it was written for. */
    private static let founderScenarios: [(testCase: Case, owner: UUID)] = founders.keys.sorted().flatMap { persona in
        let owned = decodeFixture(ownedBy: persona)
        return owned.cases.filter { $0.input.persona == persona }.map { ($0, owned.user_id) }
    }

    private func dashboard(_ input: Input, userID: UUID) -> DashboardData {
        let founder = Self.founders[input.persona].flatMap { UUID(uuidString: $0.id) == userID ? $0 : nil }
        var data = DashboardData()
        data.profile = Profile(
            id: userID,
            userID: userID,
            persona: Persona(rawValue: input.persona) ?? .constantine,
            profileKind: founder == nil ? .standard : .bespoke,
            bespokeProtocolID: founder?.protocolID,
            displayName: input.persona,
            sex: "male",
            weightKG: 70,
            bodyFatPercent: 15,
            bodyFatSource: .dexa,
            bodyFatMeasuredAt: nil,
            customBMR: nil,
            heightCM: 175,
            birthdate: "1990-01-01",
            activityLevel: .moderate,
            goal: .recomp,
            targetKcal: nil,
            targetProteinG: nil,
            targetFatG: nil,
            targetCarbsG: nil,
            trainingTime: "18:00",
            baselineDate: input.baseline_date,
            profileNote: "",
            seedVersion: 7,
            calibrationK: 1,
            calibrationHistory: [],
            updatedAt: ""
        )
        var addons: [String: JSONValue] = [:]
        if let start = input.protocol_start {
            addons["training_protocol"] = .object(["start_date": .string(start)])
        }
        data.settings = UserSettings(
            userID: userID,
            voiceOn: false,
            ticksOn: false,
            notificationsOn: false,
            guardianFactor: 1,
            addons: addons
        )
        data.programs = input.programs
        data.programDays = input.program_days
        data.exercises = input.exercises
        data.events = input.events
        data.deloadMarks = input.deload_marks
        data.workoutSessions = input.workout_sessions
        return data
    }

    func testEveryScenarioMatchesTheWebPlanner() {
        XCTAssertFalse(Self.fixture.cases.isEmpty, "no plan scenarios were generated")
        XCTAssertEqual(Self.founderScenarios.count, Self.fixture.cases.count, "a scenario has no verified owner")

        for (testCase, owner) in Self.founderScenarios {
            let data = dashboard(testCase.input, userID: owner)
            let plan = TrainingPlanEngine.plan(
                data,
                slug: testCase.input.slug,
                date: testCase.input.date,
                lite: testCase.input.lite
            )
            let want = testCase.expected
            let name = testCase.name

            XCTAssertEqual(plan.programDay?.name, want.program_day_name, "\(name): programme day")
            XCTAssertEqual(plan.programDay?.dayType, want.day_type, "\(name): day type")
            XCTAssertEqual(plan.warmup, want.warmup, "\(name): warm-up")
            XCTAssertEqual(plan.warmupDuration, want.warmup_duration, "\(name): warm-up duration")
            XCTAssertEqual(plan.badges, want.badges, "\(name): badges")
            XCTAssertEqual(plan.isDeload, want.is_deload, "\(name): deload")
            XCTAssertEqual(plan.isEventDay, want.is_event_day, "\(name): event day")
            XCTAssertEqual(plan.isRecoveryMicro, want.is_recovery_micro, "\(name): recovery micro")
            XCTAssertEqual(plan.taperFactor, want.taper_factor, accuracy: 1e-9, "\(name): taper")
            XCTAssertEqual(plan.legsBlocked, want.legs_blocked, "\(name): legs blocked")
            XCTAssertEqual(plan.layoffDeload, want.layoff_deload, "\(name): layoff deload")

            XCTAssertEqual(
                plan.exercises.map(\.name), want.exercises.map(\.name),
                "\(name): exercise names"
            )
            guard plan.exercises.count == want.exercises.count else { continue }
            for (got, expected) in zip(plan.exercises, want.exercises) {
                let label = "\(name)/\(expected.name)"
                XCTAssertEqual(got.plannedSets, expected.planned_sets, "\(label): planned sets")
                XCTAssertEqual(got.exercise.repMin, expected.rep_min, "\(label): rep min")
                XCTAssertEqual(got.exercise.repMax, expected.rep_max, "\(label): rep max")
                XCTAssertEqual(got.exercise.repUnit, expected.rep_unit, "\(label): rep unit")
                XCTAssertEqual(got.exercise.restSeconds, expected.rest_sec, "\(label): rest")
                XCTAssertEqual(got.exercise.optional, expected.optional, "\(label): optional")
                XCTAssertEqual(got.swapped, expected.swapped, "\(label): swapped")
                XCTAssertEqual(got.exercise.notes, expected.notes, "\(label): notes")
            }
        }
    }

    func testProtocolWeekCountsFromTheStartDate() {
        XCTAssertEqual(FocusT25.protocolWeek(start: "2026-01-05", date: "2026-01-05"), 1)
        XCTAssertEqual(FocusT25.protocolWeek(start: "2026-01-05", date: "2026-01-11"), 1)
        XCTAssertEqual(FocusT25.protocolWeek(start: "2026-01-05", date: "2026-01-12"), 2)
        XCTAssertEqual(FocusT25.protocolWeek(start: "2026-01-05", date: "2026-03-30"), 13)
        /* A date before the start still reads as week one, never zero. */
        XCTAssertEqual(FocusT25.protocolWeek(start: "2026-01-05", date: "2025-12-01"), 1)
    }

    func testAStandardAccountOnTheSameProgrammeGetsNoFounderRules() throws {
        let founderOnly = ["V8", "benchmark", "Scheduled deload", "opening-week", "Partner-sync", "Speed 1.0", "Focus T25"]
        let scenarios = Self.fixture.cases.filter { $0.input.slug == "main" }
        XCTAssertFalse(scenarios.isEmpty)

        for testCase in scenarios {
            let input = testCase.input
            let data = dashboard(input, userID: Self.fixture.user_id)
            let plan = TrainingPlanEngine.plan(data, slug: "main", date: input.date, lite: input.lite)
            let day = try XCTUnwrap(plan.programDay, testCase.name)

            XCTAssertEqual(
                plan.badges.filter { badge in founderOnly.contains { badge.localizedCaseInsensitiveContains($0) } },
                [], "\(testCase.name): founder badges"
            )
            XCTAssertFalse(
                TrainingPlanEngine.isScheduledDeload(data, programID: day.programID, date: input.date),
                "\(testCase.name): a founder's deload calendar"
            )
            // With nothing of the account's own bending the day, the plan is the stored rows.
            guard !input.lite, input.events.isEmpty, input.deload_marks.isEmpty, input.workout_sessions.isEmpty
            else { continue }
            let stored = input.exercises
                .filter { $0.programDayID == day.id && !$0.isLite }
                .sorted { $0.sortOrder < $1.sortOrder }
            XCTAssertEqual(plan.exercises.map(\.name), stored.map(\.name), "\(testCase.name): exercises")
            XCTAssertEqual(plan.exercises.map(\.plannedSets), stored.map(\.sets), "\(testCase.name): sets")
        }
    }

    func testBespokePlanBadgeReflectsAccountProtocolVersion() throws {
        let (testCase, owner) = try XCTUnwrap(Self.founderScenarios.first {
            $0.testCase.input.persona == "constantine" && $0.testCase.input.slug == "main"
        })

        func badges(version: Double) throws -> [String] {
            var data = dashboard(testCase.input, userID: owner)
            var settings = try XCTUnwrap(data.settings)
            settings.addons["training_protocol"] = .object([
                "start_date": .string("2026-07-27"),
                "version": .number(version),
            ])
            data.settings = settings
            return TrainingPlanEngine.plan(
                data,
                slug: testCase.input.slug,
                date: "2026-08-04",
                lite: false
            ).badges
        }

        XCTAssertTrue(try badges(version: 83).contains("V8.3 · week 2"))
        XCTAssertTrue(try badges(version: 80).contains("V8 · week 2"))
    }

    func testFridayFocusGuidanceWorksForFullV83Prescription() throws {
        let prescription = try XCTUnwrap(FocusT25.resolve(persona: "constantine", weekday: 5, week: 2))
        XCTAssertFalse(prescription.note.localizedCaseInsensitiveContains("light option only"))
        XCTAssertTrue(prescription.note.localizedCaseInsensitiveContains("strength first"))
    }

    func testBenchmarkIsPeriodicRatherThanWeekly() {
        for week in 1...16 {
            XCTAssertEqual(
                FocusT25.isPushupTestWeek(week),
                [1, 5, 9, 13].contains(week),
                "week \(week)"
            )
        }
    }

    func testTaperTightensAsTheEventApproaches() {
        XCTAssertEqual(TrainingPlanEngine.taperFactor(daysUntilStart: 6), 1)
        XCTAssertEqual(TrainingPlanEngine.taperFactor(daysUntilStart: 5), 1)
        XCTAssertEqual(TrainingPlanEngine.taperFactor(daysUntilStart: 4), 0.75)
        XCTAssertEqual(TrainingPlanEngine.taperFactor(daysUntilStart: 3), 0.75)
        XCTAssertEqual(TrainingPlanEngine.taperFactor(daysUntilStart: 2), 0.5)
        XCTAssertEqual(TrainingPlanEngine.taperFactor(daysUntilStart: 1), 0.5)
        XCTAssertEqual(TrainingPlanEngine.taperFactor(daysUntilStart: 0), 1)
    }

    func testWeekdaysUseMondayAsOne() {
        XCTAssertEqual(APEXDateMath.isoWeekday("2026-01-05"), 1)
        XCTAssertEqual(APEXDateMath.isoWeekday("2026-01-11"), 7)
        XCTAssertEqual(APEXDateMath.calendarDaysBetween(from: "2026-01-05", to: "2026-01-12"), 7)
        XCTAssertEqual(APEXDateMath.adding(days: 30, to: "2026-01-05"), "2026-02-04")
    }

    func testEmptyInductionDayIDsDoNotEraseGeneratedCalendar() throws {
        let fixture = Self.fixture
        var data = dashboard(fixture.cases[0].input, userID: fixture.user_id)
        var settings = try XCTUnwrap(data.settings)
        settings.addons["training_induction"] = .object([
            "main_day_ids": .array([])
        ])
        data.settings = settings

        XCTAssertNil(TrainingPlanEngine.activeInductionDayIDs(data, slug: "main"))
    }

    func testPopulatedInductionDayIDsRemainScoped() throws {
        let fixture = Self.fixture
        var data = dashboard(fixture.cases[0].input, userID: fixture.user_id)
        var settings = try XCTUnwrap(data.settings)
        settings.addons["training_induction"] = .object([
            "main_day_ids": .array([.string("day-a"), .string("day-b")])
        ])
        data.settings = settings

        XCTAssertEqual(
            TrainingPlanEngine.activeInductionDayIDs(data, slug: "main"),
            Set(["day-a", "day-b"])
        )
    }

    @MainActor
    func testLayoffDeloadIsNotForecastOntoFutureDates() {
        let user = UUID()
        let today = Date().apexDateKey
        func data(lastSession: String) -> DashboardData {
            var data = DashboardData.empty
            data.workoutSessions = [WorkoutSession(
                id: UUID(), userID: user, date: lastSession, programDayID: UUID(), isLite: false,
                isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
                startedAt: nil, completedAt: nil, notes: ""
            )]
            return data
        }
        let trainedThisWeek = data(lastSession: APEXDateMath.adding(days: -3, to: today))
        let backAfterAMonth = data(lastSession: APEXDateMath.adding(days: -30, to: today))

        XCTAssertFalse(
            TrainingPlanEngine.layoffActive(trainedThisWeek, date: APEXDateMath.adding(days: 24, to: today)),
            "a date three weeks ahead is not a layoff while training continues"
        )
        XCTAssertTrue(TrainingPlanEngine.layoffActive(backAfterAMonth, date: today), "today after a real gap")
        XCTAssertFalse(
            TrainingPlanEngine.layoffActive(backAfterAMonth, date: APEXDateMath.adding(days: 1, to: today)),
            "tomorrow is decided by whether today is trained"
        )
    }

    func testRestDayHasNoHighlightedMuscles() {
        let groups = MuscleMapView.groups(for: "rest")

        XCTAssertTrue(groups.primary.isEmpty)
        XCTAssertTrue(groups.secondary.isEmpty)
    }

    func testRestDayBriefingDescribesRecoveryInsteadOfTraining() {
        let briefing = SessionBriefing.briefing(dayType: "rest")

        XCTAssertEqual(briefing.title, "Rest day")
        XCTAssertEqual(briefing.intent, .restoration)
        XCTAssertTrue(briefing.primary.isEmpty)
        XCTAssertTrue(briefing.secondary.isEmpty)
    }
}
