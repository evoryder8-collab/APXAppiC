import XCTest
@testable import APEX

final class OrbitCampaignEngineTests: XCTestCase {
    func testBeginnerReceivesFoundationInsteadOfCompressedTwelveWeekPlan() {
        var answers = completeAnswers(raceDate: "2027-06-01")
        answers["running_frequency"] = .string("one")
        answers["weekly_distance"] = .string("under_10")
        answers["longest_run"] = .string("under_5")
        answers["consistency"] = .string("under_month")

        let result = OrbitCampaignEngine.assess(answers, today: date("2026-08-16"))

        XCTAssertEqual(result.outcome, "foundation")
        XCTAssertFalse(result.credibleBase)
        XCTAssertTrue(result.reason.contains("Foundation to First Marathon"))
    }

    func testCredibleBaseCanEnterSpecificCampaign() {
        let result = OrbitCampaignEngine.assess(
            completeAnswers(raceDate: "2027-02-01"),
            today: date("2026-08-16")
        )

        XCTAssertEqual(result.outcome, "ready")
        XCTAssertTrue(result.credibleBase)
    }

    func testConcerningCurrentResponseRecommendsProfessionalReviewWithoutDiagnosis() {
        var answers = completeAnswers(raceDate: "2027-02-01")
        answers["chest_discomfort"] = .bool(true)

        let result = OrbitCampaignEngine.assess(answers, today: date("2026-08-16"))

        XCTAssertEqual(result.outcome, "professional_review")
        XCTAssertTrue(result.reason.contains("professional review"))
        XCTAssertFalse(result.reason.lowercased().contains("diagnos"))
    }

    func testRaceTooCloseIsExplainedRatherThanCompressed() {
        let result = OrbitCampaignEngine.assess(
            completeAnswers(raceDate: "2026-09-15"),
            today: date("2026-08-16")
        )

        XCTAssertEqual(result.outcome, "more_information")
        XCTAssertFalse(result.timelineWarning.isEmpty)
    }

    func testGeneratedHybridCampaignCoordinatesDemandingRunsAroundLegDays() {
        let userID = UUID()
        let induction = OrbitInduction(
            id: UUID(), userID: userID,
            answers: completeAnswers(raceDate: "2027-02-01"),
            currentStep: 24, completed: true, outcome: "ready", outcomeReason: "",
            createdAt: "2026-08-16T00:00:00Z", updatedAt: "2026-08-16T00:00:00Z"
        )
        let programID = UUID()
        let legs = [
            programDay(userID: userID, programID: programID, weekday: 1, type: "legs_a"),
            programDay(userID: userID, programID: programID, weekday: 5, type: "legs_b")
        ]

        let result = OrbitCampaignEngine.createCampaign(
            induction: induction,
            programDays: legs,
            events: [],
            today: date("2026-08-16")
        )

        XCTAssertEqual(result.campaign.family, "hybrid")
        XCTAssertFalse(result.sessions.isEmpty)
        let demandingWeekdays = result.sessions
            .filter {
                $0.adapted["demanding"]?.boolValue == true
                    && $0.adapted["mission"]?.stringValue != "performance_test"
            }
            .compactMap { ISO8601DateFormatter.apexDateOnly.date(from: $0.date) }
            .map { Calendar.current.component(.weekday, from: $0) == 1 ? 0 : Calendar.current.component(.weekday, from: $0) - 1 }
        XCTAssertFalse(demandingWeekdays.contains(1))
        XCTAssertFalse(demandingWeekdays.contains(5))
    }

    @MainActor
    func testReadinessSpeaksOfOneRunInTheSingularInEveryLanguage() throws {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        let plan = OrbitCampaignEngine.createCampaign(
            induction: induction(raceDate: "2027-02-01"), programDays: [], events: [], today: date("2026-08-16")
        )
        var done = try XCTUnwrap(plan.sessions.first)
        done.status = "completed"
        let run = OrbitRunRecord(
            id: UUID(), userID: UUID(), clientIdempotencyKey: "", localDate: Date().apexDateKey, startedAt: "", endedAt: "",
            mission: "long_run", routeID: nil, campaignSessionID: nil, shoeID: nil, samples: [], pauses: [], manualLapsM: [],
            metrics: [:], checkIn: ["perceived_effort": .number(4), "note": .string("fuel every 30 minutes")],
            nutritionAdjustmentAppliedAt: nil, status: "completed", createdAt: "", updatedAt: ""
        )
        let reasons = OrbitCampaignEngine.readiness(runs: [run], sessions: [done], campaign: plan.campaign).map(\.reason)
        XCTAssertEqual(Array(reasons.prefix(4)), [
            "1 campaign session is recorded as completed.",
            "1 recent long run is available for comparison.",
            "1 recent run was completed at controlled perceived effort.",
            "1 long-run note mentions fueling practice.",
        ])
        for language in AppLanguage.allCases where language != .english {
            state.language = language
            for reason in reasons { XCTAssertNotEqual(state.text(reason), reason, language.rawValue) }
        }
    }

    /// The week starts on Sunday in the US, on Saturday in Egypt and on Monday in Switzerland.
    func testARaceOnAnyWeekdayIsInThePlanOnceAndIsItsLastDemandingDay() throws {
        for offset in 0..<7 {
            let raceDate = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: offset, to: date("2027-02-01"))).apexDateKey
            let result = OrbitCampaignEngine.createCampaign(
                induction: induction(raceDate: raceDate), programDays: [], events: [], today: date("2026-08-16")
            )
            let races = result.sessions.filter { $0.adapted["mission"]?.stringValue == "performance_test" }
            XCTAssertEqual(races.map(\.date), [raceDate])
            XCTAssertEqual(result.sessions.filter { $0.date == raceDate }.count, 1, raceDate)
            XCTAssertEqual(result.sessions.last { $0.adapted["demanding"]?.boolValue == true }?.date, raceDate)
        }
    }

    func testANewPlanRemovesWhatWasPlannedAndKeepsWhatWasDone() throws {
        let first = OrbitCampaignEngine.createCampaign(
            induction: induction(raceDate: "2027-02-01"), programDays: [], events: [], today: date("2026-08-16")
        ).sessions
        var old = first
        old[0].status = "completed"
        old[1].status = "missed"
        let next = OrbitCampaignEngine.createCampaign(
            induction: induction(raceDate: "2027-02-07"), programDays: [], events: [], today: date("2026-08-16")
        ).sessions

        let plan = OrbitCampaignEngine.replacePlan(old, with: next)

        XCTAssertEqual(plan.history.map(\.id), [old[0].id, old[1].id])
        XCTAssertTrue(Set(plan.planned.map(\.date)).isDisjoint(with: [old[0].date, old[1].date]))
        XCTAssertEqual(plan.planned.map(\.date), next.map(\.date).filter { $0 != old[0].date && $0 != old[1].date })
        XCTAssertEqual(
            Set(plan.removed.map(\.id)),
            Set(old.dropFirst(2).map(\.id)).subtracting(plan.planned.map(\.id))
        )
        XCTAssertTrue(plan.removed.contains { $0.date == "2027-02-01" })
    }

    @MainActor
    func testChangingAnAnswerLeavesOnePlanOneRaceDayAndTheCompletedSessions() async throws {
        let session = AppSession(developerSandboxRole: .coach)
        let operation = try XCTUnwrap(session.accountOperationLease())
        session.data.orbitCampaigns = []
        session.data.orbitCampaignSessions = []
        func raceDay(_ days: Int) throws -> String {
            try XCTUnwrap(Calendar.current.date(byAdding: .day, value: days, to: .now)).apexDateKey
        }
        func answered(_ id: UUID, _ race: String) -> OrbitInduction { induction(id: id, userID: operation.ownerID, raceDate: race) }
        let firstID = UUID()
        let first = try await session.completeOrbitInduction(answered(firstID, raceDay(170)), operation: operation)
        let kept = try XCTUnwrap(session.data.orbitCampaignSessions.min { $0.date < $1.date })
        let index = try XCTUnwrap(session.data.orbitCampaignSessions.firstIndex { $0.id == kept.id })
        session.data.orbitCampaignSessions[index].status = "completed"
        let removed = try XCTUnwrap(session.data.orbitCampaignSessions.first { $0.date == (try? raceDay(170)) })

        // The same induction answered again, then a new one.
        for (id, days) in [(firstID, 176), (UUID(), 181)] {
            let campaign = try await session.completeOrbitInduction(answered(id, raceDay(days)), operation: operation)
            let sessions = session.data.orbitCampaignSessions
            XCTAssertEqual(session.data.orbitCampaigns.filter { $0.status == "active" }.map(\.id), [campaign.id])
            XCTAssertEqual(
                sessions.filter { $0.adapted["mission"]?.stringValue == "performance_test" }.map(\.date), [try raceDay(days)]
            )
            XCTAssertTrue(sessions.filter { $0.status == "planned" }.allSatisfy { $0.campaignID == campaign.id })
            XCTAssertEqual(sessions.filter { $0.status == "completed" }.map(\.id), [kept.id])
            XCTAssertEqual(Set(sessions.map(\.date)).count, sessions.count, "one session a day")
        }
        XCTAssertEqual(session.data.orbitCampaigns.first { $0.id == first.id }?.status, "completed")

        // A run started for a session that the new plan has removed is kept, without the link.
        let started = Date.now.addingTimeInterval(-900)
        let saved = try await session.saveOrbitRun(
            ownerID: operation.ownerID, mission: "easy", startedAt: started, endedAt: .now,
            samples: (0..<90).map {
                OrbitLocationSample(
                    latitude: 47 + Double($0) * 0.0003, longitude: 8, altitude: 400, horizontalAccuracy: 5,
                    timestamp: started.addingTimeInterval(Double($0) * 10)
                )
            },
            distanceM: 2_970, movingSeconds: 890, campaignSessionID: removed.id, operation: operation
        )
        XCTAssertNil(try XCTUnwrap(saved).campaignSessionID)
    }

    private func induction(id: UUID = UUID(), userID: UUID = UUID(), raceDate: String) -> OrbitInduction {
        OrbitInduction(
            id: id, userID: userID, answers: completeAnswers(raceDate: raceDate),
            currentStep: 24, completed: true, outcome: "ready", outcomeReason: "",
            createdAt: "2026-08-16T00:00:00Z", updatedAt: "2026-08-16T00:00:00Z"
        )
    }

    private func completeAnswers(raceDate: String) -> [String: JSONValue] {
        var answers = OrbitCampaignEngine.emptyAnswers
        let values = [
            "race_name": "Zurich Marathon", "race_date": raceDate, "race_goal": "finish_comfortably",
            "course_profile": "rolling", "course_surface": "road", "climate_familiar": "yes",
            "running_frequency": "four", "weekly_distance": "20_35", "longest_run": "10_15",
            "consistency": "over_six_months", "race_experience": "half", "marathon_experience": "never",
            "structured_plan": "completed_one", "running_style": "continuous", "available_days": "four",
            "long_run_day": "sunday", "previous_issue": "none", "previous_surgery": "no",
            "issue_status": "resolved", "medication": "none"
        ]
        for (key, value) in values { answers[key] = .string(value) }
        answers["strength_days_per_week"] = .number(2)
        return answers
    }

    private func programDay(userID: UUID, programID: UUID, weekday: Int, type: String) -> ProgramDay {
        ProgramDay(
            id: UUID(), userID: userID, programID: programID,
            weekday: weekday, name: type, dayType: type,
            estimatedMinutes: 45, warmupNote: "", sortOrder: weekday
        )
    }

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter.apexDateOnly.date(from: value)!
    }
}
