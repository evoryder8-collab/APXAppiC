import XCTest
@testable import APEX

/// The first look at the own plan. It may name only what the saved plan and profile hold.
final class PlanRevealTests: XCTestCase {
    private let start = "2026-12-28"

    /// A person who has just finished the setup, with the plan those answers make.
    private func person(_ change: (inout TrainingInduction.Input) -> Void = { _ in }, skipped: Bool = false,
                        birthdate: String = "1994-03-18") -> (data: DashboardData, input: TrainingInduction.Input) {
        let owner = UUID()
        var input = TrainingInduction.Input(startDate: start)
        input.goal = "fat_loss"
        input.planWeeks = 8
        input.availableMinutes = 45
        change(&input)
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.dailyLogs = []
        data.activityLogs = []
        data.profile?.sex = "female"
        data.profile?.weightKG = 64.5
        data.profile?.heightCM = 169
        data.profile?.birthdate = birthdate
        data.profile?.avatarStartingPoints = AvatarStartingPoints.balanced
        data.settings?.addons = [:]
        data.programs = []
        data.programDays = []
        data.exercises = []
        let plan = skipped ? nil : TrainingInduction.generate(userID: owner, input: input)
        data.settings = data.settings.map {
            (skipped ? TrainingInduction.Submission.baselineOnly(input) : .answered(input)).applyingAccountMetadata(to: $0, plan: plan)
        }
        if let plan {
            data.programs = plan.programs
            data.programDays = plan.programDays
            data.exercises = plan.exercises
        }
        return (data, input)
    }

    private func reveal(_ data: DashboardData, asked: Int? = 3) throws -> PlanReveal {
        try XCTUnwrap(PlanReveal.make(from: data, today: start, water: 2_400...2_600, askedSessions: asked))
    }

    @MainActor func testAStandardPlanShowsItsOwnDaysMinutesAndEnd() throws {
        let (data, input) = person()
        let page = try reveal(data)
        XCTAssertEqual(page.kind, .plan)
        XCTAssertEqual(page.sessions, 3)
        XCTAssertEqual(page.weekdays, [1, 3, 5])
        XCTAssertEqual(page.weeks, 8)
        XCTAssertNil(page.askedSessions)
        // Eight weeks from Monday 28 December: the last day is a Sunday, and the Monday after it trains no more.
        XCTAssertEqual(page.lastDay, "2027-02-21")
        let line = try XCTUnwrap(page.lengthLine(.shared))
        XCTAssertTrue(line.contains("21") && !line.contains("20"), "The page writes the stored day in every time zone: \(line)")
        XCTAssertTrue(TrainingPlanEngine.isInsideInductionWindow(data, slug: "transition", date: "2027-02-21"))
        XCTAssertFalse(TrainingPlanEngine.isInsideInductionWindow(data, slug: "transition", date: "2027-02-22"))
        // The minutes of the saved sessions, not the answer of the setup.
        let saved = data.programDays.filter { $0.programID == data.programs.first { $0.slug == "transition" }?.id }.map(\.estimatedMinutes)
        let minutes = try XCTUnwrap(page.minutes)
        XCTAssertEqual(minutes, try XCTUnwrap(saved.min())...XCTUnwrap(saved.max()))
        XCTAssertLessThanOrEqual(minutes.upperBound, input.availableMinutes)
        let targets = try XCTUnwrap(data.nutritionTargets(on: start))
        XCTAssertEqual(page.daily, .init(calories: targets.targetCalories, proteinG: targets.proteinG, notes: []))
        XCTAssertEqual(page.water, 2_400...2_600)
        XCTAssertEqual(page.points, AvatarStartingPoints.balanced)
    }

    func testACautiousStartShowsTheSessionsItHasAndWhatWasAskedFor() throws {
        for change: (inout TrainingInduction.Input) -> Void in [
            { $0.inactivity = "over_one_year" }, { $0.chronicLowerBackPain = true }, { $0.painAreas = ["knee"] },
        ] {
            let page = try reveal(person { $0.sessionsPerWeek = 5; change(&$0) }.data, asked: 5)
            XCTAssertEqual(page.kind, .plan)
            XCTAssertEqual(page.sessions, TrainingInduction.cautiousSessionCap)
            XCTAssertEqual(page.weekdays.count, page.sessions)
            XCTAssertEqual(page.askedSessions, 5)
        }
        // Three were asked for and three are there: nothing to explain.
        XCTAssertNil(try reveal(person { $0.painAreas = ["knee"] }.data).askedSessions)
    }

    func testAPersonWhoNeedsAClinicianGetsTwoEasySessionsAndTheirOwnMinutes() throws {
        for change: (inout TrainingInduction.Input) -> Void in [{ $0.recentOperation = true }, { $0.acuteSymptoms = true }] {
            let page = try reveal(person { $0.sessionsPerWeek = 5; change(&$0) }.data, asked: 5)
            XCTAssertEqual(page.kind, .clearance)
            XCTAssertEqual(page.sessions, 2)
            XCTAssertEqual(page.weekdays, [1, 4])
            XCTAssertLessThan(try XCTUnwrap(page.minutes).upperBound, 45)
            XCTAssertNil(page.askedSessions, "The clinician decides, so no number is compared")
        }
    }

    func testASkippedQuestionnaireClaimsNoPlan() throws {
        let page = try reveal(person(skipped: true).data, asked: 0)
        XCTAssertEqual(page.kind, .targets)
        XCTAssertEqual(page.sessions, 0)
        XCTAssertTrue(page.weekdays.isEmpty)
        XCTAssertNil(page.minutes)
        XCTAssertNil(page.weeks)
        XCTAssertNil(page.lastDay)
        XCTAssertNotNil(page.daily)
        XCTAssertNotNil(page.points)
    }

    func testTargetsThatMayNotBeShownAreLeftOutWithTheirReason() throws {
        let page = try reveal(person(birthdate: "2010-01-01").data)
        XCTAssertEqual(page.kind, .plan)
        XCTAssertNil(page.daily)
        XCTAssertTrue(page.dailyBlocked.contains(.underNineteen))
    }

    func testWithoutAProfileThereIsNothingToShow() {
        var data = person().data
        data.profile = nil
        XCTAssertNil(PlanReveal.make(from: data, today: start, water: 2_400...2_600, askedSessions: 3))
    }

    /// The page named the water of the day of the setup as the daily one, and its guide an average no day asks for.
    @MainActor func testTheWaterIsWhatTheAppAsksForOnDaysWithAndWithoutTraining() throws {
        for (sex, weight, minutes) in [("female", 64.5, 30), ("female", 64.5, 60), ("male", 82, 45)] {
            var (data, input) = person { $0.startDate = Date().apexDateKey; $0.availableMinutes = minutes }
            data.profile?.sex = sex
            data.profile?.weightKG = weight
            let owner = try XCTUnwrap(data.profile?.userID)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {
                try? FileManager.default.removeItem(at: root)
                EntitlementStore.shared.resetAccount()
                PopUps.keepReveal(nil, ownerID: owner)
            }
            let session = AppSession(offlineStore: OfflineStore(rootURL: root))
            session.data = data
            session.debugConfigureSignedInOwner(owner)
            PopUps.keepReveal(3, ownerID: owner)
            let page = try XCTUnwrap(session.planReveal)
            let days = try (1...7).map { offset in
                let day = APEXDateMath.adding(days: offset, to: data.accountDay())
                return (trains: session.trains(on: day),
                        ml: session.hydrationTargetResolution(on: try XCTUnwrap(ISO8601DateFormatter.apexDateOnly.date(from: day))).targetML)
            }
            XCTAssertEqual(days.filter(\.trains).count, 3)
            XCTAssertEqual(Set(days.filter { !$0.trains }.map(\.ml)), [page.water.lowerBound])
            XCTAssertEqual(days.filter(\.trains).map(\.ml).max(), page.water.upperBound)
            XCTAssertLessThan(page.water.lowerBound, page.water.upperBound)
            let guide = TrainingInductionPanel.briefing(for: input, session: session, language: .shared)
            XCTAssertEqual(guide.hydrationTargetML, page.water.lowerBound, "The guide is one tap away")
        }
    }

    /// The deck after a rebuild said "5 sessions/week" to a person whose plan holds three.
    func testTheBriefingNamesTheSessionsThePlanHolds() {
        var input = TrainingInduction.Input(startDate: start)
        input.goal = "muscle"
        input.sessionsPerWeek = 5
        input.painAreas = ["knee"]
        let briefing = TrainingInduction.planBriefing(
            input: input, caution: "cautious", sex: "female", weightKG: 64.5,
            hydrationMode: .automatic, customHydrationTargetML: nil, displayUnit: "liters"
        )
        XCTAssertEqual(briefing.slides.first?.title, "12-week muscle-building · 3 sessions/week")
    }
}
