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
            WearableWorkoutLinking.automaticLinks(sessions: [monday], logs: logs, activities: [watch], exercises: [], ownerID: ownerID,
                                                  separations: [:])
                .map(\.apexWorkoutSessionID), [monday.id], "Finishing it links the recording, as on a same-day workout.")

        // A workout that runs past midnight is filed under the day it ended and recorded under the day it began.
        let lateStart = local(day: 5, hour: 23, minute: 30), lateEnd = local(day: 6, hour: 0, minute: 15)
        let late = session(date: "2026-11-06", startedAt: lateStart.ISO8601Format(), completedAt: lateEnd.ISO8601Format())
        let lateWatch = watchRecording(from: lateStart, to: lateEnd)
        XCTAssertEqual(lateWatch.date, "2026-11-05")
        let night = insights("2026-11-01", "2026-11-07", [late], [lateWatch])
        XCTAssertEqual(night.workouts, 1)
        XCTAssertEqual(night.durationMinutes, 45)

        // A quick log has no start time: a recording of another day is never its time, and nothing is stored on a guess.
        let quick = session(date: "2026-11-02", startedAt: nil, completedAt: end.ISO8601Format())
        XCTAssertEqual(insights("2026-11-01", "2026-11-07", [quick], [watch]).workouts, 2)
        XCTAssertTrue(WearableWorkoutLinking.automaticLinks(sessions: [quick], logs: [log(sessionID: quick.id)],
                                                            activities: [watch], exercises: [], ownerID: ownerID, separations: [:]).isEmpty)
    }

    private func recording(_ owner: UUID, from start: Date, to end: Date, walk: Bool = false, energy: Double? = nil,
                           hiddenAt: String? = nil, linkedTo sessionID: UUID? = nil, healthID: UUID = UUID()) -> ImportedActivity {
        ImportedActivity(
            id: UUID(), userID: owner, date: start.apexDateKey, kind: walk ? "endurance" : "strength",
            activity: walk ? "Outdoor Walk" : "Traditional Strength Training",
            durationMinutes: Int((end.timeIntervalSince(start) / 60).rounded()), source: "Apple Watch", healthKitWorkoutID: healthID,
            startedAt: start.ISO8601Format(), endedAt: end.ISO8601Format(),
            workoutNameKey: walk ? "health.workout.outdoor_walk" : "health.workout.traditional_strength_training",
            activeEnergyKcal: energy, sourceBundleIdentifier: "com.apple.health",
            apexWorkoutSessionID: sessionID, hiddenAt: hiddenAt)
    }

    private func pressLogs(_ owner: UUID, sessionID: UUID) -> [WorkoutLog] {
        ManualWorkout.logs(userID: owner, sessionID: sessionID, exercises: [presses], base: local(day: 3, hour: 21))
    }

    private let presses = ManualWorkout.ExerciseDraft(name: "Barbell Bench Press", sets: [.init(reps: 8, weightKG: 60)])

    func testAGuidedWorkoutWhoseWatchStartedTwelveMinutesEarlyAndStoppedSixLateIsOneWorkoutAndGetsTheStoredJoin() throws {
        let start = local(day: 3, hour: 12), end = local(day: 3, hour: 12, minute: 45)
        let guided = session(date: "2026-11-03", startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        let logs = [log(sessionID: guided.id)]
        let watch = recording(ownerID, from: start.addingTimeInterval(-12 * 60), to: end.addingTimeInterval(6 * 60))
        var data = APEXDebugFixture.dashboard(userID: ownerID)
        data.workoutSessions = [guided]
        data.workoutLogs = logs
        data.importedActivities = [watch]
        data.orbitRuns = []
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-07").classifiedWorkouts, 1)
        XCTAssertEqual(WorkoutInsights.summarize(ownerID: ownerID, from: "2026-11-01", to: "2026-11-07", sessions: [guided],
                                                 logs: logs, importedActivities: [watch]).workouts, 1)
        XCTAssertTrue(try XCTUnwrap(FitnessBrainService.engineInput(from: data)).importedActivities.isEmpty)
        XCTAssertEqual(WearableWorkoutLinking.automaticLinks(sessions: [guided], logs: logs, activities: [watch],
                                                             exercises: [], ownerID: ownerID, separations: [:]).map(\.apexWorkoutSessionID),
                       [guided.id], "Nobody starts and stops the Watch in step with the app: the join is stored all the same.")

        // The join stored at an import and the count read on the screens come from one rule, so they never disagree.
        for (lead, trail) in [(-40, 0), (-25, -10), (-12, 6), (-5, 0), (0, 0), (10, 30), (30, 60), (44, 60), (50, 90)] {
            let shifted = recording(ownerID, from: start.addingTimeInterval(Double(lead) * 60),
                                    to: end.addingTimeInterval(Double(trail) * 60))
            let stored = WearableWorkoutLinking.automaticLinks(sessions: [guided], logs: logs, activities: [shifted],
                                                               exercises: [], ownerID: ownerID, separations: [:])
            let counted = WorkoutInsights.summarize(ownerID: ownerID, from: "2026-11-01", to: "2026-11-07",
                                                    sessions: [guided], logs: logs, importedActivities: [shifted]).workouts
            XCTAssertEqual(stored.isEmpty, counted == 2, "Watch \(lead) min at the start, \(trail) min at the end")
        }
    }

    func testAWorkoutWhoseSetsNameNoKindIsOneWorkoutWithTheRecordingItSharesItsTimeWithAndGetsTheStoredJoin() throws {
        let start = local(day: 4, hour: 7), end = local(day: 4, hour: 7, minute: 30)
        // A done check keeps a Focus T25 move's seconds as its count, and a drill or a ride as seconds the catalogue
        // cannot name. A warm-up, or a plan day closed as already finished or without a wearable, keeps no set at all.
        let cases: [(planned: String, sets: [(name: String, reps: Int?, seconds: Int?)], notes: String, watch: String)] = [
            ("t25", [("Focus T25 · Cardio", 60, nil), ("Focus T25 · Core", 45, nil)], "", "high_intensity_interval_training"),
            ("t25", [("Focus T25 · Cardio", 60, nil)], "", "cross_training"),
            ("mobility", [("Hip flow", nil, 300)], "", "yoga"),
            ("cardio", [("Zone 2 ride", nil, 1_500)], "", "indoor_cycling"),
            ("upper", [], "Completed externally from the FITR MAX guided player", "traditional_strength_training"),
            ("upper", [], "Completed externally from the FITR MAX guided player", "high_intensity_interval_training"),
            ("mobility", [], "FITR_WARMUP_V1|walk|1500", "outdoor_walk"),
        ]
        for planned in cases {
            var data = APEXDebugFixture.dashboard(userID: ownerID)
            let day = ProgramDay(id: UUID(), userID: ownerID, programID: UUID(), weekday: 3, name: "Planned",
                                 dayType: planned.planned, estimatedMinutes: 30, warmupNote: "", sortOrder: 1)
            let workout = WorkoutSession(id: UUID(), userID: ownerID, date: start.apexDateKey, programDayID: day.id, isLite: false,
                                         isDeload: false, isEventRecovery: !planned.notes.isEmpty && planned.sets.isEmpty,
                                         completed: true, qualityScore: 1, startedAt: start.ISO8601Format(),
                                         completedAt: end.ISO8601Format(), notes: planned.notes)
            let logs = planned.sets.enumerated().map { index, set in
                WorkoutLog(id: UUID(), userID: ownerID, sessionID: workout.id, exerciseID: nil, exerciseName: set.name,
                           setNumber: index + 1, weightKG: nil, reps: set.reps, rir: nil, durationSeconds: set.seconds,
                           skipped: false, overrideFlag: false, createdAt: start.ISO8601Format())
            }
            let watch = ImportedActivity(
                id: UUID(), userID: ownerID, date: start.apexDateKey, kind: "endurance", activity: planned.watch,
                durationMinutes: 33, source: "Apple Watch", healthKitWorkoutID: UUID(),
                startedAt: start.addingTimeInterval(-120).ISO8601Format(), endedAt: end.addingTimeInterval(60).ISO8601Format(),
                workoutNameKey: "health.workout.\(planned.watch)", sourceBundleIdentifier: "com.apple.health")
            data.programDays.append(day)
            data.workoutSessions = [workout]
            data.workoutLogs = logs
            data.importedActivities = [watch]
            data.orbitRuns = []
            let label = "\(planned.planned) day, \(planned.sets.count) sets, Watch \(planned.watch)"
            XCTAssertEqual(WearableWorkoutLinking.automaticLinks(sessions: [workout], logs: logs, activities: [watch],
                                                                 exercises: data.exercises, ownerID: ownerID, separations: [:])
                            .map(\.apexWorkoutSessionID), [workout.id], label)
            XCTAssertEqual(WorkoutInsights.summarize(ownerID: ownerID, from: "2026-11-01", to: "2026-11-07", sessions: [workout],
                                                     logs: logs, importedActivities: [watch]).workouts, 1, label)
            XCTAssertEqual(TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-07").classifiedWorkouts,
                           1, label)
            XCTAssertTrue(try XCTUnwrap(FitnessBrainService.engineInput(from: data)).importedActivities.isEmpty, label)
        }

        // Sets that name another kind: the only workout the recording shares its time with is still it.
        let lifting = session(date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        let walk = recording(ownerID, from: start, to: end, walk: true)
        XCTAssertEqual(WearableWorkoutLinking.automaticLinks(sessions: [lifting], logs: pressLogs(ownerID, sessionID: lifting.id),
                                                             activities: [walk], exercises: [], ownerID: ownerID,
                                                             separations: [:]).map(\.apexWorkoutSessionID), [lifting.id])
    }

    /// A Watch recording of any Health kind: "high_intensity_interval_training" is endurance, "other" names no kind.
    private func watch(_ key: String, _ activity: String, kind: String, from start: Date, to end: Date) -> ImportedActivity {
        ImportedActivity(
            id: UUID(), userID: ownerID, date: start.apexDateKey, kind: kind, activity: activity,
            durationMinutes: Int(end.timeIntervalSince(start) / 60), source: "Apple Watch", healthKitWorkoutID: UUID(),
            startedAt: start.ISO8601Format(), endedAt: end.ISO8601Format(), workoutNameKey: "health.workout.\(key)",
            sourceBundleIdentifier: "com.apple.health")
    }

    // Website twin: 'a lift the Watch recorded as HIIT or Other is one workout, and kind only chooses among several'.
    func testALiftTheWatchRecordedAsHIITOrOtherIsOneWorkoutAndKindOnlyChoosesAmongSeveral() throws {
        let start = local(day: 4, hour: 18), end = local(day: 4, hour: 18, minute: 40)
        let lifting = session(date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        let yoga = session(date: start.apexDateKey, startedAt: local(day: 4, hour: 18, minute: 10).ISO8601Format(),
                           completedAt: local(day: 4, hour: 18, minute: 50).ISO8601Format())
        var pigeon = log(sessionID: yoga.id, weight: nil, reps: nil, duration: 60)
        pigeon.exerciseName = "Pigeon Pose"
        pigeon.movementID = "pigeon_pose"
        let liftLogs = pressLogs(ownerID, sessionID: lifting.id)
        func hiit(from: Date, to: Date) -> ImportedActivity {
            watch("high_intensity_interval_training", "High Intensity Interval Training", kind: "endurance", from: from, to: to)
        }
        func check(_ sessions: [WorkoutSession], _ logs: [WorkoutLog], _ recording: ImportedActivity, joins expected: UUID?,
                   separations: [UUID: Set<UUID>] = [:], _ label: String) throws {
            var data = APEXDebugFixture.dashboard(userID: ownerID)
            data.workoutSessions = sessions
            data.workoutLogs = logs
            data.importedActivities = [recording]
            data.orbitRuns = []
            if !separations.isEmpty {
                data.settings?.addons[WearableWorkoutLinking.separationsKey] = .object(separations.reduce(into: [:]) {
                    $0[$1.key.uuidString.lowercased()] = .array($1.value.map { .string($0.uuidString.lowercased()) })
                })
            }
            XCTAssertEqual(WearableWorkoutLinking.automaticLinks(sessions: sessions, logs: logs, activities: [recording],
                                                                 exercises: data.exercises, ownerID: ownerID,
                                                                 separations: separations).map(\.apexWorkoutSessionID),
                           expected.map { [$0] } ?? [], label)
            let workouts = sessions.count + (expected == nil ? 1 : 0)
            XCTAssertEqual(WorkoutInsights.summarize(ownerID: ownerID, from: "2026-11-01", to: "2026-11-07", sessions: sessions,
                                                     logs: logs, importedActivities: [recording],
                                                     separations: separations).workouts, workouts, label)
            XCTAssertEqual(TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-07").classifiedWorkouts,
                           workouts, label)
            XCTAssertEqual(try XCTUnwrap(FitnessBrainService.engineInput(from: data)).importedActivities.count,
                           expected == nil ? 1 : 0, label)
        }
        let around = (start.addingTimeInterval(-120), end.addingTimeInterval(60))
        try check([lifting], liftLogs, hiit(from: around.0, to: around.1), joins: lifting.id,
                  "lifting with an overlapping HIIT recording is one workout")
        try check([lifting], liftLogs, watch("other", "Other", kind: "mobility", from: around.0, to: around.1), joins: lifting.id,
                  "lifting with an overlapping Other recording is one workout")

        // The recording shares more time with the yoga, but only the lifting is of its kind.
        let inside = (local(day: 4, hour: 18, minute: 12), local(day: 4, hour: 18, minute: 50))
        try check([lifting, yoga], liftLogs + [pigeon],
                  watch("traditional_strength_training", "Traditional Strength Training", kind: "strength",
                        from: inside.0, to: inside.1), joins: lifting.id,
                  "of two overlapping workouts the one of its kind")
        try check([lifting, yoga], liftLogs + [pigeon], hiit(from: inside.0, to: inside.1), joins: nil,
                  "of two overlapping workouts neither of its kind: which one is not known")

        let separated = hiit(from: around.0, to: around.1)
        try check([lifting], liftLogs, separated, joins: nil,
                  separations: [try XCTUnwrap(separated.healthKitWorkoutID): [lifting.id]], "separated stays separated")

        // Of another kind, it is the only workout it shares its time with only when that time is half the workout's or more.
        let open = session(date: start.apexDateKey, startedAt: local(day: 4, hour: 8).ISO8601Format(),
                           completedAt: local(day: 4, hour: 20).ISO8601Format())
        let hour = session(date: start.apexDateKey, startedAt: start.ISO8601Format(),
                           completedAt: local(day: 4, hour: 19).ISO8601Format())
        try check([open], pressLogs(ownerID, sessionID: open.id),
                  watch("running", "Running", kind: "endurance", from: start, to: local(day: 4, hour: 18, minute: 45)),
                  joins: nil, "a lift left open from 08:00 to 20:00 and a 45-minute run at 18:00 stay two workouts")
        try check([hour], pressLogs(ownerID, sessionID: hour.id),
                  hiit(from: local(day: 4, hour: 18, minute: 5), to: local(day: 4, hour: 18, minute: 55)), joins: hour.id,
                  "a 60-minute lift the Watch recorded as HIIT for 50 minutes is one workout")
        try check([hour], pressLogs(ownerID, sessionID: hour.id),
                  recording(ownerID, from: local(day: 4, hour: 18, minute: 20), to: local(day: 4, hour: 18, minute: 40), walk: true),
                  joins: nil, "a 20-minute walk inside a 60-minute lift stays its own workout")
        try check([lifting], liftLogs,
                  watch("running", "Running", kind: "endurance", from: local(day: 4, hour: 17, minute: 25),
                        to: local(day: 4, hour: 18, minute: 55)), joins: lifting.id,
                  "a 90-minute recording of another kind around a 40-minute workout joins it")

        // A quick log has no time of its own, so kind still decides there.
        let quick = session(date: start.apexDateKey, startedAt: nil, completedAt: local(day: 4, hour: 21, minute: 40).ISO8601Format())
        try check([quick], pressLogs(ownerID, sessionID: quick.id), hiit(from: local(day: 4, hour: 12, minute: 10),
                                                                          to: local(day: 4, hour: 12, minute: 55)),
                  joins: nil, "a quick log and the day's one recording of another kind stay apart")
    }

    // Website twin: 'a recording sharing equal time with two workouts joins the shorter, then the earlier, then the smaller id'.
    func testARecordingSharingEqualTimeWithTwoWorkoutsJoinsTheShorterThenTheEarlierThenTheSmallerID() throws {
        let shared = watchRecording(from: local(day: 4, hour: 10, minute: 2), to: local(day: 4, hour: 10, minute: 45))
        func workout(_ id: String, from start: Date, to end: Date) throws -> WorkoutSession {
            session(id: try XCTUnwrap(UUID(uuidString: id)), date: start.apexDateKey, startedAt: start.ISO8601Format(),
                    completedAt: end.ISO8601Format())
        }
        func joined(_ sessions: [WorkoutSession]) -> [UUID?] {
            WearableWorkoutLinking.automaticLinks(sessions: sessions, logs: sessions.flatMap { pressLogs(ownerID, sessionID: $0.id) },
                                                  activities: [shared], exercises: [], ownerID: ownerID,
                                                  separations: [:]).map(\.apexWorkoutSessionID)
        }
        let a = "AAAAAAAA-0000-0000-0000-000000000000", b = "BBBBBBBB-0000-0000-0000-000000000000"
        // 43 minutes with each: the 59-minute workout is more of the recording than the 60-minute one that began first.
        let first = try workout(a, from: local(day: 4, hour: 10), to: local(day: 4, hour: 11))
        let second = try workout(b, from: local(day: 4, hour: 10, minute: 1), to: local(day: 4, hour: 11))
        XCTAssertEqual(joined([first, second]), [second.id])
        // As long as each other: the one that began first.
        let later = try workout(a, from: local(day: 4, hour: 10, minute: 1), to: local(day: 4, hour: 10, minute: 51))
        let earlier = try workout(b, from: local(day: 4, hour: 10), to: local(day: 4, hour: 10, minute: 50))
        XCTAssertEqual(joined([later, earlier]), [earlier.id])
        // The same start and length: the smaller id, whichever order they arrive in.
        let one = try workout(a, from: local(day: 4, hour: 10), to: local(day: 4, hour: 11))
        let two = try workout(b, from: local(day: 4, hour: 10), to: local(day: 4, hour: 11))
        XCTAssertEqual(joined([two, one]), [one.id])
        XCTAssertEqual(joined([one, two]), [one.id])
    }

    // Website twin: 'a quick log is offered recordings of its kind first, then the others, and another kind is never the default'.
    func testAQuickLogIsOfferedRecordingsOfItsKindFirstThenTheOthersAndAnotherKindIsNeverTheDefault() throws {
        var data = APEXDebugFixture.dashboard(userID: ownerID)
        data.orbitRuns = []
        let draft = UUID()
        let morning = recording(ownerID, from: local(day: 3, hour: 7), to: local(day: 3, hour: 7, minute: 40))
        let evening = recording(ownerID, from: local(day: 3, hour: 18), to: local(day: 3, hour: 18, minute: 45))
        let run = watch("running", "Running", kind: "endurance", from: local(day: 3, hour: 12), to: local(day: 3, hour: 12, minute: 30))
        let other = watch("other", "Other", kind: "mobility", from: local(day: 3, hour: 15), to: local(day: 3, hour: 15, minute: 40))
        // Another workout already is the morning recording.
        let lifted = session(date: "2026-11-03", startedAt: local(day: 3, hour: 7).ISO8601Format(),
                             completedAt: local(day: 3, hour: 7, minute: 45).ISO8601Format())
        data.workoutSessions = [lifted]
        data.workoutLogs = pressLogs(ownerID, sessionID: lifted.id)
        data.importedActivities = [morning, evening, run, other]
        func offers(_ logs: [WorkoutLog], in data: DashboardData) -> WatchOffers {
            WearableWorkoutLinking.suggestions(for: logs, on: "2026-11-03", sessionID: draft, in: data, ownerID: ownerID)
        }
        let offered = offers(pressLogs(ownerID, sessionID: draft), in: data)
        XCTAssertEqual(offered.fitting.map(\.id), [evening.id])
        XCTAssertEqual(offered.others.map(\.id), [other.id, run.id])
        XCTAssertEqual(WearableLinkRequest.automatic.recording(among: offered)?.id, evening.id, "A recording of its kind is kept as before.")
        XCTAssertEqual(WearableLinkRequest.activity(run.id).recording(among: offered)?.id, run.id, "Another kind is kept once picked.")
        XCTAssertNil(WearableLinkRequest.activity(morning.id).recording(among: offered),
                     "A pick another workout took while the sheet was open is not swapped for another recording.")
        XCTAssertNil(WearableLinkRequest.none.recording(among: offered), "A removed recording is not kept.")
        // Until a movement is added any kind fits; a recording that names no kind never does.
        let empty = offers([], in: data)
        XCTAssertEqual(empty.fitting.map(\.id), [evening.id, run.id])
        XCTAssertEqual(empty.others.map(\.id), [other.id])

        // A lift the Watch recorded as a run: offered, never chosen for the person.
        var alone = DashboardData.empty
        alone.importedActivities = [run]
        let lone = offers(pressLogs(ownerID, sessionID: draft), in: alone)
        XCTAssertTrue(lone.fitting.isEmpty)
        XCTAssertEqual(lone.others.map(\.id), [run.id])
        XCTAssertNil(WearableLinkRequest.automatic.recording(among: lone), "Another kind is never the default.")
        XCTAssertEqual(WearableLinkRequest.activity(run.id).recording(among: lone)?.id, run.id)

        // One the person removed from this workout is not offered again.
        data.settings?.addons[WearableWorkoutLinking.separationsKey] = .object([
            try XCTUnwrap(evening.healthKitWorkoutID).uuidString.lowercased(): .array([.string(draft.uuidString.lowercased())]),
            try XCTUnwrap(run.healthKitWorkoutID).uuidString.lowercased(): .array([.string(draft.uuidString.lowercased())]),
        ])
        let separated = offers(pressLogs(ownerID, sessionID: draft), in: data)
        XCTAssertNotNil(data.settings)
        XCTAssertEqual(separated.fitting.map(\.id) + separated.others.map(\.id), [other.id])
    }

    @MainActor
    func testAQuickLogIsOfferedItsWatchRecordingBeforeAWalkAndOnceSavedIsOneWorkoutWithTheWatchsLength() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        app.data = APEXDebugFixture.dashboard(userID: owner)
        app.data.workoutSessions = []
        app.data.workoutLogs = []
        app.data.orbitRuns = []
        let lift = recording(owner, from: local(day: 3, hour: 12, minute: 10), to: local(day: 3, hour: 12, minute: 55),
                             energy: 210)
        let walk = recording(owner, from: local(day: 3, hour: 17), to: local(day: 3, hour: 17, minute: 25), walk: true)
        app.data.importedActivities = [lift, walk]
        let draftID = UUID()
        let offered = WearableWorkoutLinking.suggestions(for: pressLogs(owner, sessionID: draftID), on: lift.date,
                                                         sessionID: draftID, in: app.data, ownerID: owner)
        XCTAssertEqual(offered.fitting.map(\.id), [lift.id], "The lift is offered first and kept.")
        XCTAssertEqual(offered.others.map(\.id), [walk.id], "The walk is offered after it, never kept for a log of presses unasked.")
        XCTAssertEqual(WearableLinkRequest.automatic.recording(among: offered)?.id, lift.id)

        let operation = try XCTUnwrap(app.accountOperationLease())
        let saved = try await app.saveManualWorkout(date: lift.date, title: "Presses", exercises: [presses],
                                                    draftID: draftID, recording: lift.id, operation: operation)
        XCTAssertTrue(saved)
        let quick = try XCTUnwrap(app.data.workoutSessions.first { $0.id == draftID })
        XCTAssertEqual(app.data.importedActivities.first { $0.id == lift.id }?.apexWorkoutSessionID, draftID)
        let week = WorkoutInsights.summarize(ownerID: owner, from: "2026-11-01", to: "2026-11-07",
                                             sessions: app.data.workoutSessions, logs: app.data.workoutLogs,
                                             importedActivities: app.data.importedActivities)
        XCTAssertEqual(week.workouts, 2, "The quick log and its recording are one workout. The walk is another.")
        XCTAssertEqual(week.durationMinutes, 45 + 25, "The quick log takes the Watch's 45 minutes.")
        XCTAssertEqual(week.activeEnergyKcal, 210)
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: owner, data: app.data, through: "2026-11-07").classifiedWorkouts, 2)
        XCTAssertEqual(try XCTUnwrap(FitnessBrainService.engineInput(from: app.data)).importedActivities.count, 1)
        XCTAssertEqual(WearableWorkoutLinking.recording(of: quick, in: app.data)?.id, lift.id)
        let history = WorkoutReceipt.finishedHistory(sessions: app.data.workoutSessions, days: app.data.programDays,
                                                     importedActivities: app.data.importedActivities,
                                                     logs: app.data.workoutLogs, date: lift.date, ownerID: owner, limit: nil)
        XCTAssertEqual(history.count, 2)
        XCTAssertTrue(history.contains { if case let .apex(item) = $0 { item.linkedWearable?.id == lift.id } else { false } })

        // Presses beside an outdoor walk only: the walk is offered but not kept, and they stay two workouts.
        let alone = UUID()
        app.data.importedActivities = [walk]
        let offeredAlone = WearableWorkoutLinking.suggestions(for: pressLogs(owner, sessionID: alone), on: walk.date,
                                                              sessionID: alone, in: app.data, ownerID: owner)
        XCTAssertEqual(offeredAlone.others.map(\.id), [walk.id])
        XCTAssertNil(WearableLinkRequest.automatic.recording(among: offeredAlone))
        app.data.workoutSessions = []
        app.data.workoutLogs = []
        let savedAlone = try await app.saveManualWorkout(date: walk.date, title: "Presses", exercises: [presses],
                                                         draftID: alone, operation: operation)
        XCTAssertTrue(savedAlone)
        XCTAssertEqual(WorkoutInsights.summarize(ownerID: owner, from: walk.date, to: walk.date,
                                                 sessions: app.data.workoutSessions, logs: app.data.workoutLogs,
                                                 importedActivities: app.data.importedActivities).workouts, 2)
    }

    func testOfTwoFittingRecordingsTheLatestIsOfferedFirstAndAHiddenOrClaimedOneNever() {
        var data = DashboardData.empty
        let guided = session(date: "2026-11-03", startedAt: local(day: 3, hour: 7).ISO8601Format(),
                             completedAt: local(day: 3, hour: 7, minute: 45).ISO8601Format())
        let other = session(date: "2026-11-03", startedAt: nil, completedAt: local(day: 3, hour: 20).ISO8601Format())
        data.workoutSessions = [guided, other]
        data.workoutLogs = [log(sessionID: guided.id), log(sessionID: other.id)]
        let morning = recording(ownerID, from: local(day: 3, hour: 9), to: local(day: 3, hour: 9, minute: 40))
        let noon = recording(ownerID, from: local(day: 3, hour: 12, minute: 10), to: local(day: 3, hour: 12, minute: 50))
        let hidden = recording(ownerID, from: local(day: 3, hour: 14), to: local(day: 3, hour: 14, minute: 30),
                               hiddenAt: "2026-11-03T15:00:00Z")
        let claimed = recording(ownerID, from: local(day: 3, hour: 15), to: local(day: 3, hour: 15, minute: 30),
                                linkedTo: other.id)
        let duringGuided = recording(ownerID, from: local(day: 3, hour: 6, minute: 50), to: local(day: 3, hour: 7, minute: 50))
        data.importedActivities = [morning, noon, hidden, claimed, duringGuided]
        let draft = UUID()
        let offered = WearableWorkoutLinking.suggestions(for: pressLogs(ownerID, sessionID: draft), on: "2026-11-03",
                                                         sessionID: draft, in: data, ownerID: ownerID)
        XCTAssertEqual(offered.fitting.map(\.id), [noon.id, morning.id],
                       "The latest first. Hidden, joined to another workout or that workout's own recording: never offered.")
        XCTAssertTrue(offered.others.isEmpty)
    }

    func testAnOldUntimedWorkoutIsOneWorkoutWithItsOnlyPossibleRecordingWhenRead() throws {
        let typedLate = local(day: 3, hour: 21, minute: 40).ISO8601Format()
        // Saved by this phone without a start, and as the server returns it, with its start equal to its finish.
        for startedAt in [nil, typedLate] {
            let quick = session(date: "2026-11-03", startedAt: startedAt, completedAt: typedLate)
            let logs = pressLogs(ownerID, sessionID: quick.id)
            let lift = recording(ownerID, from: local(day: 3, hour: 12, minute: 10), to: local(day: 3, hour: 12, minute: 55),
                                 energy: 210)
            var data = APEXDebugFixture.dashboard(userID: ownerID)
            data.workoutSessions = [quick]
            data.workoutLogs = logs
            data.importedActivities = [lift]
            data.orbitRuns = []
            func week(_ data: DashboardData) -> WorkoutInsights.Summary {
                WorkoutInsights.summarize(ownerID: ownerID, from: "2026-11-01", to: "2026-11-07", sessions: data.workoutSessions,
                                          logs: data.workoutLogs, importedActivities: data.importedActivities)
            }
            XCTAssertEqual(week(data).workouts, 1)
            XCTAssertEqual(week(data).durationMinutes, 45, "The time comes from the Watch.")
            XCTAssertEqual(TrainingProfile90.summarize(ownerID: ownerID, data: data, through: "2026-11-07").classifiedWorkouts, 1)
            XCTAssertTrue(try XCTUnwrap(FitnessBrainService.engineInput(from: data)).importedActivities.isEmpty)
            XCTAssertEqual(WearableWorkoutLinking.recording(of: quick, in: data)?.id, lift.id)
            let history = WorkoutReceipt.finishedHistory(sessions: data.workoutSessions, days: [], importedActivities: [lift],
                                                         logs: logs, date: "2026-11-03", ownerID: ownerID, limit: nil)
            XCTAssertEqual(history.count, 1)
            XCTAssertTrue(WearableWorkoutLinking.automaticLinks(sessions: data.workoutSessions, logs: logs, activities: [lift],
                                                                exercises: [], ownerID: ownerID, separations: [:]).isEmpty,
                          "Paired when read: the stored recording is not rewritten.")

            // A second strength workout that day: the pairing is no longer the only one possible.
            let morning = session(date: "2026-11-03", startedAt: local(day: 3, hour: 7).ISO8601Format(),
                                  completedAt: local(day: 3, hour: 7, minute: 40).ISO8601Format())
            var crowded = data
            crowded.workoutSessions.append(morning)
            crowded.workoutLogs.append(log(sessionID: morning.id))
            XCTAssertEqual(week(crowded).workouts, 3)
            XCTAssertNil(WearableWorkoutLinking.recording(of: quick, in: crowded))

            // A second free strength recording that day: which one is not known.
            var twoRecordings = data
            twoRecordings.importedActivities.append(recording(ownerID, from: local(day: 3, hour: 17),
                                                              to: local(day: 3, hour: 17, minute: 30)))
            XCTAssertEqual(week(twoRecordings).workouts, 3)
        }
    }

    @MainActor
    func testASeparatedWorkoutAndRecordingStayApartAfterTheNextImportOnAnyPhone() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        app.data = APEXDebugFixture.dashboard(userID: owner)
        app.data.orbitRuns = []
        let quick = session(ownerID: owner, date: "2026-11-03", startedAt: nil,
                            completedAt: local(day: 3, hour: 21, minute: 40).ISO8601Format())
        let start = local(day: 4, hour: 12), end = local(day: 4, hour: 12, minute: 45)
        let guided = session(ownerID: owner, date: "2026-11-04", startedAt: start.ISO8601Format(),
                             completedAt: end.ISO8601Format())
        let lift = recording(owner, from: local(day: 3, hour: 12, minute: 10), to: local(day: 3, hour: 12, minute: 55))
        let guidedWatch = recording(owner, from: start, to: end, linkedTo: guided.id)
        app.data.workoutSessions = [quick, guided]
        app.data.workoutLogs = pressLogs(owner, sessionID: quick.id) + [log(sessionID: guided.id, ownerID: owner)]
        app.data.importedActivities = [lift, guidedWatch]
        XCTAssertEqual(WearableWorkoutLinking.recording(of: quick, in: app.data)?.id, lift.id)

        let operation = try XCTUnwrap(app.accountOperationLease())
        try await app.separateWatchRecordings([lift.id], from: quick.id, operation: operation)
        try await app.separateWatchRecordings([guidedWatch.id], from: guided.id, operation: operation)
        XCTAssertNil(app.data.importedActivities.first { $0.id == guidedWatch.id }?.apexWorkoutSessionID)

        // Another phone signed in to the account reads the same rows and the same settings.
        var otherPhone = DashboardData.empty
        otherPhone.settings = app.data.settings
        otherPhone.workoutSessions = app.data.workoutSessions
        otherPhone.workoutLogs = app.data.workoutLogs
        otherPhone.importedActivities = app.data.importedActivities
        let separations = WearableWorkoutLinking.separations(in: otherPhone.settings, ownerID: owner)
        XCTAssertNil(WearableWorkoutLinking.recording(of: quick, in: otherPhone))
        XCTAssertNil(WearableWorkoutLinking.recording(of: guided, in: otherPhone))
        XCTAssertTrue(WearableWorkoutLinking.automaticLinks(sessions: otherPhone.workoutSessions, logs: otherPhone.workoutLogs,
                                                            activities: otherPhone.importedActivities, exercises: [], ownerID: owner,
                                                            separations: separations).isEmpty,
                      "The next Health import does not join them again.")
        XCTAssertEqual(WorkoutInsights.summarize(ownerID: owner, from: "2026-11-01", to: "2026-11-07",
                                                 sessions: otherPhone.workoutSessions, logs: otherPhone.workoutLogs,
                                                 importedActivities: otherPhone.importedActivities,
                                                 separations: separations).workouts, 4)
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: owner, data: otherPhone, through: "2026-11-07").classifiedWorkouts, 4)
    }

    @MainActor
    func testRemovingASuggestionSaysNotThisWorkoutAndNothingMore() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        app.data = APEXDebugFixture.dashboard(userID: owner)
        // The recordings follow the phone's clock, so the account has to live on it too.
        app.data.settings?.addons["time_zone"] = .string(TimeZone.current.identifier)
        app.data.workoutSessions = []
        app.data.workoutLogs = []
        app.data.orbitRuns = []
        let morning = recording(owner, from: local(day: 5, hour: 8), to: local(day: 5, hour: 8, minute: 45))
        let evening = recording(owner, from: local(day: 5, hour: 18), to: local(day: 5, hour: 18, minute: 50))
        app.data.importedActivities = [morning, evening]
        let operation = try XCTUnwrap(app.accountOperationLease())
        func offers(_ draft: UUID) -> WatchOffers {
            WearableWorkoutLinking.suggestions(for: pressLogs(owner, sessionID: draft), on: morning.date, sessionID: draft,
                                               in: app.data, ownerID: owner)
        }

        // Quick log A: the evening session is attached first. The person removes it and saves, as the screen does.
        let first = UUID()
        let offeredFirst = offers(first)
        XCTAssertEqual(offeredFirst.fitting.map(\.id), [evening.id, morning.id])
        var choice = WearableLinkRequest.automatic
        XCTAssertEqual(choice.recording(among: offeredFirst)?.id, evening.id)
        choice = .none
        XCTAssertNil(choice.recording(among: offeredFirst))
        let savedFirst = try await app.saveManualWorkout(date: morning.date, title: "A", exercises: [presses], draftID: first,
                                                         recording: choice.recording(among: offeredFirst)?.id,
                                                         operation: operation)
        XCTAssertTrue(savedFirst)
        try await app.separateWatchRecordings(offeredFirst.fitting.map(\.id), from: first, operation: operation)

        // (a) Quick log B, for the evening session, is still offered it, first.
        let second = UUID()
        let offeredSecond = offers(second)
        XCTAssertEqual(offeredSecond.fitting.map(\.id), [evening.id, morning.id], "Not A's recordings is not nobody's.")
        // (b) Removed, then tapped again: it is attached and saved with B, and nothing is separated.
        choice = .none
        choice = .activity(evening.id)
        XCTAssertEqual(choice.recording(among: offeredSecond)?.id, evening.id)
        let savedSecond = try await app.saveManualWorkout(date: evening.date, title: "B", exercises: [presses], draftID: second,
                                                          recording: choice.recording(among: offeredSecond)?.id,
                                                          operation: operation)
        XCTAssertTrue(savedSecond)
        XCTAssertEqual(app.data.importedActivities.first { $0.id == evening.id }?.apexWorkoutSessionID, second)
        let separations = WearableWorkoutLinking.separations(in: app.data.settings, ownerID: owner)
        XCTAssertFalse(separations.values.contains { $0.contains(second) })

        // (c) The morning recording, separated from A, is its own workout everywhere.
        let a = try XCTUnwrap(app.data.workoutSessions.first { $0.id == first })
        XCTAssertNil(WearableWorkoutLinking.recording(of: a, in: app.data))
        XCTAssertEqual(WorkoutInsights.summarize(ownerID: owner, from: "2026-11-01", to: "2026-11-07",
                                                 sessions: app.data.workoutSessions, logs: app.data.workoutLogs,
                                                 importedActivities: app.data.importedActivities,
                                                 exercises: app.data.exercises, separations: separations).workouts, 3)
        XCTAssertEqual(TrainingProfile90.summarize(ownerID: owner, data: app.data, through: "2026-11-07").classifiedWorkouts, 3)
        XCTAssertEqual(try XCTUnwrap(FitnessBrainService.engineInput(from: app.data)).importedActivities.count, 1)
        let history = WorkoutReceipt.finishedHistory(sessions: app.data.workoutSessions, days: app.data.programDays,
                                                     importedActivities: app.data.importedActivities,
                                                     logs: app.data.workoutLogs, exercises: app.data.exercises,
                                                     separations: separations, date: morning.date, ownerID: owner,
                                                     limit: nil)
        XCTAssertEqual(history.count, 3)
        XCTAssertTrue(history.contains { if case let .external(item) = $0 { item.id == morning.id } else { false } })

        // (d) "Not this workout" on an old quick log's receipt: that recording is still offered to a later quick log.
        let late = recording(owner, from: local(day: 6, hour: 12), to: local(day: 6, hour: 12, minute: 40))
        let old = session(ownerID: owner, date: late.date, startedAt: nil, completedAt: local(day: 6, hour: 21).ISO8601Format())
        app.data.workoutSessions.append(old)
        app.data.workoutLogs += pressLogs(owner, sessionID: old.id)
        app.data.importedActivities.append(late)
        XCTAssertEqual(WearableWorkoutLinking.recording(of: old, in: app.data)?.id, late.id)
        try await app.separateWatchRecordings([late.id], from: old.id, operation: operation)
        XCTAssertNil(WearableWorkoutLinking.recording(of: old, in: app.data))
        let later = UUID()
        XCTAssertEqual(WearableWorkoutLinking.suggestions(for: pressLogs(owner, sessionID: later), on: late.date,
                                                          sessionID: later, in: app.data, ownerID: owner).fitting.map(\.id),
                       [late.id])
    }

    /// A heavy Watch wearer's history as the quick logger reads it: 900 recordings and 300 workouts over two and a half
    /// years. XCTest prints the time; the test asserts only that every workout found its recording.
    func testPairingTwoAndAHalfYearsOfWatchHistoryPerformance() throws {
        let base = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2024, month: 6, day: 1, hour: 7)))
        var sessions: [WorkoutSession] = [], logs: [WorkoutLog] = [], recordings: [ImportedActivity] = []
        for index in 0..<900 {
            let start = base.addingTimeInterval(Double(index) * 86_400)
            if index % 3 == 0 {
                let workout = session(date: start.apexDateKey, startedAt: start.ISO8601Format(),
                                      completedAt: start.addingTimeInterval(2_700).ISO8601Format())
                sessions.append(workout)
                logs += pressLogs(ownerID, sessionID: workout.id)
                recordings.append(recording(ownerID, from: start.addingTimeInterval(-60), to: start.addingTimeInterval(2_760)))
            } else {
                recordings.append(recording(ownerID, from: start.addingTimeInterval(36_000), to: start.addingTimeInterval(37_800),
                                            walk: true))
            }
        }
        var paired: [UUID: WorkoutSession] = [:]
        measure {
            paired = WearableWorkoutLinking.pairs(sessions: sessions, logs: logs, activities: recordings, exercises: [],
                                                  ownerID: ownerID, separations: [:])
        }
        XCTAssertEqual(paired.count, 300)
    }

    func testOneRecordingAcrossTwoWorkoutsCountsOnlyTheUncoveredMinutes() {
        let start = local(day: 3, hour: 10), mid = local(day: 3, hour: 10, minute: 30), end = local(day: 3, hour: 11)
        let first = session(date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: mid.ISO8601Format())
        let second = session(date: first.date, startedAt: mid.ISO8601Format(), completedAt: end.ISO8601Format())
        func summary(_ rows: [ImportedActivity]) -> WorkoutInsights.Summary {
            WorkoutInsights.summarize(ownerID: ownerID, from: first.date, to: first.date, sessions: [first, second],
                logs: [log(sessionID: first.id), log(sessionID: second.id)], importedActivities: rows)
        }
        let full = summary([recording(ownerID, from: start, to: end, energy: 400)])
        XCTAssertEqual(full.durationMinutes, 60)
        XCTAssertEqual(full.workouts, 2)
        XCTAssertEqual(full.sets, 2)
        XCTAssertEqual(full.activeEnergyKcal, 400)
        let partial = recording(ownerID, from: start, to: local(day: 3, hour: 10, minute: 40), linkedTo: first.id)
        let tail = recording(ownerID, from: local(day: 3, hour: 10, minute: 35),
                             to: local(day: 3, hour: 10, minute: 45), linkedTo: first.id)
        XCTAssertEqual(summary([tail, partial, recording(otherID, from: start, to: end)]).durationMinutes, 60)
        XCTAssertEqual(summary([recording(ownerID, from: start, to: mid)]).durationMinutes, 60)
    }

    func testRecordingAcrossMidnightCountsOnceAcrossDailyAndWeeklySummaries() {
        let start = local(day: 3, hour: 23, minute: 30), mid = local(day: 4, hour: 0)
        let end = local(day: 4, hour: 0, minute: 30)
        let first = session(date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: mid.ISO8601Format())
        let second = session(date: mid.apexDateKey, startedAt: mid.ISO8601Format(), completedAt: end.ISO8601Format())
        let watch = recording(ownerID, from: start, to: end, energy: 400, linkedTo: first.id)
        func summary(_ from: String, _ to: String) -> WorkoutInsights.Summary {
            WorkoutInsights.summarize(ownerID: ownerID, from: from, to: to, sessions: [first, second],
                logs: [log(sessionID: first.id), log(sessionID: second.id)], importedActivities: [watch])
        }
        let a = summary(first.date, first.date), b = summary(second.date, second.date)
        XCTAssertEqual(a.durationMinutes, 60)
        XCTAssertEqual(b.workouts, 1)
        XCTAssertEqual(b.sets, 1)
        XCTAssertEqual(a.durationMinutes + b.durationMinutes, summary(first.date, second.date).durationMinutes)
        XCTAssertEqual((a.activeEnergyKcal ?? 0) + (b.activeEnergyKcal ?? 0), 400)
    }

    func testSingleEarlierWatchRecordingKeepsItsCreditAndSplittingOneRecordingEarnsNoBonus() throws {
        var data = APEXDebugFixture.dashboard(userID: ownerID)
        data.profile?.baselineDate = "2026-11-01"
        data.orbitRuns = []
        let days = 3...7
        func scores(_ rows: [ImportedActivity]) throws -> FBSnapshot {
            data.workoutLogs = data.workoutSessions.map { log(sessionID: $0.id) }
            data.importedActivities = rows
            var input = try XCTUnwrap(FitnessBrainService.engineInput(from: data))
            input.rulesFrom = "2026-11-01"
            return try XCTUnwrap(FitnessBrainEngine.compute(input, throughDate: "2026-11-08").snapshots.last)
        }
        data.workoutSessions = days.map { day in
            let start = local(day: day, hour: 8)
            return session(date: start.apexDateKey, startedAt: start.ISO8601Format(),
                           completedAt: local(day: day, hour: 8, minute: 33).ISO8601Format())
        }
        let byDate = Dictionary(uniqueKeysWithValues: data.workoutSessions.map { ($0.date, $0.id) })
        let cases: [(String, String, KeyPath<FBSnapshot, Double>)] = [
            ("strength", "Strength Training", \.health), ("endurance", "Running", \.endurance), ("mobility", "Yoga", \.flexibility)
        ]
        let baseline = try scores([])
        for (kind, activity, score) in cases {
            let rows = days.map { day -> ImportedActivity in
                let start = local(day: day, hour: 6, minute: 43)
                return ImportedActivity(id: UUID(), userID: ownerID, date: start.apexDateKey, kind: kind, activity: activity,
                    durationMinutes: 58, source: "Apple Watch", healthKitWorkoutID: UUID(), startedAt: start.ISO8601Format(),
                    endedAt: local(day: day, hour: 7, minute: 41).ISO8601Format(), activeEnergyKcal: 152.8,
                    sourceBundleIdentifier: "com.apple.health")
            }
            let before = try scores(rows)
            let after = try scores(rows.map { $0.linkingToAPEXSession(byDate[$0.date]) })
            XCTAssertGreaterThan(before[keyPath: score], baseline[keyPath: score], kind)
            XCTAssertEqual(after[keyPath: score], before[keyPath: score], kind)
        }
        var whole: [ImportedActivity] = [], halves: [ImportedActivity] = []
        data.workoutSessions = days.map { day in
            let start = local(day: day, hour: 8), mid = local(day: day, hour: 8, minute: 30), end = local(day: day, hour: 9)
            let workout = session(date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
            whole.append(recording(ownerID, from: start, to: end, energy: 700, linkedTo: workout.id))
            halves.append(recording(ownerID, from: start, to: mid, energy: 350, linkedTo: workout.id))
            halves.append(recording(ownerID, from: mid, to: end, energy: 350, linkedTo: workout.id))
            return workout
        }
        let early = days.map { day in
            recording(ownerID, from: local(day: day, hour: 7, minute: 45), to: local(day: day, hour: 8),
                      energy: 30, linkedTo: data.workoutSessions[day - 3].id)
        }
        XCTAssertEqual(try scores(whole), try scores(early + halves))
        XCTAssertEqual(try scores(whole), try scores(halves))
    }

    func testWatchScoringSeparatesAdjacentSportsAndReplacesAnAbandonedClock() throws {
        var data = APEXDebugFixture.dashboard(userID: ownerID)
        data.profile?.baselineDate = "2026-11-01"
        data.orbitRuns = []
        let start = local(day: 4, hour: 8)
        let end = local(day: 4, hour: 9, minute: 5)
        let id = UUID()
        data.workoutLogs = [log(sessionID: id)]
        func score(_ finish: Date, _ recordings: [ImportedActivity]) throws -> FBSnapshot {
            data.workoutSessions = [session(id: id, date: start.apexDateKey, startedAt: start.ISO8601Format(),
                                            completedAt: finish.ISO8601Format())]
            data.importedActivities = recordings
            var input = try XCTUnwrap(FitnessBrainService.engineInput(from: data))
            input.rulesFrom = "2026-11-01"
            return try XCTUnwrap(FitnessBrainEngine.compute(input, throughDate: "2026-11-08").snapshots.last)
        }
        let mirror = recording(ownerID, from: start, to: end, energy: 700, linkedTo: id)
        let baseline = try score(end, [mirror])
        let stale = local(day: 4, hour: 15, minute: 10)
        XCTAssertEqual(try score(stale, [mirror]), baseline)
        XCTAssertGreaterThan(baseline.health, try score(stale, []).health)
        let before = local(day: 4, hour: 7, minute: 30)
        let run = watch("running", "Running", kind: "endurance", from: before, to: start)
        let expected = try score(end, [mirror, run]).endurance
        XCTAssertGreaterThan(expected, baseline.endurance)
        XCTAssertEqual(try score(end, [mirror, run.linkingToAPEXSession(id)]).endurance, expected)
        let longer = watch("running", "Running", kind: "endurance", from: before, to: start.addingTimeInterval(120))
        XCTAssertEqual(try score(end, [mirror, longer.linkingToAPEXSession(id)]).endurance, expected)
        for offset in [-601, -600, -60, -59, -1, 0, 1, 59, 60, 600, 601] {
            let shifted = watch("running", "Running", kind: "endurance",
                                from: start.addingTimeInterval(Double(offset)),
                                to: end.addingTimeInterval(Double(offset))).linkingToAPEXSession(id)
            let result = try score(stale, [shifted])
            if abs(offset) < 60 { XCTAssertEqual(result, baseline) }
            else { XCTAssertGreaterThan(result.endurance, baseline.endurance) }
        }
        let shortEnd = start.addingTimeInterval(33 * 60)
        let watchEnd = shortEnd.addingTimeInterval(25 * 60)
        let whole = recording(ownerID, from: start, to: watchEnd, linkedTo: id)
        let late = recording(ownerID, from: start.addingTimeInterval(20 * 60), to: watchEnd, linkedTo: id)
        XCTAssertEqual(try score(shortEnd, [late]), try score(shortEnd, [whole]))
        for overlap in [20, 25] {
            let runStart = start.addingTimeInterval(Double(overlap - 40) * 60)
            let outside = watch("running", "Running", kind: "endurance", from: runStart, to: start)
            let mixed = watch("running", "Running", kind: "endurance", from: runStart,
                              to: start.addingTimeInterval(Double(overlap) * 60))
            XCTAssertEqual(try score(shortEnd, [mixed.linkingToAPEXSession(id)]).endurance,
                           try score(shortEnd, [outside]).endurance)
        }
        let other = watch("other", "Apple Health Workout", kind: "mobility", from: before, to: start)
        XCTAssertEqual(try score(end, [mirror, other]), baseline)
        XCTAssertEqual(try score(end, [mirror, other.linkingToAPEXSession(id)]), baseline)
        let overlapping = watch("other", "Apple Health Workout", kind: "mobility",
                                from: before.addingTimeInterval(-300), to: start)
        XCTAssertEqual(try score(end, [overlapping.linkingToAPEXSession(id), run.linkingToAPEXSession(id)]).endurance,
                       expected)
    }

    func testLinkedWatchRecordingWithBriefOverlapOrSurroundingTimeKeepsUncoveredMinutes() throws {
        var base = APEXDebugFixture.dashboard(userID: ownerID)
        base.profile?.baselineDate = "2026-11-01"
        base.orbitRuns = []
        let days = 3...7
        func score(
            endMinute: Int,
            makeLogs: (UUID) -> [WorkoutLog],
            makeRecordings: (Int, UUID) -> [ImportedActivity]
        ) throws -> FBSnapshot {
            var data = base
            var sessions: [WorkoutSession] = []
            var logs: [WorkoutLog] = []
            var rows: [ImportedActivity] = []
            for day in days {
                let start = local(day: day, hour: 8)
                let end = start.addingTimeInterval(Double(endMinute) * 60)
                let id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%06d000001", day))!
                sessions.append(session(id: id, date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format()))
                logs += makeLogs(id)
                rows += makeRecordings(day, id)
            }
            data.workoutSessions = sessions
            data.workoutLogs = logs
            data.importedActivities = rows
            var input = try XCTUnwrap(FitnessBrainService.engineInput(from: data))
            input.rulesFrom = "2026-11-01"
            return try XCTUnwrap(FitnessBrainEngine.compute(input, throughDate: "2026-11-08").snapshots.last)
        }
        let baseline = try score(endMinute: 30, makeLogs: { [log(sessionID: $0)] }, makeRecordings: { _, _ in [] })

        // Same sport (mixed workout with run) sharing 1 minute keeps its 30 uncovered minutes.
        let mixedRun = try score(endMinute: 30, makeLogs: { id in
            var r = log(sessionID: id, set: 2, weight: nil, reps: nil, duration: 1_200)
            r.exerciseName = "Outdoor Run"; r.movementID = "run_outdoor"; r.distanceMeters = 3_000
            return [log(sessionID: id), r]
        }, makeRecordings: { day, id in
            let s = local(day: day, hour: 7, minute: 30), e = local(day: day, hour: 8, minute: 1)
            return [watch("running", "Outdoor Run", kind: "endurance", from: s, to: e).linkingToAPEXSession(id)]
        })
        XCTAssertGreaterThan(mixedRun.endurance, baseline.endurance)

        // Same sport strength sharing 1 minute (08:24-09:24 on 08:00-08:25) matches touching (08:25-09:25).
        let lift1 = try score(endMinute: 25, makeLogs: { [log(sessionID: $0)] }, makeRecordings: { day, id in
            [recording(ownerID, from: local(day: day, hour: 8, minute: 24), to: local(day: day, hour: 9, minute: 24), energy: 360, linkedTo: id)]
        })
        let lift0 = try score(endMinute: 25, makeLogs: { [log(sessionID: $0)] }, makeRecordings: { day, id in
            [recording(ownerID, from: local(day: day, hour: 8, minute: 25), to: local(day: day, hour: 9, minute: 25), energy: 360, linkedTo: id)]
        })
        XCTAssertEqual(lift1.health, lift0.health)

        // Workout without logged sets + yoga sharing 1 minute keeps its 59 uncovered minutes.
        let noSetsYoga = try score(endMinute: 30, makeLogs: { _ in [] }, makeRecordings: { day, id in
            [watch("yoga", "Yoga", kind: "mobility", from: local(day: day, hour: 8, minute: 29),
                   to: local(day: day, hour: 9, minute: 29)).linkingToAPEXSession(id)]
        })
        XCTAssertGreaterThan(noSetsYoga.flexibility, baseline.flexibility)

        // Other sport starting 59 s vs 61 s after the lift has no 60-second step cliff.
        func hikeStarting(offsetSeconds: Double) throws -> Double {
            try score(endMinute: 33, makeLogs: { [log(sessionID: $0)] }, makeRecordings: { day, id in
                let s = local(day: day, hour: 8).addingTimeInterval(offsetSeconds)
                let e = local(day: day, hour: 9, minute: 10).addingTimeInterval(30)
                return [watch("hiking", "Hiking", kind: "endurance", from: s, to: e).linkingToAPEXSession(id)]
            }).endurance
        }
        XCTAssertGreaterThan(try hikeStarting(offsetSeconds: 59), baseline.endurance)
        XCTAssertEqual(try hikeStarting(offsetSeconds: 59), try hikeStarting(offsetSeconds: 61))

        // Other sport ending with the lift vs 1 min before, and a 3-hour hike enclosing a 20-min lift.
        func hikeEnding(hour: Int, minute: Int) throws -> Double {
            try score(endMinute: 20, makeLogs: { [log(sessionID: $0)] }, makeRecordings: { day, id in
                let s = local(day: day, hour: 7), e = local(day: day, hour: hour, minute: minute)
                return [watch("hiking", "Hiking", kind: "endurance", from: s, to: e).linkingToAPEXSession(id)]
            }).endurance
        }
        XCTAssertGreaterThan(try hikeEnding(hour: 8, minute: 20), baseline.endurance)
        XCTAssertEqual(try hikeEnding(hour: 8, minute: 20), try hikeEnding(hour: 8, minute: 19))
        XCTAssertGreaterThan(try hikeEnding(hour: 10, minute: 0), baseline.endurance)
    }

    func testNormalWorkoutCreditChangesSmoothlyAtEverySecondOfOverlap() {
        let start = local(day: 3, hour: 8), id = UUID()
        let clock = DateInterval(start: start, duration: 3_600)
        var last = 60.0, largest = 0.0
        for seconds in 0...3_600 {
            let from = clock.end.addingTimeInterval(-Double(seconds))
            let row = recording(ownerID, from: from, to: from.addingTimeInterval(3_600), linkedTo: id)
            let coverage = WearableWorkoutLinking.coverage(of: [row], clock: clock)
            let credit = 60 * (coverage.creditParts[row.id] ?? -1)
            largest = max(largest, abs(credit - last))
            last = credit
        }
        XCTAssertEqual(largest, 2.0 / 60, accuracy: 0.000_001)
    }

    func testForgottenTimerSelectsSportAndJoinsRestartedPieces() {
        let start = local(day: 3, hour: 8), id = UUID()
        func row(_ from: Int, _ to: Int, _ name: String = "lift") -> ImportedActivity {
            let s = start.addingTimeInterval(Double(from)), e = start.addingTimeInterval(Double(to))
            if name == "run" { return watch("running", "Outdoor Run", kind: "endurance", from: s, to: e).linkingToAPEXSession(id) }
            return recording(ownerID, from: s, to: e, walk: name == "walk", linkedTo: id)
        }
        func check(_ rows: [ImportedActivity], _ expected: [Int], logged: Bool = true, line: UInt = #line) {
            let result = WearableWorkoutLinking.coverage(of: rows, clock: DateInterval(start: start, duration: 430 * 60),
                excludeTime: false, performed: logged ? [.resistance] : [])
            XCTAssertEqual(rows.indices.filter { result.mirrors.contains(rows[$0].id) }, expected, line: line)
        }
        check([row(540, 3600, "run")], [])
        check([row(-300, 2400, "run"), row(300, 3600)], [1])
        check([row(-240, 300, "walk"), row(420, 3900)], [1])
        check([row(60, 1800), row(1920, 3900)], [0, 1])
        check([row(0, 1800), row(1800, 3600)], [0, 1])
        check([row(30, 300, "run"), row(330, 3600)], [0, 1])
        check([row(-600, 30), row(120, 3600)], [0, 1])
        check([row(59, 3600, "run")], [0])
        check([row(540, 3600, "run")], [0], logged: false)
        check([row(25200, 28800, "walk")], [], logged: false)
        check([row(0, 3600), row(21600, 25200)], [0])
        check([row(1800, 2100), row(0, 300), row(900, 1200), row(2701, 3000)], [0, 1, 2])
    }

    func testForgottenTimerFiveDayScoresForSeparateRunAndRestartedLift() throws {
        func scores(run: Bool, end: Int) throws -> FBSnapshot {
            let fixture = APEXDebugFixture.dashboard(userID: ownerID)
            var data = DashboardData()
            data.profile = fixture.profile
            data.settings = fixture.settings
            data.profile?.baselineDate = "2026-12-01"
            for day in 12...16 {
                let date = "2026-12-\(day)", id = UUID()
                let start = try XCTUnwrap(ISO8601DateFormatter().date(from: date + "T08:00:00Z"))
                func at(_ minute: Int) -> Date { start.addingTimeInterval(Double(minute * 60)) }
                data.workoutSessions.append(session(id: id, date: date, startedAt: start.ISO8601Format(), completedAt: at(end).ISO8601Format()))
                data.workoutLogs.append(log(sessionID: id))
                if run {
                    data.importedActivities.append(ImportedActivity(id: UUID(), userID: ownerID, date: date,
                        kind: "endurance", activity: "Outdoor Run", durationMinutes: 51, source: "Apple Watch",
                        healthKitWorkoutID: UUID(), startedAt: at(9).ISO8601Format(), endedAt: at(60).ISO8601Format(),
                        workoutNameKey: "health.workout.running", distanceKM: 8.5, activeEnergyKcal: 510,
                        sourceBundleIdentifier: "com.apple.health", apexWorkoutSessionID: id))
                } else {
                    data.importedActivities += [recording(ownerID, from: at(1), to: at(30), energy: 174, linkedTo: id),
                                                recording(ownerID, from: at(32), to: at(65), energy: 198, linkedTo: id)]
                }
            }
            var input = try XCTUnwrap(FitnessBrainService.engineInput(from: data))
            input.rulesFrom = "2026-12-11"
            return try XCTUnwrap(FitnessBrainEngine.compute(input, throughDate: "2026-12-16").snapshots.last)
        }
        let run = try scores(run: true, end: 430)
        XCTAssertEqual(run.endurance, 56.5)
        XCTAssertEqual(run.overall, 51.6)
        let lift = try scores(run: false, end: 430), closed = try scores(run: false, end: 65)
        XCTAssertEqual(lift.health, 51.7)
        XCTAssertEqual(lift, closed)
    }

    func testRestartedWatchSharesOneAllowanceAndStaleTimerTakesOnlyNearestStart() {
        let start = local(day: 3, hour: 8), id = UUID()
        func row(_ from: Int, _ to: Int, walk: Bool = false) -> ImportedActivity {
            recording(ownerID, from: start.addingTimeInterval(Double(from * 60)),
                      to: start.addingTimeInterval(Double(to * 60)), walk: walk, linkedTo: id)
        }
        func credit(_ rows: [ImportedActivity]) -> Double {
            let result = WearableWorkoutLinking.coverage(of: rows, clock: DateInterval(start: start, duration: 3600))
            return rows.reduce(0) { $0 + Double($1.durationMinutes) * (result.creditParts[$1.id] ?? 0) }
        }
        XCTAssertEqual(credit([row(-15, 75)]), 20, accuracy: 0.001)
        XCTAssertEqual(credit([row(31, 75), row(-15, 30)]), 20, accuracy: 0.001)
        XCTAssertEqual(credit([row(-30, 10), row(50, 90)]), 50, accuracy: 0.001)
        XCTAssertEqual(credit([row(-15, 5), row(2, 8)]), 7, accuracy: 0.001)
        XCTAssertEqual(credit([row(-15, 30), row(90, 110)]), 25, accuracy: 0.001)
        func mirrors(_ rows: [ImportedActivity]) -> Set<UUID> {
            WearableWorkoutLinking.coverage(of: rows, clock: DateInterval(start: start, duration: 12 * 3600),
                                            excludeTime: false).mirrors
        }
        let nearest = row(1, 25), edge = row(-10, 2, walk: true), late = row(420, 480, walk: true)
        XCTAssertEqual(mirrors([late, nearest, edge]), [nearest.id])
        XCTAssertEqual(mirrors([edge, late]), [edge.id])
        XCTAssertTrue(mirrors([row(11, 45), late]).isEmpty)
    }

    func testLinkedRecordingsHaveNoOneThirdOverlapCliffAndTreatUnloggedStaleTimersAsOneWorkout() throws {
        var base = APEXDebugFixture.dashboard(userID: ownerID)
        base.profile?.baselineDate = "2026-11-01"
        base.orbitRuns = []
        let days = 3...7
        func score(
            startHour: Int = 8, startMinute: Int = 0,
            endHour: Int, endMinute: Int,
            makeLogs: (UUID) -> [WorkoutLog],
            makeRecordings: (Int, UUID) -> [ImportedActivity]
        ) throws -> FBSnapshot {
            var data = base
            var sessions: [WorkoutSession] = []
            var logs: [WorkoutLog] = []
            var rows: [ImportedActivity] = []
            for day in days {
                let start = local(day: day, hour: startHour, minute: startMinute)
                let end = local(day: day, hour: endHour, minute: endMinute)
                let id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%06d000002", day))!
                sessions.append(session(id: id, date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format()))
                logs += makeLogs(id)
                rows += makeRecordings(day, id)
            }
            data.workoutSessions = sessions
            data.workoutLogs = logs
            data.importedActivities = rows
            var input = try XCTUnwrap(FitnessBrainService.engineInput(from: data))
            input.rulesFrom = "2026-11-01"
            return try XCTUnwrap(FitnessBrainEngine.compute(input, throughDate: "2026-11-08").snapshots.last)
        }
        func runLog(_ id: UUID) -> WorkoutLog {
            var r = log(sessionID: id, set: 1, weight: nil, reps: nil, duration: 1_800)
            r.exerciseName = "Outdoor Run"; r.movementID = "run_outdoor"; r.distanceMeters = 5_000
            return r
        }

        // No 1/3 cliff: 20 min vs 19 min (and 1,200 s vs 1,199 s) shared on a 60-min run keeps the 40 uncovered minutes.
        func runOverlap(_ seconds: TimeInterval) throws -> Double {
            try score(endHour: 9, endMinute: 0, makeLogs: { [runLog($0)] }, makeRecordings: { day, id in
                let s = local(day: day, hour: 9).addingTimeInterval(-seconds)
                let e = s.addingTimeInterval(3_600)
                return [watch("running", "Outdoor Run", kind: "endurance", from: s, to: e).linkingToAPEXSession(id)]
            }).endurance
        }
        let e19 = try runOverlap(1_140)
        let e20 = try runOverlap(1_200)
        let e1199 = try runOverlap(1_199)
        XCTAssertLessThanOrEqual(abs(e20 - e19), 0.25, "20 vs 19 min shared must be smooth, not drop 40 uncovered minutes to 50")
        XCTAssertEqual(e20, e1199, "1 second across 1/3 must not flip endurance")
        XCTAssertGreaterThan(e20, 54)

        // A 3 h 52 min run sharing 31 min with a 79-min mixed session keeps its uncovered minutes.
        let longRun = try score(startHour: 9, startMinute: 6, endHour: 10, endMinute: 25,
                                makeLogs: { [log(sessionID: $0), runLog($0)] },
                                makeRecordings: { day, id in
            let s = local(day: day, hour: 9, minute: 54), e = local(day: day, hour: 13, minute: 46)
            return [watch("running", "Outdoor Run", kind: "endurance", from: s, to: e).linkingToAPEXSession(id)]
        })
        XCTAssertGreaterThan(longRun.endurance, 55)

        // Logged sets vs no sets on the same 08:00-08:30 clock with a late Watch lift 08:10-08:45 agree and match no-Watch.
        let noWatchHealth = try score(endHour: 8, endMinute: 30, makeLogs: { _ in [] }, makeRecordings: { _, _ in [] }).health
        func lateLift(_ logs: (UUID) -> [WorkoutLog]) throws -> Double {
            try score(endHour: 8, endMinute: 30, makeLogs: logs, makeRecordings: { day, id in
                [recording(ownerID, from: local(day: day, hour: 8, minute: 10),
                           to: local(day: day, hour: 8, minute: 45), energy: 210, linkedTo: id)]
            }).health
        }
        XCTAssertEqual(try lateLift { _ in [] }, try lateLift { [log(sessionID: $0)] })
        XCTAssertEqual(try lateLift { _ in [] }, noWatchHealth, "Watch copy overhang must not pay extra Health over no Watch")

        // Abandoned (>6 h) timer without logged sets: no 60 s cliff for run, no extra Health for 2-min late lift.
        func staleRun(_ offsetSeconds: TimeInterval) throws -> Double {
            try score(endHour: 15, endMinute: 10, makeLogs: { _ in [] }, makeRecordings: { day, id in
                let s = local(day: day, hour: 8).addingTimeInterval(offsetSeconds)
                let e = local(day: day, hour: 9, minute: 5)
                return [watch("running", "Outdoor Run", kind: "endurance", from: s, to: e).linkingToAPEXSession(id)]
            }).endurance
        }
        XCTAssertEqual(try staleRun(61), try staleRun(59))
        XCTAssertEqual(try staleRun(61), 50)

        let lateWalk = try score(endHour: 20, endMinute: 0, makeLogs: { _ in [] }, makeRecordings: { day, id in
            [recording(ownerID, from: local(day: day, hour: 15), to: local(day: day, hour: 16),
                       walk: true, energy: 360, linkedTo: id)]
        }).endurance
        XCTAssertEqual([e19, e20, e1199, longRun.endurance], [55.2, 55.1, 55.1, 56.5])
        XCTAssertEqual(lateWalk, 56.5)

        func staleLift(_ offsetSeconds: TimeInterval) throws -> Double {
            try score(endHour: 15, endMinute: 10, makeLogs: { _ in [] }, makeRecordings: { day, id in
                let s = local(day: day, hour: 8).addingTimeInterval(offsetSeconds)
                let e = s.addingTimeInterval(3_600)
                return [recording(ownerID, from: s, to: e, energy: 360, linkedTo: id)]
            }).health
        }
        XCTAssertEqual(try staleLift(120), try staleLift(30))
    }

    func testAttachingEarlierWatchRestartsPreservesAvatarHealth() throws {
        var data = APEXDebugFixture.dashboard(userID: ownerID)
        data.profile?.baselineDate = "2026-11-01"
        data.orbitRuns = []
        data.workoutSessions = []
        var rows: [ImportedActivity] = []
        for day in 3...7 {
            let start = local(day: day, hour: 8)
            let workout = session(date: start.apexDateKey, startedAt: start.ISO8601Format(),
                                  completedAt: local(day: day, hour: 8, minute: 33).ISO8601Format())
            data.workoutSessions.append(workout)
            let restart = local(day: day, hour: 7, minute: 41)
            rows += [recording(ownerID, from: local(day: day, hour: 6, minute: 43), to: restart, energy: 152.8),
                     recording(ownerID, from: restart, to: start, energy: 45.7),
                     recording(ownerID, from: local(day: day, hour: 8, minute: 8), to: local(day: day, hour: 10, minute: 12),
                               energy: 315.4, linkedTo: workout.id)]
        }
        data.workoutLogs = data.workoutSessions.map { log(sessionID: $0.id) }
        func health(_ activities: [ImportedActivity]) throws -> Double {
            data.importedActivities = activities
            var input = try XCTUnwrap(FitnessBrainService.engineInput(from: data))
            input.rulesFrom = "2026-11-01"
            return try XCTUnwrap(FitnessBrainEngine.compute(input, throughDate: "2026-11-08").snapshots.last).health
        }
        let byDate = Dictionary(uniqueKeysWithValues: data.workoutSessions.map { ($0.date, $0.id) })
        let before = try health(rows)
        let after = try health(rows.map { $0.linkingToAPEXSession(byDate[$0.date]) })
        XCTAssertTrue(try XCTUnwrap(FitnessBrainService.engineInput(from: data)).importedActivities.isEmpty)
        XCTAssertGreaterThanOrEqual(after, before)
        XCTAssertGreaterThan(after, try health([]))
    }

    func testReceiptOffersFreeWatchRestartAfterMidnightOnTheDayItFinished() throws {
        let start = local(day: 3, hour: 23, minute: 40), end = local(day: 4, hour: 0, minute: 10)
        let workout = session(date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        let restart = recording(ownerID, from: end, to: local(day: 4, hour: 0, minute: 35))
        let later = recording(ownerID, from: local(day: 5, hour: 0), to: local(day: 5, hour: 1))
        var data = DashboardData.empty
        data.workoutSessions = [workout]
        data.importedActivities = [restart, later, recording(otherID, from: end, to: local(day: 4, hour: 1)),
                                   recording(ownerID, from: end, to: local(day: 4, hour: 1), linkedTo: UUID())]
        XCTAssertEqual(WearableWorkoutLinking.receiptRecordings(of: workout, in: data).available, [restart])
        XCTAssertNil(WearableWorkoutLinking.explicitLink(later, to: workout))
        let saved = try XCTUnwrap(WearableWorkoutLinking.explicitLink(restart, to: workout))
        XCTAssertEqual(saved, restart.linkingToAPEXSession(workout.id))
    }

    func testRestartedWatchShowsBothRecordingsAndCountsTheirEnergyButNotTheGap() throws {
        let start = local(day: 3, hour: 13, minute: 55), end = local(day: 3, hour: 16)
        let guided = session(date: start.apexDateKey, startedAt: start.ISO8601Format(), completedAt: end.ISO8601Format())
        let logs = [log(sessionID: guided.id)]
        let firstID = UUID(), hiddenID = UUID()
        let first = recording(ownerID, from: start, to: local(day: 3, hour: 14, minute: 55),
                              energy: 301.5, linkedTo: guided.id, healthID: firstID)
        let restart = recording(ownerID, from: local(day: 3, hour: 15, minute: 20), to: end, energy: 180.5)
        let stale = recording(ownerID, from: start, to: end, energy: 999, healthID: firstID)
        let hidden = recording(ownerID, from: start, to: end, energy: 999, hiddenAt: end.ISO8601Format(), healthID: hiddenID)
        let imports = [restart, hidden, stale, first, restart,
                       recording(ownerID, from: start, to: end, energy: 999, healthID: hiddenID),
                       recording(otherID, from: start, to: end, energy: 999, linkedTo: guided.id)]
        var data = DashboardData.empty
        data.workoutSessions = [guided]
        data.workoutLogs = logs
        data.importedActivities = [first]
        let single = WearableWorkoutLinking.recordings(of: guided, in: data)
        XCTAssertEqual(single, [first])
        XCTAssertEqual(WearableWorkoutLinking.totals(of: single).activeEnergyKcal, 301.5)
        data.importedActivities = imports
        let history = WorkoutReceipt.finishedHistory(sessions: [guided], days: [], importedActivities: imports,
                                                     logs: logs, date: guided.date, ownerID: ownerID, limit: nil)
        XCTAssertEqual(history.map(\.id), [guided.id])
        guard case let .apex(item) = try XCTUnwrap(history.first) else { return XCTFail("Missing guided receipt") }
        XCTAssertEqual(item.linkedWearables.map(\.id), [first.id, restart.id])
        XCTAssertEqual(item.linkedWearable?.id, restart.id)
        XCTAssertEqual(item.linkedWearables, WearableWorkoutLinking.recordings(of: guided, in: data))
        let totals = WearableWorkoutLinking.totals(of: item.linkedWearables)
        XCTAssertEqual(totals.durationMinutes, 100)
        XCTAssertEqual(totals.activeEnergyKcal, 482)
        XCTAssertNil(totals.distanceKM)
        let insights = WorkoutInsights.summarize(ownerID: ownerID, from: guided.date, to: guided.date,
                                                 sessions: [guided], logs: logs, importedActivities: imports)
        XCTAssertEqual(insights.workouts, 1)
        XCTAssertEqual(insights.durationMinutes, totals.durationMinutes)
        XCTAssertEqual(insights.activeEnergyKcal, totals.activeEnergyKcal)
        let walk = recording(ownerID, from: local(day: 3, hour: 8), to: local(day: 3, hour: 9), walk: true, energy: 90)
        let separate = WorkoutReceipt.finishedHistory(
            sessions: [guided], days: [], importedActivities: imports + [walk], logs: logs,
            separations: [try XCTUnwrap(restart.healthKitWorkoutID): [guided.id]],
            date: guided.date, ownerID: ownerID, limit: nil)
        XCTAssertEqual(Set(separate.map(\.id)), [guided.id, restart.id, walk.id])
        guard case let .apex(kept) = try XCTUnwrap(separate.first(where: { $0.id == guided.id })) else {
            return XCTFail("Missing guided receipt")
        }
        XCTAssertEqual(kept.linkedWearables, [first])
    }

    func testExplicitEarlierWatchSegmentsCountInFullEvenWhenTheGuidedClockStartedLate() throws {
        func at(_ hour: Int, _ minute: Int, _ second: Int) -> Date {
            local(day: 4, hour: hour, minute: minute).addingTimeInterval(Double(second))
        }
        let guided = session(date: at(15, 12, 20).apexDateKey, startedAt: at(15, 12, 20).ISO8601Format(),
                             completedAt: at(15, 45, 39).ISO8601Format())
        let logs = [log(sessionID: guided.id)]
        let first = recording(ownerID, from: at(13, 55, 38), to: at(14, 53, 33), energy: 250)
        let second = recording(ownerID, from: at(14, 53, 43), to: at(15, 12, 27), energy: 90)
        let last = recording(ownerID, from: at(15, 20, 53), to: at(17, 24, 57), energy: 480)
        let automatic = WearableWorkoutLinking.automaticLinks(sessions: [guided], logs: logs, activities: [last, second, first],
                                                              exercises: [], ownerID: ownerID, separations: [:])
        XCTAssertEqual(automatic.map(\.id), [last.id], "Seven seconds of overlap cannot claim a separate workout.")
        let linked = try [second, first].map { try XCTUnwrap(WearableWorkoutLinking.explicitLink($0, to: guided)) }
        let history = WorkoutReceipt.finishedHistory(sessions: [guided], days: [], importedActivities: automatic + linked,
                                                     logs: logs, date: guided.date, ownerID: ownerID, limit: nil)
        XCTAssertEqual(history.map(\.id), [guided.id])
        guard case let .apex(item) = try XCTUnwrap(history.first) else { return XCTFail("Missing guided receipt") }
        XCTAssertEqual(item.linkedWearables.map(\.id), [first.id, second.id, last.id])
        let totals = WearableWorkoutLinking.totals(of: item.linkedWearables)
        XCTAssertEqual(totals.durationMinutes, 58 + 19 + 124)
        XCTAssertEqual(totals.activeEnergyKcal, 820)
    }

    func testOverlapWithAnUnmeasuredSegmentDoesNotHideTheAvailableCalories() {
        let workout = UUID()
        let empty = recording(ownerID, from: local(day: 3, hour: 14), to: local(day: 3, hour: 15), linkedTo: workout)
        let measured = recording(ownerID, from: local(day: 3, hour: 14, minute: 10),
                                 to: local(day: 3, hour: 14, minute: 55), energy: 248, linkedTo: workout)
        XCTAssertNil(WearableWorkoutLinking.totals(of: [empty]).activeEnergyKcal)
        let totals = WearableWorkoutLinking.totals(of: [measured, empty])
        XCTAssertEqual(totals.durationMinutes, 60)
        XCTAssertEqual(totals.activeEnergyKcal, 248)
    }

    func testTwoRecordingsOfOneWorkoutCountTheTimeTheyShareOnce() {
        // The Watch and a running app both write the same run to Health; both are joined to the workout.
        let workout = session(date: local(day: 9, hour: 6).apexDateKey, startedAt: local(day: 9, hour: 6).ISO8601Format(),
                              completedAt: local(day: 9, hour: 7).ISO8601Format())
        func run(_ name: String, from start: Date, to end: Date, kcal: Double, km: Double, bundle: String) -> ImportedActivity {
            ImportedActivity(
                id: UUID(), userID: ownerID, date: start.apexDateKey, kind: "endurance", activity: name,
                durationMinutes: Int(end.timeIntervalSince(start) / 60), source: name, healthKitWorkoutID: UUID(),
                startedAt: start.ISO8601Format(), endedAt: end.ISO8601Format(), workoutNameKey: "health.workout.outdoor_run",
                distanceKM: km, activeEnergyKcal: kcal, sourceBundleIdentifier: bundle, apexWorkoutSessionID: workout.id)
        }
        let watch = run("Outdoor Run", from: local(day: 9, hour: 6), to: local(day: 9, hour: 7), kcal: 600, km: 10,
                        bundle: "com.apple.health")
        let app = run("Morning Run", from: local(day: 9, hour: 6, minute: 2), to: local(day: 9, hour: 7, minute: 5),
                      kcal: 570, km: 10.4, bundle: "com.example.runs")
        let inside = run("Intervals", from: local(day: 9, hour: 6, minute: 20), to: local(day: 9, hour: 6, minute: 40),
                         kcal: 250, km: 4, bundle: "com.example.intervals")
        let week = WorkoutInsights.summarize(ownerID: ownerID, from: "2026-11-08", to: "2026-11-14", sessions: [workout],
                                             logs: [], importedActivities: [watch, app, inside])
        XCTAssertEqual(week.workouts, 1)
        XCTAssertEqual(week.durationMinutes, 65, "06:00 to 07:05, not 60 + 63 + 20 minutes.")
        // The running app's five minutes past the Watch's finish, at its own rate; the intervals add nothing.
        XCTAssertEqual(week.activeEnergyKcal ?? 0, 600 + 570 * 5 / 63, accuracy: 0.001)
        XCTAssertEqual(week.distanceKM ?? 0, 10 + 10.4 * 5 / 63, accuracy: 0.0001)

        // Recordings of two separate halves of one workout share nothing: both count in full, as before.
        let firstHalf = run("Outdoor Run", from: local(day: 9, hour: 6), to: local(day: 9, hour: 6, minute: 30), kcal: 300,
                            km: 5, bundle: "com.apple.health")
        let secondHalf = run("Outdoor Run", from: local(day: 9, hour: 6, minute: 30), to: local(day: 9, hour: 7), kcal: 280,
                             km: 5, bundle: "com.apple.health")
        let halves = WorkoutInsights.summarize(ownerID: ownerID, from: "2026-11-08", to: "2026-11-14", sessions: [workout],
                                               logs: [], importedActivities: [firstHalf, secondHalf])
        XCTAssertEqual(halves.durationMinutes, 60)
        XCTAssertEqual(halves.activeEnergyKcal, 580)
        XCTAssertEqual(halves.distanceKM, 10)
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
        /* The comparison counts through Workout insights, which reads the same finished workouts, by way of the span
           its totals use. */
        for (file, count) in [("Orbit/OrbitHomeView.swift", "StrengthProgress.finishedWorkouts("),
                              ("Avatar/AvatarView.swift", "StrengthProgress.finishedWorkouts("),
                              ("Avatar/ProgressComparisonView.swift", "ProgressPhotoEngine.between(")] {
            let source = try String(contentsOf: features.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(source.contains(count), file)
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
        // The split squat holds 12 kg in each hand for 10 a side: 2 × 12 × 20.
        XCTAssertEqual(summary.volumeKG, 6 * 12 * 2 + 2 * 12 * 20)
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
        XCTAssertEqual(summary.localizedRange(locale: Locale(identifier: "en_US")), "Nov 8, 2025".unbroken + " – " + "Nov 8, 2026".unbroken)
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
