import ImageIO
import PDFKit
import XCTest
@testable import APEX

/*
 * The export is what an assessment reads, so it has to say what happened
 * accurately: which sessions, in the order they were performed, with the flags
 * that explain why a day looked the way it did.
 */
final class ExportReportTests: XCTestCase {
    private let user = UUID()
    private let programID = UUID()
    private let dayID = UUID()
    private let sessionID = UUID()

    /// The report is checked in English, whatever language the app last kept on this simulator.
    @MainActor override func setUp() async throws {
        try await super.setUp()
        let language = LanguageState.shared
        let previous = language.language
        language.language = .english
        addTeardownBlock { @MainActor in language.language = previous }
    }

    func testTrainingExportDistinguishesAssumedZeroFromTypedZero() {
        var set = log("Goblet Squat", set: 1, weight: 20, reps: 10, at: "2026-01-05T10:00:00Z")
        set.rir = 0
        for assumed in [true, false] {
            set.rirDefaulted = assumed
            let report = ExportReport.build(data(logs: [set]), slug: "main", from: "2026-01-01", to: "2026-01-31")
            XCTAssertTrue(report.contains("10 reps, RIR 0"))
            XCTAssertEqual(report.contains("RIR 0 (assumed)"), assumed)
        }
    }

    func testLocalizedMassUnitsAndIncompleteVolume() {
        let english = Locale(identifier: "en_GB")
        XCTAssertEqual(LiftedMassComparison.formattedMass(1000, locale: english), "1 ton")
        XCTAssertEqual(LiftedMassComparison.formattedMass(1167.89, locale: english, partial: true), "at least 1.1678 tons")
        XCTAssertEqual(LiftedMassComparison.formattedMass(2e33, locale: english), "2 quettatons")
        XCTAssertEqual(LiftedMassComparison.formattedMass(2000, locale: Locale(identifier: "ja_JP"), partial: true), "2トン以上")
        XCTAssertEqual(LiftedMassComparison.formattedMass(20000, locale: Locale(identifier: "ro_RO")), "20 de tone")
    }

    private func data(
        completed: Bool = true,
        deload: Bool = false,
        events: [EventRecord] = [],
        logs: [WorkoutLog] = []
    ) -> DashboardData {
        var data = DashboardData()
        data.programs = [
            Program(id: programID, userID: user, slug: "main", name: "Main Phase", description: "")
        ]
        data.programDays = [
            ProgramDay(
                id: dayID, userID: user, programID: programID, weekday: 1, name: "Legs A",
                dayType: "legs_a", estimatedMinutes: 50, warmupNote: "", sortOrder: 0
            )
        ]
        data.workoutSessions = [
            WorkoutSession(
                id: sessionID, userID: user, date: "2026-01-05", programDayID: dayID,
                isLite: false, isDeload: deload, isEventRecovery: false, completed: completed,
                qualityScore: 0.92, startedAt: nil, completedAt: nil, notes: "Felt strong"
            )
        ]
        data.workoutLogs = logs
        data.events = events
        data.dailyLogs = [
            DailyLog(
                id: UUID(), userID: user, date: "2026-01-05", kcal: 2400, proteinG: 180,
                fatG: 70, carbsG: 250, waterL: 3.0, estimatedTDEE: nil, computedPAL: nil,
                activityMode: "quick", weightKG: nil
            )
        ]
        return data
    }

    private func log(_ name: String, set: Int, weight: Double?, reps: Int?, at: String) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), userID: user, sessionID: sessionID, exerciseID: nil, exerciseName: name,
            setNumber: set, weightKG: weight, reps: reps, rir: 2, skipped: false,
            overrideFlag: false, createdAt: at
        )
    }

    func testTheReportNamesItsRangeAndProgramme() {
        let report = ExportReport.build(data(), slug: "main", from: "2026-01-01", to: "2026-01-31")
        XCTAssertTrue(report.hasPrefix("# APEX training report: Main Phase"))
        XCTAssertTrue(report.contains("Range: 2026-01-01 to 2026-01-31"))
    }

    func testACompletedSessionCarriesItsQuality() {
        let report = ExportReport.build(data(), slug: "main", from: "2026-01-01", to: "2026-01-31")
        XCTAssertTrue(report.contains("- 2026-01-05: Legs A (Full, completed, quality 92%)"))
        XCTAssertTrue(report.contains("Notes: Felt strong"))
    }

    func testAPlannedSessionIsNotReportedAsDone() {
        let report = ExportReport.build(
            data(completed: false), slug: "main", from: "2026-01-01", to: "2026-01-31"
        )
        XCTAssertTrue(report.contains("planned only"))
        XCTAssertFalse(report.contains("quality"))
    }

    func testDeloadAndEventWindowsAreFlagged() {
        let event = EventRecord(
            id: UUID(), userID: user, name: "Shoot", type: "filming",
            startDate: "2026-01-08", endDate: "2026-01-09", notes: ""
        )
        let report = ExportReport.build(
            data(deload: true, events: [event]), slug: "main", from: "2026-01-01", to: "2026-01-31"
        )
        XCTAssertTrue(report.contains("DELOAD"))
        XCTAssertTrue(report.contains("event window"))
        XCTAssertTrue(report.contains("- Shoot (filming), 2026-01-08 to 2026-01-09"))
    }

    func testSetsAppearInTheOrderTheyWerePerformed() {
        let logs = [
            log("Squat", set: 1, weight: 100, reps: 5, at: "2026-01-05T10:10:00Z"),
            log("Warm-up Bike", set: 1, weight: nil, reps: 1, at: "2026-01-05T10:00:00Z"),
            log("Squat", set: 2, weight: 100, reps: 5, at: "2026-01-05T10:15:00Z"),
        ]
        let report = ExportReport.build(
            data(logs: logs), slug: "main", from: "2026-01-01", to: "2026-01-31"
        )
        guard let bike = report.range(of: "**Warm-up Bike**"),
              let squat = report.range(of: "**Squat**") else {
            return XCTFail("both movements should be listed")
        }
        /* The bike came first on the clock, so it comes first in the receipt. */
        XCTAssertTrue(bike.lowerBound < squat.lowerBound)
        XCTAssertTrue(report.contains("  - Set 1: 100 kg, 5 reps, RIR 2"))
        // The bike is no bodyweight movement, so its blank load is left unsaid.
        XCTAssertTrue(report.contains("  - Set 1: 1 reps, RIR 2"))
        XCTAssertFalse(report.contains("bodyweight"))
    }

    func testDailyNutritionIsIncluded() {
        let report = ExportReport.build(data(), slug: "main", from: "2026-01-01", to: "2026-01-31")
        XCTAssertTrue(report.contains("- 2026-01-05: 2400 kcal, P 180 g, F 70 g, C 250 g, water 3 L"))
    }

    func testDatesOutsideTheRangeStayOut() {
        let report = ExportReport.build(data(), slug: "main", from: "2026-02-01", to: "2026-02-28")
        XCTAssertFalse(report.contains("2026-01-05"))
        XCTAssertTrue(report.contains("No closed-day meal verdicts were available in this range."))
    }

    @MainActor
    func testCoverPlacesLiftedVolumeAboveItsIllustrationAndSetsBelow() throws {
        let fixture = data(logs: (1...37).map { log("Squat", set: $0, weight: 100, reps: 10, at: "") })
        let pdf = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .allTime,
                                     dates: "2026-01-05"..."2026-01-05", today: "2026-01-05").pdfData()
        let doc = try XCTUnwrap(PDFDocument(data: pdf))
        let page = try XCTUnwrap(doc.page(at: 0))
        let language = LanguageState.shared
        func bounds(_ text: String) throws -> CGRect {
            try XCTUnwrap(doc.findString(text, withOptions: []).first { $0.pages.first == page }).bounds(for: page)
        }
        let mass = try XCTUnwrap(LiftedMassComparison.caption(kilograms: 37000))
        let art = try XCTUnwrap(page.annotations.first {
            ($0.action as? PDFActionURL)?.url == mass.source && $0.bounds.height > 50 && $0.bounds.minX < 100
        }).bounds
        let value = try bounds(LiftedMassComparison.formattedMass(37000, locale: language.language.locale))
        XCTAssertGreaterThan(try bounds(language.text("Lifted volume")).minY, value.maxY - 2)
        XCTAssertGreaterThan(value.minY, art.maxY)
        XCTAssertLessThan(abs(value.minX - art.minX), 16)
        XCTAssertGreaterThan(art.minY, try bounds(language.text("Performed sets")).maxY)
        let attachment = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "Lifted volume cover.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testAvatarPDFPaginatesRankingsAndShowsRecordedLoadInTheChosenUnit() throws {
        let secondID = UUID()
        let second = WorkoutSession(
            id: secondID, userID: user, date: "2026-03-05", programDayID: dayID,
            isLite: false, isDeload: false, isEventRecovery: false, completed: true,
            qualityScore: 1, startedAt: nil, completedAt: nil, notes: ""
        )
        let repeated = WorkoutLog(
            id: UUID(), userID: user, sessionID: secondID, exerciseID: nil, exerciseName: "Bench Press",
            setNumber: 1, weightKG: 30, reps: 6, rir: nil, skipped: false, overrideFlag: false, createdAt: ""
        )
        let longName = String(repeating: "Custom training variation ", count: 8) + "last word"
        let once = (1...24).map { log("Accessory \($0)", set: 1, weight: nil, reps: 8, at: "") }
            + [log(longName, set: 1, weight: nil, reps: 8, at: "")]
        let recorded = [log("Bench Press", set: 1, weight: 20, reps: 5, at: ""),
                        log("Squat", set: 1, weight: 40, reps: 4, at: ""), repeated]
        let otherOwner = RPGSnapshot(id: UUID(), userID: UUID(), date: "2020-01-01", overall: 99,
                                     health: 99, joint: 99, flexibility: 99, endurance: 99,
                                     strength: 99, strengthUpper: 99, strengthLower: 99)
        let scores = [("2026-01-05", 45.0), ("2026-02-05", 60.0), ("2026-03-05", 63.0)].map { day, value in
            RPGSnapshot(id: UUID(), userID: user, date: day, overall: value, health: value, joint: value,
                        flexibility: value, endurance: value, strength: value, strengthUpper: value, strengthLower: value)
        }
        let pdf = AvatarReport(ownerID: user, displayName: "Sample", snapshots: scores + [otherOwner], partialScores: [:],
                               sessions: data().workoutSessions + [second], logs: once + recorded, unit: .pounds).pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
        let scorePage = try XCTUnwrap(pages.first { $0.contains(LanguageState.shared.text("Avatar scores")) })
        XCTAssertTrue(scorePage.contains("63 / 100"))
        XCTAssertTrue(scorePage.contains(LanguageState.shared.dateKey("2026-01-05")))
        let extracted = try XCTUnwrap(document.string)
        XCTAssertFalse(extracted.contains("99 / 100"))
        XCTAssertTrue(extracted.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").contains("last word"))
        let charts = try XCTUnwrap(pages.first { $0.contains(LanguageState.shared.text("Strength progress")) })
        XCTAssertGreaterThan(pages.filter { $0.contains(LanguageState.shared.text("Most trained exercises")) }.count, 1)
        // 30 kg is 66.1 lb; the page prints whole pounds, as the screen does.
        XCTAssertTrue(charts.contains(WeightUnit.pounds.format(kilograms: 30)))
        XCTAssertFalse(charts.contains(66.1.formatted(.number.locale(LanguageState.shared.language.locale))))
        XCTAssertTrue(charts.contains("+22 lb"))
        let axis = try XCTUnwrap(WorkoutChartCalendar(from: "2026-01-05", to: "2026-03-05"))
        XCTAssertEqual(axis.ticks.count, 5)
        let early = try XCTUnwrap(APEXDateMath.date(from: "2026-01-06"))
        XCTAssertLessThan(axis.position(early), 0.02)
        let middleDate = axis.label(axis.ticks[2], locale: LanguageState.shared.language.locale)
        XCTAssertTrue(charts.contains(middleDate), "The PDF must label dates between the first and latest set")
        XCTAssertTrue(charts.contains("6 " + LanguageState.shared.text("reps")))
        XCTAssertFalse(charts.contains("Accessory"))
        XCTAssertFalse(charts.contains(LanguageState.shared.text("Squat")))
        XCTAssertFalse(extracted.contains(LanguageState.shared.text("One recorded session")))
        let attachment = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "Avatar report.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testAvatarPDFRanksFamilyOnceWithItsDistinctSessionCountAndVariantBreakdown() throws {
        let sameDay = WorkoutSession(
            id: UUID(), userID: user, date: "2026-01-05", programDayID: dayID,
            isLite: false, isDeload: false, isEventRecovery: false, completed: true,
            qualityScore: 1, startedAt: nil, completedAt: nil, notes: ""
        )
        let rows = [
            log("Barbell Hip Thrust", set: 1, weight: 50, reps: 6, at: ""),
            log("Machine Hip Thrust", set: 1, weight: 90, reps: 8, at: ""),
            WorkoutLog(id: UUID(), userID: user, sessionID: sameDay.id, exerciseID: nil,
                       exerciseName: "Machine Hip Thrust", setNumber: 1, weightKG: 95, reps: 8, rir: nil,
                       movementID: "machine_hip_thrust", skipped: false, overrideFlag: false, createdAt: ""),
        ]
        let pdf = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:],
                               sessions: data().workoutSessions + [sameDay], logs: rows, unit: .kilograms).pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let page = try XCTUnwrap((0..<document.pageCount).compactMap { document.page(at: $0) }.first {
            $0.string?.contains(LanguageState.shared.text("Most trained exercises")) == true
        })
        let text = try XCTUnwrap(page.string)
        let language = LanguageState.shared
        // Families are listed under their body-region division instead of carrying the region on every row.
        XCTAssertTrue(text.contains(language.text("Lower body")) && text.contains(language.text("Hip Thrust")))
        XCTAssertTrue(text.contains(language.text("Barbell Hip Thrust")))
        XCTAssertTrue(text.contains(language.text("Machine Hip Thrust")))
        XCTAssertTrue(text.contains("1.78 tons"))
        XCTAssertTrue(text.contains("1.48 tons"))
        XCTAssertTrue(text.contains("300 kg"))
        XCTAssertTrue(text.contains("80.9 kg"))
        let expectedRows = [
            (language.text("Hip Thrust"), 2, 22),
            (language.text("Machine Hip Thrust"), 2, 16),
            (language.text("Barbell Hip Thrust"), 1, 6),
        ]
        for (name, sessions, reps) in expectedRows {
            let title = try XCTUnwrap(document.findString(name, withOptions: .literal).first { $0.pages.first == page })
            let midY = title.bounds(for: page).midY
            let sessionCell = CGRect(x: 217, y: midY - 3, width: 58, height: 6)
            let repsCell = CGRect(x: 278, y: midY - 3, width: 60, height: 6)
            XCTAssertEqual(page.selection(for: sessionCell)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), String(sessions), name)
            XCTAssertEqual(page.selection(for: repsCell)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), String(reps), name)
        }
    }

    @MainActor
    func testObjectComparisonsPreferASingleThenWholeCopiesThenAMilestone() throws {
        let language = LanguageState.shared
        let previous = language.language
        defer { language.language = previous }
        language.language = .english

        let engine = try XCTUnwrap(LiftedMassComparison.caption(kilograms: 37_833))
        XCTAssertEqual(engine.caption, "About the weight of a fully loaded airport fire engine")
        let pianos = try XCTUnwrap(LiftedMassComparison.caption(kilograms: 708))
        XCTAssertEqual(pianos.caption, "Around 3x Upright pianos")
        XCTAssertEqual(LiftedMassComparison.caption(kilograms: 752)?.caption, "Around 4x Treadmills")
        XCTAssertTrue(pianos.fact?.contains("Yamaha") == true)
        XCTAssertEqual(pianos.artworkURL?.lastPathComponent, "upright-piano.webp")
        XCTAssertEqual(LiftedMassComparison.caption(kilograms: .leastNonzeroMagnitude)?.caption,
                       "Table tennis ball · Next milestone")
        XCTAssertEqual(LiftedMassComparison.caption(kilograms: .greatestFiniteMagnitude)?.caption,
                       "The Sun · Milestone passed")
        XCTAssertNil(LiftedMassComparison.caption(kilograms: 0))
        XCTAssertNil(LiftedMassComparison.caption(kilograms: .infinity))

        language.language = .german
        let localizedPianos = try XCTUnwrap(LiftedMassComparison.caption(kilograms: 708))
        XCTAssertTrue(localizedPianos.caption.hasSuffix(language.format("About %d of these", 3)))
        XCTAssertEqual(localizedPianos.source, pianos.source)
        XCTAssertEqual(localizedPianos.artworkURL, pianos.artworkURL)
    }

    func testEachObjectComparisonHasADecodableBundledIllustration() throws {
        struct ObjectArtwork: Decodable { let artwork: String }
        let catalog = try XCTUnwrap(Bundle.main.url(forResource: "lifted-mass-landmarks", withExtension: "json"))
        let objects = try JSONDecoder().decode([ObjectArtwork].self, from: Data(contentsOf: catalog))
        XCTAssertFalse(objects.isEmpty)
        XCTAssertEqual(Set(objects.map(\.artwork)).count, objects.count)
        for object in objects {
            try autoreleasepool {
                let url = try XCTUnwrap(Bundle.main.url(forResource: object.artwork, withExtension: nil,
                                                        subdirectory: "award-objects"), object.artwork)
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), object.artwork)
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), object.artwork)
                XCTAssertGreaterThan(image.width, 1, object.artwork)
                XCTAssertEqual(image.height, image.width, "Cover artwork fills a square tile: \(object.artwork)")
            }
        }
    }

    @MainActor
    func testAvatarPDFChartsPushUpFamiliesAndRecordedUnilateralVolume() throws {
        let second = WorkoutSession(id: UUID(), userID: user, date: "2026-02-09", programDayID: dayID,
                                    isLite: false, isDeload: false, isEventRecovery: false, completed: true,
                                    qualityScore: 1, startedAt: nil, completedAt: nil, notes: "")
        let third = WorkoutSession(id: UUID(), userID: user, date: "2026-03-02", programDayID: dayID,
                                   isLite: false, isDeload: false, isEventRecovery: false, completed: true,
                                   qualityScore: 1, startedAt: nil, completedAt: nil, notes: "")
        func later(_ name: String, _ movement: String?, _ kg: Double?, _ reps: Int) -> WorkoutLog {
            WorkoutLog(id: UUID(), userID: user, sessionID: second.id, exerciseID: nil, exerciseName: name,
                       setNumber: 1, weightKG: kg, reps: reps, rir: nil, movementID: movement,
                       skipped: false, overrideFlag: false, createdAt: "")
        }
        let rows = [
            log("Strict Push-Up", set: 1, weight: nil, reps: 12, at: ""),
            log("Diamond or Close-Grip Push-Up", set: 2, weight: nil, reps: 8, at: ""),
            later("Incline Push-Up", "incline_push_up", nil, 25),
            log("Bulgarian Split Squat", set: 1, weight: 14, reps: 8, at: ""),
            later("Bulgarian Split Squat", "bulgarian_split_squat", 18, 10),
            log("Reverse Lunge", set: 1, weight: 10, reps: 14, at: ""),
            later("Reverse Lunge", "reverse_lunge", 12, 16),
        ] + (1...3).map { set in
            WorkoutLog(id: UUID(), userID: user, sessionID: third.id, exerciseID: nil, exerciseName: "Dumbbell Curl",
                       setNumber: set, weightKG: 3.5, reps: 8, rir: 2, skipped: false, overrideFlag: false, createdAt: "")
        }
        var fixture = data(logs: rows + [rows[0]])
        fixture.workoutSessions += [second, third]
        let profile = TrainingProfile90.summarize(ownerID: user, data: fixture, through: third.date)
        XCTAssertEqual(profile.classifiedWorkouts, 3)
        let pdf = AvatarReport(ownerID: user, displayName: "Alex Morgan", snapshots: [], partialScores: [:],
                               sessions: fixture.workoutSessions, logs: fixture.workoutLogs, unit: .kilograms,
                               trainingProfile: profile, bodyweightBySession: [sessionID: 60, second.id: 60]).pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
        let language = LanguageState.shared
        let summary = try XCTUnwrap(pages.first)
        XCTAssertTrue(summary.contains(language.text(profile.athleteTitle)))
        XCTAssertTrue(summary.contains(language.text("All-time training totals")))
        let charts = pages.filter { $0.contains(language.text("Strength progress")) }.joined(separator: "\n")
        XCTAssertTrue(charts.contains(language.text("Strength progress")))
        XCTAssertTrue(charts.contains("Split Squat"))
        XCTAssertTrue(charts.contains("Bulgarian"))
        XCTAssertTrue(charts.contains("Reverse"))
        XCTAssertTrue(charts.contains(language.format("%d reps", 10) + " × 18 kg"))
        XCTAssertTrue(charts.contains(language.text("Working leg")))
        XCTAssertTrue(charts.contains(language.text("Front foot · estimated")))
        // The front foot carries about 84% of the body and both 18 kg dumbbells: 0.8436 × (60 + 36).
        XCTAssertTrue(charts.contains("≈ 81 kg"))
        XCTAssertTrue(charts.contains("2 × 18 kg") && charts.contains("96 kg"), charts)
        XCTAssertTrue(charts.contains(language.text("Body + load")))
        XCTAssertTrue(charts.contains(language.text("Added weight")))
        XCTAssertTrue(charts.contains(language.text("Before").uppercased(with: language.language.locale)))
        XCTAssertTrue(charts.contains(language.text("After").uppercased(with: language.language.locale)))
        XCTAssertTrue(charts.contains(language.text("Estimated load at the hands")))
        // A bodyweight push-up saved without a weight carried no added load.
        XCTAssertTrue(charts.contains(language.text("Bodyweight only")))
        XCTAssertFalse(charts.contains(language.text("Added weight not recorded")))
        XCTAssertFalse(charts.contains(language.text("Dumbbell Curl")))
        // Both are per side with a dumbbell in each hand: 2 × (14 × 8 + 18 × 10) × 2 and 2 × (10 × 14 + 12 × 16) × 2.
        // Each total keeps its label, figure and unit on one line.
        let lines = charts.components(separatedBy: .newlines).map { $0.replacingOccurrences(of: "\u{00A0}", with: " ") }
        for (reps, kg) in [(36, 1_168.0), (60, 1_328.0)] {
            XCTAssertTrue(lines.contains { $0.contains(language.text("Recorded reps") + " " + String(reps)) })
            XCTAssertTrue(lines.contains { $0.contains(language.text("Lifted volume") + " "
                + LiftedMassComparison.formattedMass(kg, locale: language.language.locale)) }, charts)
        }
        let rankings = try XCTUnwrap(pages.first { $0.contains(language.text("Most trained exercises")) })
        XCTAssertTrue(rankings.contains(language.text("Most trained exercises")))
        XCTAssertTrue(rankings.contains(language.text("Push-Up")))
        XCTAssertTrue(rankings.contains(language.text("Dumbbell Curl")))
        for section in ["Reps per session", "Recorded volume per session", "Avatar scores"] {
            XCTAssertFalse(pages.contains { $0.contains(language.text(section)) })
        }
        // The legs above and three sets of 3.5 kg curls with a dumbbell in each hand.
        let lifted = 1_168.0 + 1_328 + 2 * 3.5 * 8 * 3
        XCTAssertTrue(summary.contains(LiftedMassComparison.formattedMass(lifted, locale: language.language.locale)), summary)
        XCTAssertTrue(summary.split(whereSeparator: { $0.isWhitespace }).contains("10"))
        XCTAssertTrue(summary.split(whereSeparator: { $0.isWhitespace }).contains("165"))
        let summaryText = summary.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let mass = try XCTUnwrap(LiftedMassComparison.caption(kilograms: lifted))
        XCTAssertTrue(summaryText.contains(mass.caption))
        XCTAssertNotNil(mass.artworkURL)
        let summaryIndex = try XCTUnwrap(pages.firstIndex(of: summary))
        let page = try XCTUnwrap(document.page(at: summaryIndex)?.pageRef)
        var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        guard let dictionary = page.dictionary,
              CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else {
            return XCTFail("The illustrated summary page must contain PDF drawing resources.")
        }
        var hasImage = false
        CGPDFDictionaryApplyBlock(objects, { _, value, _ in
            var stream: CGPDFStreamRef?, subtype: UnsafePointer<CChar>?
            if CGPDFObjectGetValue(value, .stream, &stream), let stream,
               let dictionary = CGPDFStreamGetDictionary(stream),
               CGPDFDictionaryGetName(dictionary, "Subtype", &subtype),
               let subtype, String(cString: subtype) == "Image" { hasImage = true }
            return !hasImage
        }, nil)
        XCTAssertTrue(hasImage, "The summary page must embed the selected object illustration.")
        XCTAssertTrue(summaryText.contains(try XCTUnwrap(mass.fact)))
        let hero = try XCTUnwrap(LiftedMassComparison.heroCaption(kilograms: lifted))
        XCTAssertTrue(summaryText.contains(hero.caption))
        let linkURLs = (0..<document.pageCount).compactMap { document.page(at: $0) }.flatMap(\.annotations).compactMap { ($0.action as? PDFActionURL)?.url }
        XCTAssertTrue(linkURLs.contains(mass.source))
        XCTAssertTrue(linkURLs.contains(hero.source))
        let attachment = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "Avatar family progress.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testPDFOrdersUpperAndLowerBodyChartsByRecordedLoadChange() throws {
        var fixture = data()
        let movements: [(String, String, [Double?])] = [
            ("Weighted or Feet-Elevated Push-Up", "weighted_push_up", [0, nil, 12]),
            ("Reverse Lunge", "reverse_lunge", [18, 14, 10]),
            ("Dumbbell Romanian Deadlift", "dumbbell_romanian_deadlift", [16, 16, 16]),
            ("Incline Push-Up", "incline_push_up", [0, 0, 0]),
        ]
        fixture.workoutSessions = []
        for (day, date) in ["2026-01-05", "2026-01-12", "2026-01-19"].enumerated() {
            let session = WorkoutSession(id: UUID(), userID: user, date: date, programDayID: dayID,
                                         isLite: false, isDeload: false, isEventRecovery: false, completed: true,
                                         qualityScore: 1, startedAt: nil, completedAt: nil, notes: "")
            fixture.workoutSessions.append(session)
            for (name, movement, loads) in movements {
                fixture.workoutLogs.append(WorkoutLog(id: UUID(), userID: user, sessionID: session.id,
                    exerciseID: nil, exerciseName: name, setNumber: 1, weightKG: loads[day], reps: 10, rir: nil,
                    movementID: movement, skipped: false, overrideFlag: false, createdAt: ""))
            }
        }
        let pdf = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .allTime,
                                      dates: "2026-01-05"..."2026-01-19", today: "2026-01-19").pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let language = LanguageState.shared
        let charts = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
            .filter { $0.contains(language.text("Strength progress")) }.joined(separator: "\n")
        let push = try XCTUnwrap(charts.range(of: language.text("Upper body")))
        let lunge = try XCTUnwrap(charts.range(of: language.text("Lunge") + " · Reverse"))
        let deadlift = try XCTUnwrap(charts.range(of: language.text("Romanian Deadlift") + " · " + language.text("With Dumbbells")))
        XCTAssertLessThan(push.lowerBound, lunge.lowerBound)
        XCTAssertLessThan(lunge.lowerBound, deadlift.lowerBound)
        let pushChart = charts[push.lowerBound..<lunge.lowerBound]
        XCTAssertTrue(pushChart.contains("+12 kg"))
        XCTAssertTrue(pushChart.contains(language.format("%d reps", 10) + " · " + language.text("Bodyweight")))
        XCTAssertTrue(pushChart.contains("#2"))
        XCTAssertFalse(pushChart.contains("#3"))
        XCTAssertFalse(charts.contains("Incline"))
        let sample = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        sample.name = "Mixed upper and lower body progress.pdf"
        sample.lifetime = .keepAlways
        add(sample)
    }

    @MainActor
    func testTheCoverNamesEachEarlierIdentityOnceWhateverOrderTheMonthsSwapIn() {
        let stages = [
            AvatarReport.IdentityStage(from: "2026-08-01", to: "2026-08-31", title: "All-rounder", workouts: 9),
            AvatarReport.IdentityStage(from: "2026-09-01", to: "2026-09-30", title: "Strength athlete", workouts: 12),
            AvatarReport.IdentityStage(from: "2026-10-01", to: "2026-11-30", title: "All-rounder", workouts: 14),
            AvatarReport.IdentityStage(from: "2026-12-01", to: "2026-12-10", title: "Strength athlete", workouts: 4),
        ]
        let earlier = AvatarReport.earlierIdentities(stages, current: "Strength athlete")
        XCTAssertEqual(earlier.map(\.title), ["All-rounder"])
        XCTAssertEqual(earlier.first?.spans.map(\.from), ["2026-08-01", "2026-10-01"])
        XCTAssertEqual(earlier.first?.spans.map(\.to), ["2026-08-31", "2026-11-30"])
        XCTAssertEqual(earlier.first?.workouts, 23)
        XCTAssertTrue(AvatarReport.earlierIdentities(Array(stages.prefix(2)), current: "All-rounder").map(\.title) == ["Strength athlete"])
        let early = [AvatarReport.IdentityStage(from: "2026-07-01", to: "2026-07-31", title: "Building your baseline", workouts: 2)]
        XCTAssertEqual(AvatarReport.earlierIdentities(early + stages, current: "Strength athlete").map(\.title), ["All-rounder"])
    }

    @MainActor
    func testTheRenderedCoverPrintsEachIdentityOnce() throws {
        var fixture = data()
        let more = ["2026-02-09", "2026-03-02"].map { date in
            WorkoutSession(id: UUID(), userID: user, date: date, programDayID: dayID, isLite: false, isDeload: false,
                           isEventRecovery: false, completed: true, qualityScore: 1, startedAt: nil, completedAt: nil, notes: "")
        }
        fixture.workoutSessions += more
        for session in more {
            fixture.workoutLogs.append(WorkoutLog(id: UUID(), userID: user, sessionID: session.id, exerciseID: nil,
                exerciseName: "Reverse Lunge", setNumber: 1, weightKG: 12, reps: 10, rir: nil, movementID: "reverse_lunge",
                skipped: false, overrideFlag: false, createdAt: ""))
        }
        let profile = TrainingProfile90.summarize(ownerID: user, data: fixture, through: "2026-03-02")
        let current = profile.athleteTitle
        let other = current == "All-rounder" ? "Runner" : "All-rounder"
        var report = AvatarReport(ownerID: user, displayName: "Alex Morgan", snapshots: [], partialScores: [:],
                                  sessions: fixture.workoutSessions, logs: fixture.workoutLogs, unit: .kilograms,
                                  trainingProfile: profile)
        report.identityStages = [
            .init(from: "2025-11-01", to: "2025-11-30", title: other, workouts: 6),
            .init(from: "2025-12-01", to: "2025-12-31", title: current, workouts: 8),
            .init(from: "2026-01-01", to: "2026-01-31", title: other, workouts: 5),
            .init(from: "2026-02-01", to: "2026-03-02", title: current, workouts: 9),
        ]
        let document = try XCTUnwrap(PDFDocument(data: report.pdfData()))
        let cover = try XCTUnwrap(document.page(at: 0)?.string)
        let language = LanguageState.shared
        XCTAssertEqual(cover.components(separatedBy: language.text(current)).count - 1, 1, cover)
        XCTAssertEqual(cover.components(separatedBy: language.text(other)).count - 1, 1, cover)
        let sample = XCTAttachment(data: report.pdfData(), uniformTypeIdentifier: "com.adobe.pdf")
        sample.name = "Cover identities once.pdf"
        sample.lifetime = .keepAlways
        add(sample)
    }

    @MainActor
    func testAnExerciseNotDoneLatelyRunsToTheReportsLastDayAndSaysSince() throws {
        var fixture = data()
        fixture.workoutSessions = []
        for (index, date) in ["2026-01-05", "2026-01-12", "2026-01-19"].enumerated() {
            let session = WorkoutSession(id: UUID(), userID: user, date: date, programDayID: dayID,
                                         isLite: false, isDeload: false, isEventRecovery: false, completed: true,
                                         qualityScore: 1, startedAt: nil, completedAt: nil, notes: "")
            fixture.workoutSessions.append(session)
            var rows = [("Dumbbell Romanian Deadlift", "dumbbell_romanian_deadlift", 16.0 + Double(index) * 2)]
            if index < 2 { rows.append(("Reverse Lunge", "reverse_lunge", 10 + Double(index) * 2)) }
            for (name, movement, load) in rows {
                fixture.workoutLogs.append(WorkoutLog(id: UUID(), userID: user, sessionID: session.id,
                    exerciseID: nil, exerciseName: name, setNumber: 1, weightKG: load, reps: 10, rir: nil,
                    movementID: movement, skipped: false, overrideFlag: false, createdAt: ""))
            }
        }
        let pdf = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .allTime,
                                      dates: "2026-01-05"..."2026-01-26", today: "2026-01-26").pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let language = LanguageState.shared
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
            .filter { $0.contains(language.text("Strength progress")) }
        let lunge = try XCTUnwrap(pages.first { $0.contains(language.text("Lunge") + " · Reverse") })
        let deadlift = try XCTUnwrap(pages.first { $0.contains(language.text("Romanian Deadlift")) })
        XCTAssertTrue(lunge.contains(language.format("No sessions since %@", language.dateKey("2026-01-12"))))
        XCTAssertTrue(deadlift.contains(language.format("No sessions since %@", language.dateKey("2026-01-19"))))
        let sample = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        sample.name = "Exercise not done lately.pdf"
        sample.lifetime = .keepAlways
        add(sample)
        if let path = ProcessInfo.processInfo.environment["APEX_REPORT_SAMPLE_PATH"] {
            try pdf.write(to: URL(fileURLWithPath: path))
        }
    }

    @MainActor
    func testUnweightedUpperBodyShowsRepeatedSessionRepTotalsWithoutALoadChart() throws {
        var fixture = data(logs: [
            log("Strict Push-Up", set: 1, weight: nil, reps: 9, at: ""),
            log("Strict Push-Up", set: 2, weight: nil, reps: 8, at: ""),
            log("Hammer Curl", set: 1, weight: 4, reps: 8, at: ""),
        ])
        let second = WorkoutSession(id: UUID(), userID: user, date: "2026-01-19", programDayID: dayID,
                                    isLite: false, isDeload: false, isEventRecovery: false, completed: true,
                                    qualityScore: 1, startedAt: nil, completedAt: nil, notes: "")
        fixture.workoutSessions.append(second)
        fixture.workoutLogs.append(WorkoutLog(id: UUID(), userID: user, sessionID: second.id,
            exerciseID: nil, exerciseName: "Strict Push-Up", setNumber: 1, weightKG: nil, reps: 21, rir: nil,
            skipped: false, overrideFlag: false, createdAt: ""))
        let pdf = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .allTime,
                                      dates: "2026-01-05"..."2026-01-19", today: "2026-01-19").pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
        let language = LanguageState.shared
        let reps = try XCTUnwrap(pages.first { $0.contains(language.text("Reps per session")) })
        XCTAssertTrue(reps.contains(language.text("Upper body")))
        XCTAssertTrue(reps.contains("Push-Up") && reps.contains("Strict"))
        XCTAssertTrue(reps.contains("17") && reps.contains("21"))
        XCTAssertTrue(reps.contains(language.dateKey("2026-01-05")) && reps.contains(language.dateKey(second.date)))
        XCTAssertFalse(reps.contains("Hammer"))
        XCTAssertFalse(pages.contains { $0.contains(language.text("Strength progress")) })
    }

    @MainActor
    func testEstimatedPushUpHandLoadUsesDatedBodyweightAndExplicitAddedLoad() throws {
        let dates = ["2026-01-05", "2026-01-12", "2026-01-19"]
        let sessions = dates.map { date in
            WorkoutSession(id: UUID(), userID: user, date: date, programDayID: dayID, isLite: false,
                           isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
                           startedAt: nil, completedAt: nil, notes: "")
        }
        let loads: [Double?] = [nil, 10, 0]
        let logs = sessions.enumerated().map { i, session in
            WorkoutLog(id: UUID(), userID: user, sessionID: session.id, exerciseID: nil,
                       exerciseName: "Strict Push-Up", setNumber: 1, weightKG: loads[i], reps: 8,
                       rir: nil, movementID: "push_up", skipped: false, overrideFlag: false, createdAt: "")
        }
        var report = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:],
                                  sessions: sessions, logs: logs, unit: .kilograms,
                                  bodyweightBySession: [sessions[1].id: 41, sessions[2].id: 43], currentBodyweight: 50)
        let mixed = WorkoutLog(id: UUID(), userID: user, sessionID: sessions[1].id, exerciseID: nil,
                               exerciseName: "Strict Push-Up", setNumber: 2, weightKG: 0, reps: 7,
                               rir: nil, movementID: "push_up", skipped: false, overrideFlag: false, createdAt: "")
        report = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:],
                              sessions: sessions, logs: logs + [mixed], unit: .kilograms,
                              bodyweightBySession: report.bodyweightBySession, currentBodyweight: report.currentBodyweight)
        let pdf = report.pdfData()
        let language = LanguageState.shared
        let text = try XCTUnwrap(PDFDocument(data: pdf)?.string)
        // The unweighted first session counts as bodyweight work alongside the explicit 0 kg sets.
        XCTAssertTrue(text.contains(language.text("Sets") + " · 3") && text.contains(language.format("%d reps", 23)))
        XCTAssertFalse(text.contains(language.text("Added weight not recorded")))
        XCTAssertTrue(text.contains(language.text("Estimated load at the hands")))
        XCTAssertTrue(text.contains(language.text("Without backpack") + " · ≈ 26 kg"))
        XCTAssertTrue(text.contains(language.text("Added weight") + " · 10 kg"))
        XCTAssertTrue(text.contains("≈ 33 kg") && text.contains("≈ 27 kg"))
        XCTAssertTrue(text.contains(language.text("Personal record")))
        XCTAssertTrue(text.contains(language.text("At current bodyweight") + " · 50 kg"))
        XCTAssertTrue(text.contains(language.text("Bodyweight only")))
        XCTAssertTrue(text.contains("80 kg"))
        let sample = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        sample.name = "Estimated push-up hand loads.pdf"
        sample.lifetime = .keepAlways
        add(sample)

        func single(_ name: String, _ movement: String, _ added: Double?) throws -> String {
            var row = logs[0]
            row.exerciseName = name
            row.movementID = movement
            row.weightKG = added
            report = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:],
                                  sessions: [sessions[0]], logs: [row], unit: .kilograms,
                                  bodyweightBySession: [row.sessionID: 41])
            return try XCTUnwrap(PDFDocument(data: report.pdfData())?.string)
        }
        let ambiguous = try single("Weighted or Feet-Elevated Push-Up", "weighted_push_up", 10)
        XCTAssertTrue(ambiguous.contains(language.text("Level-floor reference")))
        XCTAssertTrue(ambiguous.contains("≈ 33 kg"))
        XCTAssertFalse(ambiguous.contains(language.text("Personal record")))
        XCTAssertTrue(ambiguous.contains("0 cm") && ambiguous.contains("≈ 26 kg") && ambiguous.contains(language.text("Without backpack")))
        XCTAssertTrue(ambiguous.contains("30 cm") && ambiguous.contains("≈ 29 kg") && ambiguous.contains("61 cm") && ambiguous.contains("≈ 30 kg"))
        let elevated = try single("Feet-Elevated Push-Up", "feet_elevated_push_up", 10)
        XCTAssertTrue(elevated.contains(language.text("Feet elevated · Peak load from bodyweight")))
        XCTAssertTrue(elevated.contains(language.text("With backpack")))
        XCTAssertTrue(elevated.contains("30 cm") && elevated.contains("61 cm") && elevated.contains("≈ 37 kg"))
        XCTAssertFalse(elevated.contains("≈ 33 kg"))
        let narrow = try single("Diamond or Close-Grip Push-Up", "diamond_push_up", 10)
        XCTAssertTrue(narrow.contains(language.text("Narrow-grip reference · Half shoulder width")))
        XCTAssertTrue(narrow.contains("≈ 27 kg") && narrow.contains("≈ 34 kg"))
        XCTAssertFalse(narrow.contains(language.text("Personal record")))
        for (name, id, added) in [("Weighted Push-Up", "weighted_push_up", 35.0),
                                  ("Strict Push-Up", "knee_push_up", 10.0),
                                  ("Feet-Elevated Push-Up", "weighted_push_up", 10.0)] {
            XCTAssertFalse(try single(name, id, added).contains(language.text("Estimated load at the hands")))
        }
    }

    @MainActor
    func testRecordedHipThrustLoadsSurviveLegacyAndCurrentReceiptNames() throws {
        let dateLoads: [(String, Double?)] = [("2026-08-07", nil), ("2026-08-14", 8), ("2026-11-06", 36)]
        let name = "B-Stance or Single-Leg Hip Thrust"
        var fixture = data()
        fixture.workoutSessions = []
        for (date, kg) in dateLoads {
            let session = WorkoutSession(id: UUID(), userID: user, date: date, programDayID: dayID, isLite: false,
                                         isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
                                         startedAt: nil, completedAt: nil, notes: "")
            fixture.workoutSessions.append(session)
            fixture.workoutLogs += (1...(kg == nil ? 2 : 3)).map { index in
                WorkoutLog(id: UUID(), userID: user, sessionID: session.id, exerciseID: nil, exerciseName: name,
                           setNumber: index, weightKG: kg, reps: 10, rir: nil,
                           movementID: date == "2026-11-06" ? "b_stance_hip_thrust" : nil,
                           skipped: false, overrideFlag: false, createdAt: "")
            }
        }
        let history = StrengthProgress.exerciseHistory(ownerID: user, sessions: fixture.workoutSessions, logs: fixture.workoutLogs)
        let exercise = try XCTUnwrap(history.first)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(exercise.sessions.map { $0.heaviestSet?.kg }, [nil, 8, 36])
        XCTAssertEqual(exercise.points.map(\.topWeight), [8, 36])
        // Ten a side on each of eight sets: both sides count.
        XCTAssertEqual(exercise.totals.recordedReps, 160)
        let report = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .allTime,
                                        dates: "2026-08-07"..."2026-11-06", today: "2026-11-08")
        let pdf = report.pdfData()
        let text = try XCTUnwrap(PDFDocument(data: pdf)?.string)
        let language = LanguageState.shared
        XCTAssertTrue(text.contains(language.format("%d reps", 10) + " × 36 kg"))
        // The before panel starts at the first recorded load, the same session the chart starts with.
        XCTAssertFalse(text.contains(language.text("Not recorded")))
        XCTAssertTrue(text.contains(language.dateKey("2026-08-14")))
        let sample = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        sample.name = "Hip thrust receipt example.pdf"
        sample.lifetime = .keepAlways
        add(sample)
    }

    @MainActor
    func testWorkingLegPDFUsesLatestInRangeLoadAndDatedBodyweight() throws {
        var fixture = data()
        let language = LanguageState.shared
        let previous = language.language
        language.language = .english
        defer { language.language = previous }
        let rows = [("2026-02-01", 0.0), ("2026-03-03", 12), ("2026-03-10", 24),
                    ("2026-03-17", 20), ("2026-03-24", 20), ("2026-03-31", 18), ("2026-04-01", 200)]
        fixture.workoutSessions = rows.map { date, _ in
            WorkoutSession(id: UUID(), userID: user, date: date, programDayID: dayID, isLite: false, isDeload: false,
                           isEventRecovery: false, completed: true, qualityScore: 1, startedAt: date + "T10:00:00Z",
                           completedAt: nil, notes: "")
        }
        fixture.workoutLogs = zip(fixture.workoutSessions, rows).map { session, row in
            WorkoutLog(id: UUID(), userID: user, sessionID: session.id, exerciseID: nil, exerciseName: "Bulgarian Split Squat",
                       setNumber: 1, weightKG: row.1, reps: 8, rir: 2, movementID: "bulgarian_split_squat",
                       skipped: false, overrideFlag: false, createdAt: "")
        }
        fixture.accountCreation = .init(userID: user, date: try XCTUnwrap(APEXDateMath.date(from: "2026-01-30")))
        let weights = [("2026-01-31", 61.0), ("2026-02-28", 60.0), ("2026-03-10", 45), ("2026-03-16", 70), ("2026-03-31", 55)]
        fixture.healthMetrics = weights.map { date, kg in
            HealthMetric(id: UUID(), userID: user, date: date, weightKG: kg)
        } + [HealthMetric(id: UUID(), userID: UUID(), date: "2026-03-17", weightKG: 150)]
        let range = "2026-03-01"..."2026-03-31"
        func report() -> AvatarReport {
            AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .custom, dates: range, today: "2026-04-08")
        }
        let pdf = report().pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let page = try XCTUnwrap((0..<document.pageCount).compactMap { document.page(at: $0) }.first {
            $0.string?.contains("Working leg") == true
        })
        let text = try XCTUnwrap(page.string)
        XCTAssertTrue(text.contains("Best working load") && text.contains("8 reps × 24 kg"))
        // 18 kg in each hand on a 55 kg body: 91 kg, and the front foot carries about 84% of it.
        XCTAssertTrue(text.contains("≈ 77 kg"))
        XCTAssertTrue(text.contains("2 × 18 kg") && text.contains("91 kg"))
        XCTAssertTrue(text.contains("0 kg"))
        XCTAssertTrue(text.contains("BEFORE") && text.contains(language.dateKey("2026-02-01")))
        XCTAssertTrue(text.contains("AFTER") && text.contains(language.dateKey("2026-03-31")))
        // The record is the heaviest working load; a heavier bodyweight on another day cannot set it.
        XCTAssertTrue(text.contains("PERSONAL RECORD") && text.contains("2 × 24 kg") && text.contains("93 kg"))
        XCTAssertTrue(text.contains("8 reps · " + language.dateKey("2026-03-10")))
        XCTAssertTrue(try XCTUnwrap(document.string).contains("Joined FITR MAX"))
        XCTAssertFalse(text.contains("200 kg"))
        let cover = try XCTUnwrap(document.page(at: 0))
        func coverY(_ label: String) throws -> CGFloat {
            let mark = try XCTUnwrap(document.findString(label, withOptions: .literal).first { $0.pages.first == cover }, label)
            return mark.bounds(for: cover).midY
        }
        // Five sets of 8 a side with a dumbbell in each hand: 2 × (12 + 24 + 20 + 20 + 18) × 16.
        let hero = try XCTUnwrap(LiftedMassComparison.heroCaption(kilograms: 3_008))
        let object = try XCTUnwrap(LiftedMassComparison.caption(kilograms: 3_008)).caption
        XCTAssertGreaterThan(try coverY("Strength athlete"), try coverY("Training totals"))
        XCTAssertGreaterThan(try coverY("Training totals"), try coverY(object))
        XCTAssertGreaterThan(try coverY(object), try coverY(hero.caption))
        XCTAssertGreaterThan(try coverY("Strength athlete"), try coverY("Classified workouts"))
        XCTAssertGreaterThan(try coverY("Classified workouts"), try coverY("Training totals"))
        let copy = try XCTUnwrap(document.string)
        for obsolete in ["Matched working load", "Median session-best", "Known external load", "Volume sums each"] {
            XCTAssertFalse(copy.contains(obsolete))
        }
        let attachment = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "Working leg before and after.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)

        // No in-range bodyweight can be recovered from foreign or future measurements.
        fixture.healthMetrics.removeAll { $0.userID == user }
        fixture.healthMetrics.append(HealthMetric(id: UUID(), userID: user, date: "2026-04-01", weightKG: 90))
        let partial = try XCTUnwrap(PDFDocument(data: report().pdfData())?.string)
        XCTAssertTrue(partial.contains("Added weight"))
        XCTAssertFalse(partial.contains("Body + load"))
        XCTAssertFalse(partial.contains("Front foot · estimated"))
    }

    @MainActor
    func testSparseChartPrintsActualSingleEvenBelowTheSessionsHeaviestSet() throws {
        let reps = [log("Dumbbell Curl", set: 1, weight: 24, reps: 6, at: ""),
                    log("Dumbbell Curl", set: 2, weight: 21, reps: 1, at: "")]
        var fixture = data(logs: reps)
        fixture.accountCreation = .init(userID: UUID(), date: .distantPast)
        let report = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .custom,
                                        dates: "2026-01-05"..."2026-01-05", today: "2026-01-07")
        XCTAssertNil(report.joinedDate)
        let text = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string)
        XCTAssertTrue(text.contains(LanguageState.shared.text("Best single") + " · 21 kg"))
        XCTAssertFalse(text.contains(LanguageState.shared.text("Best single") + " · 24 kg"))
    }

    func testSameDaySplitSessionsFollowTheirActualStartTimeAcrossTimezoneOffsets() {
        var fixture = data()
        var morning = fixture.workoutSessions[0]
        morning.startedAt = "2026-01-05T12:00:00+03:00"
        let later = WorkoutSession(id: UUID(), userID: user, date: morning.date, programDayID: dayID,
            isLite: false, isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
            startedAt: "2026-01-05T10:00:00Z", completedAt: nil, notes: "")
        fixture.workoutSessions = [later, morning]
        let earlySet = log("Bulgarian Split Squat", set: 1, weight: 0, reps: 10, at: "")
        let lateSet = WorkoutLog(id: UUID(), userID: user, sessionID: later.id, exerciseID: nil,
            exerciseName: earlySet.exerciseName, setNumber: 1, weightKG: 9, reps: 8, rir: nil,
            skipped: false, overrideFlag: false, createdAt: "")
        let history = StrengthProgress.exerciseHistory(ownerID: user, sessions: fixture.workoutSessions, logs: [lateSet, earlySet])
        XCTAssertEqual(history.first?.sessions.map(\.sessionID), [morning.id, later.id])
        XCTAssertEqual(history.first?.sessions.compactMap { $0.heaviestSet?.kg }, [0, 9])
    }

    func testAvatarReportCalendarRangesRejectInvalidDatesAndClampMonthEnds() {
        func bounds(_ preset: AvatarReportPeriod, _ today: String, _ from: String = "", _ to: String = "") -> ClosedRange<String>? {
            preset.resolve(today: today, earliest: "2023-03-17", customFrom: from, customTo: to)
        }
        XCTAssertEqual(bounds(.month, "2024-03-31"), "2024-03-01"..."2024-03-31")
        XCTAssertEqual(bounds(.quarter, "2026-11-08"), "2026-08-09"..."2026-11-08")
        XCTAssertEqual(bounds(.halfYear, "2026-11-08"), "2026-05-09"..."2026-11-08")
        XCTAssertEqual(bounds(.year, "2024-02-29"), "2023-03-01"..."2024-02-29")
        XCTAssertEqual(bounds(.allTime, "2026-11-08"), "2023-03-17"..."2026-11-08")
        XCTAssertEqual(bounds(.custom, "2026-11-08", "2026-10-01", "2026-10-01"), "2026-10-01"..."2026-10-01")
        XCTAssertNil(bounds(.custom, "2026-11-08", "2026-11-08", "2026-11-09"))
        XCTAssertNil(bounds(.custom, "2026-11-08", "2026-11-08", "2026-11-07"))
        XCTAssertNil(bounds(.custom, "2026-11-08", "2026-02-30", "2026-03-01"))
    }

    @MainActor
    func testAvatarCustomPDFScopesSessionsScoresAndTrainingProfile() throws {
        let squat = log("Squat", set: 1, weight: 40, reps: 4, at: "")
        var fixture = data(logs: [squat])
        let previousID = UUID()
        let outside = WorkoutSession(id: previousID, userID: user, date: "2025-12-31", programDayID: dayID,
                                 isLite: false, isDeload: false, isEventRecovery: false, completed: true,
                                 qualityScore: 1, startedAt: nil, completedAt: nil, notes: "")
        fixture.workoutSessions.append(outside)
        fixture.workoutLogs.append(WorkoutLog(id: UUID(), userID: user, sessionID: previousID, exerciseID: nil,
            exerciseName: "Outside-window exercise", setNumber: 1, weightKG: 80, reps: 10, rir: 2,
            skipped: false, overrideFlag: false, createdAt: ""))
        fixture.snapshots = [RPGSnapshot(id: UUID(), userID: user, date: outside.date, overall: 91, health: 91,
            joint: 91, flexibility: 91, endurance: 91, strength: 91, strengthUpper: 91, strengthLower: 91)]
        let dates = "2026-01-05"..."2026-01-11"
        let report = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: ["health": 88],
                                         period: .custom, dates: dates, today: "2026-11-08")
        XCTAssertEqual(report.sessions.map(\.id), [sessionID])
        XCTAssertEqual(report.logs.map(\.id), [squat.id])
        XCTAssertTrue(report.snapshots.isEmpty)
        XCTAssertTrue(report.partialScores.isEmpty)
        let profile = try XCTUnwrap(report.trainingProfile)
        XCTAssertEqual(profile.from, dates.lowerBound)
        XCTAssertEqual(profile.to, dates.upperBound)
        XCTAssertEqual(profile.dayCount, 7)
        XCTAssertEqual(profile.laterStart, "2026-01-08")
        XCTAssertEqual(profile.classifiedWorkouts, 1)
        let extracted = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string)
        XCTAssertTrue(extracted.contains(LanguageState.shared.text("Training totals")))
        XCTAssertTrue(extracted.contains(LanguageState.shared.text("Training profile").uppercased(with: LanguageState.shared.language.locale)))
        XCTAssertTrue(extracted.contains("160 kg"))
        XCTAssertTrue(extracted.contains(LanguageState.shared.dateKey(dates.upperBound)))
        for excluded in ["All-time training totals", "90-day training profile", "Outside-window exercise", "91 / 100", "88 / 100"] {
            XCTAssertFalse(extracted.contains(LanguageState.shared.text(excluded)))
        }
    }

    @MainActor
    func testEmptyAvatarPDFReportsMissingEvidence() throws {
        let pdf = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: ["health": 51],
                               sessions: [], logs: [], unit: .kilograms).pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let text = try XCTUnwrap(document.string)
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertTrue(text.contains("51 / 100"))
        for section in ["Most trained exercises", "Strength progress", "Overall Fitness Level", "All-time training totals"] {
            XCTAssertFalse(text.contains(LanguageState.shared.text(section)))
        }
        let empty = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:],
                                 sessions: [], logs: [], unit: .kilograms)
        let baseline = try XCTUnwrap(PDFDocument(data: empty.pdfData()))
        XCTAssertEqual(baseline.pageCount, 1)
        XCTAssertTrue(try XCTUnwrap(baseline.string).contains(LanguageState.shared.text("Building your baseline")))
    }

    // MARK: Nutrition page

    private func nutritionFixture(days: Int) -> DashboardData {
        var data = DashboardData()
        let profile = Profile(
            id: user, userID: user, persona: .iulian, profileKind: .standard, bespokeProtocolID: nil,
            displayName: "Sample", sex: "male", weightKG: 70, bodyFatPercent: 20, bodyFatSource: .dexa,
            bodyFatMeasuredAt: nil, customBMR: nil, heightCM: 175, birthdate: "1990-01-01",
            activityLevel: .sedentary, goal: .recomp, targetKcal: nil, targetProteinG: nil,
            targetFatG: nil, targetCarbsG: nil, trainingTime: "07:00", baselineDate: "2026-01-01",
            profileNote: "", seedVersion: 1, calibrationK: 1, calibrationHistory: [],
            updatedAt: "2026-01-01T00:00:00Z"
        )
        data.profile = profile
        let targets = EnergyEngine.targets(profile: profile, logs: [], catalog: [])
        let creatineID = UUID()
        data.supplements = [
            Supplement(id: creatineID, userID: user, name: "Creatine", dose: "5 g", timing: "morning", clockTime: nil,
                       offsetMinutes: nil, groupLabel: "", trainingDaysOnly: false, sortOrder: 0),
        ]
        for index in 0..<days {
            let date = APEXDateMath.adding(days: index, to: "2026-03-01")
            let protein = [1.3, 1.1, 1.0, 0.9][index % 4], carbs = [1.0, 0.7, 1.1, 1.3][index % 4], fat = [1.0, 1.1, 0.9, 1.4][index % 4]
            // Three meals make a full day; a day with fewer is a partial log and is not scored.
            for _ in 0..<3 {
                data.loggedMeals.append(LoggedMeal(
                    id: UUID(), userID: user, localDate: date, mealSlot: "lunch", displayName: "Meal",
                    sourcePresetID: nil, sourcePlannedMealID: nil, loggedAt: "\(date)T12:00:00Z",
                    clientIdempotencyKey: UUID().uuidString, loggedAs: "manual",
                    totalKcal: Double(targets.targetCalories) * (index % 3 == 0 ? 0.85 : 1.02) / 3,
                    totalProteinG: Double(targets.proteinG) * protein / 3, totalCarbsG: Double(targets.carbsG) * carbs / 3,
                    totalFatG: Double(targets.fatG) * fat / 3
                ))
            }
            if index % 7 != 3 {
                data.supplementLogs.append(SupplementLog(id: UUID(), userID: user, date: date, supplementID: creatineID,
                                                         checkedAt: "\(date)T08:00:00Z"))
            }
            data.hydrationEvents = (data.hydrationEvents ?? []) + [HydrationEvent(
                id: UUID(), userID: user, clientIdempotencyKey: UUID().uuidString, localDate: date,
                occurredAt: "\(date)T08:00:00Z", amountML: 2_400, kind: .water, paletteToken: "water",
                iconToken: "drop.fill", source: .iPhone, healthKitSampleID: nil,
                createdAt: "\(date)T08:00:00Z", updatedAt: "\(date)T08:00:00Z"
            )]
        }
        return data
    }

    @MainActor
    func testNutritionPageLeadsWithTheScoreAndShowsMacrosCreatineAndWater() throws {
        let days = 30
        let dates = "2026-03-01"..."2026-03-30"
        let data = nutritionFixture(days: days)
        let report = AvatarReport.scoped(ownerID: user, data: data, partialScores: [:], period: .custom, dates: dates, today: "2026-03-30")
        let nutrition = try XCTUnwrap(report.nutrition)
        let score = try XCTUnwrap(nutrition.score)
        let pdf = report.pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let language = LanguageState.shared
        let page = try XCTUnwrap((0..<document.pageCount).compactMap(document.page(at:)).first {
            $0.string?.contains(language.text("Nutrition")) == true
        })
        let text = try XCTUnwrap(page.string)
        XCTAssertTrue(text.contains(String(score)), text)
        for name in ["Protein", "Carbs", "Fat", "Calories", "Creatine"] {
            XCTAssertTrue(text.contains(language.text(name).uppercased(with: language.language.locale)) || text.contains(language.text(name)), name)
        }
        XCTAssertNotNil(nutrition.creatine)
        let water = try XCTUnwrap(WaterVolumeComparison.caption(litres: nutrition.waterLitres))
        XCTAssertTrue(text.replacingOccurrences(of: "\n", with: " ").contains(water.caption), water.caption)
        let attachment = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "Nutrition page.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testTheReportWaterFigureCountsDrinksAndIsLabelledDrinksInEveryLanguage() throws {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        let data = nutritionFixture(days: 30)
        for language in AppLanguage.allCases {
            state.language = language
            if language != .english {
                XCTAssertNotEqual(state.text("Drinks"), "Drinks", "\(language.rawValue) has no word for Drinks")
            }
        }
        // PDF text extraction is reliable for Latin script, so the drawn label is read in two languages.
        for language in [AppLanguage.english, .german] {
            state.language = language
            let report = AvatarReport.scoped(ownerID: user, data: data, partialScores: [:], period: .custom,
                                             dates: "2026-03-01"..."2026-03-30", today: "2026-03-30")
            XCTAssertEqual(try XCTUnwrap(report.nutrition).waterLitres, 72, accuracy: 0.001, "30 days of a 2.4 L drink")
            let text = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string)
            XCTAssertTrue(text.contains(state.text("Drinks").uppercased(with: language.locale)), language.rawValue)
            XCTAssertFalse(text.contains(state.text("Water").uppercased(with: language.locale)), language.rawValue)
        }
    }

    @MainActor
    func testANutritionOnlyReportStillGetsItsPage() throws {
        let report = AvatarReport.scoped(ownerID: user, data: nutritionFixture(days: 3), partialScores: [:], period: .custom,
                                         dates: "2026-03-01"..."2026-03-03", today: "2026-03-03")
        let document = try XCTUnwrap(PDFDocument(data: report.pdfData()))
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertTrue(try XCTUnwrap(document.string).contains(LanguageState.shared.text("Building your baseline")))
    }

    @MainActor
    func testReportEarnedDatesUsePriorPracticeButNeverReawardOldTiers() throws {
        var fixture = nutritionFixture(days: 14)
        let first = session("2026-03-02"), second = session("2026-03-04"), third = session("2026-03-06")
        let latest = session("2026-03-10"), future = session("2026-03-16")
        fixture.workoutSessions = [first, second, third, latest, future]
        func hold(_ s: WorkoutSession, _ seconds: Int) -> WorkoutLog {
            var row = set(s, "Single-Leg Stand", nil, 0, movement: "single_leg_stand")
            row.durationSeconds = seconds
            return row
        }
        fixture.workoutLogs = [
            hold(first, 15), hold(second, 35), hold(third, 63), hold(future, 90),
            set(first, "Push-Up", 0, 10, movement: "push_up"),
            set(third, "Push-Up", 0, 31, movement: "push_up"),
            set(third, "Push-Up", 0, 34, movement: "push_up"),
            set(third, "Pull-Up", 0, 6, movement: "pull_up"),
            set(future, "Push-Up", 0, 90, movement: "push_up"),
            set(first, "Bench Press", 40, 8), set(third, "Bench Press", 40, 11),
            set(latest, "Bench Press", nil, 12),
            set(first, "Squat", 50, 8), set(second, "Squat", 60, 8), set(third, "Squat", 65, 8)
        ]
        let days = "2026-03-01"..."2026-03-14"
        let events = [FBSynergyEvent(date: first.date, kind: .proteinStrength, label: ""),
                      FBSynergyEvent(date: second.date, kind: .mobilityAfterLegs, label: ""),
                      FBSynergyEvent(date: second.date, kind: .mobilityAfterLegs, label: ""),
                      FBSynergyEvent(date: future.date, kind: .hydrationEndurance, label: "")]
        fixture.snapshots = [first, second, third, latest].enumerated().map { index, row in
            let score = Double(55 + index * 2)
            return RPGSnapshot(id: UUID(), userID: user, date: row.date, overall: score,
                               health: 65, joint: score + 5, flexibility: score, endurance: 51,
                               strength: score + 10, strengthUpper: score + 6, strengthLower: score + 14)
        }
        XCTAssertEqual(AvatarReport.earliestDate(in: fixture, owner: user, today: days.upperBound), days.lowerBound)
        let range = "2026-03-04"..."2026-03-06"
        func report(_ dates: ClosedRange<String>, _ enabled: Bool) -> AvatarReport {
            AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .custom,
                                dates: dates, today: days.upperBound, includeAwards: enabled, events: events)
        }
        XCTAssertEqual(report(range, true).scoreEvents, [.mobilityAfterLegs: 1])
        let scoped = report(range, true).awards
        XCTAssertEqual(scoped.medals, 2)
        XCTAssertEqual(scoped.promotions, 4)
        XCTAssertEqual(scoped.trophies, 1)
        XCTAssertTrue(report(range, false).awards.rows.isEmpty)
        XCTAssertTrue(report("2026-03-07"..."2026-03-14", true).awards.rows.isEmpty)
        let on = report(days, true)
        let pdf = on.pdfData()
        let text = try XCTUnwrap(PDFDocument(data: pdf)?.string)
        XCTAssertTrue(text.contains("Awards & quests"))
        XCTAssertTrue(text.contains("Weekly quest complete"))
        XCTAssertTrue(text.contains("Skilled"))
        let awardsPage = try XCTUnwrap(PDFDocument(data: pdf)?.page(at: 1)?.string)
        XCTAssertTrue(awardsPage.contains("34 reps"))
        XCTAssertTrue(awardsPage.contains("6 reps"))
        XCTAssertFalse(awardsPage.contains("31 reps"))
        XCTAssertFalse(awardsPage.contains("90 reps"))
        XCTAssertFalse(text.contains("Mythical"))
        XCTAssertTrue(text.contains("+3 reps"))
        XCTAssertTrue(text.contains("Reps at 40 kg"))
        XCTAssertTrue(text.contains("Last recorded load"))
        let plainPDF = report(days, false).pdfData()
        let document = try XCTUnwrap(PDFDocument(data: plainPDF))
        let plain = try XCTUnwrap(document.string)
        XCTAssertEqual(PDFDocument(data: pdf)?.pageCount, document.pageCount + 1)
        let without = XCTAttachment(data: plainPDF, uniformTypeIdentifier: "com.adobe.pdf")
        without.name = "FITR MAX training report"
        without.lifetime = .keepAlways
        add(without)
        XCTAssertFalse(plain.contains("Awards & quests"))
        XCTAssertFalse(plain.contains("Skilled"))
        XCTAssertTrue(plain.contains("+3 reps"))
        XCTAssertTrue(plain.contains("Protein goal on strength days"))
        XCTAssertFalse(plain.contains("Hydration goal on T25 days"))
        let sample = XCTAttachment(data: pdf, uniformTypeIdentifier: "com.adobe.pdf")
        sample.name = "FITR MAX achievement report"
        sample.lifetime = .keepAlways
        add(sample)

        fixture.workoutLogs = [
            set(first, "Band Pull-Apart", nil, 40, movement: "band_pull_apart"),
            set(second, "Band Pull-Apart", nil, 25, movement: "band_pull_apart"),
            set(third, "Band Pull-Apart", nil, 17, movement: "band_pull_apart")
        ]
        let band = try XCTUnwrap(PDFDocument(data: report(range, true).pdfData())?.page(at: 1)?.string)
        XCTAssertTrue(band.contains("3 days"))
        XCTAssertTrue(band.contains("17 reps"))
        XCTAssertFalse(band.contains("40 reps"))
    }

    @MainActor
    func testReportAndBrainUseOnlyOwnedRecoveryInputs() throws {
        var fixture = nutritionFixture(days: 3)
        let checkins: [JSONValue] = [
            .object(["date": .string("2026-02-02"), "source": .string("apple"), "recovery_pct": .number(75)]),
            .object(["date": .string("2026-02-28"), "source": .string("apple"), "sleep_score": .number(89)]),
            .object(["date": .string("2026-03-02"), "source": .string("apple"), "sleep_score": .number(73)]),
            .object(["date": .string("2026-03-02"), "source": .string("other"), "recovery_pct": .number(50)]),
            .object(["date": .string("2026-03-05"), "source": .string("other"), "recovery_pct": .number(89)])
        ]
        func settings(_ owner: UUID) -> UserSettings {
            UserSettings(userID: owner, voiceOn: false, ticksOn: false, notificationsOn: false,
                         guardianFactor: 1, addons: ["recovery_history": .array(checkins)])
        }
        let dates = "2026-03-01"..."2026-03-03"
        func export() -> AvatarReport {
            AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .custom,
                                dates: dates, today: dates.upperBound, includeAwards: true)
        }
        fixture.settings = settings(user)
        XCTAssertEqual(AvatarReport.earliestDate(in: fixture, owner: user, today: dates.upperBound), "2026-02-28")
        XCTAssertEqual(export().recoveryDays, 1)
        XCTAssertEqual(try XCTUnwrap(FitnessBrainService.engineInput(from: fixture)).recoveryHistory.count, 5)
        fixture.settings = settings(UUID())
        XCTAssertTrue(try XCTUnwrap(FitnessBrainService.engineInput(from: fixture)).recoveryHistory.isEmpty)
        XCTAssertEqual(AvatarReport.earliestDate(in: fixture, owner: user, today: dates.upperBound), "2026-03-01")
        XCTAssertEqual(export().recoveryDays, 0)
        XCTAssertTrue(export().awards.rows.isEmpty)
    }

    // MARK: Shared receipt, Insights and report figures

    private func session(_ date: String, start: String? = nil, end: String? = nil, day: UUID? = nil) -> WorkoutSession {
        WorkoutSession(id: UUID(), userID: user, date: date, programDayID: day ?? dayID, isLite: false, isDeload: false,
                       isEventRecovery: false, completed: true, qualityScore: 1, startedAt: start, completedAt: end, notes: "")
    }

    private func set(_ session: WorkoutSession, _ name: String, _ kg: Double?, _ reps: Int, movement: String? = nil, number: Int = 1) -> WorkoutLog {
        WorkoutLog(id: UUID(), userID: user, sessionID: session.id, exerciseID: nil, exerciseName: name, setNumber: number,
                   weightKG: kg, reps: reps, rir: nil, movementID: movement, skipped: false, overrideFlag: false, createdAt: "")
    }

    func testAReplayedReceiptCountsOnceOnEverySurface() {
        let original = session("2026-10-30", start: "2026-10-30T20:05:22.981Z", end: "2026-10-30T21:30:00Z")
        let replay = session("2026-10-30", start: "2026-10-30T20:05:22.981Z", end: "2026-10-31T20:27:35Z")
        let logs = [original, replay].flatMap { day in (1...3).map { set(day, "B-Stance or Single-Leg Hip Thrust", 36, 10, number: $0) } }
        var fixture = data()
        fixture.workoutSessions = [original, replay]
        fixture.workoutLogs = logs
        XCTAssertEqual(StrengthProgress.withoutReplays([replay, original]).map(\.id), [original.id])
        let history = StrengthProgress.exerciseHistory(ownerID: user, sessions: fixture.workoutSessions, logs: logs)
        XCTAssertEqual(history.first?.sessionCount, 1)
        // Three sets of 36 kg, ten a side.
        XCTAssertEqual(history.first?.totals.liftedVolumeKG, 2_160)
        let insight = WorkoutInsights.summarize(ownerID: user, from: "2026-10-30", to: "2026-10-30", sessions: fixture.workoutSessions,
                                                logs: logs, importedActivities: [])
        XCTAssertEqual(insight.workouts, 1)
        XCTAssertEqual(insight.sets, 3)
        XCTAssertEqual(insight.volumeKG, 2_160)
        XCTAssertEqual(WorkoutReceipt.history(sessions: fixture.workoutSessions, days: [], date: "2026-10-30", ownerID: user).count, 1)
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: user, data: fixture, from: "2026-10-30", through: "2026-10-30").classifiedWorkouts, 1)
    }

    func testAnUnlinkedWatchRecordingOfAnAppWorkoutCountsOnce() {
        let workout = session("2026-08-15", start: "2026-08-15T17:56:00Z", end: "2026-08-15T18:45:00Z")
        let logs = [set(workout, "Dumbbell Hip Thrust", 20, 10)]
        func watch(_ date: String, _ start: String, _ end: String, minutes: Int) -> ImportedActivity {
            ImportedActivity(id: UUID(), userID: user, date: date, kind: "strength", activity: "Traditional Strength Training",
                             durationMinutes: minutes, source: "Apple Watch", healthKitWorkoutID: UUID(), startedAt: start, endedAt: end,
                             workoutNameKey: "health.workout.traditional_strength_training", sourceBundleIdentifier: "com.apple.health.watch")
        }
        // Started fourteen minutes before the app session and covers it: one workout.
        let same = watch("2026-08-15", "2026-08-15T17:42:00Z", "2026-08-15T19:10:00Z", minutes: 88)
        // A separate evening session the same day.
        let separate = watch("2026-08-15", "2026-08-15T21:00:00Z", "2026-08-15T21:40:00Z", minutes: 40)
        var fixture = data()
        fixture.workoutSessions = [workout]
        fixture.workoutLogs = logs
        fixture.importedActivities = [same, separate]
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: user, data: fixture, from: "2026-08-15", through: "2026-08-15").classifiedWorkouts, 2)
        let insight = WorkoutInsights.summarize(ownerID: user, from: "2026-08-15", to: "2026-08-15", sessions: [workout], logs: logs,
                                                importedActivities: [same, separate])
        XCTAssertEqual(insight.workouts, 2)
        XCTAssertEqual(insight.durationMinutes, 128)
    }

    func testReceiptInsightsAndReportShareOneVolumeRule() {
        let day = session("2026-11-07", start: "2026-11-07T15:09:00Z", end: "2026-11-07T15:25:00Z")
        let logs = [set(day, "Band Abduction", 13, 20), set(day, "B-Stance or Single-Leg Hip Thrust", 36, 10),
                    set(day, "Dumbbell Romanian Deadlift", nil, 12, movement: "dumbbell_romanian_deadlift"),
                    set(day, "Weighted or Feet-Elevated Push-Up", 0, 15, movement: "weighted_push_up")]
        let receipt = WorkoutReceipt.summarize(logs)
        XCTAssertEqual(receipt.loadedVolumeKG, 720, "Band resistance is not lifted mass and 0 kg adds nothing; the thrust is 10 a side")
        XCTAssertTrue(receipt.partialVolume, "A blank load on a weighted lift makes the total a lower bound")
        let insight = WorkoutInsights.summarize(ownerID: user, from: day.date, to: day.date, sessions: [day], logs: logs, importedActivities: [])
        XCTAssertEqual(insight.volumeKG, 720)
        XCTAssertTrue(insight.partialVolume)
        let blankOnly = WorkoutReceipt.summarize([set(day, "B-Stance or Single-Leg Hip Thrust", nil, 10)])
        XCTAssertTrue(blankOnly.volumeUnknown)
    }

    @MainActor
    func testThePDFCountsBothDumbbellsAndTheExportKeepsTheTypedSet() throws {
        let language = LanguageState.shared
        let previous = language.language
        language.language = .english
        defer { language.language = previous }
        let press = WorkoutLog(id: UUID(), userID: user, sessionID: sessionID, exerciseID: nil, exerciseName: "Flat Dumbbell Press",
                               setNumber: 1, weightKG: 20, reps: 10, rir: 2, movementID: "dumbbell_bench_press",
                               skipped: false, overrideFlag: false, createdAt: "2026-01-05T10:00:00Z")
        let fixture = data(logs: [press])
        let pdf = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .allTime,
                                     dates: "2026-01-05"..."2026-01-05", today: "2026-01-05").pdfData()
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
        XCTAssertTrue(try XCTUnwrap(pages.first).contains("400 kg"), "two 20 kg dumbbells pressed 10 times")
        let rankings = try XCTUnwrap(pages.first { $0.contains(language.text("Most trained exercises")) })
        XCTAssertTrue(rankings.contains("400 kg") && rankings.contains("40 kg"), rankings)
        XCTAssertTrue(rankings.contains(language.text("Each dumbbell and each side counts.")), rankings)
        // The export lists the set as it was typed: the load of one dumbbell.
        let markdown = ExportReport.build(fixture, slug: "main", from: "2026-01-01", to: "2026-01-31")
        XCTAssertTrue(markdown.contains("  - Set 1: 20 kg, 10 reps, RIR 2"), markdown)

        // A barbell lift moved what was typed, so the rankings say nothing more.
        var bench = press
        bench.exerciseName = "Barbell Bench Press"
        bench.movementID = "barbell_bench_press"
        let barbellPDF = AvatarReport.scoped(ownerID: user, data: data(logs: [bench]), partialScores: [:], period: .allTime,
                                            dates: "2026-01-05"..."2026-01-05", today: "2026-01-05").pdfData()
        let barbell = try XCTUnwrap(PDFDocument(data: barbellPDF))
        let barbellPages = (0..<barbell.pageCount).compactMap { barbell.page(at: $0)?.string }
        XCTAssertTrue(barbellPages.contains { $0.contains(language.text("Most trained exercises")) && $0.contains("200 kg") },
                      "the bench press is ranked, at the 200 kg typed")
        XCTAssertFalse(barbellPages.contains { $0.contains(language.text("Each dumbbell and each side counts.")) })
    }

    func testBlankLoadsStayUnknownExceptOnBodyweightMovements() {
        let day = session("2026-08-18")
        let logs = [set(day, "Strict Push-Up", nil, 13), set(day, "Dumbbell Romanian Deadlift", nil, 12),
                    set(day, "Weighted or Feet-Elevated Push-Up", nil, 10, movement: "weighted_push_up")]
        let history = StrengthProgress.exerciseHistory(ownerID: user, sessions: [day], logs: logs)
        let push = history.first { $0.name == "Strict Push-Up" }
        XCTAssertNil(history.first { $0.name.hasPrefix("Weighted") }?.sessions.first?.heaviestSet, "A blank load on a weighted variant is unknown")
        let deadlift = history.first { $0.name.contains("Deadlift") }
        XCTAssertEqual(push?.sessions.first?.heaviestSet?.kg, 0)
        XCTAssertEqual(push?.sessions.first?.bodyweightPushUpSets, 1)
        XCTAssertNil(deadlift?.sessions.first?.heaviestSet)
        XCTAssertTrue(deadlift?.totals.missingVolume ?? false)
    }

    @MainActor
    func testOneDumbbellCountsBothLegsAndOneLoadAcrossTheReport() throws {
        let first = session("2026-10-26"), second = session("2026-11-02")
        let movement = "single_leg_romanian_deadlift"
        let name = "Single-Leg Romanian Deadlift · One Dumbbell"
        let logs = [first, second].map { set($0, name, 10, 10, movement: movement) }
        XCTAssertEqual(WorkoutReceipt.summarize(logs).loadedVolumeKG, 400)
        let legacy = set(first, "Single-Leg Romanian Deadlift", 10, 10, movement: movement)
        let pair = set(second, "Single-Leg Romanian Deadlift · Two Dumbbells", 10, 10, movement: movement)
        XCTAssertEqual(WorkoutReceipt.summarize([pair]).loadedVolumeKG, 400)
        let history = StrengthProgress.exerciseHistory(ownerID: user, sessions: [first, second], logs: logs + [legacy, pair])
        XCTAssertEqual(history.count, 2)
        XCTAssertTrue(history.allSatisfy { $0.sessions.count == 2 })
        let report = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:], sessions: [first, second],
                                  logs: logs, unit: .kilograms, bodyweightBySession: [first.id: 41, second.id: 42])
        let text = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string)
        XCTAssertTrue(text.contains(LanguageState.shared.text("Working leg")), text)
        let heading = LanguageState.shared.text(name).components(separatedBy: " · ")
        XCTAssertTrue(heading.allSatisfy { text.contains($0) }, text)
        XCTAssertTrue(text.contains("51 kg") && text.contains("52 kg"), text)
        XCTAssertFalse(text.contains("2 × 10 kg"), text)
    }

    func testBilateralAndSingleLegDeadliftsStayDistinctVariants() {
        let first = session("2026-09-21"), second = session("2026-10-26")
        let logs = [set(first, "Dumbbell Romanian Deadlift", 16, 10, movement: "dumbbell_romanian_deadlift"),
                    set(second, "Single-Leg Romanian Deadlift", 10, 10, movement: "single_leg_romanian_deadlift")]
        let families = StrengthProgress.rankedFamilies(StrengthProgress.exerciseHistory(ownerID: user, sessions: [first, second], logs: logs))
        XCTAssertEqual(families.count, 1)
        XCTAssertEqual(Set(families[0].variants.map(\.key)), ["movement:dumbbell_romanian_deadlift", "movement:single_leg_romanian_deadlift"])
    }

    func testAReceiptWithoutAMovementIDJoinsTheSameNamedExercise() {
        let early = session("2026-07-28"), later = session("2026-09-22")
        let logs = [set(early, "Strict Push-Up Max Test", nil, 16), set(later, "Strict Push-Up Max Test", 0, 20, movement: "push_up")]
        let history = StrengthProgress.exerciseHistory(ownerID: user, sessions: [early, later], logs: logs)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.sessionCount, 2)
    }

    func testSessionListShowsAtMostNineSpreadAcrossTheWholeHistory() {
        XCTAssertEqual(AvatarReport.sessionSample(count: 5, limit: 9, keeping: 2), [0, 1, 2, 3, 4])
        let sample = AvatarReport.sessionSample(count: 20, limit: 9, keeping: 5)
        XCTAssertEqual(sample.count, 9)
        XCTAssertEqual(sample.first, 0)
        XCTAssertEqual(sample.last, 19)
        XCTAssertTrue(sample.contains(5), "The record session stays in the list")
        XCTAssertEqual(sample, sample.sorted())
        XCTAssertEqual(Set(sample).count, 9)
        XCTAssertEqual(AvatarReport.sessionSample(count: 400, limit: 9, keeping: 399).last, 399)
    }

    func testASessionBeforeTheFirstWeighInUsesTheNextOneInsideTheReport() {
        let early = session("2026-08-14"), recent = session("2026-11-06")
        var fixture = data()
        fixture.workoutSessions = [early, recent]
        fixture.workoutLogs = [set(early, "Reverse Lunge", 6, 10, movement: "reverse_lunge"),
                               set(recent, "Reverse Lunge", 12, 10, movement: "reverse_lunge")]
        fixture.healthMetrics = [HealthMetric(id: UUID(), userID: user, date: "2026-08-26", weightKG: 41.5),
                                 HealthMetric(id: UUID(), userID: user, date: "2026-11-02", weightKG: 41)]
        let report = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .allTime,
                                         dates: "2026-08-14"..."2026-11-09", today: "2026-11-09")
        XCTAssertNil(report.bodyweightBySession[early.id])
        XCTAssertEqual(report.laterBodyweightBySession[early.id]?.kg, 41.5)
        XCTAssertEqual(report.laterBodyweightBySession[early.id]?.date, "2026-08-26")
        XCTAssertEqual(report.bodyweightBySession[recent.id], 41)
        XCTAssertNil(report.laterBodyweightBySession[recent.id])
        // A weigh-in after the exported period is not evidence for it.
        let short = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .custom,
                                        dates: "2026-08-14"..."2026-08-20", today: "2026-11-09")
        XCTAssertNil(short.laterBodyweightBySession[early.id])
    }

    @MainActor
    func testANewAccountsProfileStartsAtItsFirstEvidence() throws {
        var fixture = data()
        fixture.workoutSessions = [-13, -11, -9, -7, -5, -3, -1, 0].map { session(APEXDateMath.adding(days: $0, to: "2026-11-09")) }
        fixture.workoutLogs = fixture.workoutSessions.map { set($0, "Goblet Squat", 12, 10) }
        fixture.accountCreation = .init(userID: user, date: try XCTUnwrap(APEXDateMath.date(from: "2026-10-27")))
        let profile = TrainingProfile90.summarize(ownerID: user, data: fixture, through: "2026-11-09")
        XCTAssertEqual(profile.from, "2026-10-27")
        XCTAssertEqual(profile.dayCount, 14)
        let weekly = profile.metrics(language: LanguageState.shared).first { $0.key == "Workouts per week" }?.value
        XCTAssertEqual(weekly, 4.0.formatted(.number.locale(LanguageState.shared.language.locale).precision(.fractionLength(0...1))))
        let oneDay = TrainingProfile90.summarize(ownerID: user, data: fixture, from: "2026-11-09", through: "2026-11-09")
        XCTAssertNil(oneDay.metrics(language: LanguageState.shared).first { $0.key == "Workouts per week" })
    }

    // MARK: One series, one rule

    @MainActor
    func testALoadWithoutRepsReachesTheWorkingLegPanelAsItReachesTheChart() throws {
        let language = LanguageState.shared
        let first = session("2026-11-03"), second = session("2026-11-10")
        var cleared = set(second, "Bulgarian Split Squat", 25, 8, movement: "bulgarian_split_squat")
        cleared.reps = nil
        let report = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:], sessions: [first, second],
                                  logs: [set(first, "Bulgarian Split Squat", 20, 8, movement: "bulgarian_split_squat"), cleared],
                                  unit: .kilograms)
        let document = try XCTUnwrap(PDFDocument(data: report.pdfData()))
        let page = try XCTUnwrap((0..<document.pageCount).compactMap { document.page(at: $0) }.first {
            $0.string?.contains(language.text("Working leg")) == true
        })
        let text = try XCTUnwrap(page.string).replacingOccurrences(of: "\n", with: " ")
        // The chart's latest and best is the 25 kg day, so the panel's record cannot be the 20 kg day before it.
        XCTAssertTrue(text.contains(language.text("Personal record").uppercased(with: language.language.locale)), text)
        XCTAssertFalse(text.contains(language.format("%d reps", 8) + " · " + language.dateKey("2026-11-03")), text)
        XCTAssertFalse(text.contains(language.format("%d reps", 0)))
    }

    @MainActor
    func testThePushUpPersonalRecordIsTheHeaviestAddedLoadNotTheHeaviestBody() throws {
        let language = LanguageState.shared
        let first = session("2026-01-05"), second = session("2026-01-12")
        let logs = [set(first, "Strict Push-Up", 10, 8, movement: "push_up"), set(second, "Strict Push-Up", 5, 8, movement: "push_up")]
        let report = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:], sessions: [first, second],
                                  logs: logs, unit: .kilograms, bodyweightBySession: [first.id: 60, second.id: 70], currentBodyweight: 70)
        let text = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string).replacingOccurrences(of: "\n", with: " ")
        let record = " · " + language.text("Personal record")
        // 60 kg of body with 10 kg added is about 45 kg at the hands; 70 kg with 5 kg added is about 47 kg.
        XCTAssertTrue(text.contains("≈ 45 kg") && text.contains("≈ 47 kg"), text)
        XCTAssertTrue(text.contains(language.text("First") + record), "the 10 kg day is the record, as it is on the chart")
        XCTAssertFalse(text.contains(language.text("Latest") + record))
    }

    @MainActor
    func testTheScoreChangeStartsFromTheLastScoreBeforeTheRangeAsTheScreenDoes() throws {
        func score(_ date: String, _ value: Double) -> RPGSnapshot {
            RPGSnapshot(id: UUID(), userID: user, date: date, overall: value, health: value, joint: value,
                        flexibility: value, endurance: value, strength: value, strengthUpper: value, strengthLower: value)
        }
        var fixture = DashboardData()
        fixture.snapshots = [score("2026-11-09", 58), score("2026-11-10", 59), score("2026-12-09", 62)]
        let screen = try XCTUnwrap(AvatarIndex.comparison(in: fixture.snapshots, window: 30))
        XCTAssertEqual(62 - screen.snapshot.overall, 4)
        let report = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .month,
                                         dates: "2026-11-10"..."2026-12-09", today: "2026-12-09")
        let text = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string)
        XCTAssertTrue(text.contains("+4"), text)
        XCTAssertFalse(text.contains("+3"))
        // The earlier score is only where the change is measured from; it is not a score of this period.
        XCTAssertFalse(text.contains(LanguageState.shared.dateKey("2026-11-09")))
        XCTAssertFalse(text.contains("58 / 100"))
    }

    @MainActor
    func testAMacroRingCountsItsDaysOutOfTheDaysThatRecordedIt() throws {
        var fixture = nutritionFixture(days: 10)
        let caloriesOnly = (6..<10).map { APEXDateMath.adding(days: $0, to: "2026-03-01") }
        let kcal = EnergyEngine.targets(profile: try XCTUnwrap(fixture.profile), logs: [], catalog: []).targetCalories
        fixture.loggedMeals.removeAll { caloriesOnly.contains($0.localDate) }
        fixture.dailyLogs = caloriesOnly.map {
            DailyLog(id: UUID(), userID: user, date: $0, kcal: kcal, proteinG: nil, fatG: nil, carbsG: nil, waterL: 0,
                     estimatedTDEE: nil, computedPAL: nil, activityMode: "quick", weightKG: nil)
        }
        let report = AvatarReport.scoped(ownerID: user, data: fixture, partialScores: [:], period: .custom,
                                         dates: "2026-03-01"..."2026-03-10", today: "2026-03-10")
        let nutrition = try XCTUnwrap(report.nutrition)
        let protein = try XCTUnwrap(nutrition.macros.first { $0.kind == .protein })
        XCTAssertEqual(nutrition.loggedDays, 10)
        XCTAssertEqual(protein.onTargetDays + protein.underDays + protein.overDays, 6)
        let language = LanguageState.shared
        let text = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string).replacingOccurrences(of: "\n", with: " ")
        XCTAssertTrue(text.contains(language.format("On target %d of %d days", protein.metDays, 6)), text)
        XCTAssertFalse(text.contains(language.format("On target %d of %d days", protein.metDays, 10)))
    }

    @MainActor
    func testThePDFPrintsPoundsAsTheScreenDoes() throws {
        let first = session("2026-11-03"), second = session("2026-11-10")
        let logs = [set(first, "Dumbbell Curl", 20, 10, movement: "dumbbell_curl"),
                    set(second, "Dumbbell Curl", 22.5, 10, movement: "dumbbell_curl")]
        let report = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:],
                                  sessions: [first, second], logs: logs, unit: .pounds)
        let text = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string)
        let screen = WeightUnit.pounds.format(kilograms: 22.5)
        XCTAssertEqual(screen, "50 lb")
        XCTAssertTrue(text.contains(LanguageState.shared.format("%d reps", 10) + " × " + screen), text)
        XCTAssertFalse(text.contains("49.6") || text.contains("49,6"))
    }

    @MainActor
    func testInPoundsAChangeAndASumAreTheFiguresPrintedBesideThem() throws {
        let first = session("2026-11-03"), second = session("2026-11-10")
        // 21 kg prints 46 lb and 23 kg prints 51 lb, so the change is 5 lb although 2 kg alone rounds to 4.
        // A 70.5 kg body prints 155 lb.
        let logs = [set(first, "Bulgarian Split Squat", 21, 8, movement: "bulgarian_split_squat"),
                    set(second, "Bulgarian Split Squat", 23, 8, movement: "bulgarian_split_squat")]
        let report = AvatarReport(ownerID: user, displayName: "Sample", snapshots: [], partialScores: [:],
                                  sessions: [first, second], logs: logs, unit: .pounds,
                                  bodyweightBySession: [first.id: 70.5, second.id: 70.5])
        let text = try XCTUnwrap(PDFDocument(data: report.pdfData())?.string)
        XCTAssertTrue(text.contains("46 lb") && text.contains("51 lb") && text.contains("155 lb"), text)
        XCTAssertTrue(text.contains("+5 lb"), text)
        XCTAssertFalse(text.contains("+4 lb"), text)
        // Body + both dumbbells: 155 + 2 × 46 = 247 lb, although 112.5 kg alone rounds to 248.
        XCTAssertTrue(text.contains("2 × 46 lb") && text.contains("247 lb"), text)
        XCTAssertFalse(text.contains("248 lb"), text)
    }

    // MARK: Markdown export

    func testTheLastNinetyDaysAreNinetyDays() {
        let range = ExportReport.lastNinetyDays(through: "2026-12-09")
        XCTAssertEqual(range.upperBound, "2026-12-09")
        XCTAssertEqual(APEXDateMath.calendarDaysBetween(from: range.lowerBound, to: range.upperBound) + 1, 90)
    }

    func testABlankLoadIsNotCalledBodyweightAndATimedHoldPrintsItsTime() {
        var squat = log("Barbell Back Squat", set: 1, weight: nil, reps: 8, at: "2026-01-05T10:00:00Z")
        squat.movementID = "barbell_back_squat"
        var plank = log("Plank", set: 1, weight: nil, reps: nil, at: "2026-01-05T10:05:00Z")
        plank.movementID = "plank"
        plank.rir = nil
        plank.durationSeconds = 60
        var pushUp = log("Push-Up", set: 1, weight: nil, reps: 12, at: "2026-01-05T10:10:00Z")
        pushUp.movementID = "push_up"
        let report = ExportReport.build(data(logs: [squat, plank, pushUp]), slug: "main", from: "2026-01-01", to: "2026-01-31")
        XCTAssertTrue(report.contains("  - Set 1: 8 reps, RIR 2"), report)
        XCTAssertTrue(report.contains("  - Set 1: 1 min\n"), report)
        XCTAssertTrue(report.contains("  - Set 1: bodyweight, 12 reps, RIR 2"), report)
        XCTAssertEqual(report.components(separatedBy: "bodyweight").count - 1, 1, "only the push-up is bodyweight work")
    }

    func testAReplayedWorkoutIsListedOnceInTheMarkdown() {
        let original = session("2026-10-30", start: "2026-10-30T20:05:22.981Z", end: "2026-10-30T21:30:00Z")
        let replay = session("2026-10-30", start: "2026-10-30T20:05:22.981Z", end: "2026-10-31T20:27:35Z")
        var fixture = data()
        fixture.workoutSessions = [original, replay]
        fixture.workoutLogs = [original, replay].map { set($0, "Squat", 40, 5) }
        let report = ExportReport.build(fixture, slug: "main", from: "2026-10-01", to: "2026-10-31")
        XCTAssertEqual(report.components(separatedBy: "### 2026-10-30").count - 1, 1, report)
        XCTAssertEqual(report.components(separatedBy: "- 2026-10-30: Legs A").count - 1, 1)
    }
}
