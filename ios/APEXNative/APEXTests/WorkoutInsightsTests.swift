import XCTest
@testable import APEX

final class WorkoutInsightsTests: XCTestCase {
    private let ownerID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let otherID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

    private func session(
        id: UUID = UUID(),
        ownerID: UUID? = nil,
        date: String = "2026-08-29",
        completed: Bool = true,
        startedAt: String? = "2026-08-29T10:00:00.000Z",
        completedAt: String? = "2026-08-29T11:00:00.000Z"
    ) -> WorkoutSession {
        WorkoutSession(
            id: id,
            userID: ownerID ?? self.ownerID,
            date: date,
            programDayID: UUID(),
            isLite: false,
            isDeload: false,
            isEventRecovery: false,
            completed: completed,
            qualityScore: 1,
            startedAt: startedAt,
            completedAt: completedAt,
            notes: ""
        )
    }

    private func log(
        sessionID: UUID,
        ownerID: UUID? = nil,
        set: Int = 1,
        weight: Double? = 50,
        reps: Int? = 10,
        duration: Int? = nil,
        skipped: Bool = false
    ) -> WorkoutLog {
        WorkoutLog(
            id: UUID(),
            userID: ownerID ?? self.ownerID,
            sessionID: sessionID,
            exerciseID: nil,
            exerciseName: "Squat",
            setNumber: set,
            weightKG: weight,
            reps: reps,
            rir: nil,
            durationSeconds: duration,
            skipped: skipped,
            overrideFlag: false,
            createdAt: "2026-08-29T10:15:00.000Z"
        )
    }

    private func activity(
        id: UUID = UUID(),
        ownerID: UUID? = nil,
        date: String = "2026-08-29",
        duration: Int = 58,
        energy: Double? = nil,
        distance: Double? = nil,
        bundleID: String = "com.apple.health",
        linkedSessionID: UUID? = nil,
        hiddenAt: String? = nil
    ) -> ImportedActivity {
        ImportedActivity(
            id: id,
            userID: ownerID ?? self.ownerID,
            date: date,
            kind: "strength",
            activity: "Traditional Strength Training",
            durationMinutes: duration,
            source: "Apple Watch",
            distanceKM: distance,
            activeEnergyKcal: energy,
            sourceBundleIdentifier: bundleID,
            apexWorkoutSessionID: linkedSessionID,
            hiddenAt: hiddenAt
        )
    }

    func testTrainingProfileMatchesWorkingLoadsAtTheSameRepsAndIgnoresForeignAndUnfinishedWork() {
        var data = DashboardData.empty
        let older = session(date: "2026-08-11"), recent = session(date: "2026-10-25")
        let latest = session(date: "2026-11-08"), outside = session(date: "2026-08-10")
        let future = session(date: "2026-11-09"), unfinished = session(completed: false)
        data.workoutSessions = [older, recent, latest, outside, future, unfinished]
        func squat(_ workout: WorkoutSession, _ kg: Double, _ reps: Int) -> WorkoutLog {
            var row = log(sessionID: workout.id, weight: kg, reps: reps)
            row.movementID = "barbell_back_squat"
            row.exerciseName = "Barbell Back Squat"
            return row
        }
        let current = squat(recent, 60, 8)
        data.workoutLogs = [squat(older, 40, 8), squat(older, 100, 1), current, current,
                            squat(latest, 70, 8), squat(latest, 55, 20), squat(unfinished, 99, 8),
                            squat(outside, 150, 8), squat(future, 160, 8), log(sessionID: recent.id, ownerID: otherID)]
        let profile = TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-08")
        XCTAssertEqual(profile.from, "2026-08-11")
        XCTAssertEqual(profile.category, "Resistance-focused")
        XCTAssertEqual(profile.athleteTitle, "Strength athlete")
        var growthProfile = profile
        growthProfile.muscleGrowthGoal = true
        XCTAssertEqual(growthProfile.athleteTitle, "Bodybuilder")
        XCTAssertEqual(profile.classifiedWorkouts, 3)
        XCTAssertEqual(profile.counts[.resistance], 3)
        XCTAssertEqual(profile.recentMedianReps, 18)
        XCTAssertEqual(profile.matchedLoad?.reps, 8)
        XCTAssertEqual(profile.matchedLoad?.earlierKG, 40)
        XCTAssertEqual(profile.matchedLoad?.recentKG, 65)
    }

    func testTrainingProfileCountsLinkedAndDuplicateRunsOnceAndKeepsYogaInMixedSessions() {
        var data = DashboardData.empty
        let workout = session(date: "2026-11-08")
        data.workoutSessions = [workout]
        var yoga = log(sessionID: workout.id, weight: nil, reps: nil, duration: 60)
        yoga.movementID = "pigeon_pose"
        yoga.exerciseName = "Pigeon Pose"
        data.workoutLogs = [yoga]
        let healthID = UUID()
        func running(_ linked: UUID?) -> ImportedActivity {
            ImportedActivity(id: UUID(), userID: ownerID, date: workout.date, kind: "endurance",
                             activity: "Laufen", durationMinutes: 35, source: "Apple Watch",
                             healthKitWorkoutID: healthID, startedAt: "2026-11-08T09:00:00Z",
                             workoutNameKey: "health.workout.outdoor_run", apexWorkoutSessionID: linked)
        }
        data.importedActivities = [running(nil), running(workout.id),
                                   ImportedActivity(id: UUID(), userID: ownerID, date: workout.date, kind: "mobility",
                                                    activity: "Other", durationMinutes: 60, source: "Apple Watch")]
        func orbit(_ hour: String) -> OrbitRunRecord {
            OrbitRunRecord(id: UUID(), userID: ownerID, clientIdempotencyKey: hour, localDate: workout.date,
                           startedAt: "2026-11-08T" + hour + ":00:25Z", endedAt: "2026-11-08T" + hour + ":40:00Z",
                           mission: "easy", routeID: nil, campaignSessionID: nil, shoeID: nil, samples: [], pauses: [],
                           manualLapsM: [], metrics: ["distance_m": .number(5_000)], checkIn: [:],
                           nutritionAdjustmentAppliedAt: nil, status: "completed", createdAt: "", updatedAt: "")
        }
        data.orbitRuns = [orbit("09"), orbit("14"), orbit("14")]
        let limited = TrainingProfile90.summarize(ownerID: ownerID, data: data, through: workout.date)
        XCTAssertEqual(limited.category, "Limited history")
        XCTAssertEqual(limited.athleteTitle, "Building your baseline")
        XCTAssertEqual(limited.classifiedWorkouts, 2)
        XCTAssertEqual(limited.runs, 2)
        XCTAssertEqual(limited.counts[.mobility], 1)
        XCTAssertNil(limited.recentMedianReps)
        data.orbitRuns.append(orbit("18"))
        let runningProfile = TrainingProfile90.summarize(ownerID: ownerID, data: data, through: workout.date)
        XCTAssertEqual(runningProfile.category, "Running-focused")
        XCTAssertEqual(runningProfile.classifiedWorkouts, 3)
        XCTAssertEqual(runningProfile.counts[.cardio], 3)
        XCTAssertEqual(runningProfile.note, "Mixed workouts can count in more than one category.")
    }

    private func orbitRun(day: Int, hour: Int = 12, distance: Double = 5_000) -> OrbitRunRecord {
        let date = String(format: "2026-11-%02d", day)
        return OrbitRunRecord(id: UUID(), userID: ownerID, clientIdempotencyKey: "run-\(day)-\(hour)", localDate: date,
                              startedAt: "\(date)T\(hour):00:00Z", endedAt: "\(date)T\(hour):40:00Z",
                              mission: "easy_run", routeID: nil, campaignSessionID: nil, shoeID: nil, samples: [], pauses: [],
                              manualLapsM: [], metrics: ["distance_m": .number(distance), "moving_s": .number(2_400)],
                              checkIn: [:], nutritionAdjustmentAppliedAt: nil, status: "completed", createdAt: "", updatedAt: "")
    }

    /// The row saved beside an Orbit run so Workout insights sees it. The iPhone and the website name it differently.
    private func orbitStandIn(_ run: OrbitRunRecord, fromWebsite: Bool = false) -> ImportedActivity {
        let key = run.id.uuidString.lowercased()
        return ImportedActivity(
            id: fromWebsite
                ? APEXStableID.scopedUUID(namespace: "imported-activity:orbit:" + key, date: run.localDate, userID: ownerID)
                : APEXStableID.orbitStandInID(runID: run.id, userID: ownerID),
            userID: ownerID, date: run.localDate, kind: "endurance", activity: "APEX Orbit: easy run",
            durationMinutes: 40, source: "APEX Orbit")
    }

    func testAnOrbitRunAndItsStandInRowAreOneWorkoutInTheTrainingProfile() {
        var data = DashboardData.empty
        let runs = (1...10).map { orbitRun(day: $0) }
        data.orbitRuns = runs
        data.importedActivities = runs.enumerated().map { orbitStandIn($1, fromWebsite: $0.isMultiple(of: 2)) }
        let profile = TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-10")
        XCTAssertEqual(profile.classifiedWorkouts, 10, "Ten runs are ten workouts, not twenty.")
        XCTAssertEqual(profile.counts[.cardio], 10)
        XCTAssertEqual(profile.runs, 10)

        // The Watch recorded the same run: still one workout, counted from the recording.
        let watched = orbitRun(day: 11)
        data.orbitRuns = [watched]
        data.importedActivities = [
            orbitStandIn(watched),
            ImportedActivity(id: UUID(), userID: ownerID, date: watched.localDate, kind: "endurance", activity: "Running",
                             durationMinutes: 40, source: "Apple Watch", healthKitWorkoutID: UUID(),
                             startedAt: "2026-11-11T12:00:30Z", endedAt: "2026-11-11T12:40:00Z",
                             workoutNameKey: "health.workout.outdoor_run", sourceBundleIdentifier: "com.apple.health"),
        ]
        let withWatch = TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-11")
        XCTAssertEqual(withWatch.classifiedWorkouts, 1)
        XCTAssertEqual(withWatch.runs, 1)

        // Nothing that counted before stops counting: a run with no distance, and a stand-in whose run was deleted.
        let still = orbitRun(day: 12, distance: 0)
        data.orbitRuns = [still]
        data.importedActivities = [orbitStandIn(still), orbitStandIn(orbitRun(day: 13))]
        let kept = TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-13")
        XCTAssertEqual(kept.classifiedWorkouts, 2)
        XCTAssertEqual(kept.counts[.cardio], 2)
        XCTAssertEqual(kept.runs, 0)
    }

    @MainActor
    func testAnOrbitRunsDistanceReachesWorkoutInsights() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.importedActivities = []
        app.data = data
        let operation = try XCTUnwrap(app.accountOperationLease())
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = (0...11).map { index in
            OrbitLocationSample(latitude: 47.0, longitude: 8.0 + Double(index) * 0.00132, altitude: 430,
                                horizontalAccuracy: 5, timestamp: start.addingTimeInterval(Double(index) * 60))
        }
        let saved = try await app.saveOrbitRun(
            ownerID: owner, mission: "easy_run", startedAt: start, endedAt: start.addingTimeInterval(660),
            samples: samples, distanceM: 1_100, movingSeconds: 660, operation: operation)
        let run = try XCTUnwrap(saved)
        let kilometres = try XCTUnwrap(run.metrics["distance_m"]?.numberValue) / 1_000
        XCTAssertGreaterThan(kilometres, 1)

        let summary = WorkoutInsights.summarize(ownerID: owner, from: run.localDate, to: run.localDate, sessions: [],
                                                logs: [], importedActivities: app.data.importedActivities,
                                                orbitRuns: app.data.orbitRuns)
        XCTAssertEqual(summary.workouts, 1)
        XCTAssertEqual(try XCTUnwrap(summary.distanceKM, "A run shows no distance in Workout insights."), kilometres, accuracy: 0.0001)
    }

    private func local(day: Int, hour: Int, minute: Int = 0) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    /// A Watch recording of strength work, dated by the day it started as the Health import dates it.
    private func watchRecording(from start: Date, to end: Date) -> ImportedActivity {
        ImportedActivity(
            id: UUID(), userID: ownerID, date: start.apexDateKey, kind: "strength",
            activity: "Traditional Strength Training", durationMinutes: Int(end.timeIntervalSince(start) / 60),
            source: "Apple Watch", healthKitWorkoutID: UUID(), startedAt: start.ISO8601Format(), endedAt: end.ISO8601Format(),
            workoutNameKey: "health.workout.traditional_strength_training", sourceBundleIdentifier: "com.apple.health")
    }

    func testAnOrbitRunItsStandInAndItsWatchRecordingAreOneWorkoutInInsightsAndTheAvatarScore() throws {
        let run = orbitRun(day: 11)
        // Stored without a distance, as every stand-in is.
        let standIn = orbitStandIn(run)
        let watch = ImportedActivity(
            id: UUID(), userID: ownerID, date: run.localDate, kind: "endurance", activity: "Running", durationMinutes: 40,
            source: "Apple Watch", healthKitWorkoutID: UUID(), startedAt: "2026-11-11T12:00:30Z", endedAt: "2026-11-11T12:40:00Z",
            workoutNameKey: "health.workout.outdoor_run", distanceKM: 5, sourceBundleIdentifier: "com.apple.health")
        func insights(_ rows: [ImportedActivity]) -> WorkoutInsights.Summary {
            WorkoutInsights.summarize(ownerID: ownerID, from: run.localDate, to: run.localDate, sessions: [], logs: [],
                                      importedActivities: rows, orbitRuns: [run])
        }
        XCTAssertEqual(insights([standIn]).workouts, 1)
        XCTAssertEqual(insights([standIn]).distanceKM, 5, "A run saved by any build or by the website shows its distance.")

        let both = insights([standIn, watch])
        XCTAssertEqual(both.workouts, 1, "The run and the Watch's recording of it are one workout.")
        XCTAssertEqual(both.durationMinutes, 40)
        XCTAssertEqual(both.distanceKM, 5)

        var data = APEXDebugFixture.dashboard(userID: ownerID)
        data.workoutSessions = []
        data.workoutLogs = []
        data.orbitRuns = [run]
        data.importedActivities = [standIn, watch]
        XCTAssertEqual(try XCTUnwrap(FitnessBrainService.engineInput(from: data)).importedActivities.count, 1)
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: ownerID, data: data, through: run.localDate).classifiedWorkouts, 1)
    }

    func testAPlanDayDoneADayLateIsOneWorkoutForTheAvatarScoreToo() throws {
        let start = local(day: 3, hour: 12), end = local(day: 3, hour: 12, minute: 45)
        let monday = session(date: "2026-11-02", startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        var data = APEXDebugFixture.dashboard(userID: ownerID)
        data.workoutSessions = [monday]
        data.workoutLogs = [log(sessionID: monday.id)]
        data.importedActivities = [watchRecording(from: start.addingTimeInterval(-600), to: end)]
        data.orbitRuns = []
        let fed = try XCTUnwrap(FitnessBrainService.engineInput(from: data)).importedActivities
        XCTAssertTrue(fed.isEmpty, "The recording is Monday's workout, as Insights and the profile read it.")
    }

    func testAWorkoutTheWatchAlsoRecordedCountsOnce() throws {
        // Monday's plan day, done on Tuesday with the Watch started ten minutes early: one active day, 45 minutes.
        let start = local(day: 3, hour: 12), end = local(day: 3, hour: 12, minute: 45)
        let monday = session(date: "2026-11-02", startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        var data = APEXDebugFixture.dashboard(userID: ownerID)
        data.profile?.baselineDate = "2026-11-01"
        data.orbitRuns = []
        func health(sessions: [WorkoutSession], recordings: [ImportedActivity]) throws -> Double {
            data.workoutSessions = sessions
            data.workoutLogs = sessions.map { log(sessionID: $0.id) }
            data.importedActivities = recordings
            var input = try XCTUnwrap(FitnessBrainService.engineInput(from: data))
            input.rulesFrom = "2026-11-01"
            return try XCTUnwrap(FitnessBrainEngine.compute(input, throughDate: "2026-11-08").snapshots.last).health
        }
        let once = try health(sessions: [monday], recordings: [])
        XCTAssertGreaterThan(once, try health(sessions: [], recordings: []), "the workout moves Health")
        XCTAssertEqual(try health(sessions: [monday], recordings: [watchRecording(from: start.addingTimeInterval(-600), to: end)]), once)
    }

    func testAHoldsOnlyWorkoutAndItsWatchRecordingAreOneWorkoutInInsightsAsInTheProfile() {
        let start = local(day: 3, hour: 12), end = local(day: 3, hour: 12, minute: 30)
        let holds = session(date: "2026-11-03", startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        var plank = log(sessionID: holds.id, weight: nil, reps: nil, duration: 60)
        plank.exerciseName = "Plank"
        plank.movementID = "plank"
        let watch = watchRecording(from: start, to: end)
        var data = DashboardData.empty
        data.workoutSessions = [holds]
        data.workoutLogs = [plank]
        data.importedActivities = [watch]
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-07").classifiedWorkouts, 1)
        let week = WorkoutInsights.summarize(ownerID: ownerID, from: "2026-11-01", to: "2026-11-07", sessions: [holds],
                                             logs: [plank], importedActivities: [watch])
        XCTAssertEqual(week.workouts, 1, "Holds are strength work: the recording is this workout, not a second one.")
    }

    func testAWorkoutFiledUnderAnotherDayThanItWasDoneIsOneWorkoutBesideItsWatchRecording() {
        // Monday's plan day, done on Tuesday with the Watch on.
        let start = local(day: 3, hour: 12), end = local(day: 3, hour: 12, minute: 45)
        let monday = session(date: "2026-11-02", startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        let watch = watchRecording(from: start, to: end)
        XCTAssertEqual(watch.date, "2026-11-03")
        let logs = [log(sessionID: monday.id)]
        func insights(_ from: String, _ to: String, _ sessions: [WorkoutSession], _ recordings: [ImportedActivity]) -> WorkoutInsights.Summary {
            WorkoutInsights.summarize(ownerID: ownerID, from: from, to: to, sessions: sessions,
                                      logs: sessions.map { log(sessionID: $0.id) }, importedActivities: recordings)
        }
        let week = insights("2026-11-01", "2026-11-07", [monday], [watch])
        XCTAssertEqual(week.workouts, 1, "One workout, not the session and its recording.")
        XCTAssertEqual(week.durationMinutes, 45)
        XCTAssertEqual(week.activeDays, 1)
        // It is Monday's workout whichever days are asked for, so two ranges never count it twice between them.
        XCTAssertEqual(insights("2026-11-02", "2026-11-02", [monday], [watch]).workouts, 1)
        XCTAssertEqual(insights("2026-11-03", "2026-11-03", [monday], [watch]).workouts, 0)

        var data = DashboardData.empty
        data.workoutSessions = [monday]
        data.workoutLogs = logs
        data.importedActivities = [watch]
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-07").classifiedWorkouts, 1)
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: ownerID, data: data, from: "2026-11-03", through: "2026-11-07")
            .classifiedWorkouts, 0, "Asked from Tuesday on, the recording is still Monday's workout.")
        XCTAssertEqual(
            WearableWorkoutLinking.automaticLinks(sessions: [monday], activities: [watch], ownerID: ownerID)
                .map(\.apexWorkoutSessionID), [monday.id], "Finishing it links the recording, as on a same-day workout.")

        // A workout that runs past midnight is filed under the day it ended and recorded under the day it began.
        let lateStart = local(day: 5, hour: 23, minute: 30), lateEnd = local(day: 6, hour: 0, minute: 15)
        let late = session(date: "2026-11-06", startedAt: lateStart.ISO8601Format(), completedAt: lateEnd.ISO8601Format())
        let lateWatch = watchRecording(from: lateStart, to: lateEnd)
        XCTAssertEqual(lateWatch.date, "2026-11-05")
        let night = insights("2026-11-01", "2026-11-07", [late], [lateWatch])
        XCTAssertEqual(night.workouts, 1)
        XCTAssertEqual(night.durationMinutes, 45)

        // A quick log has no start time, so nothing says when it happened: it is never paired by guesswork.
        let quick = session(date: "2026-11-02", startedAt: nil, completedAt: end.ISO8601Format())
        XCTAssertEqual(insights("2026-11-01", "2026-11-07", [quick], [watch]).workouts, 2)
        XCTAssertTrue(WearableWorkoutLinking.automaticLinks(sessions: [quick], activities: [watch], ownerID: ownerID).isEmpty)
    }

    func testAReplayedWorkoutIsComparedOnceBetweenTwoPhotos() {
        let day = UUID()
        func receipt(_ date: String, finished: String, owner: UUID? = nil) -> WorkoutSession {
            WorkoutSession(id: UUID(), userID: owner ?? ownerID, date: date, programDayID: day, isLite: false, isDeload: false,
                           isEventRecovery: false, completed: true, qualityScore: 1, startedAt: date + "T10:00:00Z",
                           completedAt: date + finished, notes: "")
        }
        let first = receipt("2026-08-01", finished: "T11:00:00Z"), second = receipt("2026-08-29", finished: "T11:00:00Z")
        // An older client replayed the finished draft: the same performance again under a new id.
        let replay = receipt("2026-08-29", finished: "T11:05:00Z")
        let sessions = [first, second, replay, receipt("2026-08-15", finished: "T11:00:00Z", owner: otherID)]
        let logs = [log(sessionID: first.id, weight: 50), log(sessionID: second.id, weight: 60), log(sessionID: replay.id, weight: 60)]
        let shared = WorkoutInsights.summarize(ownerID: ownerID, from: "2026-08-01", to: "2026-08-29", sessions: sessions,
                                               logs: logs, importedActivities: [])
        XCTAssertEqual(shared.workouts, 2)
        let strength = ProgressComparison.strength(sessions: sessions.filter { $0.userID == ownerID }, logs: logs,
                                                   firstDate: "2026-08-01", secondDate: "2026-08-29")
        XCTAssertEqual(strength.loadedSets, shared.sets, "The comparison counts the sets Insights counts.")
        XCTAssertEqual(strength.averageLoadDeltaKG, 10)
    }

    func testEveryWorkoutCountReadsOnePersonsFinishedWorkoutsWithAReplayCountedOnce() throws {
        let done = session(), replay = WorkoutSession(
            id: UUID(), userID: ownerID, date: done.date, programDayID: done.programDayID, isLite: false, isDeload: false,
            isEventRecovery: false, completed: true, qualityScore: 1, startedAt: done.startedAt,
            completedAt: "2026-08-29T11:05:00.000Z", notes: "")
        let counted = StrengthProgress.finishedWorkouts(
            of: ownerID, in: [done, replay, session(ownerID: UUID()), session(completed: false)])
        XCTAssertEqual(counted.map(\.id), [done.id], "One finished workout: not its replay, another person's, or an open one.")
        let features = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("APEX/Features")
        for file in ["Orbit/OrbitHomeView.swift", "Avatar/AvatarView.swift", "Avatar/ProgressComparisonView.swift"] {
            let source = try String(contentsOf: features.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(source.contains("StrengthProgress.finishedWorkouts("), file)
            XCTAssertFalse(source.contains("$0.completed &&"), "\(file) still counts finished workouts its own way.")
        }
    }

    func testLinkedWearableEvidenceReplacesDurationWithoutBecomingASecondWorkout() {
        let sessionID = UUID()
        let summary = WorkoutInsights.summarize(
            ownerID: ownerID,
            from: "2026-08-23",
            to: "2026-08-29",
            sessions: [session(id: sessionID)],
            logs: [
                log(sessionID: sessionID),
                log(sessionID: sessionID, set: 2, weight: 60, reps: 5),
            ],
            importedActivities: [activity(energy: 420, distance: 1.2, linkedSessionID: sessionID)]
        )

        XCTAssertEqual(summary.workouts, 1)
        XCTAssertEqual(summary.activeDays, 1)
        XCTAssertEqual(summary.durationMinutes, 58)
        XCTAssertEqual(summary.activeEnergyKcal, 420)
        XCTAssertEqual(summary.sets, 2)
        XCTAssertEqual(summary.reps, 15)
        XCTAssertEqual(summary.volumeKG, 800)
        XCTAssertEqual(summary.distanceKM, 1.2)
    }

    func testOnlyOwnedVisibleRangeFactsContribute() {
        let sessionID = UUID()
        let summary = WorkoutInsights.summarize(
            ownerID: ownerID,
            from: "2026-08-23",
            to: "2026-08-29",
            sessions: [
                session(id: sessionID),
                session(ownerID: otherID),
                session(completed: false),
            ],
            logs: [
                log(sessionID: sessionID),
                log(sessionID: sessionID, skipped: true),
                log(sessionID: sessionID, ownerID: otherID),
            ],
            importedActivities: [
                activity(energy: 200),
                activity(energy: 900, hiddenAt: "2026-08-29T12:00:00.000Z"),
                activity(energy: 900, bundleID: "ch.apexperformance.APEX.watchkitapp"),
                activity(ownerID: otherID, energy: 900),
                activity(date: "2026-08-22", energy: 900),
            ]
        )

        XCTAssertEqual(summary.workouts, 2)
        XCTAssertEqual(summary.activeEnergyKcal, 200)
        XCTAssertEqual(summary.sets, 1)
        XCTAssertEqual(summary.reps, 10)
        XCTAssertEqual(summary.volumeKG, 500)
    }

    func testMissingFactsRemainNilAndTimedEffortProvidesOnlyRecordedDuration() {
        let sessionID = UUID()
        let summary = WorkoutInsights.summarize(
            ownerID: ownerID,
            from: "2026-08-29",
            to: "2026-08-29",
            sessions: [session(id: sessionID, startedAt: nil, completedAt: nil)],
            logs: [log(sessionID: sessionID, weight: nil, reps: nil, duration: 90)],
            importedActivities: []
        )

        XCTAssertNil(summary.activeEnergyKcal)
        XCTAssertNil(summary.distanceKM)
        XCTAssertNil(summary.volumeKG)
        XCTAssertEqual(summary.durationMinutes, 2)
    }

    func testInsightsVolumeMatchesAvatarForTheSelectedDatesAndRecordedExternalMass() {
        let workout = session(date: "2026-11-08"), later = session(date: "2026-11-09")
        let timed = Exercise(id: UUID(), userID: ownerID, programDayID: workout.programDayID,
                             name: "Custom hold", sets: 1, repMin: 1, repMax: 30, repUnit: "seconds", perSide: false,
                             restSeconds: 30, tempoUp: 1, tempoDown: 1, tempoPause: 0, tempoNote: "", notes: "",
                             incrementKG: 0, isLite: false, optional: false, sortOrder: 0)
        func row(_ name: String, _ movement: String?, _ kg: Double?, _ reps: Int) -> WorkoutLog {
            var set = log(sessionID: workout.id, weight: kg, reps: reps)
            set.exerciseName = name
            set.movementID = movement
            return set
        }
        let weighted = row("Weighted or Feet-Elevated Push-Up", "weighted_push_up", 6, 12)
        let rows = [weighted, weighted, row("Weighted or Feet-Elevated Push-Up", nil, 6, 12),
                    row("Band Abduction", "hip_abduction", 10, 15), row("Band Face Pull", "face_pull", 12, 12),
                    row("Counterweighted pull up", "pull_up", 20, 5), row("Custom hold", nil, 8, 30),
                    row("Bulgarian Split Squat", "bulgarian_split_squat", 12, 10), row("Squat", nil, nil, 12),
                    log(sessionID: later.id, weight: 100, reps: 10)]
        let summary = WorkoutInsights.summarize(ownerID: ownerID, from: "2025-11-08", to: "2026-11-08",
                                               sessions: [workout, later], logs: rows, importedActivities: [], exercises: [timed])
        let avatar = StrengthProgress.exerciseHistory(ownerID: ownerID, sessions: [workout], logs: rows, exercises: [timed])
        let totals = StrengthProgress.rankedFamilies(avatar).reduce(into: StrengthProgress.LifetimeTotals()) { $0.add($1.totals) }
        // The row saved without a movement ID shares its name with rows saved as `weighted_push_up`, so its 6 kg counts too.
        XCTAssertEqual(summary.volumeKG, 264)
        XCTAssertEqual(summary.volumeKG, totals.liftedVolumeKG)
        XCTAssertEqual(summary.partialVolume, totals.missingVolume)
        XCTAssertTrue(summary.partialVolume)
        XCTAssertEqual(summary.workouts, 1)
        XCTAssertEqual(summary.durationMinutes, 60)
        XCTAssertTrue(avatar.first { $0.name == weighted.exerciseName }?.points.isEmpty == true)
    }

    func testInsightsDateLabelMatchesNovemberSelectionInZurich() throws {
        var zurich = Calendar(identifier: .gregorian)
        zurich.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Zurich"))
        let selected = try XCTUnwrap(zurich.date(from: DateComponents(year: 2026, month: 11, day: 8)))
        let endKey = selected.formatted(Date.ISO8601FormatStyle(timeZone: zurich.timeZone).year().month().day())
        let summary = WorkoutInsights.summarize(ownerID: ownerID, from: "2025-11-08", to: endKey,
                                               sessions: [], logs: [], importedActivities: [])
        XCTAssertEqual(summary.localizedRange(locale: Locale(identifier: "en_US")), "Nov 8, 2025 – Nov 8, 2026")
    }

    func testAnniversaryNeedsSelectedRangeAndActualEvidenceTenure() {
        XCTAssertEqual(WorkoutInsights.anniversaryYears(oldestEvidenceDate: "2016-08-29", from: "2016-08-29", to: "2026-08-29"), 10)
        XCTAssertEqual(WorkoutInsights.anniversaryYears(oldestEvidenceDate: "2021-08-29", from: "2021-08-29", to: "2026-08-29"), 5)
        XCTAssertEqual(WorkoutInsights.anniversaryYears(oldestEvidenceDate: "2025-08-29", from: "2025-08-29", to: "2026-08-29"), 1)
        XCTAssertNil(WorkoutInsights.anniversaryYears(oldestEvidenceDate: "2016-08-29", from: "2026-08-22", to: "2026-08-29"))
        XCTAssertNil(WorkoutInsights.anniversaryYears(oldestEvidenceDate: "2026-01-01", from: "2025-08-29", to: "2026-08-29"))
    }

    func testAHalfKilogramRoundsTheSameOnTheCardAsOnThePoster() {
        // The share poster prints Int(112.5.rounded()), which is 113.
        XCTAssertEqual(WorkoutInsightsCard.figure(112.5, locale: Locale(identifier: "en_US")), "113")
        XCTAssertEqual(WorkoutInsightsCard.figure(1_234.5, locale: Locale(identifier: "en_US")), "1,235")
        XCTAssertEqual(WorkoutInsightsCard.figure(5.125, digits: 2, locale: Locale(identifier: "en_US")), "5.13")
    }
}
