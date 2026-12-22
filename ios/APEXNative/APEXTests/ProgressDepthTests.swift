/*
 * Distance is the variable that quietly ruins a comparison, so the range it
 * accepts and the advice it gives are pinned here rather than left to drift.
 */
import CoreVideo
import XCTest
@testable import APEX

@MainActor
final class ProgressDepthTests: XCTestCase {
    func testCaptureWeightAndExportStatsRespectExplicitChoices() {
        var intent = ProgressCaptureIntent()
        XCTAssertNil(intent.resolvedWeightKG)
        intent.weightKG = " 72,5 "
        XCTAssertEqual(intent.resolvedWeightKG, 72.5)
        for invalid in ["NaN", "-5", "0", "not a weight"] {
            intent.weightKG = invalid
            XCTAssertNil(intent.resolvedWeightKG)
        }
        XCTAssertFalse(ProgressComparison.posterContent(.detailed, includeStats: false).stats)
        XCTAssertTrue(ProgressComparison.posterContent(.detailed, includeStats: true).stats)
        XCTAssertFalse(ProgressComparison.posterContent(.minimal, includeStats: true).stats)
        XCTAssertTrue(ProgressComparison.posterContent(.detailed, includeStats: false).athlete)
    }

    /// The weight typed before the camera opens is today's. A photo picked
    /// from the library and dated another day must not be saved with it.
    func testTodaysWeightIsNotSavedWithAPhotoFromAnotherDay() throws {
        var intent = ProgressCaptureIntent()
        intent.weightKG = "72.5"
        let now = try XCTUnwrap(APEXDateMath.date(from: "2026-11-10"))
        XCTAssertEqual(intent.weightKG(forPhotoTakenAt: nil, now: now), 72.5, "a photo taken now")
        XCTAssertEqual(
            intent.weightKG(forPhotoTakenAt: now.addingTimeInterval(-3_600), now: now), 72.5,
            "a library photo from earlier today"
        )
        XCTAssertNil(
            intent.weightKG(forPhotoTakenAt: try XCTUnwrap(APEXDateMath.date(from: "2026-11-09")), now: now),
            "yesterday's photo was saved with today's weight"
        )
        XCTAssertNil(
            intent.weightKG(forPhotoTakenAt: try XCTUnwrap(APEXDateMath.date(from: "2025-06-14")), now: now),
            "an old baseline was saved with today's weight"
        )
    }

    func testPlacementRangeMatchesAFullBodyFrame() {
        let reading = ProgressDepthAnalyzer()

        reading.update(distance: 2.4, subject: .facingCamera, hasDepth: true)
        XCTAssertTrue(reading.isWellPlaced)
        XCTAssertNil(reading.placementHint, "no advice is needed when the placement is right")

        reading.update(distance: 1.2, subject: .facingCamera, hasDepth: true)
        XCTAssertFalse(reading.isWellPlaced)
        XCTAssertEqual(reading.placementHint, "Step back")

        reading.update(distance: 4.0, subject: .facingCamera, hasDepth: true)
        XCTAssertFalse(reading.isWellPlaced)
        XCTAssertEqual(reading.placementHint, "Step closer")
    }

    /// The boundaries themselves, so a later tweak is deliberate.
    func testRangeBoundariesAreInclusive() {
        let reading = ProgressDepthAnalyzer()
        reading.update(distance: 1.6, subject: .facingCamera, hasDepth: true)
        XCTAssertTrue(reading.isWellPlaced)
        reading.update(distance: 3.2, subject: .facingCamera, hasDepth: true)
        XCTAssertTrue(reading.isWellPlaced)
        reading.update(distance: 3.21, subject: .facingCamera, hasDepth: true)
        XCTAssertFalse(reading.isWellPlaced)
    }

    /// A device with no depth camera must say nothing rather than guess.
    func testNoDepthMeansNoClaim() {
        let reading = ProgressDepthAnalyzer()
        reading.update(distance: nil, subject: .facingAway, hasDepth: false)
        XCTAssertNil(reading.distanceText)
        XCTAssertNil(reading.placementHint)
        XCTAssertFalse(reading.isWellPlaced, "an unknown distance is never well placed")
        XCTAssertEqual(reading.subject, .facingAway, "orientation still reads without depth")
    }

    func testDistanceIsShownInMetresToTwoPlaces() {
        let reading = ProgressDepthAnalyzer()
        reading.update(distance: 2.375, subject: .facingCamera, hasDepth: true)
        XCTAssertEqual(reading.distanceText, "2.38 m")
    }

    /// Facing away is the back pose the feature asks for, so it is a real
    /// state rather than a failure to detect a face.
    func testSubjectLabelsCoverEveryState() {
        XCTAssertEqual(ProgressDepthAnalyzer.Subject.facingAway.label, "Facing away")
        XCTAssertEqual(ProgressDepthAnalyzer.Subject.facingCamera.label, "Facing camera")
        XCTAssertEqual(ProgressDepthAnalyzer.Subject.profile.label, "Profile")
        XCTAssertEqual(ProgressDepthAnalyzer.Subject.none.label, "No subject")
        for subject in [ProgressDepthAnalyzer.Subject.none, .facingCamera, .profile, .facingAway] {
            XCTAssertFalse(subject.systemImage.isEmpty, subject.rawValue)
        }
    }

    /// C11. The camera delivers its frames as the sensor is mounted, on its
    /// side, and Vision is told to turn them upright before it looks for a
    /// person. Its answer is therefore in the upright picture, and has to be
    /// turned back before it is used to read the depth map, which is not
    /// turned. Read unturned, the pill reports the wall beside the person.
    // MARK: What it took to get to a photo

    private let journeyOwner = UUID(uuidString: "5A5A5A5A-0000-4000-8000-00000000A001")!

    private func receipt(_ date: String, finished: String = "T11:00:00Z", programDay: UUID = UUID()) -> WorkoutSession {
        WorkoutSession(id: UUID(), userID: journeyOwner, date: date, programDayID: programDay, isLite: false, isDeload: false,
                       isEventRecovery: false, completed: true, qualityScore: 1, startedAt: date + "T10:00:00Z",
                       completedAt: date + finished, notes: "")
    }

    private func set(_ session: WorkoutSession, _ name: String, kg: Double, reps: Int, skipped: Bool = false) -> WorkoutLog {
        WorkoutLog(id: UUID(), userID: journeyOwner, sessionID: session.id, exerciseID: nil, exerciseName: name, setNumber: 1,
                   weightKG: kg, reps: reps, rir: nil, durationSeconds: nil, skipped: skipped, overrideFlag: false,
                   createdAt: session.date + "T10:15:00Z")
    }

    private func water(_ date: String, litres: Double) -> DailyLog {
        DailyLog(id: UUID(), userID: journeyOwner, date: date, kcal: nil, proteinG: nil, fatG: nil, carbsG: nil, waterL: litres,
                 estimatedTDEE: nil, computedPAL: nil, activityMode: "quick", weightKG: nil)
    }

    /// Squat 60 → 100 → 80, bench 40 → 65, row 30 → 50, and a deadlift done once.
    private func journeyData() -> DashboardData {
        var data = DashboardData.empty
        let first = receipt("2026-09-01"), second = receipt("2026-09-15"), third = receipt("2026-09-29")
        data.workoutSessions = [first, second, third]
        data.workoutLogs = [
            set(first, "Squat", kg: 60, reps: 5), set(first, "Bench press", kg: 40, reps: 5), set(first, "Barbell row", kg: 30, reps: 8),
            set(second, "Squat", kg: 100, reps: 5), set(second, "Bench press", kg: 65, reps: 5),
            set(second, "Barbell row", kg: 50, reps: 8), set(second, "Deadlift", kg: 120, reps: 5),
            set(third, "Squat", kg: 80, reps: 5),
        ]
        data.dailyLogs = [water("2026-09-01", litres: 2.5), water("2026-09-20", litres: 3)]
        data.hydrationEvents = [HydrationEvent(
            id: UUID(), userID: journeyOwner, clientIdempotencyKey: "iphone:journey-1", localDate: "2026-09-15",
            occurredAt: "2026-09-15T08:00:00Z", amountML: 500, kind: .water, paletteToken: "aqua", iconToken: "drop.fill",
            source: .iPhone, healthKitSampleID: nil, createdAt: "2026-09-15T08:00:00Z", updatedAt: "2026-09-15T08:00:00Z")]
        return data
    }

    func testTotalsUpToAPhotoLeaveOutWorkLoggedAfterIt() {
        let data = journeyData()
        let early = ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-14", data: data)
        XCTAssertEqual(early.movedKG, 60 * 5 + 40 * 5 + 30 * 8, "only the first workout was done by then")
        XCTAssertEqual(early.sets, 3)
        XCTAssertEqual(early.reps, 18)
        XCTAssertEqual(early.waterML, 2_500)
        XCTAssertEqual(early.strengthAddedKG, 0)

        let late = ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-29", data: data)
        XCTAssertEqual(late.movedKG, 740 + 500 + 325 + 400 + 600 + 400)
        XCTAssertEqual(late.sets, 8)
        XCTAssertEqual(late.waterML, 2_500 + 500 + 3_000)

        XCTAssertEqual(ProgressPhotoEngine.journey(ownerID: UUID(), through: "2026-09-29", data: data), .init(),
                       "another person's work is never theirs")
    }

    func testAReplayedWorkoutCountsOnceAndASkippedSetNotAtAll() {
        var data = DashboardData.empty
        let day = UUID()
        let done = receipt("2026-09-01", programDay: day)
        // An older client replayed the finished draft: the same performance again under a new id.
        let replay = receipt("2026-09-01", finished: "T11:05:00Z", programDay: day)
        data.workoutSessions = [done, replay]
        data.workoutLogs = [
            set(done, "Squat", kg: 60, reps: 5), set(done, "Squat", kg: 60, reps: 5, skipped: true),
            set(replay, "Squat", kg: 60, reps: 5),
        ]
        let journey = ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-01", data: data)
        XCTAssertEqual(journey.movedKG, 300)
        XCTAssertEqual(journey.sets, 1)
        XCTAssertEqual(journey.reps, 5)
    }

    func testARunTheWatchAlsoRecordedAddsItsDistanceOnce() {
        var data = DashboardData.empty
        let run = OrbitRunRecord(
            id: UUID(), userID: journeyOwner, clientIdempotencyKey: "run-journey", localDate: "2026-09-11",
            startedAt: "2026-09-11T12:00:00Z", endedAt: "2026-09-11T12:40:00Z", mission: "easy_run", routeID: nil,
            campaignSessionID: nil, shoeID: nil, samples: [], pauses: [], manualLapsM: [],
            metrics: ["distance_m": .number(5_000), "moving_s": .number(2_400)], checkIn: [:],
            nutritionAdjustmentAppliedAt: nil, status: "completed", createdAt: "", updatedAt: "")
        data.orbitRuns = [run]
        data.importedActivities = [
            ImportedActivity(id: APEXStableID.orbitStandInID(runID: run.id, userID: journeyOwner), userID: journeyOwner,
                             date: run.localDate, kind: "endurance", activity: "APEX Orbit: easy run", durationMinutes: 40,
                             source: "APEX Orbit"),
            ImportedActivity(id: UUID(), userID: journeyOwner, date: run.localDate, kind: "endurance", activity: "Running",
                             durationMinutes: 40, source: "Apple Watch", healthKitWorkoutID: UUID(),
                             startedAt: "2026-09-11T12:00:30Z", endedAt: "2026-09-11T12:40:00Z",
                             workoutNameKey: "health.workout.outdoor_run", distanceKM: 5,
                             sourceBundleIdentifier: "com.apple.health"),
        ]
        XCTAssertEqual(ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-30", data: data).distanceKM,
                       5, accuracy: 0.001)
        XCTAssertEqual(ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-10", data: data).distanceKM, 0)
    }

    private func walk(_ date: String, km: Double) -> ImportedActivity {
        ImportedActivity(id: UUID(), userID: journeyOwner, date: date, kind: "endurance", activity: "Walking",
                         durationMinutes: 50, source: "Apple Watch", healthKitWorkoutID: UUID(),
                         startedAt: date + "T07:00:00Z", endedAt: date + "T07:50:00Z",
                         workoutNameKey: "health.workout.outdoor_walk", distanceKM: km,
                         sourceBundleIdentifier: "com.apple.health")
    }

    /// Noon on the phone's own clock, so the day is the same one everywhere.
    private func noon(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try XCTUnwrap(Calendar.apexGregorian.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
    }

    private func joinedOnTheFirstOfSeptember() throws -> DashboardData.AccountCreation {
        .init(userID: journeyOwner, date: try noon(2026, 9, 1))
    }

    /// Apple Health hands over every walk it holds on the first sync, years before the account existed.
    func testAWatchWalkFromBeforeThePersonJoinedAddsNoDistance() throws {
        var data = DashboardData.empty
        data.accountCreation = try joinedOnTheFirstOfSeptember()
        data.importedActivities = [walk("2024-05-03", km: 6), walk("2026-08-31", km: 4)]
        XCTAssertEqual(ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-30", data: data).distanceKM, 0,
                       "walks from before the person joined were counted")
    }

    func testAWatchWalkOnTheDayThePersonJoinedCounts() throws {
        var data = DashboardData.empty
        data.accountCreation = try joinedOnTheFirstOfSeptember()
        data.importedActivities = [walk("2026-08-31", km: 4), walk("2026-09-01", km: 5), walk("2026-09-20", km: 3)]
        XCTAssertEqual(ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-30", data: data).distanceKM,
                       8, accuracy: 0.001)
    }

    /// What the person typed into the app is theirs whatever day they gave it.
    func testADistanceTypedIntoASetBeforeThePersonJoinedStillCounts() throws {
        var data = DashboardData.empty
        data.accountCreation = try joinedOnTheFirstOfSeptember()
        let backfilled = receipt("2026-08-20")
        var rowed = set(backfilled, "Rowing", kg: 0, reps: 0)
        rowed.weightKG = nil
        rowed.reps = nil
        rowed.distanceMeters = 2_000
        data.workoutSessions = [backfilled]
        data.workoutLogs = [rowed]
        XCTAssertEqual(ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-30", data: data).distanceKM,
                       2, accuracy: 0.001)
    }

    /// A photo's date on the comparison and the card is in the person's language, not English beside German labels.
    func testAPhotosDateIsWrittenInThePersonsLanguage() throws {
        let photo = ProgressPhoto(
            id: UUID(), userID: journeyOwner, localDate: "2026-05-04",
            capturedAt: try noon(2026, 5, 4).ISO8601Format(), pose: "front",
            storagePath: "a", thumbnailPath: "b", width: 3, height: 4, aspectRatio: 0.75, cropX: 0.5, cropY: 0.5,
            cropScale: 1, referencePhotoID: nil, weightKG: nil, note: "", clientIdempotencyKey: "moment")
        let english = ProgressPhotoEngine.moment(photo, language: .english)
        XCTAssertTrue(english.contains("4 May 2026"), english)
        let german = ProgressPhotoEngine.moment(photo, language: .german)
        XCTAssertTrue(german.contains("Mai"), german)
        XCTAssertFalse(german.contains(" at "), german)
        let japanese = ProgressPhotoEngine.moment(photo, language: .japanese)
        XCTAssertTrue(japanese.contains("5月"), japanese)
    }

    func testStrengthAddedIsEachLiftsBestOverItsFirstAndNeverFalls() throws {
        let data = journeyData()
        let journey = ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-29", data: data)
        XCTAssertEqual(journey.strengthAddedKG, 85, "squat +40, bench +25, row +20; the squat's lower last load takes nothing back")
        XCTAssertEqual(journey.liftsGained, 3, "a deadlift done once adds nothing")
        let biggest = try XCTUnwrap(journey.biggestGain)
        XCTAssertEqual(biggest.name, "Squat")
        XCTAssertEqual(biggest.kg, 40)

        // Each lift's figure is the strength panel's Best working load minus its First load.
        for lift in StrengthProgress.exerciseHistory(ownerID: journeyOwner, sessions: data.workoutSessions, logs: data.workoutLogs) {
            let expected = ["Squat": 40.0, "Bench press": 25, "Barbell row": 20, "Deadlift": 0][lift.name]
            XCTAssertEqual(journey.gains[lift.key]?.kg, try XCTUnwrap(expected, lift.name), lift.name)
        }
    }

    func testEachComparedDifferenceIsTheLaterTotalMinusTheEarlier() {
        let data = journeyData()
        let earlier = ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-01", data: data)
        let later = ProgressPhotoEngine.journey(ownerID: journeyOwner, through: "2026-09-29", data: data)
        let between = later - earlier
        XCTAssertEqual(between.movedKG, 2_225)
        XCTAssertEqual(between.sets, 5)
        XCTAssertEqual(between.reps, 28)
        XCTAssertEqual(between.waterML, 3_500)
        XCTAssertEqual(between.strengthAddedKG, 85)
        XCTAssertEqual(between.liftsGained, 3)
        XCTAssertEqual(between.biggestGain?.name, "Squat")
        for (key, gain) in later.gains {
            XCTAssertEqual(between.gains[key]?.kg, gain.kg - (earlier.gains[key]?.kg ?? 0), gain.name)
        }
    }

    func testAZeroTotalIsHidden() {
        let language = LanguageState.shared
        let previous = language.language
        language.language = .english
        defer { language.language = previous }
        XCTAssertEqual(ProgressPhotoEngine.Journey().figures(.init(), language: language), [])
        var onlyHolds = ProgressPhotoEngine.Journey()
        onlyHolds.sets = 3
        XCTAssertEqual(onlyHolds.figures(.init(), language: language).map(\.kind), [.sets],
                       "timed holds are sets without reps, and nothing else was done")
        XCTAssertEqual(ProgressPhotoEngine.Journey().figures(.init(), language: language, days: 0), [])
        XCTAssertEqual(ProgressPhotoEngine.Journey().figures(.init(), language: language, days: 74).map(\.value),
                       ["74"])
    }

    func testPoundsAndMilesWhenThePersonUsesThemAndTonnesFromAThousandKilograms() throws {
        let language = LanguageState.shared
        let previous = language.language
        language.language = .english
        defer { language.language = previous }
        let nbsp = "\u{00A0}"
        func value(_ journey: ProgressPhotoEngine.Journey, _ kind: ProgressPhotoEngine.Journey.Figure.Kind,
                   _ units: ProgressPhotoEngine.Journey.Units = .init()) -> String? {
            journey.figures(units, language: language).first { $0.kind == kind }?.value
        }
        var journey = ProgressPhotoEngine.Journey()
        journey.movedKG = 999
        XCTAssertEqual(value(journey, .moved), "999" + nbsp + "kg")
        journey.movedKG = 1_000
        XCTAssertEqual(value(journey, .moved), "1" + nbsp + "t")
        journey.movedKG = 12_440
        XCTAssertEqual(value(journey, .moved), "12.4" + nbsp + "t")
        journey.movedKG = 212_300
        XCTAssertEqual(value(journey, .moved), "212" + nbsp + "t")

        journey.distanceKM = 16.0934
        journey.waterML = 3_785
        journey.gains = ["squat": .init(name: "Squat", kg: 40), "bench": .init(name: "Bench press", kg: 20)]
        XCTAssertEqual(value(journey, .distance), "16.1" + nbsp + "km")
        XCTAssertEqual(value(journey, .water), "3.8" + nbsp + "L")
        XCTAssertEqual(value(journey, .strength), "+60" + nbsp + "kg")

        let imperial = ProgressPhotoEngine.Journey.Units(weight: .pounds, miles: true, gallons: true)
        XCTAssertEqual(value(journey, .moved, imperial), "468,041" + nbsp + "lb")
        XCTAssertEqual(value(journey, .distance, imperial), "10" + nbsp + "mi")
        XCTAssertEqual(value(journey, .water, imperial), "1" + nbsp + "gal")
        XCTAssertEqual(value(journey, .strength, imperial), "+132" + nbsp + "lb")
        let strength = try XCTUnwrap(journey.figures(imperial, language: language).first { $0.kind == .strength })
        XCTAssertEqual(strength.caption, "across 2 lifts")
        XCTAssertEqual(strength.detail, "Biggest: Squat +88" + nbsp + "lb")
        XCTAssertFalse(strength.spoken.isEmpty)
    }

    func testDistanceIsReadFromThePersonNotTheWallBesideThem() throws {
        let width = 64, height = 48
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, width, height, kCVPixelFormatType_DepthFloat32,
            [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &buffer
        )
        let map = try XCTUnwrap(buffer)

        /* A person two metres away, left of centre and low in the upright
           picture: 15 to 45 percent across, 45 to 95 percent of the way
           down. Off centre both ways, so a box read mirrored or upside down
           lands on the wall. Upright x runs down the map's rows and upright
           y, from the top, along its columns, so they fill rows 15 to 45
           percent and columns 45 to 95 percent. Everything else is a wall
           at 3.2 metres. */
        CVPixelBufferLockBaseAddress(map, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(map))
        let rowBytes = CVPixelBufferGetBytesPerRow(map)
        for row in 0..<height {
            let values = base.advanced(by: row * rowBytes).assumingMemoryBound(to: Float32.self)
            for column in 0..<width {
                let onPerson = (Int(0.15 * 48)..<Int(0.45 * 48)).contains(row)
                    && (Int(0.45 * 64)..<Int(0.95 * 64)).contains(column)
                values[column] = onPerson ? 2.0 : 3.2
            }
        }
        CVPixelBufferUnlockBaseAddress(map, [])

        /* Vision's box for that person: bottom-left origin, upright, so the
           5 to 55 percent it gives is measured up from the floor. */
        let person = CGRect(x: 0.15, y: 0.05, width: 0.30, height: 0.50)
        let distance = try XCTUnwrap(ProgressFrameAnalyzer.medianDepth(in: map, region: person))
        XCTAssertEqual(distance, 2.0, accuracy: 0.01, "the pill read the wall, not the person")

        /* With nobody found, the middle of the frame is read either way up. */
        XCTAssertEqual(try XCTUnwrap(ProgressFrameAnalyzer.medianDepth(in: map, region: nil)), 3.2, accuracy: 0.01)
    }
}
