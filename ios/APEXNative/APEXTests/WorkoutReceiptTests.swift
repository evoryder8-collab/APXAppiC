/*
 * The receipt numbers, matching the web's WorkoutStatsSheet:
 *   volume = sum of weight x reps over non-skipped strength sets
 *   working sets = the performed sets Insights counts, conditioning episodes aside
 *   movements = every exercise performed, conditioning included
 */
import XCTest
import HealthKit
@testable import APEX

extension SkillMedalTests {
    func testAccountMidnightChangesTheQuestWeekAndBrowsingDayWithoutRedatingTheReceipt() throws {
        let app = AppSession(developerSandboxRole: .coach)
        let sunday = workout("2026-12-13")
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.settings?.addons["time_zone"] = .string("America/Los_Angeles")
        data.workoutSessions = [sunday]
        data.workoutLogs = [drill("heel_toe_walk", in: sunday)]
        app.data = data
        let before = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-14T07:59:00Z"))
        let after = before.addingTimeInterval(60)
        XCTAssertEqual(data.accountDay(at: before), sunday.date)
        app.browsingDate = data.accountCalendarDate(at: before)
        app.followTodayAcrossMidnight(now: before)
        XCTAssertEqual(app.questHistory(for: owner, now: before).current, ["heel_toe_walk"])
        app.followTodayAcrossMidnight(now: after)
        XCTAssertEqual(app.browsingDate.apexDateKey, "2026-12-14")
        XCTAssertTrue(app.questHistory(for: owner, now: after).current.isEmpty)
        XCTAssertEqual(app.data.workoutSessions.first?.date, sunday.date)

        data.settings?.addons["time_zone"] = .string("Pacific/Kiritimati")
        XCTAssertEqual(data.accountDay(at: before), "2026-12-14")
        data.settings?.addons["time_zone"] = .string("invalid")
        XCTAssertEqual(data.accountTimeZone, .current)
        data.settings = APEXDebugFixture.dashboard(userID: UUID()).settings
        data.settings?.addons["time_zone"] = .string("Pacific/Kiritimati")
        XCTAssertEqual(data.accountTimeZone, .current)
    }
}

final class WorkoutReceiptTests: XCTestCase {
    @MainActor
    func testReceiptDurationUsesHoursOnlyFromSixtyMinutes() {
        let language = LanguageState.shared
        let previous = language.language
        defer { language.language = previous }
        language.language = .english
        for (minutes, expected) in [(1, "1 min"), (59, "59 min"), (60, "1h"), (61, "1h 1min"),
                                    (110, "1h 50min"), (120, "2h"), (124, "2h 4min"), (201, "3h 21min")] {
            XCTAssertEqual(language.receiptDuration(minutes), expected)
        }
        language.language = .thai
        XCTAssertEqual(language.receiptDuration(110), "1ชม. 50นาที")
    }

    func testFlyingLungeMovieFollowsTheRepClockThroughHoldAndReset() throws {
        let url = try XCTUnwrap(FlyingLungePlayback.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        for t in [0.0, 1.3, 2, 2.5, 3, 3.25] {
            XCTAssertEqual(FlyingLungePlayback(elapsed: t).seconds, t, accuracy: 0.001)
        }
        func custom(_ t: Double) -> FlyingLungePlayback {
            .init(elapsed: t, down: 4, hold: 1, up: 2, duration: 7.4, target: 2)
        }
        XCTAssertEqual(custom(2).rate, 0.5)
        XCTAssertEqual(custom(4.5).seconds, 2)
        XCTAssertEqual(custom(4.5).rate, 0)
        XCTAssertEqual(custom(6).seconds, 2.5)
        XCTAssertEqual(custom(6).rate, 0.5)
        XCTAssertEqual(custom(7.4).seconds, 0)
        XCTAssertEqual(custom(14.9).rate, 0)
    }

    @MainActor
    func testWorkoutCompletionDefaultsOnlyEligibleRowsForTheCurrentOwnerAndKeepsEffortOnRetry() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        var data = APEXDebugFixture.dashboard(userID: owner)
        let day = try XCTUnwrap(data.programDays.first { $0.userID == owner })
        let strength = Exercise(
            id: UUID(), userID: owner, programDayID: day.id, name: "Bench Press", sets: 4,
            repMin: 8, repMax: 10, repUnit: "reps", perSide: false, restSeconds: 90,
            tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "", notes: "", incrementKG: 2.5,
            isLite: false, optional: false, sortOrder: 0
        )
        let timed = Exercise(
            id: UUID(), userID: owner, programDayID: day.id, name: "Timed Exercise", sets: 1,
            repMin: 8, repMax: 10, repUnit: "seconds", perSide: false, restSeconds: 90,
            tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "", notes: "", incrementKG: 0,
            isLite: false, optional: false, sortOrder: 1
        )
        data.exercises.append(contentsOf: [strength, timed])
        data.settings?.addons["default_rir_zero"] = .bool(true)
        app.data = data
        let operation = try XCTUnwrap(app.accountOperationLease())
        var inputs = TrackedWorkout.setInputs(for: [strength, timed])
        for index in inputs.indices {
            inputs[index].reps = 8
        }
        inputs[0] = GuidedWorkout.setInput(for: strength, setNumber: 1, measuredWork: 8, signedLoadKG: 20, skipped: false)
        inputs[1].rir = 0
        inputs[2].rir = 8
        inputs[3].skipped = true
        let start = Date(timeIntervalSince1970: 1710000000)
        let receiptID = try await app.completeWorkout(day: day, setInputs: inputs, lite: false, startedAt: start,
                                                      finishedAt: start, completionDate: "2024-03-09", operation: operation)
        let id = try XCTUnwrap(receiptID)
        func rows(_ exercise: Exercise) -> [WorkoutLog] {
            app.data.workoutLogs.filter { $0.sessionID == id && $0.exerciseID == exercise.id }
                .sorted { $0.setNumber < $1.setNumber }
        }
        XCTAssertEqual(rows(strength).map(\.rir), [0, 0, 8, nil])
        XCTAssertEqual(rows(strength).map { $0.rirDefaulted == true }, [true, false, false, false])
        XCTAssertEqual(rows(timed).map(\.rir), [nil])

        app.data.settings?.addons["default_rir_zero"] = .bool(false)
        _ = try await app.completeWorkout(day: day, setInputs: inputs, lite: false, startedAt: start,
                                          finishedAt: start, completionDate: "2024-03-09", operation: operation)
        XCTAssertEqual(rows(strength).first?.rirDefaulted, true)

        app.data.settings?.addons["default_rir_zero"] = .bool(true)
        let first = try XCTUnwrap(rows(strength).first)
        let added = try await app.addWorkoutSet(after: first.id, operation: operation)
        XCTAssertTrue(added)
        XCTAssertEqual(rows(strength).last?.rirDefaulted, true)
        var draft = WorkoutReceipt.editInput(first)
        draft.reps = 9
        _ = try await app.updateWorkoutLog(id: first.id, draft: draft, operation: operation)
        XCTAssertEqual(rows(strength).first?.rirDefaulted, true)
        draft.rirDefaulted = false
        _ = try await app.updateWorkoutLog(id: first.id, draft: draft, operation: operation)
        XCTAssertEqual(rows(strength).first?.rir, 0)
        XCTAssertEqual(rows(strength).first?.rirDefaulted, false)
        draft.rir = 10
        _ = try await app.updateWorkoutLog(id: first.id, draft: draft, operation: operation)
        let reopened = try XCTUnwrap(rows(strength).first)
        XCTAssertEqual(WorkoutReceipt.editInput(reopened).rir, 10)
        XCTAssertTrue(ExerciseLogging.factSummary(reopened).contains("RIR 10"))
        draft.rir = nil
        _ = try await app.updateWorkoutLog(id: first.id, draft: draft, operation: operation)
        XCTAssertNil(rows(strength).first?.rir)
    }

    func testDefaultedRIRSurvivesPayloadRoundTripAndCannotImplyProgress() throws {
        let owner = UUID()
        let reported = WorkoutLog(id: UUID(), userID: owner, sessionID: UUID(), exerciseID: nil,
                                  exerciseName: "Bench Press", setNumber: 1, weightKG: 20, reps: 8, rir: 3,
                                  skipped: false, overrideFlag: false, createdAt: "")
        var inferred = reported
        inferred.rir = 0
        inferred.rirDefaulted = true
        let data = try JSONEncoder().encode(inferred)
        let decoded = try JSONDecoder().decode(WorkoutLog.self, from: data)
        XCTAssertEqual(decoded, inferred)
        let descriptor = ExerciseLogging.descriptor(movementNamed: reported.exerciseName)
        XCTAssertEqual(ProgressionEngine.compare(previous: reported, current: decoded, descriptor: descriptor), .incomparable)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "rir_defaulted")
        let legacyRow = try JSONDecoder().decode(WorkoutLog.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(legacyRow.rirDefaulted)
        XCTAssertEqual(legacyRow.rir, 0)
        let rewritten = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacyRow)) as? [String: Any])
        XCTAssertEqual(rewritten["rir_defaulted"] as? Bool, false)
        XCTAssertEqual(ProgressionEngine.compare(previous: reported, current: legacyRow, descriptor: descriptor), .regressed)
    }

    @MainActor
    func testWarmupWalkReceiptSurvivesRetryAndKeepsOnlyObservedFacts() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        var data = APEXDebugFixture.dashboard(userID: owner)
        let day = ProgramDay(id: UUID(), userID: owner, programID: try XCTUnwrap(data.programs.first?.id),
            weekday: 7, name: "Rest · Full recovery", dayType: "mobility", estimatedMinutes: 0,
            warmupNote: "Full rest. A gentle walk is optional.", sortOrder: 1)
        data.programDays.append(day)
        data.activityTypes.append(timingTestActivityType())
        data.workoutSessions = []
        data.workoutLogs = []
        data.activityLogs = []
        app.data = data
        let operation = try XCTUnwrap(app.accountOperationLease())
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2020-11-01T10:00:00Z"))
        XCTAssertNil(PlayerTimeline.WarmupOnly(total: 180, remaining: 180, text: day.warmupNote))
        let walk = try XCTUnwrap(PlayerTimeline.WarmupOnly(total: 180, remaining: 60, text: day.warmupNote))
        XCTAssertTrue(walk.walking)
        XCTAssertTrue(PlayerTimeline.WarmupOnly.canRestore(phase: "complete", index: 0, set: 1, exercises: []))
        let unsaved = try await app.completeWorkout(day: day, setInputs: [], lite: false, startedAt: start,
                                                     finishedAt: nil, completionDate: "2020-11-01", operation: operation)
        XCTAssertNil(unsaved)
        for _ in 0..<2 {
            _ = try await app.completeWorkout(day: day, setInputs: [], lite: false, startedAt: start, finishedAt: nil,
                                              warmupOnly: walk, completionDate: "2020-11-01", operation: operation)
        }
        let receipt = try XCTUnwrap(app.data.workoutSessions.first)
        XCTAssertEqual(app.data.workoutSessions.count, 1)
        XCTAssertEqual(receipt.date, "2020-11-01")
        XCTAssertTrue(receipt.isEventRecovery)
        XCTAssertNil(receipt.completedAt)
        XCTAssertEqual(PlayerTimeline.WarmupOnly(notes: receipt.notes), walk)
        XCTAssertTrue(app.data.workoutLogs.isEmpty)
        XCTAssertTrue(app.data.activityLogs.isEmpty)
        XCTAssertEqual(WorkoutInsights.summarize(ownerID: owner, from: receipt.date, to: receipt.date, sessions: [receipt],
                                                  logs: [], importedActivities: []).durationMinutes, 2)
    }

    @MainActor
    func testReceiptEditsDurablyQueueParentBeforeSetsForStandardAndInvitedAccounts() async throws {
        for role in [DeveloperSandboxRole.coach, .invitedClient] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = OfflineStore(rootURL: root)
            let app = AppSession(developerSandboxRole: role, offlineStore: store)
            let owner = try XCTUnwrap(app.profile?.userID)
            var data = APEXDebugFixture.dashboard(userID: owner)
            XCTAssertEqual(data.profile?.profileKind, .standard)
            let exercise = try XCTUnwrap(data.exercises.first)
            let receipt = workout(userID: owner, dayID: exercise.programDayID, completedAt: "2026-08-26T09:00:00Z")
            let row = WorkoutLog(id: UUID(), userID: owner, sessionID: receipt.id, exerciseID: exercise.id,
                exerciseName: exercise.name, setNumber: 1, weightKG: 20.125, reps: 10, rir: 2,
                skipped: false, overrideFlag: false, createdAt: "2026-08-26T09:00:00Z")
            data.workoutSessions = [receipt]
            data.workoutLogs = [row]
            app.data = data
            let operation = try XCTUnwrap(app.accountOperationLease())
            var draft = WorkoutReceipt.editInput(row)
            let unchanged = try await app.updateWorkoutLog(id: row.id, draft: draft, operation: operation)
            let initialQueue = try await store.pendingOperations(for: owner)
            XCTAssertTrue(unchanged)
            XCTAssertTrue(initialQueue.isEmpty)
            XCTAssertEqual(app.data.workoutLogs.first?.weightKG, 20.125)
            draft.reps = 12
            let saved = try await app.updateWorkoutLog(id: row.id, draft: draft, operation: operation)
            XCTAssertTrue(saved)
            let queued = try await store.pendingOperations(for: owner)
            XCTAssertEqual(queued.map(\.table), ["workout_sessions", "workout_logs"])
            let cached = try await store.loadDashboard(for: owner)
            XCTAssertEqual(cached?.workoutLogs.first?.reps, 12)
            XCTAssertEqual(app.data.workoutLogs.first?.id, row.id)
            XCTAssertEqual(app.data.workoutSessions, [receipt])
            if queued.count == 2 {
                let parent = try JSONDecoder().decode(WorkoutSession.self, from: XCTUnwrap(queued[0].payload))
                let child = try JSONDecoder().decode(WorkoutLog.self, from: XCTUnwrap(queued[1].payload))
                XCTAssertEqual(child.sessionID, parent.id)
                XCTAssertEqual(child.userID, owner)
                XCTAssertEqual(child.reps, 12)
                let server = ReceiptDependencyReplayProbe()
                let paused = await OfflineQueueDrainer.drain(queued,
                    replay: { try await server.replay($0) },
                    remove: { try await store.removeOperation($0.id, for: owner) },
                    quarantine: { try await store.quarantine($0, reason: $1, for: owner) },
                    refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
                XCTAssertTrue(paused.paused)
                XCTAssertEqual(paused.succeeded, 0)
                let retry = try await store.pendingOperations(for: owner)
                XCTAssertEqual(retry.map(\.id), queued.map(\.id))
                let completed = await OfflineQueueDrainer.drain(retry,
                    replay: { try await server.replay($0) },
                    remove: { try await store.removeOperation($0.id, for: owner) },
                    quarantine: { try await store.quarantine($0, reason: $1, for: owner) },
                    refreshAuthentication: {}, classify: SyncFailurePolicy.classify)
                XCTAssertEqual(completed.succeeded, 2)
                XCTAssertEqual(completed.quarantined, 0)
                let stored = await server.recordedLogs
                XCTAssertEqual(stored[row.id]?.reps, 12)
            }
            // A missing or foreign parent cannot produce a supposedly successful edit.
            app.data.workoutSessions = []
            draft.reps = 99
            let orphaned = try await app.updateWorkoutLog(id: row.id, draft: draft, operation: operation)
            XCTAssertFalse(orphaned)
            XCTAssertEqual(app.data.workoutLogs.first?.reps, 12)
            app.data.workoutSessions = [workout(id: receipt.id, userID: UUID(), dayID: exercise.programDayID,
                completedAt: "2026-08-26T09:00:00Z")]
            let foreign = try await app.updateWorkoutLog(id: row.id, draft: draft, operation: operation)
            XCTAssertFalse(foreign)
            let otherQueue = try await store.pendingOperations(for: UUID())
            XCTAssertTrue(otherQueue.isEmpty)
        }
    }

    @MainActor
    func testAnAddedSetFollowsTheExercisesLastSetAndIsQueuedBehindItsWorkout() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let app = AppSession(developerSandboxRole: .invitedClient, offlineStore: store)
        let owner = try XCTUnwrap(app.profile?.userID)
        var data = APEXDebugFixture.dashboard(userID: owner)
        let exercise = try XCTUnwrap(data.exercises.first)
        let receipt = workout(userID: owner, dayID: exercise.programDayID, completedAt: "2026-12-03T09:00:00Z")
        func row(_ set: Int, _ weight: Double?, _ reps: Int?, skipped: Bool = false, session: UUID) -> WorkoutLog {
            WorkoutLog(id: UUID(), userID: owner, sessionID: session, exerciseID: exercise.id,
                exerciseName: exercise.name, setNumber: set, weightKG: weight, reps: reps, rir: 2,
                movementID: exercise.movementID, skipped: skipped, overrideFlag: false, createdAt: "2026-12-03T09:00:00Z")
        }
        let done = row(2, 5, 10, session: receipt.id)
        let recorded = [row(1, 5, 12, session: receipt.id), done, row(3, nil, nil, skipped: true, session: receipt.id)]
        data.workoutSessions = [receipt]
        data.workoutLogs = recorded + [row(9, 20, 5, session: UUID())]
        app.data = data
        let operation = try XCTUnwrap(app.accountOperationLease())

        let saved = try await app.addWorkoutSet(after: done.id, operation: operation)

        XCTAssertTrue(saved)
        let added = try XCTUnwrap(app.data.workoutLogs.last)
        XCTAssertFalse(recorded.map(\.id).contains(added.id))
        XCTAssertEqual(added.sessionID, receipt.id)
        XCTAssertEqual(added.exerciseID, exercise.id)
        XCTAssertEqual(added.setNumber, 4, "numbered after the exercise's last set in this workout only")
        XCTAssertEqual(added.weightKG, 5)
        XCTAssertEqual(added.reps, 10)
        XCTAssertNil(added.rir, "effort is not copied from another set")
        XCTAssertFalse(added.skipped)
        let queued = try await store.pendingOperations(for: owner)
        XCTAssertEqual(queued.map(\.table), ["workout_sessions", "workout_logs"])
        let cached = try await store.loadDashboard(for: owner)
        XCTAssertEqual(cached?.workoutLogs.last?.id, added.id)

        // Only the exercise's last set can be removed, and its removal waits behind the save of that set.
        let notLast = try await app.removeWorkoutSet(id: done.id, operation: operation)
        XCTAssertFalse(notLast)
        let removed = try await app.removeWorkoutSet(id: added.id, operation: operation)
        XCTAssertTrue(removed)
        XCTAssertFalse(app.data.workoutLogs.contains { $0.id == added.id })
        let afterRemoval = try await store.pendingOperations(for: owner)
        XCTAssertEqual(afterRemoval.map(\.kind), [.upsert, .upsert, .delete])
        XCTAssertEqual(afterRemoval.last?.table, "workout_logs")
        let cachedAfterRemoval = try await store.loadDashboard(for: owner)
        XCTAssertFalse(cachedAfterRemoval?.workoutLogs.contains { $0.id == added.id } ?? true)

        app.data.workoutSessions = []
        let orphaned = try await app.addWorkoutSet(after: done.id, operation: operation)
        XCTAssertFalse(orphaned)
        XCTAssertEqual(app.data.workoutLogs.count, recorded.count + 1)
    }

    @MainActor
    func testAMovementBeyondThePlanJoinsAFinishedWorkoutAndCanLeaveItWhole() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineStore(rootURL: root)
        let app = AppSession(developerSandboxRole: .invitedClient, offlineStore: store)
        let owner = try XCTUnwrap(app.profile?.userID)
        var data = APEXDebugFixture.dashboard(userID: owner)
        let exercise = try XCTUnwrap(data.exercises.first)
        let receipt = workout(userID: owner, dayID: exercise.programDayID, completedAt: "2026-12-08T09:00:00Z")
        let planned = WorkoutLog(id: UUID(), userID: owner, sessionID: receipt.id, exerciseID: exercise.id,
            exerciseName: exercise.name, setNumber: 1, weightKG: 5, reps: 12, rir: 2,
            movementID: exercise.movementID, skipped: false, overrideFlag: false, createdAt: "2026-12-08T09:00:00Z")
        data.workoutSessions = [receipt]
        data.workoutLogs = [planned]
        app.data = data
        let operation = try XCTUnwrap(app.accountOperationLease())
        let extra = try XCTUnwrap(ExerciseCatalog.search("Flying Lunges", category: "all", language: .english).first)
        XCTAssertEqual(extra.id, "flying_lunge")
        XCTAssertTrue(extra.perSide)
        XCTAssertEqual(extra.name, "Flying Lunge")

        let saved = try await app.addWorkoutExercise(extra, sessionID: receipt.id, operation: operation)

        XCTAssertTrue(saved)
        let first = try XCTUnwrap(app.data.workoutLogs.last)
        XCTAssertEqual(first.sessionID, receipt.id)
        XCTAssertNil(first.exerciseID, "it is not one of the plan's exercises")
        XCTAssertEqual(first.exerciseName, extra.name)
        XCTAssertEqual(first.movementID, extra.movementID)
        XCTAssertEqual(first.setNumber, 1)
        XCTAssertEqual(first.reps, extra.reps, "starts from the library's suggestion, ready to correct")
        XCTAssertEqual(first.weightKG, 0)
        XCTAssertFalse(first.skipped)

        // Picking a movement the workout already holds adds a set to it, so no set number repeats.
        _ = try await app.addWorkoutExercise(extra, sessionID: receipt.id, operation: operation)
        XCTAssertEqual(app.data.workoutLogs.last?.setNumber, 2)
        let cached = try await store.loadDashboard(for: owner)
        let savedSets = cached?.workoutLogs.filter { $0.sessionID == receipt.id && $0.movementID == "flying_lunge" }
        XCTAssertEqual(savedSets?.map(\.setNumber), [1, 2])
        let samePlanned = ExerciseCatalogItem(id: "same", movementID: exercise.movementID ?? "", name: exercise.name,
            category: extra.category, categories: extra.categories, equipment: extra.equipment, muscles: extra.muscles,
            dayType: extra.dayType, sets: 1, reps: 1, rest: extra.rest, unit: "reps", perSide: false, loadable: true,
            incrementKG: extra.incrementKG, names: [:], aliases: [:])
        let again = WorkoutReceipt.addedExercise(samePlanned, to: receipt, in: app.data.workoutLogs, now: Date())
        XCTAssertEqual(again.exerciseID, exercise.id)
        XCTAssertEqual(again.setNumber, 2)

        // The added movement can be taken out to its last set; the planned exercise keeps its only one.
        let second = try XCTUnwrap(app.data.workoutLogs.last)
        let removedSecond = try await app.removeWorkoutSet(id: second.id, operation: operation)
        let removedFirst = try await app.removeWorkoutSet(id: first.id, operation: operation)
        XCTAssertTrue(removedSecond)
        XCTAssertTrue(removedFirst)
        XCTAssertEqual(app.data.workoutLogs.map(\.id), [planned.id])
        XCTAssertNil(WorkoutReceipt.removableSet(ofTheExerciseOf: planned, in: app.data.workoutLogs))
        // A workout made only of one added movement keeps its last set, so it never becomes empty.
        XCTAssertNil(WorkoutReceipt.removableSet(ofTheExerciseOf: first, in: [first]))

        let foreign = try await app.addWorkoutExercise(extra, sessionID: UUID(), operation: operation)
        XCTAssertFalse(foreign)
    }

    func testAnExerciseKeepsItsOnlySetAndGivesUpOnlyItsLast() {
        let workout = UUID(), press = UUID()
        let only = log("Hammer Curl", set: 1, weight: 5, reps: 12, session: workout, exerciseID: UUID())
        let first = log("Overhead Press", set: 1, weight: 5, reps: 12, session: workout, exerciseID: press)
        let last = log("Overhead Press", set: 4, weight: 5, reps: 10, session: workout, exerciseID: press)
        let elsewhere = log("Overhead Press", set: 9, weight: 5, reps: 10, exerciseID: press)
        let sets = [only, first, last, elsewhere]

        XCTAssertNil(WorkoutReceipt.removableSet(ofTheExerciseOf: only, in: sets))
        XCTAssertEqual(WorkoutReceipt.removableSet(ofTheExerciseOf: first, in: sets)?.id, last.id)
        XCTAssertEqual(WorkoutReceipt.removableSet(ofTheExerciseOf: last, in: sets)?.id, last.id)
    }

    func testATypedDurationPlacesTheStartAndCountsInTheInsights() throws {
        let finish = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z"))
        let start = try XCTUnwrap(WorkoutReceipt.start(finishing: finish, afterMinutes: 45))
        XCTAssertEqual(WorkoutInsights.validDurationMinutes(startedAt: start.ISO8601Format(), completedAt: finish.ISO8601Format()), 45)
        XCTAssertNil(WorkoutReceipt.start(finishing: finish, afterMinutes: 0), "no duration leaves the workout without a start")
        // Longer than a workout can count for is held at six hours, not silently dropped from the totals.
        let capped = try XCTUnwrap(WorkoutReceipt.start(finishing: finish, afterMinutes: 900))
        XCTAssertEqual(WorkoutInsights.validDurationMinutes(startedAt: capped.ISO8601Format(), completedAt: finish.ISO8601Format()), 360)
    }

    @MainActor
    func testStandardAccountTimingEditPreservesReceiptFactsAndLinkedHealthActivity() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.activityTypes.append(timingTestActivityType())
        XCTAssertEqual(data.profile?.profileKind, .standard, "Timing correction must not require a bespoke account.")
        let exercise = try XCTUnwrap(data.exercises.first)
        var receipt = workout(userID: owner, date: "2020-11-01", dayID: exercise.programDayID,
                              completedAt: "2020-11-01T19:00:00Z")
        receipt.startedAt = "2020-11-01T18:00:00Z"
        let logs = (1...2).map { set in
            WorkoutLog(id: UUID(), userID: owner, sessionID: receipt.id, exerciseID: exercise.id,
                exerciseName: exercise.name, setNumber: set, weightKG: 20, reps: 10, rir: 2,
                skipped: false, overrideFlag: false, createdAt: "2020-11-01T19:00:0\(set)Z")
        }
        let generatedID = WorkoutReceipt.generatedActivityID(for: receipt)
        let generated = ActivityLog(id: generatedID, userID: owner, date: receipt.date,
            typeID: "apex-strength", quantity: 1, durationMinutes: 480, computedKcal: 900,
            source: "workout_module", reconciled: false,
            createdAt: receipt.completedAt!, updatedAt: receipt.completedAt!)
        let health = ImportedActivity(id: UUID(), userID: owner, date: receipt.date, kind: "strength",
            activity: "Traditional Strength Training", durationMinutes: 60, source: "Apple Watch",
            healthKitWorkoutID: UUID(), activeEnergyKcal: 210, sourceBundleIdentifier: "com.apple.health")
        let linked = try XCTUnwrap(WearableWorkoutLinking.explicitLink(health, to: receipt))
        data.workoutSessions = [receipt]
        data.workoutLogs = logs
        data.activityLogs = [generated]
        data.importedActivities = [linked]
        app.data = data
        let operation = try XCTUnwrap(app.accountOperationLease())
        let start = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp("2020-11-02T17:00:00Z"))
        let finish = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp("2020-11-02T18:00:00Z"))
        let saved = try await app.updateCompletedWorkoutTiming(id: receipt.id, date: "2020-11-02",
            startedAt: start, completedAt: finish, operation: operation)
        XCTAssertTrue(saved)
        let edited = try XCTUnwrap(app.data.workoutSessions.first)
        XCTAssertEqual(app.data.workoutSessions.count, 1)
        XCTAssertEqual(edited.id, receipt.id)
        XCTAssertEqual(edited.date, "2020-11-02")
        XCTAssertEqual(edited.qualityScore, receipt.qualityScore)
        XCTAssertEqual(app.data.workoutLogs.map(\.id), logs.map(\.id))
        XCTAssertEqual(app.data.workoutLogs.map(\.reps), [10, 10])
        XCTAssertEqual(app.data.workoutLogs.map(\.weightKG), [20, 20])
        XCTAssertEqual(ExternalWorkoutImport.parseTimestamp(app.data.workoutLogs[1].createdAt)?.timeIntervalSince(finish), 2)
        XCTAssertEqual(app.data.activityLogs.map(\.id), [generatedID])
        XCTAssertEqual(app.data.activityLogs.first?.date, "2020-11-02")
        XCTAssertEqual(app.data.activityLogs.first?.durationMinutes, 60)
        XCTAssertEqual(app.data.importedActivities, [linked], "Apple Health source and manual association are immutable.")
        XCTAssertEqual(WorkoutReceipt.generatedActivityID(for: edited), generatedID)
        XCTAssertEqual(WorkoutReceipt.deletionPlan(sessions: app.data.workoutSessions, logs: app.data.workoutLogs,
            activities: app.data.activityLogs, sessionID: edited.id, ownerID: owner)?.activityLogIDs, [generatedID])
        let newHistory = WorkoutReceipt.finishedHistory(sessions: app.data.workoutSessions, days: [],
            importedActivities: [linked], date: "2020-11-02", ownerID: owner, limit: nil)
        XCTAssertEqual(newHistory.count, 1)
        if case let .apex(item) = try XCTUnwrap(newHistory.first) { XCTAssertEqual(item.linkedWearable?.id, linked.id) }
        else { XCTFail("The attached wearable must remain on the moved receipt.") }
        XCTAssertTrue(WorkoutReceipt.finishedHistory(sessions: app.data.workoutSessions, days: [],
            importedActivities: [linked], date: "2020-11-01", ownerID: owner, limit: nil).isEmpty)
        let insights = WorkoutInsights.summarize(ownerID: owner, from: "2020-11-02", to: "2020-11-02",
            sessions: app.data.workoutSessions, logs: app.data.workoutLogs, importedActivities: [linked])
        XCTAssertEqual(insights.workouts, 1)
        XCTAssertEqual(insights.activeDays, 1)
        XCTAssertEqual(insights.activeEnergyKcal, 210)
        XCTAssertNil(WorkoutReceipt.timingCorrection(data: app.data, sessionID: receipt.id, ownerID: UUID(),
            date: "2020-11-02", startedAt: start, completedAt: finish))
        XCTAssertNil(WorkoutReceipt.timingCorrection(data: app.data, sessionID: receipt.id, ownerID: owner,
            date: "2020-11-01", startedAt: start, completedAt: finish), "The calendar date must match the time-zone anchor.")
        XCTAssertNil(WorkoutReceipt.timingCorrection(data: app.data, sessionID: receipt.id, ownerID: owner,
            date: "2020-11-02", startedAt: finish, completedAt: start))
        let manualNotes = ManualWorkout.notes(title: "Evening strength") + "\nFITR_WORKOUT_TIMING_V1|2020-11-01"
        XCTAssertEqual(ManualWorkout.title(fromNotes: manualNotes), "Evening strength")
        XCTAssertFalse(WorkoutReceipt.notesWithoutTimingMetadata(edited.notes).contains("FITR_WORKOUT_TIMING_V1"))
    }

    @MainActor
    func testDelayedGuidedSaveUsesPerformedFinishAndLegacyUnknownEndStaysUnknown() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        app.data = APEXDebugFixture.dashboard(userID: owner)
        app.data.activityTypes.append(timingTestActivityType())
        let exercise = try XCTUnwrap(app.data.exercises.first)
        let day = try XCTUnwrap(app.data.programDays.first { $0.id == exercise.programDayID })
        let operation = try XCTUnwrap(app.accountOperationLease())
        let start = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp("2020-11-01T18:00:00Z"))
        let finish = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp("2020-11-01T19:00:00Z"))
        let inputs = [WorkoutSetInput(exerciseID: exercise.id, exerciseName: exercise.name, setNumber: 1,
                                    weightKG: nil, reps: 8, rir: 2, skipped: false)]
        let saved = try await app.completeWorkout(day: day, setInputs: inputs, lite: false,
            startedAt: start, finishedAt: finish, completionDate: "2020-11-01", operation: operation)
        let id = try XCTUnwrap(saved)
        let receipt = try XCTUnwrap(app.data.workoutSessions.first { $0.id == id })
        XCTAssertEqual(ExternalWorkoutImport.parseTimestamp(receipt.completedAt), finish)
        let activityID = WorkoutReceipt.generatedActivityID(for: receipt)
        let activity = try XCTUnwrap(app.data.activityLogs.first(where: { $0.id == activityID }))
        XCTAssertEqual(activity.durationMinutes, 60, "The later save delay is not exercise duration.")
        let legacy = try await app.completeWorkout(day: day, setInputs: inputs, lite: false,
            startedAt: start.addingTimeInterval(86_400), finishedAt: nil,
            completionDate: "2020-11-02", operation: operation)
        let legacyID = try XCTUnwrap(legacy)
        let legacyReceipt = try XCTUnwrap(app.data.workoutSessions.first { $0.id == legacyID })
        XCTAssertNil(legacyReceipt.completedAt)
        XCTAssertFalse(app.data.activityLogs.contains { $0.id == WorkoutReceipt.generatedActivityID(for: legacyReceipt) })
    }

    private func timingTestActivityType() -> ActivityType {
        ActivityType(id: "apex-strength", category: "Training", name: "Strength training",
            icon: "figure.strengthtraining.traditional", met: 5, inputStyle: .duration,
            defaultDurationMinutes: nil, isTrainingLinked: true, notes: "", distanceFactor: nil, supportsWatch: false)
    }

    func testGeneratedContributionDeletionUsesOwnerScopedCrossClientIdentity() throws {
        let owner = try XCTUnwrap(UUID(uuidString: "11111111-1111-4111-8111-111111111111"))
        let sessionID = try XCTUnwrap(UUID(uuidString: "22222222-2222-4222-8222-222222222222"))
        let receipt = workout(id: sessionID, userID: owner, dayID: UUID(), completedAt: "2026-09-07T23:50:00Z")
        let primary = WorkoutReceipt.generatedActivityID(for: receipt)
        let focus = WorkoutReceipt.generatedActivityID(for: receipt, suffix: ":focus-t25")
        XCTAssertEqual(primary, APEXStableID.scopedUUID(
            namespace: "activity-log:workout:22222222-2222-4222-8222-222222222222",
            date: "2026-08-26", userID: owner
        ))
        func activity(_ id: UUID, userID: UUID? = nil, source: String = "workout_module") -> ActivityLog {
            ActivityLog(id: id, userID: userID ?? owner, date: receipt.date,
                typeID: "apex-strength", quantity: 1, computedKcal: 150, source: source,
                reconciled: false, createdAt: receipt.completedAt!, updatedAt: receipt.completedAt!)
        }
        let unrelated = activity(UUID())
        let external = activity(UUID(), source: "watch")
        let logs = [activity(primary), activity(focus), activity(primary, userID: UUID()), unrelated, external]
        let plan = try XCTUnwrap(WorkoutReceipt.deletionPlan(
            sessions: [receipt], logs: [], activities: logs, sessionID: receipt.id, ownerID: owner
        ))
        XCTAssertEqual(plan.activityLogIDs, [primary, focus])
        let remaining = logs.filter { !($0.userID == owner && plan.activityLogIDs.contains($0.id)) }
        XCTAssertEqual(remaining.count, 3)
        XCTAssertTrue(remaining.contains(unrelated))
        XCTAssertTrue(remaining.contains(external))
        XCTAssertNil(WorkoutReceipt.deletionPlan(
            sessions: [receipt], logs: [], activities: logs, sessionID: receipt.id, ownerID: UUID()
        ))
    }

    func testSelectedTodayAndHistoricalDatesOwnOffScheduleReceiptsAcrossTimezoneBoundaries() throws {
        let owner = UUID()
        for date in ["2026-09-07", "2026-08-26"] {
            let receipt = workout(userID: owner, date: date, dayID: UUID(), completedAt: "2026-09-08T00:10:00-07:00")
            let health = ImportedActivity(id: UUID(), userID: owner, date: date, kind: "strength",
                activity: "Traditional Strength Training", durationMinutes: 30, source: "Apple Watch",
                healthKitWorkoutID: UUID(), activeEnergyKcal: 210, sourceBundleIdentifier: "com.apple.health")
            let linked = try XCTUnwrap(WearableWorkoutLinking.explicitLink(health, to: receipt))
            XCTAssertEqual(WorkoutReceipt.finishedHistory(
                sessions: [receipt], days: [], importedActivities: [linked], date: date, ownerID: owner, limit: nil
            ).count, 1)
            XCTAssertTrue(WorkoutReceipt.finishedHistory(
                sessions: [receipt], days: [], importedActivities: [linked], date: "2026-09-08", ownerID: owner, limit: nil
            ).isEmpty)
            let unlinked = linked.linkingToAPEXSession(nil)
            XCTAssertEqual(unlinked.healthKitWorkoutID, health.healthKitWorkoutID)
            XCTAssertEqual(unlinked.activeEnergyKcal, 210)
            XCTAssertEqual(WorkoutReceipt.finishedHistory(
                sessions: [], days: [], importedActivities: [unlinked], date: date, ownerID: owner, limit: nil
            ).count, 1)
        }
    }

    /// A finished workout with one recorded set, in an account whose queue is kept on disk.
    @MainActor
    private func queuedReceipt(
        root: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    ) async throws -> (
        app: AppSession, store: OfflineStore, owner: UUID, receipt: WorkoutSession, row: WorkoutLog,
        operation: AccountOperationLease, root: URL
    ) {
        let store = OfflineStore(rootURL: root)
        let app = AppSession(developerSandboxRole: .coach, offlineStore: store)
        let owner = try XCTUnwrap(app.profile?.userID)
        var data = APEXDebugFixture.dashboard(userID: owner)
        let exercise = try XCTUnwrap(data.exercises.first)
        let receipt = workout(userID: owner, dayID: exercise.programDayID, completedAt: "2026-08-26T09:00:00Z")
        let row = WorkoutLog(id: UUID(), userID: owner, sessionID: receipt.id, exerciseID: exercise.id,
            exerciseName: exercise.name, setNumber: 1, weightKG: 60, reps: 8, rir: 2,
            skipped: false, overrideFlag: false, createdAt: "2026-08-26T09:00:00Z")
        data.workoutSessions = [receipt]
        data.workoutLogs = [row]
        app.data = data
        return (app, store, owner, receipt, row, try XCTUnwrap(app.accountOperationLease()), root)
    }

    private func payload(_ operation: OfflineOperation) throws -> [String: JSONValue] {
        try JSONDecoder().decode([String: JSONValue].self, from: XCTUnwrap(operation.payload))
    }

    /// A finished workout whose stored plan is four exercises of three sets, with `recorded` sets of each on the receipt.
    @MainActor
    private func plannedReceipt(quality: Double, recorded: [Int]) async throws -> (
        app: AppSession, store: OfflineStore, owner: UUID, receipt: WorkoutSession, plan: [Exercise],
        operation: AccountOperationLease, root: URL
    ) {
        let fixture = try await queuedReceipt()
        let plan = (0..<4).map { index in
            Exercise(id: UUID(), userID: fixture.owner, programDayID: fixture.receipt.programDayID,
                     name: "Movement \(index + 1)", sets: 3, repMin: 8, repMax: 12, repUnit: "reps", perSide: false,
                     restSeconds: 60, tempoUp: 1, tempoDown: 2, tempoPause: 0, tempoNote: "", notes: "",
                     incrementKG: 2.5, isLite: false, optional: false, sortOrder: index)
        }
        var receipt = fixture.receipt
        receipt.qualityScore = quality
        fixture.app.data.exercises = plan
        fixture.app.data.workoutSessions = [receipt]
        fixture.app.data.workoutLogs = zip(plan, recorded).flatMap { exercise, sets in
            (0..<sets).map { set in
                WorkoutLog(id: UUID(), userID: fixture.owner, sessionID: receipt.id, exerciseID: exercise.id,
                           exerciseName: exercise.name, setNumber: set + 1, weightKG: 20, reps: 10, rir: nil,
                           skipped: false, overrideFlag: false, createdAt: "2026-08-26T09:00:00Z")
            }
        }
        return (fixture.app, fixture.store, fixture.owner, receipt, plan, fixture.operation, fixture.root)
    }

    @MainActor
    func testAClearedValueIsSentAsEmptyAndNotLeftAsItWas() async throws {
        let fixture = try await queuedReceipt()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var draft = WorkoutReceipt.editInput(fixture.row)
        draft.rir = nil
        _ = try await fixture.app.updateWorkoutLog(id: fixture.row.id, draft: draft, operation: fixture.operation)

        let queued = try await fixture.store.pendingOperations(for: fixture.owner)
        let sent = try payload(XCTUnwrap(queued.last { $0.table == "workout_logs" }))
        // The server keeps a column the row does not name, so an empty value has to be written out.
        XCTAssertEqual(sent["rir"], .null)
        XCTAssertEqual(sent["duration_seconds"], .null)
        XCTAssertEqual(sent["reps"], .number(8))
        XCTAssertEqual(
            sent.count, Mirror(reflecting: fixture.row).children.count,
            "Every stored value of a set is sent, so one added later cannot be left out."
        )
        let cached = try await fixture.store.loadDashboard(for: fixture.owner)
        XCTAssertNil(cached?.workoutLogs.first?.rir)
        XCTAssertEqual(cached?.workoutLogs.first?.reps, 8)
    }

    @MainActor
    func testReceiptAttachesEarlierRestartsWithoutChangingSavedTimesOrCreditingAnotherWorkout() async throws {
        let fixture = try await queuedReceipt()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let app = fixture.app
        let receipt = workout(id: fixture.receipt.id, userID: fixture.owner,
                              dayID: fixture.receipt.programDayID, completedAt: "2026-08-26T08:33:19Z")
        app.data.workoutSessions = [receipt]
        func part(_ start: String, _ end: String, _ minutes: Int, _ energy: Double, _ link: UUID? = nil) -> ImportedActivity {
            ImportedActivity(id: UUID(), userID: fixture.owner, date: receipt.date, kind: "strength",
                             activity: "Traditional Strength Training", durationMinutes: minutes,
                             source: "Apple Watch", healthKitWorkoutID: UUID(),
                             startedAt: receipt.date + "T" + start + "Z", endedAt: receipt.date + "T" + end + "Z",
                             activeEnergyKcal: energy, sourceBundleIdentifier: "com.apple.health",
                             apexWorkoutSessionID: link)
        }
        let first = part("06:43:18", "07:41:13", 58, 152.791)
        let second = part("07:41:23", "08:00:07", 19, 45.714)
        let last = part("08:08:33", "10:12:37", 124, 315.448, receipt.id)
        let another = part("05:00:00", "05:20:00", 20, 90, UUID())
        app.data.importedActivities = [last, another, second, first]

        func attach(_ activity: ImportedActivity) async throws -> Bool {
            try await app.attachWatchRecording(activity.id, to: receipt.id, operation: fixture.operation)
        }
        XCTAssertEqual(WearableWorkoutLinking.receiptRecordings(of: receipt, in: app.data).available.map(\.id),
                       [first.id, second.id])
        for activity in [first, second] {
            let saved = try await attach(activity)
            XCTAssertTrue(saved)
        }
        for activity in [another, second] {
            let saved = try await attach(activity)
            XCTAssertFalse(saved)
        }

        let opened = WearableWorkoutLinking.recordings(of: receipt, in: app.data)
        XCTAssertEqual(opened.map(\.id), [first.id, second.id, last.id])
        let history = WorkoutReceipt.finishedHistory(sessions: [receipt], days: [],
            importedActivities: app.data.importedActivities, date: nil, ownerID: fixture.owner, limit: nil)
        let entry = history.compactMap { row -> WorkoutReceipt.HistoryItem? in
            if case let .apex(item) = row { return item }
            return nil
        }.first
        XCTAssertEqual(entry?.linkedWearables, opened)
        let total = WearableWorkoutLinking.totals(of: opened)
        XCTAssertEqual(total.durationMinutes, 201)
        XCTAssertEqual(total.activeEnergyKcal?.rounded(), 514)
        XCTAssertEqual(app.data.workoutSessions.first?.startedAt, receipt.startedAt)
        XCTAssertEqual(app.data.workoutSessions.first?.completedAt, receipt.completedAt)
        XCTAssertEqual(opened.map(\.startedAt), [first.startedAt, second.startedAt, last.startedAt])

        try await app.separateWatchRecordings([second.id], from: receipt.id, operation: fixture.operation)
        let after = WearableWorkoutLinking.receiptRecordings(of: receipt, in: app.data)
        XCTAssertEqual(after.linked.map(\.id), [first.id, last.id])
        XCTAssertTrue(after.available.isEmpty)
    }

    @MainActor
    func testADeletedWorkoutIsRemovedAfterEverythingStillQueuedForIt() async throws {
        let fixture = try await queuedReceipt()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let watch = ImportedActivity(
            id: UUID(), userID: fixture.owner, date: fixture.receipt.date, kind: "strength",
            activity: "Traditional Strength Training", durationMinutes: 60, source: "Apple Watch",
            healthKitWorkoutID: UUID(), sourceBundleIdentifier: "com.apple.health",
            apexWorkoutSessionID: fixture.receipt.id)
        fixture.app.data.importedActivities = [watch]
        var draft = WorkoutReceipt.editInput(fixture.row)
        draft.reps = 12
        _ = try await fixture.app.updateWorkoutLog(id: fixture.row.id, draft: draft, operation: fixture.operation)

        let deleted = try await fixture.app.deleteCompletedWorkoutSession(
            id: fixture.receipt.id, operation: fixture.operation)
        XCTAssertTrue(deleted)

        let queued = try await fixture.store.pendingOperations(for: fixture.owner)
        // Sent in order: the waiting edit first, then the removal, so the edit cannot bring the workout back.
        XCTAssertEqual(queued.map(\.kind), [.upsert, .upsert, .delete, .upsert, .delete])
        XCTAssertEqual(queued.map(\.table), [
            "workout_sessions", "workout_logs", "workout_logs", "imported_activities", "workout_sessions",
        ])
        XCTAssertEqual(queued.last?.recordID, fixture.receipt.id)
        if let unlink = queued.first(where: { $0.table == "imported_activities" }) {
            XCTAssertEqual(try payload(unlink)["apex_workout_session_id"], .null,
                "The Watch recording is freed by name: a column the row leaves out keeps pointing at the deleted workout.")
            XCTAssertEqual(unlink.onConflict, "user_id,healthkit_workout_id")
        }
        XCTAssertNil(fixture.app.data.importedActivities.first?.apexWorkoutSessionID)
        XCTAssertTrue(fixture.app.data.workoutSessions.isEmpty)
    }

    @MainActor
    func testACorrectedFinishTimeIsQueuedBehindAnOlderCopyOfTheWorkout() async throws {
        let fixture = try await queuedReceipt()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var draft = WorkoutReceipt.editInput(fixture.row)
        draft.reps = 12
        _ = try await fixture.app.updateWorkoutLog(id: fixture.row.id, draft: draft, operation: fixture.operation)

        let corrected = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-08-26T09:40:00Z"))
        try await fixture.app.updateWorkoutCompletedAt(fixture.receipt.id, to: corrected, operation: fixture.operation)

        let queued = try await fixture.store.pendingOperations(for: fixture.owner)
        let last = try XCTUnwrap(queued.last { $0.table == "workout_sessions" })
        XCTAssertEqual(try payload(last)["completed_at"], .string(corrected.ISO8601Format()),
            "The newest copy of the workout is the last one sent.")
        let cached = try await fixture.store.loadDashboard(for: fixture.owner)
        XCTAssertEqual(cached?.workoutSessions.first?.completedAt, corrected.ISO8601Format())
    }

    @MainActor
    func testThePlannedFillNeverWritesOverSetsStillWaitingToUpload() async throws {
        let fixture = try await queuedReceipt()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        // The sets she really did, still in the queue, after a refresh brought back a copy without them.
        fixture.app.data.workoutLogs = []
        let real = GuidedWorkout.missingPlannedLogs(
            for: fixture.receipt, in: fixture.app.data, now: "2026-08-26T09:00:00Z"
        ).map { planned -> WorkoutLog in
            var done = planned
            done.reps = 8
            done.weightKG = 60
            return done
        }
        XCTAssertFalse(real.isEmpty)
        try await fixture.store.enqueue(
            parent: OfflineOperation.upsert(fixture.receipt, table: "workout_sessions", onConflict: nil),
            dependents: try real.map { try OfflineOperation.upsert($0, table: "workout_logs", onConflict: nil) },
            for: fixture.owner)

        let filled = try await fixture.app.addMissingPlannedWorkoutLogs(
            sessionID: fixture.receipt.id, operation: fixture.operation)
        XCTAssertTrue(filled)

        let queued = try await fixture.store.pendingOperations(for: fixture.owner)
        for set in real {
            let last = try XCTUnwrap(queued.last { $0.table == "workout_logs" && (try? payload($0)["id"]) == .string(set.id.uuidString) })
            XCTAssertEqual(try payload(last)["reps"], .number(8))
            XCTAssertEqual(try payload(last)["weight_kg"], .number(60))
        }
        XCTAssertEqual(
            Set(fixture.app.data.workoutLogs.filter { $0.reps == 8 && $0.weightKG == 60 }.map(\.id)),
            Set(real.map(\.id)), "The waiting sets are back on the receipt.")
    }

    func testARefreshKeepsWorkoutRowsStillWaitingToUpload() throws {
        let owner = UUID(), stranger = UUID()
        let dayID = UUID()
        let waiting = workout(userID: owner, dayID: dayID, completedAt: "2026-08-26T09:00:00Z")
        let uploaded = workout(userID: owner, date: "2026-08-25", dayID: dayID, completedAt: "2026-08-25T09:00:00Z")
        func set(_ number: Int, of session: WorkoutSession, user: UUID = owner, reps: Int = 8) -> WorkoutLog {
            WorkoutLog(id: UUID(), userID: user, sessionID: session.id, exerciseID: nil, exerciseName: "Squat",
                setNumber: number, weightKG: 60, reps: reps, rir: 2, skipped: false, overrideFlag: false,
                createdAt: "2026-08-26T09:00:00Z")
        }
        let kept = set(1, of: uploaded), removed = set(2, of: uploaded), new = set(1, of: waiting)
        var corrected = kept
        corrected.reps = 10
        var server = DashboardData()
        server.workoutSessions = [uploaded]
        server.workoutLogs = [kept, removed]

        let refreshed = try server.keepingPendingRows([
            OfflineOperation.upsert(waiting, table: "workout_sessions", onConflict: nil),
            OfflineOperation.upsert(new, table: "workout_logs", onConflict: nil),
            OfflineOperation.upsert(corrected, table: "workout_logs", onConflict: nil),
            OfflineOperation.upsert(set(1, of: waiting, user: stranger), table: "workout_logs", onConflict: nil),
            OfflineOperation.delete(table: "workout_logs", id: removed.id),
            OfflineOperation.delete(table: "meal_logs", id: kept.id),
        ], ownerID: owner)

        XCTAssertEqual(Set(refreshed.workoutSessions.map(\.id)), [uploaded.id, waiting.id])
        XCTAssertEqual(Set(refreshed.workoutLogs.map(\.id)), [kept.id, new.id])
        XCTAssertEqual(refreshed.workoutLogs.first { $0.id == kept.id }?.reps, 10, "A waiting correction stays.")
        XCTAssertEqual(refreshed.workoutLogs.count, 2, "Each row once, and nothing from another account.")

        // Sent while the copy was read: the correction was changed again and the waiting workout deleted since.
        var phone = DashboardData()
        var again = corrected
        again.reps = 11
        phone.workoutLogs = [again]
        var late = server
        late.workoutSessions.append(waiting)
        let settled = try late.keepingPendingRows([], ownerID: owner, sentDuringRead: ([
            OfflineOperation.upsert(corrected, table: "workout_logs", onConflict: nil),
            OfflineOperation.upsert(waiting, table: "workout_sessions", onConflict: nil),
        ], phone))
        XCTAssertEqual(settled.workoutLogs.first { $0.id == kept.id }?.reps, 11, "As the phone has it now.")
        XCTAssertEqual(settled.workoutSessions.map(\.id), [uploaded.id], "A workout deleted meanwhile stays deleted.")

        // The Watch recording of a workout that is gone stands alone again; the app's own recording stays tied.
        func recording(_ bundle: String, of session: UUID) -> ImportedActivity {
            ImportedActivity(id: UUID(), userID: owner, date: "2026-08-26", kind: "strength", activity: "Strength",
                durationMinutes: 60, source: "Apple Watch", healthKitWorkoutID: UUID(),
                sourceBundleIdentifier: bundle, apexWorkoutSessionID: session)
        }
        var linked = server
        linked.importedActivities = [
            recording("com.apple.health", of: uploaded.id), recording("com.apple.health", of: waiting.id),
            recording(Bundle.main.bundleIdentifier ?? "", of: waiting.id),
        ]
        let freed = linked.freeingRecordingsOfMissingWorkouts().importedActivities
        XCTAssertEqual(freed[0].apexWorkoutSessionID, uploaded.id)
        XCTAssertNil(freed[1].apexWorkoutSessionID)
        XCTAssertEqual(
            freed[2].apexWorkoutSessionID == nil,
            !ExternalWorkoutImport.isAPEXBundleIdentifier(Bundle.main.bundleIdentifier ?? ""))
    }

    func testANewSaveNeverCancelsTheSyncThatIsAlreadyRunning() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let session = compact(try String(
            contentsOf: nativeRoot.appending(path: "APEX/App/AppSession.swift"), encoding: .utf8))
        // The running drain takes new rows on its next pass. Cancelled, that pass fails and the rows wait.
        XCTAssertFalse(session.contains("workoutSyncTask?.cancel()workoutSyncTask=Task"))
        // The drain itself runs apart from whoever asked for it, so no caller's cancellation reaches it.
        XCTAssertTrue(session.contains(
            "awaitTask{@MainActorinrepeat{awaitself.drainPendingChanges(for:userID)}whileself.syncDrainGate.nextPass(for:userID)}.value"))
    }

    @MainActor
    func testAFinishTimeThatCannotBeSavedGoesBackToTheStoredOne() async throws {
        // The row moves at once, so it does not jump back under the finger. A save with nowhere to go undoes it.
        let fixture = try await queuedReceipt(root: URL(fileURLWithPath: "/dev/null/receipts"))
        do {
            try await fixture.app.updateWorkoutCompletedAt(
                fixture.receipt.id, to: Date(timeIntervalSince1970: 1_800_000_000), operation: fixture.operation)
            XCTFail("Nothing was written, so the change cannot have been kept.")
        } catch {}
        XCTAssertEqual(fixture.app.data.workoutSessions.first?.completedAt, fixture.receipt.completedAt)
    }

    @MainActor
    func testPlannedSetsAreOnlyAddedWhereTheServerHasNoSuchSet() async throws {
        let fixture = try await queuedReceipt()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        // The receipt looks empty on this phone; the real sets may still be on the server.
        fixture.app.data.workoutLogs = []
        let filled = try await fixture.app.addMissingPlannedWorkoutLogs(
            sessionID: fixture.receipt.id, operation: fixture.operation)
        XCTAssertTrue(filled)
        let planned = try await fixture.store.pendingOperations(for: fixture.owner)
        let sets = planned.filter { $0.table == "workout_logs" }
        XCTAssertFalse(sets.isEmpty)
        XCTAssertTrue(sets.allSatisfy { $0.insertOnly == true }, "A made-up value never replaces a stored one.")
        XCTAssertTrue(planned.filter { $0.table == "workout_sessions" }.allSatisfy { $0.insertOnly == nil })

        // A set she adds herself is hers to save as it is, and a write stored by an older build still reads.
        let first = try XCTUnwrap(fixture.app.data.workoutLogs.first)
        _ = try await fixture.app.addWorkoutSet(after: first.id, operation: fixture.operation)
        let own = try await fixture.store.pendingOperations(for: fixture.owner)
        XCTAssertNil(try XCTUnwrap(own.last { $0.table == "workout_logs" }).insertOnly)
        let stored = try JSONEncoder().encode(OfflineOperation.delete(table: "workout_logs", id: first.id))
        XCTAssertFalse(try XCTUnwrap(String(data: stored, encoding: .utf8)).contains("insertOnly"))
        XCTAssertNil(try JSONDecoder().decode(OfflineOperation.self, from: stored).insertOnly)

        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let service = compact(try String(
            contentsOf: nativeRoot.appending(path: "APEX/Core/Networking/SupabaseService.swift"), encoding: .utf8))
        XCTAssertTrue(service.contains(
            "ifoperation.insertOnly==true,letclient{tryawaitclient.from(operation.table).upsert(value,onConflict:operation.onConflict,ignoreDuplicates:true).execute()}"))
    }

    func testMealAndSupplementCheckOffsLoadInPagesLikeEveryOtherHistory() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let service = compact(try String(
            contentsOf: nativeRoot.appending(path: "APEX/Core/Networking/SupabaseService.swift"), encoding: .utf8))
        // One unpaged request stops at the server's row cap, so a long history would lose its oldest check-offs.
        for table in ["meal_logs", "supplement_logs"] {
            XCTAssertFalse(service.contains("client.from(\"\(table)\").select().execute()"), table)
            XCTAssertTrue(service.contains(
                "loadOwnedRows(client:client,table:\"\(table)\",ownerID:ownerID,orderBy:\"date\",ascending:false)"), table)
        }
    }

    private func workout(
        id: UUID = UUID(), userID: UUID, date: String = "2026-08-26",
        dayID: UUID, completed: Bool = true, completedAt: String,
        notes: String = "Completed in tracked mode"
    ) -> WorkoutSession {
        WorkoutSession(
            id: id, userID: userID, date: date, programDayID: dayID,
            isLite: false, isDeload: false, isEventRecovery: false,
            completed: completed, qualityScore: 1,
            startedAt: "\(date)T08:00:00.000Z", completedAt: completedAt,
            notes: notes
        )
    }

    private func log(
        _ name: String, set: Int, weight: Double?, reps: Int?,
        skipped: Bool = false, session: UUID = UUID(), exerciseID: UUID? = nil,
        movementID: String? = nil
    ) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), userID: UUID(), sessionID: session, exerciseID: exerciseID,
            exerciseName: name, setNumber: set, weightKG: weight, reps: reps,
            rir: 2, movementID: movementID, skipped: skipped,
            overrideFlag: false, createdAt: "2026-08-19T10:00:00.000Z"
        )
    }

    func testASetMarkedNotCompletedByMistakeGetsItsNumbersBack() {
        let done = log("Goblet squats", set: 1, weight: 40, reps: 8)
        let before = WorkoutReceipt.editInput(done)

        let marked = WorkoutReceipt.correctedLog(
            done, with: WorkoutReceipt.skipInput(for: done, skipped: true, remembered: nil))
        XCTAssertTrue(marked.skipped)
        XCTAssertNil(marked.reps, "A set that was not done keeps no numbers.")

        let back = WorkoutReceipt.correctedLog(
            marked, with: WorkoutReceipt.skipInput(for: marked, skipped: false, remembered: before))
        XCTAssertFalse(back.skipped)
        XCTAssertEqual(back.reps, 8)
        XCTAssertEqual(back.weightKG, 40)
    }

    func testAHistoryCardShowsTheFinishTimeOnTheTraineesClock() throws {
        let zurich = try XCTUnwrap(TimeZone(identifier: "Europe/Zurich"))
        XCTAssertEqual(CompletedWorkoutHistoryCards.timeText("2026-12-09T18:33:00Z", timeZone: zurich), "19:33")
        XCTAssertEqual(CompletedWorkoutHistoryCards.timeText("2026-07-01T06:05:10.123Z", timeZone: zurich), "08:05")
        XCTAssertNil(CompletedWorkoutHistoryCards.timeText("2026-12-09", timeZone: zurich))
    }

    @MainActor
    func testAWorkoutResumedHoursLaterDoesNotCountTheGapAsTraining() async throws {
        let app = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(app.profile?.userID)
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.activityTypes.removeAll { $0.id == "apex-strength" }
        // As in production: strength falls back to 20 minutes when a workout has no usable duration.
        var strength = timingTestActivityType()
        strength.defaultDurationMinutes = 20
        data.activityTypes.append(strength)
        data.activityLogs = []
        app.data = data
        let exercise = try XCTUnwrap(app.data.exercises.first)
        let day = try XCTUnwrap(app.data.programDays.first { $0.id == exercise.programDayID })
        let operation = try XCTUnwrap(app.accountOperationLease())
        let inputs = [WorkoutSetInput(
            exerciseID: exercise.id, exerciseName: exercise.name, setNumber: 1,
            weightKG: nil, reps: 8, rir: 2, movementID: exercise.movementID, skipped: false
        )]
        let finish = Date(timeIntervalSince1970: 1_700_040_000)
        var energy: [Double] = []
        // Left in the morning and finished nine hours later, then an ordinary 44 minutes 40 seconds.
        for (date, seconds, minutes) in [("2026-11-02", 9 * 3_600.0, nil as Int?), ("2026-11-03", 2_680.0, 45)] {
            let saved = try await app.completeWorkout(
                day: day, setInputs: inputs, lite: false, startedAt: finish.addingTimeInterval(-seconds),
                finishedAt: finish, completionDate: date, operation: operation
            )
            XCTAssertNotNil(saved)
            let activity = try XCTUnwrap(app.data.activityLogs.first { $0.source == "workout_module" && $0.date == date })
            XCTAssertEqual(activity.durationMinutes, minutes, "The activity counts the minutes the receipt shows.")
            energy.append(activity.computedKcal)
        }
        XCTAssertGreaterThan(energy[0], 0, "The workout happened: it keeps the standard estimate until its length is entered.")
        XCTAssertLessThan(energy[0], energy[1], "Nine hours away must not count for more than 45 minutes of training.")
    }

    func testCorrectingTheTimesCountsTheMinutesTheReceiptShows() throws {
        let owner = UUID()
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.activityTypes.append(timingTestActivityType())
        let exercise = try XCTUnwrap(data.exercises.first)
        let receipt = workout(userID: owner, date: "2020-11-01", dayID: exercise.programDayID,
                              completedAt: "2020-11-01T19:00:00Z")
        data.workoutSessions = [receipt]
        data.activityLogs = [ActivityLog(id: WorkoutReceipt.generatedActivityID(for: receipt), userID: owner,
            date: receipt.date, typeID: "apex-strength", quantity: 1, durationMinutes: nil, computedKcal: 100,
            source: "workout_module", reconciled: false,
            createdAt: receipt.completedAt!, updatedAt: receipt.completedAt!)]
        let finish = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp("2020-11-01T19:00:00Z"))
        func minutes(after seconds: TimeInterval) throws -> Int? {
            try XCTUnwrap(WorkoutReceipt.timingCorrection(
                data: data, sessionID: receipt.id, ownerID: owner, date: receipt.date,
                startedAt: finish.addingTimeInterval(-seconds), completedAt: finish, now: finish
            )).activities.first?.durationMinutes
        }
        XCTAssertEqual(try minutes(after: 2_680), 45, "44 minutes 40 seconds reads 45 on the receipt, so the activity says 45 too.")
        XCTAssertNil(try minutes(after: 9 * 3_600), "Saving the editor unchanged must not turn a nine-hour gap into training.")
    }

    func testRemovingASetFromAMovementLoggedTwiceTakesItsLastOne() {
        let session = UUID()
        func set(_ number: Int, at second: Int) -> WorkoutLog {
            var row = log("Squat", set: number, weight: 40, reps: 8, session: session)
            row.createdAt = "2026-08-19T10:00:0\(second).000Z"
            return row
        }
        // An older quick log of the same movement twice: its set numbers repeat.
        let logs = [set(1, at: 1), set(2, at: 2), set(1, at: 3), set(2, at: 4)]
        XCTAssertEqual(WorkoutReceipt.removableSet(ofTheExerciseOf: logs[0], in: logs)?.id, logs[3].id)
    }

    func testAddingTwentyUnweightedPushUpsChangesRepsAndBodyweightWorkOnly() throws {
        let loaded = log("Barbell Squat", set: 1, weight: 71, reps: 10)
        let before = [loaded] + [12, 12, 14, 12].enumerated().map { index, reps in
            log("Push-Up", set: index + 1, weight: 0, reps: reps, movementID: "push_up")
        }
        let saved = before + [log("Push-Up", set: 5, weight: 0, reps: 20, movementID: "push_up")]
        let old = WorkoutReceipt.summarize(before, bodyKG: 70)
        let new = WorkoutReceipt.summarize(saved, bodyKG: 70)
        XCTAssertEqual(old.loadedVolumeKG, 710)
        XCTAssertEqual(new.loadedVolumeKG, old.loadedVolumeKG)
        XCTAssertEqual(old.bodyweightReps, 50)
        XCTAssertEqual(new.bodyweightReps, 70)
        XCTAssertEqual(new.workingSets, old.workingSets + 1)
        XCTAssertGreaterThan(try XCTUnwrap(new.bodyweightWorkKG), try XCTUnwrap(old.bodyweightWorkKG))
    }

    func testPushUpsCountAsBodyweightWorkBesideTheLoadedVolume() throws {
        let guide = try XCTUnwrap(StrengthProgress.PushUpLoadGuide.shared)
        let curl = log("Hammer Curl", set: 1, weight: 5, reps: 12, movementID: "hammer_curl")
        let logs = [
            curl,
            log("Close-Grip Push-Up", set: 1, weight: -15, reps: 12, movementID: "close_grip_push_up"),
            log("Push-Up", set: 1, weight: 0, reps: 10, movementID: "push_up"),
            log("Push-Up", set: 2, weight: 10, reps: 5, movementID: "weighted_push_up"),
            log("Push-Up", set: 3, weight: 0, reps: 9, skipped: true, movementID: "push_up"),
        ]
        let plain = WorkoutReceipt.summarize(logs)
        let summary = WorkoutReceipt.summarize(logs, bodyKG: 80)
        // Assistance comes off the hands; added weight stays in the loaded volume and is not repeated.
        let expected = (80 * guide.narrowGripBodyweightFraction - 15) * 12 + 80 * guide.bodyweightFraction * 15
        XCTAssertEqual(try XCTUnwrap(summary.bodyweightWorkKG), expected, accuracy: 0.0001)
        XCTAssertEqual(summary.bodyweightReps, 27)
        XCTAssertEqual(summary.loadedVolumeKG, plain.loadedVolumeKG, "The loaded volume does not move.")
        XCTAssertNil(plain.bodyweightWorkKG, "No body weight, no estimate.")
        XCTAssertNil(WorkoutReceipt.summarize([curl], bodyKG: 80).bodyweightWorkKG, "No push-ups, no figure.")
        // More assistance than the hands carry is no work, never negative work.
        XCTAssertEqual(WorkoutReceipt.summarize([log("Push-Up", set: 1, weight: -90, reps: 8, movementID: "push_up")],
                                                bodyKG: 80).bodyweightWorkKG, 0)

        let owner = UUID()
        let workout = self.workout(userID: owner, date: "2026-12-05", dayID: UUID(), completedAt: "2026-12-05T09:00:00.000Z")
        let owned = logs.map { row in
            WorkoutLog(id: row.id, userID: owner, sessionID: workout.id, exerciseID: nil, exerciseName: row.exerciseName,
                       setNumber: row.setNumber, weightKG: row.weightKG, reps: row.reps, rir: row.rir, movementID: row.movementID,
                       skipped: row.skipped, overrideFlag: false, createdAt: row.createdAt)
        }
        let insights = WorkoutInsights.summarize(ownerID: owner, from: workout.date, to: workout.date, sessions: [workout],
                                                 logs: owned, importedActivities: [], bodyKG: { $0 == "2026-12-05" ? 80 : nil })
        XCTAssertEqual(try XCTUnwrap(insights.bodyweightWorkKG), expected, accuracy: 0.0001)
        XCTAssertEqual(insights.volumeKG, plain.loadedVolumeKG)
    }

    func testVolumeIsWeightTimesReps() {
        let summary = WorkoutReceipt.summarize([
            log("Back squat", set: 1, weight: 100, reps: 5),
            log("Back squat", set: 2, weight: 100, reps: 5),
            log("Bench press", set: 1, weight: 60, reps: 8),
        ])
        // 100x5 + 100x5 + 60x8 = 1480
        XCTAssertEqual(summary.loadedVolumeKG, 1480, accuracy: 0.0001)
        XCTAssertEqual(summary.workingSets, 3)
        XCTAssertEqual(summary.movements, 2)
        XCTAssertTrue(summary.hasLoad)
    }

    @MainActor
    func testFlyingLungeCountsBothLegsAndOneOptionalDumbbell() throws {
        let item = try XCTUnwrap(ExerciseCatalog.search("Single-Dumbbell Flying Lunge", category: "all", language: .english).first)
        XCTAssertEqual(item.movementID, "flying_lunge")
        XCTAssertEqual(ExerciseCatalog.movementID(matchingName: "Dumbbell Flying Lunge"), item.movementID)
        var draft = ManualWorkout.draft(picking: item)
        XCTAssertEqual(draft.sets.first?.weightKG, 0)
        draft.sets[0].reps = 10
        draft.sets.append(.init(reps: 8, weightKG: 5))
        let logs = ManualWorkout.logs(userID: UUID(), sessionID: UUID(), exercises: [draft], base: Date())
        XCTAssertEqual(logs.map(\.reps), [10, 8])
        XCTAssertEqual(logs.map(\.weightKG), [0, 5])
        XCTAssertEqual(WorkoutReceipt.summarize(Array(logs.prefix(1))).loadedVolumeKG, 0)
        XCTAssertEqual(WorkoutReceipt.summarize(logs).loadedVolumeKG, 80)
    }

    func testTheReceiptAndInsightsCountEveryDumbbellAndEverySide() {
        let owner = UUID()
        let workout = self.workout(userID: owner, date: "2026-12-10", dayID: UUID(), completedAt: "2026-12-10T09:00:00.000Z")
        func set(_ name: String, _ movementID: String, _ kg: Double, _ reps: Int) -> WorkoutLog {
            WorkoutLog(id: UUID(), userID: owner, sessionID: workout.id, exerciseID: nil, exerciseName: name, setNumber: 1,
                       weightKG: kg, reps: reps, rir: 2, movementID: movementID, skipped: false, overrideFlag: false,
                       createdAt: "2026-12-10T08:30:00.000Z")
        }
        let squat = set("Barbell Back Squat", "barbell_back_squat", 100, 5)
        let logs = [set("Flat Dumbbell Press", "dumbbell_bench_press", 20, 10),
                    set("Bulgarian Split Squat", "bulgarian_split_squat", 15, 10), squat]
        // 2 × 20 kg × 10 + 2 × 15 kg × 10 a side + 100 kg × 5
        let receipt = WorkoutReceipt.summarize(logs)
        XCTAssertEqual(receipt.loadedVolumeKG, 1_500)
        XCTAssertEqual(receipt.workingSets, 3)
        XCTAssertTrue(receipt.volumeBeyondTyped)
        let insights = WorkoutInsights.summarize(ownerID: owner, from: workout.date, to: workout.date, sessions: [workout],
                                                 logs: logs, importedActivities: [])
        XCTAssertEqual(insights.volumeKG, 1_500)
        XCTAssertEqual(insights.reps, 35)
        XCTAssertTrue(insights.countsBeyondTyped)
        // A barbell lift moved what was typed, so nothing needs saying.
        let plain = WorkoutReceipt.summarize([squat])
        XCTAssertEqual(plain.loadedVolumeKG, 500)
        XCTAssertFalse(plain.volumeBeyondTyped)
        XCTAssertFalse(WorkoutInsights.summarize(ownerID: owner, from: workout.date, to: workout.date, sessions: [workout],
                                                 logs: [squat], importedActivities: []).countsBeyondTyped)
    }

    func testASkippedSetContributesNothing() {
        let summary = WorkoutReceipt.summarize([
            log("Back squat", set: 1, weight: 100, reps: 5),
            log("Back squat", set: 2, weight: 100, reps: 5, skipped: true),
        ])
        XCTAssertEqual(summary.loadedVolumeKG, 500, accuracy: 0.0001)
        XCTAssertEqual(summary.workingSets, 1)
        XCTAssertEqual(summary.movements, 1, "a skipped set is still a movement performed")
    }

    /// A bodyweight conditioning episode has no load to report, and counting
    /// it would read as a session of zero effort.
    func testConditioningIsExcludedFromLoadButNotFromMovements() {
        let summary = WorkoutReceipt.summarize([
            log("Back squat", set: 1, weight: 100, reps: 5),
            log("Focus T25 Alpha Cardio", set: 1, weight: nil, reps: nil),
        ])
        XCTAssertEqual(summary.loadedVolumeKG, 500, accuracy: 0.0001)
        XCTAssertEqual(summary.workingSets, 1, "conditioning is not a working set")
        XCTAssertEqual(summary.movements, 2, "but it was still performed")
    }

    func testTheReceiptCountsThePerformedSetsAndMovementsThatInsightsCounts() {
        let owner = UUID()
        let workout = self.workout(userID: owner, date: "2026-12-09", dayID: UUID(), completedAt: "2026-12-09T09:00:00.000Z")
        func set(_ name: String, _ number: Int, reps: Int?, skipped: Bool = false, movementID: String? = nil) -> WorkoutLog {
            WorkoutLog(id: UUID(), userID: owner, sessionID: workout.id, exerciseID: nil, exerciseName: name,
                       setNumber: number, weightKG: nil, reps: reps, rir: nil, movementID: movementID,
                       skipped: skipped, overrideFlag: false, createdAt: "2026-12-09T08:30:00.000Z")
        }
        // Three push-up sets, the reps of one cleared afterwards: two sets were performed.
        let pushUps = [1, 2, 3].map { set("Push-Up", $0, reps: $0 == 2 ? nil : 10, movementID: "push_up") }
        let receipt = WorkoutReceipt.summarize(pushUps)
        let insights = WorkoutInsights.summarize(ownerID: owner, from: workout.date, to: workout.date, sessions: [workout],
                                                 logs: pushUps, importedActivities: [])
        XCTAssertEqual(insights.sets, 2)
        XCTAssertEqual(receipt.workingSets, insights.sets, "The receipt and Insights count the same sets.")

        // Five movements, every set of one of them marked not completed: four were performed.
        let names = ["Push-Up", "Squat", "Lunge", "Plank", "Row"]
        let five = names.flatMap { name in
            [1, 2].map { set(name, $0, reps: name == "Row" ? nil : 10, skipped: name == "Row") }
        }
        XCTAssertEqual(WorkoutReceipt.summarize(five).movements, 4, "A movement nobody did is not a movement of the workout.")
    }

    func testAMissingWeightOrRepCountsAsNothing() {
        let summary = WorkoutReceipt.summarize([
            log("Pull-up", set: 1, weight: nil, reps: 8),
            log("Plank", set: 1, weight: 0, reps: nil),
        ])
        XCTAssertEqual(summary.loadedVolumeKG, 0, accuracy: 0.0001)
        XCTAssertFalse(summary.hasLoad)
        XCTAssertEqual(summary.workingSets, 1, "the pull-ups were performed; a plank with no time recorded was not")
    }

    func testAddedBodyweightLoadCountsButAssistanceDoesNot() {
        let summary = WorkoutReceipt.summarize([
            log("Bench Press", set: 1, weight: 50, reps: 10),
            log("Pull-Up", set: 1, weight: -20, reps: 8, movementID: "pull_up"),
            log("Weighted Push-Up", set: 1, weight: 7, reps: 10, movementID: "weighted_push_up"),
        ])

        XCTAssertEqual(summary.loadedVolumeKG, 570, accuracy: 0.0001)
        XCTAssertEqual(summary.workingSets, 3)
    }

    func testReceiptCorrectionUpdatesFactsWithoutChangingTheRecordedSetIdentity() {
        let original = log(
            "Weighted Push-Up", set: 1, weight: 7, reps: 10,
            movementID: "weighted_push_up"
        )
        var correction = WorkoutReceipt.editInput(original)
        correction.weightKG = 12
        correction.reps = 8
        correction.rir = nil

        let updated = WorkoutReceipt.correctedLog(original, with: correction)

        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.sessionID, original.sessionID)
        XCTAssertEqual(updated.weightKG, 12)
        XCTAssertEqual(updated.reps, 8)
        XCTAssertNil(updated.rir, "an unrated set must remain unrated after correction")
        XCTAssertEqual(WorkoutReceipt.summarize([updated]).loadedVolumeKG, 96, accuracy: 0.0001)
    }

    func testHistoryIncludesQuickAndTrackedSessionsWithoutDependingOnTheCurrentPlanDay() {
        let owner = UUID()
        let trackedDay = UUID()
        let customDay = UUID()
        let tracked = workout(
            userID: owner, dayID: trackedDay,
            completedAt: "2026-08-26T09:00:00.000Z"
        )
        let quick = workout(
            userID: owner, dayID: customDay,
            completedAt: "2026-08-26T12:00:00.000Z",
            notes: ManualWorkout.notes(title: "Lunch break lift")
        )
        let unfinished = workout(
            userID: owner, dayID: trackedDay, completed: false,
            completedAt: "2026-08-26T13:00:00.000Z"
        )
        let foreign = workout(
            userID: UUID(), dayID: trackedDay,
            completedAt: "2026-08-26T14:00:00.000Z"
        )
        let day = ProgramDay(
            id: trackedDay, userID: owner, programID: UUID(), weekday: 3,
            name: "Tracked legs", dayType: "legs_a", estimatedMinutes: 45,
            warmupNote: "", sortOrder: 0
        )

        let history = WorkoutReceipt.history(
            sessions: [tracked, quick, unfinished, foreign],
            days: [day], date: "2026-08-26", ownerID: owner
        )

        XCTAssertEqual(history.map(\.session.id), [quick.id, tracked.id])
        XCTAssertEqual(history.map(\.title), ["Lunch break lift", "Tracked legs"])
        XCTAssertEqual(history.map(\.isQuickLog), [true, false])
    }

    func testRecentHistoryCrossesCalendarDatesButRemainsOwnerScopedAndBounded() {
        let owner = UUID()
        let dayID = UUID()
        let older = workout(
            userID: owner, date: "2026-08-25", dayID: dayID,
            completedAt: "2026-08-25T09:00:00.000Z"
        )
        let newer = workout(
            userID: owner, date: "2026-08-26", dayID: dayID,
            completedAt: "2026-08-26T09:00:00.000Z"
        )
        let foreign = workout(
            userID: UUID(), date: "2026-08-27", dayID: dayID,
            completedAt: "2026-08-27T09:00:00.000Z"
        )

        let history = WorkoutReceipt.history(
            sessions: [older, newer, foreign],
            days: [], date: nil, ownerID: owner, limit: 1
        )

        XCTAssertEqual(history.map(\.session.id), [newer.id])
    }

    func testUnboundedRecentHistoryReturnsEveryOwnedCompletedWorkout() {
        let owner = UUID()
        let dayID = UUID()
        let workouts = (1...10).map { day in
            workout(
                userID: owner,
                date: String(format: "2026-08-%02d", day),
                dayID: dayID,
                completedAt: String(format: "2026-08-%02dT19:00:00.000Z", day)
            )
        }

        let history = WorkoutReceipt.history(
            sessions: workouts, days: [], date: nil, ownerID: owner
        )

        XCTAssertEqual(history.count, 10)
        XCTAssertEqual(history.map(\.session.id), workouts.reversed().map(\.id))
    }

    func testDeletionPlanIncludesOnlyTheOwnedSessionAndItsOwnedSetRows() {
        let owner = UUID()
        let sessionID = UUID()
        let foreignSessionID = UUID()
        let dayID = UUID()
        let owned = workout(
            id: sessionID, userID: owner, dayID: dayID,
            completedAt: "2026-08-26T09:00:00.000Z"
        )
        let foreign = workout(
            id: foreignSessionID, userID: UUID(), dayID: dayID,
            completedAt: "2026-08-26T10:00:00.000Z"
        )
        let first = WorkoutLog(
            id: UUID(), userID: owner, sessionID: sessionID, exerciseID: nil,
            exerciseName: "Front Lunge", setNumber: 1, weightKG: 25, reps: 12,
            rir: 2, skipped: false, overrideFlag: false,
            createdAt: "2026-08-26T08:15:00.000Z"
        )
        let second = WorkoutLog(
            id: UUID(), userID: owner, sessionID: sessionID, exerciseID: nil,
            exerciseName: "Front Lunge", setNumber: 2, weightKG: 25, reps: 12,
            rir: nil, skipped: false, overrideFlag: false,
            createdAt: "2026-08-26T08:17:00.000Z"
        )
        let foreignSet = WorkoutLog(
            id: UUID(), userID: UUID(), sessionID: sessionID, exerciseID: nil,
            exerciseName: "Injected", setNumber: 3, weightKG: 999, reps: 1,
            rir: 0, skipped: false, overrideFlag: false,
            createdAt: "2026-08-26T08:18:00.000Z"
        )

        XCTAssertEqual(
            WorkoutReceipt.deletionPlan(
                sessions: [owned, foreign], logs: [first, second, foreignSet],
                sessionID: sessionID, ownerID: owner
            ),
            WorkoutReceipt.DeletionPlan(sessionID: sessionID, logIDs: [first.id, second.id])
        )
        XCTAssertNil(
            WorkoutReceipt.deletionPlan(
                sessions: [owned, foreign], logs: [first, second],
                sessionID: foreignSessionID, ownerID: owner
            )
        )
    }

    func testExpandedHistoryCardShowsTheReceiptBeforeOfferingOneEditActionAndDeletion() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: nativeRoot.appending(path: "APEX/Features/Training/WorkoutReceiptSheet.swift")
        )

        XCTAssertTrue(source.contains("ExerciseLogging.factSummary(log)"))
        XCTAssertTrue(source.contains("DragGesture(minimumDistance: 16)"))
        XCTAssertTrue(source.contains("WorkoutReceipt.collapsedDeleteTrayVisible"))
        XCTAssertTrue(source.contains("Delete this finished workout?"))
        XCTAssertTrue(source.contains("Text(language.text(\"View and edit sets\"))"))
        XCTAssertFalse(source.contains("View & edit receipt"))
        XCTAssertFalse(source.contains("Text(language.text(\"Edit workout\"))"))
    }

    func testFinishedHistoryMergesVisibleOwnedHealthKitReceiptsWithoutTreatingThemAsAPEXSessions() {
        let ownerID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let visibleID = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
        let hiddenID = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!
        let visible = ImportedActivity(
            id: visibleID,
            userID: ownerID,
            date: "2026-08-29",
            kind: "endurance",
            activity: "Outdoor Run",
            durationMinutes: 44,
            source: "Constantin’s Apple Watch",
            healthKitWorkoutID: UUID(),
            startedAt: "2026-08-29T07:30:00Z",
            endedAt: "2026-08-29T08:14:00Z",
            workoutNameKey: "health.workout.outdoor_run",
            distanceKM: 8.4,
            activeEnergyKcal: 612,
            sourceBundleIdentifier: "com.apple.health",
            activityTypeRaw: Int(HKWorkoutActivityType.running.rawValue)
        )
        let hidden = ImportedActivity(
            id: hiddenID,
            userID: ownerID,
            date: "2026-08-28",
            kind: "strength",
            activity: "Traditional Strength Training",
            durationMinutes: 50,
            source: "Apple Watch",
            healthKitWorkoutID: UUID(),
            hiddenAt: "2026-08-29T08:00:00Z"
        )
        let foreign = ImportedActivity(
            id: UUID(), userID: UUID(), date: "2026-08-29", kind: "endurance",
            activity: "Cycling", durationMinutes: 30, source: "Apple Watch",
            healthKitWorkoutID: UUID()
        )
        let legacyImport = ImportedActivity(
            id: UUID(), userID: ownerID, date: "2026-08-29", kind: "endurance",
            activity: "Legacy XML row", durationMinutes: 30, source: "Health import"
        )

        let history = WorkoutReceipt.finishedHistory(
            sessions: [],
            days: [],
            importedActivities: [hidden, foreign, legacyImport, visible],
            date: nil,
            ownerID: ownerID,
            limit: nil
        )

        XCTAssertEqual(history.map(\.id), [visibleID])
        guard case let .external(row) = history[0] else {
            return XCTFail("HealthKit row must remain a read-only external receipt")
        }
        XCTAssertEqual(row.distanceKM, 8.4)
        XCTAssertEqual(row.activeEnergyKcal, 612)
    }

    func testLinkedWearableEvidenceNestsUnderItsAPEXReceiptInsteadOfAppearingTwice() {
        let ownerID = UUID()
        let sessionID = UUID()
        let session = workout(
            id: sessionID, userID: ownerID, date: "2026-08-29",
            dayID: UUID(), completedAt: "2026-08-29T11:00:00.000Z"
        )
        let linked = ImportedActivity(
            id: UUID(), userID: ownerID, date: "2026-08-29", kind: "strength",
            activity: "Traditional Strength Training", durationMinutes: 60,
            source: "Constantin’s Apple Watch", healthKitWorkoutID: UUID(),
            startedAt: "2026-08-29T07:58:00.000Z",
            endedAt: "2026-08-29T08:58:00.000Z",
            sourceBundleIdentifier: "com.apple.health",
            apexWorkoutSessionID: sessionID
        )

        let history = WorkoutReceipt.finishedHistory(
            sessions: [session], days: [], importedActivities: [linked],
            date: nil, ownerID: ownerID, limit: nil
        )

        XCTAssertEqual(history.count, 1)
        guard case let .apex(item) = history[0] else {
            return XCTFail("the linked evidence must stay inside the APEX receipt")
        }
        XCTAssertEqual(item.linkedWearable?.id, linked.id)
    }

    func testExternalReceiptOffersHideFromAPEXAndNeverAppleHealthDeletionOrEditing() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: nativeRoot.appending(path: "APEX/Features/Training/WorkoutReceiptSheet.swift")
        )

        XCTAssertTrue(source.contains("Hide from FITR MAX"))
        XCTAssertTrue(source.contains("The original workout stays in Apple Health."))
        XCTAssertTrue(source.contains("hideExternalWorkoutFromAPEX"))
        XCTAssertTrue(source.contains("externalHistoryCard"))
        XCTAssertFalse(source.contains("deleteHealthKitWorkout"))
        let externalBlock = try XCTUnwrap(
            source.components(separatedBy: "private func externalHistoryCard").last
        )
        XCTAssertTrue(externalBlock.contains("WorkoutReceipt.collapsedDeleteTrayVisible"))
        XCTAssertTrue(externalBlock.contains("updateReveal(id: item.id"))
        XCTAssertTrue(externalBlock.contains("finishReveal(id: item.id"))
        XCTAssertTrue(externalBlock.contains(".highPriorityGesture"))
    }

    func testSelectedAndFutureDaysNeverInheritAnExternalWorkoutFromAnotherDate() {
        let ownerID = UUID()
        let imported = ImportedActivity(
            id: UUID(), userID: ownerID, date: "2026-08-29", kind: "strength",
            activity: "Traditional Strength Training", durationMinutes: 45,
            source: "Apple Watch", healthKitWorkoutID: UUID()
        )

        for selectedDate in ["2026-08-30", "2027-08-29"] {
            let history = WorkoutReceipt.finishedHistory(
                sessions: [], days: [], importedActivities: [imported],
                date: selectedDate, ownerID: ownerID, limit: nil
            )
            XCTAssertTrue(history.isEmpty, "\(selectedDate) inherited a 29 August workout")
        }
    }

    func testExternalReceiptDateUsesTheSelectedLocaleAndParsesFractionalSeconds() {
        let value = WorkoutReceipt.externalDateText(
            "2026-08-29T07:30:00.123Z",
            locale: Locale(identifier: "ro_RO"),
            timeZone: TimeZone(secondsFromGMT: 7_200)!
        )

        XCTAssertTrue(value.contains("09:30"), value)
        XCTAssertFalse(value.contains("2026-08-29T07:30:00.123Z"), value)
    }

    func testFinishedHistoryDefensivelyExcludesAnAPEXHealthKitMirrorImportedBeforeCompletion() {
        let ownerID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let sessionID = UUID(uuidString: "30000000-0000-0000-0000-000000000001")!
        let dayID = UUID(uuidString: "40000000-0000-0000-0000-000000000001")!
        let session = workout(
            id: sessionID,
            userID: ownerID,
            date: "2026-08-29",
            dayID: dayID,
            completedAt: "2026-08-29T08:15:00.000Z"
        )
        let mirror = ImportedActivity(
            id: UUID(), userID: ownerID, date: "2026-08-29", kind: "strength",
            activity: "Traditional Strength Training", durationMinutes: 15,
            source: "APEX Watch", healthKitWorkoutID: UUID(),
            startedAt: "2026-08-29T08:00:20.000Z",
            sourceBundleIdentifier: "ch.apexperformance.APEX.watchkitapp"
        )

        let history = WorkoutReceipt.finishedHistory(
            sessions: [session], days: [], importedActivities: [mirror],
            date: nil, ownerID: ownerID, limit: nil
        )

        XCTAssertEqual(history.count, 1)
        guard case let .apex(item) = history[0] else {
            return XCTFail("the native APEX session must win over its HealthKit mirror")
        }
        XCTAssertEqual(item.session.id, sessionID)
    }

    func testHideFromAPEXAlsoRemovesTheExternalWorkoutFromFitnessSignals() throws {
        var data = APEXDebugFixture.dashboard()
        let ownerID = try XCTUnwrap(data.profile?.userID)
        let apexSession = workout(
            userID: ownerID,
            date: "2026-08-29",
            dayID: UUID(),
            completedAt: "2026-08-29T08:45:00.000Z"
        )
        data.workoutSessions = [apexSession]
        data.importedActivities = [
            ImportedActivity(
                id: UUID(), userID: ownerID, date: "2026-08-28", kind: "strength",
                activity: "Hidden", durationMinutes: 45, source: "Apple Health",
                healthKitWorkoutID: UUID(), hiddenAt: "2026-08-29T09:00:00Z"
            ),
            ImportedActivity(
                id: UUID(), userID: ownerID, date: "2026-08-29", kind: "endurance",
                activity: "Visible", durationMinutes: 30, source: "Apple Health",
                healthKitWorkoutID: UUID()
            ),
            ImportedActivity(
                id: UUID(), userID: ownerID, date: "2026-08-29", kind: "strength",
                activity: "APEX mirror", durationMinutes: 45, source: "APEX Watch",
                healthKitWorkoutID: UUID(), startedAt: "2026-08-29T08:00:20.000Z",
                sourceBundleIdentifier: "ch.apexperformance.APEX.watchkitapp"
            ),
            ImportedActivity(
                id: UUID(), userID: ownerID, date: "2026-08-29", kind: "strength",
                activity: "Linked device evidence", durationMinutes: 45,
                source: "Constantin’s Apple Watch", healthKitWorkoutID: UUID(),
                startedAt: "2026-08-29T08:00:30.000Z",
                sourceBundleIdentifier: "com.apple.health",
                apexWorkoutSessionID: apexSession.id
            ),
        ]

        let input = try XCTUnwrap(FitnessBrainService.engineInput(from: data))

        XCTAssertEqual(input.importedActivities.count, 1)
        XCTAssertEqual(input.importedActivities[0].date, "2026-08-29")
        XCTAssertEqual(input.importedActivities[0].kind, .endurance)
    }

    func testFitnessBrainInputRejectsForeignCachedRows() throws {
        var data = APEXDebugFixture.dashboard()
        let ownerID = try XCTUnwrap(data.profile?.userID)
        let foreignOwnerID = UUID()
        let foreignDayID = UUID()
        let foreignSessionID = UUID()
        let baseline = try XCTUnwrap(FitnessBrainService.engineInput(from: data))

        data.programDays.append(ProgramDay(
            id: foreignDayID, userID: foreignOwnerID, programID: UUID(),
            weekday: 3, name: "Foreign upper", dayType: "upper",
            estimatedMinutes: 90, warmupNote: "", sortOrder: 999
        ))
        data.exercises.append(Exercise(
            id: UUID(), userID: foreignOwnerID, programDayID: foreignDayID,
            name: "Foreign press", sets: 1, repMin: 20, repMax: 20,
            repUnit: "reps", perSide: false, restSeconds: 60,
            tempoUp: 1, tempoDown: 1, tempoPause: 0, tempoNote: "",
            notes: "", incrementKG: 1, isLite: false, optional: false,
            sortOrder: 0
        ))
        data.workoutSessions.append(workout(
            id: foreignSessionID,
            userID: foreignOwnerID,
            date: "2026-08-29",
            dayID: foreignDayID,
            completedAt: "2026-08-29T09:30:00.000Z"
        ))
        data.workoutLogs.append(WorkoutLog(
            id: UUID(), userID: foreignOwnerID, sessionID: foreignSessionID,
            exerciseID: nil, exerciseName: "Foreign press", setNumber: 1,
            weightKG: 300, reps: 20, rir: 0, skipped: false,
            overrideFlag: true, createdAt: "2026-08-29T08:10:00.000Z"
        ))
        data.dailyLogs.append(DailyLog(
            id: UUID(), userID: foreignOwnerID, date: "2026-08-29",
            kcal: 9_000, proteinG: 600, fatG: 400, carbsG: 800,
            waterL: 8, estimatedTDEE: 9_000, computedPAL: 4,
            activityMode: "precise", weightKG: 130
        ))
        data.healthMetrics.append(HealthMetric(
            id: UUID(), userID: foreignOwnerID, date: "2026-08-29",
            weightKG: 130, vo2Max: 75, restingHeartRate: 35
        ))

        let scoped = try XCTUnwrap(FitnessBrainService.engineInput(from: data))
        XCTAssertEqual(scoped.profile.userID, ownerID.uuidString.lowercased())
        XCTAssertEqual(scoped.programDays.count, baseline.programDays.count)
        XCTAssertEqual(scoped.exercises.count, baseline.exercises.count)
        XCTAssertEqual(scoped.workoutSessions.count, baseline.workoutSessions.count)
        XCTAssertEqual(scoped.workoutLogs.count, baseline.workoutLogs.count)
        XCTAssertEqual(scoped.dailyLogs.count, baseline.dailyLogs.count)
        XCTAssertEqual(scoped.healthMetrics.count, baseline.healthMetrics.count)
    }

    func testCollapsedDeleteTrayRequiresANegativeSwipeOffsetAndNeverReplacesExpandedContent() {
        XCTAssertFalse(WorkoutReceipt.collapsedDeleteTrayVisible(isExpanded: false, revealOffset: 0))
        XCTAssertFalse(WorkoutReceipt.collapsedDeleteTrayVisible(isExpanded: false, revealOffset: 18))
        XCTAssertTrue(WorkoutReceipt.collapsedDeleteTrayVisible(isExpanded: false, revealOffset: -1))
        XCTAssertFalse(WorkoutReceipt.collapsedDeleteTrayVisible(isExpanded: true, revealOffset: -82))
    }

    func testGroupingKeepsThePerformedOrder() {
        let grouped = WorkoutReceipt.grouped([
            log("Bench press", set: 1, weight: 60, reps: 8),
            log("Back squat", set: 1, weight: 100, reps: 5),
            log("Bench press", set: 2, weight: 60, reps: 8),
        ])
        XCTAssertEqual(grouped.map(\.name), ["Bench press", "Back squat"])
        XCTAssertEqual(grouped.first?.logs.count, 2)
    }

    func testLinkedWorkHistoryKeepsThePerformedRoundOrder() throws {
        let userID = UUID()
        let programID = UUID()
        let dayID = UUID()
        let sessionID = UUID()
        let groupID = UUID(uuidString: "cccccccc-dddd-4eee-8fff-aaaaaaaaaaaa")!
        let day = ProgramDay(
            id: dayID, userID: userID, programID: programID, weekday: 1,
            name: "Upper", dayType: "strength", estimatedMinutes: 30,
            warmupNote: "", sortOrder: 0
        )
        func grouped(_ name: String, position: Int) throws -> Exercise {
            let source = Exercise(
                id: UUID(), userID: userID, programDayID: dayID, name: name,
                sets: 2, repMin: 8, repMax: 10, repUnit: "reps", perSide: false,
                restSeconds: 90, tempoUp: 1, tempoDown: 2, tempoPause: 0,
                tempoNote: "", notes: "", incrementKG: 2.5,
                isLite: false, optional: false, sortOrder: position - 1
            )
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(source)) as? [String: Any]
            )
            object["work_group_id"] = groupID.uuidString.lowercased()
            object["work_group_position"] = position
            return try JSONDecoder().decode(
                Exercise.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
        let push = try grouped("Bench Press", position: 1)
        let pull = try grouped("Seated Row", position: 2)
        let workout = WorkoutSession(
            id: sessionID, userID: userID, date: "2026-08-23",
            programDayID: dayID, isLite: false, isDeload: false,
            isEventRecovery: false, completed: true, qualityScore: 1,
            startedAt: nil, completedAt: nil, notes: ""
        )
        var data = DashboardData()
        data.programDays = [day]
        data.exercises = [push, pull]
        data.workoutSessions = [workout]
        data.workoutLogs = [
            log(push.name, set: 1, weight: 60, reps: 8, session: sessionID, exerciseID: push.id),
            log(push.name, set: 2, weight: 60, reps: 7, session: sessionID, exerciseID: push.id),
            log(pull.name, set: 1, weight: 50, reps: 10, session: sessionID, exerciseID: pull.id),
            log(pull.name, set: 2, weight: 50, reps: 9, session: sessionID, exerciseID: pull.id),
        ]

        XCTAssertEqual(
            WorkoutLogOrder.performedOrder(data, sessionID: sessionID)
                .map { "\($0.exerciseName):\($0.setNumber)" },
            ["Bench Press:1", "Seated Row:1", "Bench Press:2", "Seated Row:2"]
        )
    }

    @MainActor
    func testInsightTextReportsDirectionInThePersonsLanguage() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .english
        let point = StrengthProgress.Point(
            sessionID: UUID(), date: "2026-08-19", topWeight: 70,
            estimated1RM: 84, volume: 700, setWeights: [1: 70]
        )
        let reference = StrengthProgress.Point(
            sessionID: UUID(), date: "2026-07-19", topWeight: 65,
            estimated1RM: 78, volume: 650, setWeights: [1: 65]
        )
        let up = StrengthProgress.SessionInsight(
            key: "id:bench", name: "Bench Press", current: point,
            previous: reference, reference: reference, daysCompared: 31,
            loadDelta: 2.5, estimated1RMDelta: 6
        )
        XCTAssertEqual(WorkoutReceipt.insightText(up, language: state),
                       "You increased Bench Press by 2.5 kg across 31 days. Estimated strength rose 6.0 kg.")

        // The sentence claims a rise only when the estimate rose.
        let heavierForFewerReps = [0, -3.4, nil].map { change in
            StrengthProgress.SessionInsight(
                key: "id:bench", name: "Bench Press", current: point,
                previous: reference, reference: reference, daysCompared: 31,
                loadDelta: 2.5, estimated1RMDelta: change
            )
        }
        for insight in heavierForFewerReps {
            XCTAssertEqual(WorkoutReceipt.insightText(insight, language: state), "You increased Bench Press by 2.5 kg across 31 days.")
        }

        let flat = StrengthProgress.SessionInsight(
            key: "id:bench", name: "Bench Press", current: point,
            previous: reference, reference: reference, daysCompared: 31,
            loadDelta: 0, estimated1RMDelta: 0
        )
        XCTAssertTrue(WorkoutReceipt.insightText(flat, language: state).contains("held steady"))
        let down = StrengthProgress.SessionInsight(
            key: "id:bench", name: "Bench Press", current: point,
            previous: reference, reference: reference, daysCompared: 1,
            loadDelta: -5, estimated1RMDelta: -6
        )
        XCTAssertTrue(WorkoutReceipt.insightText(down, language: state).contains("5 kg below your reference from 1 day ago"))

        /* Nothing to compare against yet: say so rather than claim a change. */
        let baseline = StrengthProgress.SessionInsight(
            key: "id:bench", name: "Bench Press", current: point,
            previous: nil, reference: nil, daysCompared: nil,
            loadDelta: nil, estimated1RMDelta: nil
        )
        XCTAssertTrue(WorkoutReceipt.insightText(baseline, language: state).contains("baseline"))

        state.language = .german
        XCTAssertEqual(WorkoutReceipt.insightText(up, language: state),
                       "Du hast Bankdrücken über 31 Tage um 2,5 kg gesteigert. Die geschätzte Kraft stieg um 6,0 kg.")
        state.language = .romanian
        XCTAssertEqual(WorkoutReceipt.insightText(up, language: state),
                       "Ai crescut greutatea de lucru pentru Împins la bancă cu 2,5 kg în 31 de zile. Forța estimată a urcat cu 6,0 kg.")
        for language in AppLanguage.allCases where language != .english {
            state.language = language
            for insight in [up, flat, down, baseline] + heavierForFewerReps {
                let sentence = WorkoutReceipt.insightText(insight, language: state)
                for english in ["increased", "steady", "below", "baseline", "days", "Bench Press"] {
                    XCTAssertFalse(sentence.contains(english), "\(language.rawValue): \(sentence)")
                }
            }
        }
    }

    @MainActor
    func testStrengthSignalDeduplicatesIdenticalBaselineCopy() {
        let state = LanguageState.shared
        let previous = state.language
        defer { state.language = previous }
        state.language = .english
        let point = StrengthProgress.Point(
            sessionID: UUID(), date: "2026-08-25", topWeight: 25,
            estimated1RM: 35, volume: 600, setWeights: [1: 25, 2: 25]
        )
        let insights = ["Front Lunge", "Reverse Lunge", "Calf Raise"].map { name in
            StrengthProgress.SessionInsight(
                key: "movement:\(name.lowercased())", name: name, current: point,
                previous: nil, reference: nil, daysCompared: nil,
                loadDelta: nil, estimated1RMDelta: nil
            )
        }

        let lines = WorkoutReceipt.distinctInsightTexts(insights, language: state)

        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("baseline"))
    }

    func testWorkoutCompletionAndReceiptMutationsRequireTheInitiatingAccountLease() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: nativeRoot.appending(path: "APEX/App/AppSession.swift")
        )
        let mutations = [
            ("func completeWorkout(", "func updateWorkoutLog("),
            ("func updateWorkoutLog(", "/// Remove a completed receipt"),
            ("func deleteCompletedWorkoutSession(", "/// Hide only APEX's"),
            ("func hideExternalWorkoutFromAPEX(", "func toggleDeload("),
        ]

        for (start, end) in mutations {
            let body = compact(try sourceSlice(source, from: start, to: end))
            XCTAssertTrue(
                body.contains("operation:AccountOperationLease"),
                "\(start) must receive the lease captured by the initiating UI action"
            )
            XCTAssertTrue(
                body.contains("tryrequireCurrentAccountOperation(operation)"),
                "\(start) must reject stale work before publishing account-owned state"
            )
            XCTAssertTrue(
                body.contains("ownerID=operation.ownerID"),
                "\(start) must never adopt whichever account is active after Task scheduling"
            )
            XCTAssertTrue(
                body.contains("asyncthrows"),
                "\(start) must distinguish an expired lease from an ordinary no-op result"
            )
        }

        let completion = compact(try sourceSlice(
            source,
            from: "func completeWorkout(",
            to: "func updateWorkoutLog("
        ))
        XCTAssertTrue(completion.contains("asyncthrows->UUID?"))
        XCTAssertTrue(completion.contains("tryawaitofflineStore.saveDashboard(candidate,for:ownerID)"))
        XCTAssertTrue(completion.contains("for:ownerID"))
        XCTAssertFalse(completion.contains("letaccountToken=accountGeneration.token"))
        XCTAssertTrue(completion.contains(
            "letstoredPendingCount=try?awaitofflineStore.pendingOperations(for:ownerID).count"
                + "tryrequireCurrentAccountOperation(operation)pendingSyncCount="
        ))
        XCTAssertTrue(completion.contains(
            "catchisCancellationError{throwCancellationError()}"
        ))
        XCTAssertGreaterThanOrEqual(
            completion.components(separatedBy: "tryrequireCurrentAccountOperation(operation)").count - 1,
            5,
            "workout completion must revalidate the initiating lease across local storage and queue awaits"
        )

        XCTAssertTrue(
            completion.contains("privatefuncstartWorkoutSync(_operation:AccountOperationLease)")
                && completion.contains("self.accountOperationIsCurrent(operation)"),
            "a sync started by a save runs only for the account that made it"
        )
        for (start, end) in mutations.dropFirst() {
            let body = compact(try sourceSlice(source, from: start, to: end))
            if start == "func updateWorkoutLog(" {
                XCTAssertTrue(body.contains("tryawaitofflineStore.enqueue("))
                XCTAssertTrue(body.contains("for:ownerID"))
                XCTAssertGreaterThanOrEqual(body.components(separatedBy: "tryrequireCurrentAccountOperation(operation)").count - 1, 4)
                XCTAssertTrue(body.contains("startWorkoutSync(operation)"))
            } else if start == "func deleteCompletedWorkoutSession(" {
                // Removed through the queue, behind any save still waiting for the same workout.
                XCTAssertTrue(body.contains("tryawaitofflineStore.enqueue("))
                XCTAssertGreaterThanOrEqual(body.components(separatedBy: "tryrequireCurrentAccountOperation(operation)").count - 1, 3)
                XCTAssertTrue(body.contains("startWorkoutSync(operation)"))
            } else {
                XCTAssertTrue(body.contains("expectedAccountToken:operation.generation"))
            }
        }
    }

    func testWorkoutCompletionSurfacesGateEveryPostAwaitUIEffect() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: nativeRoot.appending(path: "APEX/Features/Training/TrainingProgramView.swift")
        )
        let trackedView = try sourceSlice(
            source,
            from: "struct TrackedWorkoutView: View",
            to: "struct WorkoutDayView: View"
        )
        let playerStart = try XCTUnwrap(source.range(of: "struct WorkoutPlayerView: View"))
        let playerView = String(source[playerStart.lowerBound...])
        let trackedFinish = try sourceSlice(
            trackedView,
            from: "private func finishWorkout()",
            to: "}\n}"
        )
        let externalFinish = try sourceSlice(
            playerView,
            from: "private func finishAlreadyCompletedWorkout(",
            to: "private var playerHeader"
        )
        let guidedFinish = try sourceSlice(
            playerView,
            from: "private func finishWorkout()",
            to: "private func clock(_ seconds: Int)"
        )

        for body in [trackedFinish, externalFinish, guidedFinish] {
            let value = compact(body)
            let lease = try XCTUnwrap(value.range(
                of: "letoperation=session.accountOperationLease()"
            ))
            let task = try XCTUnwrap(value.range(of: "Task{"))
            let completion = try XCTUnwrap(value.range(of: "tryawaitsession.completeWorkout("))
            let revalidation = try XCTUnwrap(
                value.range(
                    of: "guardsession.accountOperationIsCurrent(operation)else{return}",
                    range: completion.upperBound..<value.endIndex
                )
            )
            XCTAssertLessThan(lease.lowerBound, task.lowerBound)
            XCTAssertLessThan(completion.lowerBound, revalidation.lowerBound)
            XCTAssertTrue(value.contains("operation:operation"))
            XCTAssertTrue(
                value.contains("catchisCancellationError{return}")
                    || value.contains("catchisCancellationError{ifsession.accountOperationIsCurrent(operation){completionError=true}return}")
            )
            XCTAssertGreaterThanOrEqual(
                value.components(
                    separatedBy: "guardsession.accountOperationIsCurrent(operation)else{return}"
                ).count - 1,
                2,
                "both success publication and late error handling must reject an expired lease"
            )
        }

        let compactExternal = compact(externalFinish)
        let externalGuard = try XCTUnwrap(compactExternal.range(
            of: "guardsession.accountOperationIsCurrent(operation)else{return}"
        ))
        let draftClear = try XCTUnwrap(compactExternal.range(of: "clearDraft()"))
        let watchStop = try XCTUnwrap(compactExternal.range(of: "session.stopWatchWorkout("))
        XCTAssertLessThan(externalGuard.lowerBound, draftClear.lowerBound)
        XCTAssertLessThan(externalGuard.lowerBound, watchStop.lowerBound)

        let compactGuided = compact(guidedFinish)
        let guidedGuard = try XCTUnwrap(compactGuided.range(
            of: "guardsession.accountOperationIsCurrent(operation)else{return}"
        ))
        let guidedDraftClear = try XCTUnwrap(compactGuided.range(of: "clearDraft()"))
        let receipt = try XCTUnwrap(compactGuided.range(of: "completedSession=FinishedSession"))
        XCTAssertLessThan(guidedGuard.lowerBound, guidedDraftClear.lowerBound)
        XCTAssertLessThan(guidedGuard.lowerBound, receipt.lowerBound)
    }

    func testReceiptEditingDeletionAndHidingCaptureLeaseBeforeTheirTasks() throws {
        let nativeRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: nativeRoot.appending(path: "APEX/Features/Training/WorkoutReceiptSheet.swift")
        )
        let compactSource = compact(source)

        for call in [
            "updateWorkoutLog(id:id,draft:draft,operation:operation)",
            "deleteCompletedWorkoutSession(id:item.id,operation:operation)",
            "hideExternalWorkoutFromAPEX(id:item.id,operation:operation)",
        ] {
            XCTAssertTrue(compactSource.contains("tryawaitsession.\(call)"), call)
        }
        let queuedEdit = try XCTUnwrap(compactSource.range(of: "privatefuncsaveSetEdit("))
        let editSource = compactSource[queuedEdit.upperBound...]
        let lease = try XCTUnwrap(editSource.range(of: "letoperation=session.accountOperationLease()"))
        let task = try XCTUnwrap(editSource.range(of: "Task{"))
        let write = try XCTUnwrap(editSource.range(of: "tryawaitsession.updateWorkoutLog("))
        XCTAssertLessThan(lease.lowerBound, task.lowerBound)
        XCTAssertLessThan(task.lowerBound, write.lowerBound)
        XCTAssertFalse(compactSource.contains("Task{awaitsession.updateWorkoutLog("))
        XCTAssertFalse(compactSource.contains("Task{awaitsession.deleteCompletedWorkoutSession("))
        XCTAssertFalse(compactSource.contains("Task{awaitsession.hideExternalWorkoutFromAPEX("))
        XCTAssertGreaterThanOrEqual(
            compactSource.components(
                separatedBy: "letoperation=session.accountOperationLease()"
            ).count - 1,
            4,
            "both receipt editors plus delete and hide must capture the account lease synchronously"
        )
        XCTAssertGreaterThanOrEqual(
            compactSource.components(separatedBy: "catchisCancellationError{return}").count - 1,
            4,
            "stale receipt work must be discarded as cancellation, never surfaced as another account's error"
        )
        XCTAssertGreaterThanOrEqual(
            compactSource.components(
                separatedBy: "guardsession.accountOperationIsCurrent(operation)else{return}"
            ).count - 1,
            6,
            "receipt results and errors must publish only while their initiating lease remains current"
        )
    }

    private func sourceSlice(
        _ source: String,
        from start: String,
        to end: String
    ) throws -> String {
        let lower = try XCTUnwrap(source.range(of: start))
        let upper = try XCTUnwrap(
            source.range(of: end, range: lower.upperBound..<source.endIndex)
        )
        return String(source[lower.lowerBound..<upper.lowerBound])
    }

    private func compact(_ source: String) -> String {
        source.split(whereSeparator: { $0.isWhitespace }).joined()
    }
}

private actor ReceiptDependencyReplayProbe {
    private var disconnected = true
    private var sessions: Set<UUID> = []
    private(set) var recordedLogs: [UUID: WorkoutLog] = [:]

    func replay(_ operation: OfflineOperation) throws {
        if disconnected {
            disconnected = false
            throw URLError(.networkConnectionLost)
        }
        guard let payload = operation.payload else { throw APEXServiceError.invalidOfflineOperation }
        if operation.table == "workout_sessions" {
            sessions.insert(try JSONDecoder().decode(WorkoutSession.self, from: payload).id)
        } else if operation.table == "workout_logs" {
            let log = try JSONDecoder().decode(WorkoutLog.self, from: payload)
            guard sessions.contains(log.sessionID) else { throw APEXServiceError.invalidOfflineOperation }
            recordedLogs[log.id] = log
        }
    }
}

/// Skill and balance medals, read from the finished workouts every time they are shown.
@MainActor
final class SkillMedalTests: XCTestCase {
    private let owner = UUID(uuidString: "00000000-0000-0000-0000-00000000a11e")!
    private let planDay = UUID()

    private func workout(_ date: String, startedAt: String? = nil) -> WorkoutSession {
        WorkoutSession(
            id: UUID(), userID: owner, date: date, programDayID: planDay, isLite: false, isDeload: false,
            isEventRecovery: false, completed: true, qualityScore: 1, startedAt: startedAt ?? date + "T09:00:00Z",
            completedAt: date + "T09:40:00Z", notes: ""
        )
    }

    private func drill(_ movementID: String, in session: WorkoutSession, seconds: Int? = nil,
                       skipped: Bool = false, exerciseID: UUID? = nil, reps: Int? = nil) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), userID: owner, sessionID: session.id, exerciseID: exerciseID,
            exerciseName: SkillMedals.drills.first { $0.movementID == movementID }?.name ?? movementID,
            setNumber: 1, weightKG: nil, reps: reps, rir: nil, movementID: movementID, durationSeconds: seconds,
            skipped: skipped, overrideFlag: false, createdAt: session.date + "T09:30:00Z"
        )
    }

    func testExerciseRankHistorySeparatesSetsPracticeDaysAndReplays() throws {
        let first = workout("2026-12-01"), second = workout("2026-12-02"), third = workout("2026-12-03")
        var replay = workout(first.date)
        replay.completedAt = first.date + "T09:41:00Z"
        var assisted = drill("pull_up", in: first, reps: 30)
        assisted.weightKG = -10
        var zero = drill("weighted_push_up", in: first, reps: 10)
        zero.weightKG = 0
        var legacy = drill("pull_up", in: first, reps: 5)
        legacy.movementID = nil
        legacy.exerciseName = "Pull-Ups (different grip than Wed)"
        let sessions = [third, second, replay, first]
        let logs = [assisted, zero, legacy, drill("push_up", in: first, reps: 10),
                    drill("pull_up", in: replay, reps: 90), drill("pull_up", in: first, skipped: true, reps: 30),
                    drill("scapular_pull_up", in: first, reps: 40), drill("knee_push_up", in: first, reps: 50),
                    drill("diamond_push_up", in: second, reps: 19), drill("feet_elevated_push_up", in: third, reps: 20),
                    drill("band_pull_apart", in: first, reps: 10)] + sessions.map { drill("band_pull_apart", in: $0, reps: 10) }
        let today = try XCTUnwrap(ISO8601DateFormatter.apexDateOnly.date(from: "2026-12-28"))
        var data = DashboardData.empty
        data.workoutSessions = sessions
        data.workoutLogs = logs
        let report = ExerciseRanks.summary(ownerID: owner, data: data, today: today)
        XCTAssertEqual(report.ranks.map(\.value), [20, 5, 3])
        XCTAssertEqual(report.ranks.map(\.tier), [4, 3, 2])
        XCTAssertEqual(report.ranks.first?.earnedOn, [first.date, first.date, first.date, third.date])
        XCTAssertEqual(report.mix.count, 10)
        XCTAssertEqual(report.mix.first?.id, "cat_cow")
        XCTAssertEqual(report.mix.first { $0.area.name == "Strength" }?.days, 3)
        XCTAssertEqual(ExerciseRanks.raised(by: third.id, ownerID: owner, data: data).map(\.id),
                       ["push_up", "band_pull_apart"])
        XCTAssertTrue(ExerciseRanks.raised(by: replay.id, ownerID: owner, data: data).isEmpty)
        XCTAssertEqual(ExerciseRanks.summary(ownerID: UUID(), data: data).ranks.map(\.tier), [0,0,0])
        for id in report.mix.map(\.id) + report.ranks.map(\.id) + ["feet_elevated_push_up","diamond_push_up"] {
            XCTAssertNotNil(GuidedArtwork.challengePose(id), id)
        }
        XCTAssertEqual(ExerciseRanks.rankNames.count, 7)
        for row in report.ranks {
            XCTAssertEqual(row.track.goals.count, 7)
            XCTAssertEqual(GuidedArtwork.reference(row.id).motionFrames()?.count, 8)
        }
    }

    func testMedalQuestsSaveOnlyTheFactRequested() throws {
        let session = workout("2026-12-12")
        for drill in SkillMedals.drills + SkillMedals.chapterTwo {
            let kind = MedalQuest.input(drill)
            let setID = UUID()
            let draft = try XCTUnwrap(MedalQuest.draft(drill, value: kind == .practice ? nil : 32, setID: setID), drill.movementID)
            let logs = ManualWorkout.logs(userID: owner, sessionID: session.id, exercises: [draft], base: .now)
            let log = try XCTUnwrap(logs.first, drill.movementID)
            XCTAssertEqual(log.id, setID)
            XCTAssertEqual(log.movementID, drill.movementID)
            XCTAssertEqual(log.durationSeconds, kind == .seconds ? 32 : nil, drill.movementID)
            XCTAssertEqual(log.reps ?? 0, kind == .reps ? 32 : 0, drill.movementID)
            XCTAssertNil(MedalQuest.draft(drill, value: 0, setID: setID))
        }
    }

    func testPracticeQuestCountsInTrainingMix() throws {
        let today = try XCTUnwrap(ISO8601DateFormatter.apexDateOnly.date(from: "2026-12-16"))
        for (id, area) in [("step_down_control", "step_down_control"), ("heel_toe_walk", "single_leg_stand")] {
            var data = APEXDebugFixture.dashboard(userID: owner)
            data.profile?.sex = "female"
            let quest = workout("2026-12-16")
            let drill = try XCTUnwrap(SkillMedals.drills.first { $0.movementID == id })
            let draft = try XCTUnwrap(MedalQuest.draft(drill, value: nil, setID: UUID()))
            data.workoutSessions = [quest]
            data.workoutLogs = ManualWorkout.logs(userID: owner, sessionID: quest.id, exercises: [draft], base: .now)
            let skills = SkillMedals.standings(ownerID: owner, sessions: data.workoutSessions, logs: data.workoutLogs, exercises: data.exercises)
            let summary = ExerciseRanks.summary(ownerID: owner, data: data, today: today)
            let week = MedalQuest.history(skills, summary.ranks, today: today)
            let medal = skills.first { $0.drill.movementID == id }
            let mix = try XCTUnwrap(summary.mix.first { $0.id == area })
            XCTAssertTrue(week.current.contains(id))
            XCTAssertEqual(medal?.practiceDays, 1)
            XCTAssertEqual(mix.days, 1, "\(mix.area.name) shows \(mix.days) days after the \(id) quest that the medal and weekly trophy count")
        }
    }

    func testWeeklyQuestFiltersOwnerAndCountsDistinctExercisesFromMonday() {
        var data = APEXDebugFixture.dashboard(userID: owner)
        let monday = workout("2026-12-07"), saturday = workout("2026-12-12")
        data.workoutSessions = [monday, saturday]
        data.workoutLogs = [drill("heel_toe_walk", in: monday), drill("single_leg_stand", in: saturday, seconds: 32),
                            drill("push_up", in: saturday, reps: 12), drill("diamond_push_up", in: saturday, reps: 8)]
        let rows = SkillMedals.standings(ownerID: owner, sessions: data.workoutSessions, logs: data.workoutLogs, exercises: [])
        let ranks = ExerciseRanks.summary(ownerID: owner, data: data).ranks
        func week(_ day: Int) -> Set<String> {
            let today = Calendar.apexGregorian.date(from: DateComponents(year: 2026, month: 12, day: day))!
            return MedalQuest.history(rows, ranks, today: today).current
        }
        XCTAssertEqual(week(11), ["heel_toe_walk"])
        XCTAssertEqual(week(13), ["single_leg_stand", "push_up", "heel_toe_walk"])
        XCTAssertTrue(week(14).isEmpty)
        let nextMonday = Calendar.apexGregorian.date(from: DateComponents(year: 2026, month: 12, day: 14))!
        let wins = MedalQuest.history(rows, ranks, today: nextMonday).trophies
        let sunday = Calendar.current.date(byAdding: .day, value: -1, to: nextMonday)!
        XCTAssertEqual(MedalQuest.history(rows, ranks, today: sunday).currentNames, wins.first?.names)
        XCTAssertTrue(MedalQuest.history(rows, ranks, today: nextMonday).currentNames.isEmpty)
        XCTAssertEqual(wins.map(\.id), ["2026-12-12"])
        XCTAssertEqual(wins.first?.names.count, 3)
        let other = SkillMedals.standings(ownerID: UUID(), sessions: data.workoutSessions, logs: data.workoutLogs, exercises: [])
        XCTAssertTrue(MedalQuest.history(other, [], today: .now).current.isEmpty)
        XCTAssertEqual(MedalQuest.choices(other, week: ["single_leg_stand","heel_toe_walk"]).first?.drill.movementID, "tandem_stance")
    }

    func testRankChallengePersistsEachVariationAndCrossedTier() throws {
        var data = APEXDebugFixture.dashboard(userID: owner)
        data.profile?.sex = "female"
        let first = workout("2026-12-01")
        data.workoutSessions = [first]
        for id in ["push_up","feet_elevated_push_up","diamond_push_up","pull_up","band_pull_apart"] {
            let setID = UUID()
            let draft = try XCTUnwrap(ExerciseRanks.testDraft(movementID: id, reps: 12, setID: setID))
            data.workoutLogs = ManualWorkout.logs(userID: owner, sessionID: first.id, exercises: [draft], base: .now)
            let log = try XCTUnwrap(data.workoutLogs.first, id)
            XCTAssertEqual(data.workoutLogs.count, 1)
            XCTAssertEqual(log.id, setID)
            XCTAssertEqual(log.movementID, id)
            XCTAssertEqual(log.reps, 12)
            if id != "band_pull_apart" { XCTAssertEqual(log.weightKG, 0, id) }
            let raised = ExerciseRanks.raised(by: first.id, ownerID: owner, data: data)
            let expected = id == "band_pull_apart" ? [1] : id == "pull_up" ? [1,2,3,4,5] : [1,2,3]
            XCTAssertEqual(raised.first?.promotions, expected, id)
        }
        for raw in ["", "0", "2.5", "-1", "1e3", "4 1", "10000"] {
            XCTAssertNil(ExerciseRanks.testReps(raw))
        }
        for raw in ["90", "٩٠", "९०"] { XCTAssertEqual(ExerciseRanks.testReps(raw), 90, raw) }
        XCTAssertNil(ExerciseRanks.testDraft(movementID: "assisted_pull_up", reps: 20, setID: UUID()))
    }

    func testRankThresholdsUseOnlyTheWorkoutOwnersProfile() throws {
        var data = APEXDebugFixture.dashboard(userID: owner)
        let first = workout("2026-12-01"), next = workout("2026-12-02")
        data.workoutSessions = [first, next]
        let men = [[10, 20, 30, 40, 50, 70, 90], [3, 6, 10, 15, 20, 25, 30]]
        let women = [[1, 5, 10, 20, 30, 40, 50], [1, 3, 5, 8, 12, 16, 20]]
        for (sex, targets) in [("male", men), ("female", women)] {
            data.profile?.sex = sex
            for (index, id) in ["push_up", "pull_up"].enumerated() {
                for (tier, goal) in targets[index].enumerated() {
                    data.workoutLogs = [drill(id, in: first, reps: goal - 1), drill(id, in: next, reps: goal)]
                    let rows = ExerciseRanks.summary(ownerID: owner, data: data).ranks
                    let row = try XCTUnwrap(rows.first { $0.id == id })
                    XCTAssertEqual(row.track.goals, targets[index])
                    XCTAssertEqual(row.tier, tier + 1)
                    XCTAssertEqual(row.earnedOn.last, next.date)
                    XCTAssertEqual(rows.last?.track.goals, [1, 3, 7, 14, 30, 60, 100])
                    let newRanks = ExerciseRanks.raised(by: next.id, ownerID: owner, data: data)
                    XCTAssertEqual(newRanks.map(\.tier), [tier + 1])
                    data.workoutLogs[1].reps = goal - 1
                    XCTAssertTrue(ExerciseRanks.raised(by: next.id, ownerID: owner, data: data).isEmpty)
                }
            }
        }
        data.profile = APEXDebugFixture.dashboard(userID: UUID()).profile
        XCTAssertEqual(ExerciseRanks.summary(ownerID: owner, data: data).ranks.first?.track.goals, women[0])
    }

    private func table(_ movementID: String) throws -> SkillMedals.Drill {
        try XCTUnwrap(SkillMedals.drills.first { $0.movementID == movementID })
    }

    private func standings(_ sessions: [WorkoutSession], _ logs: [WorkoutLog],
                           exercises: [Exercise] = []) -> [SkillMedals.Standing] {
        SkillMedals.standings(ownerID: owner, sessions: sessions, logs: logs, exercises: exercises)
    }

    private func level(_ movementID: String, _ sessions: [WorkoutSession], _ logs: [WorkoutLog],
                       exercises: [Exercise] = []) -> SkillMedals.Level? {
        standings(sessions, logs, exercises: exercises).first { $0.drill.movementID == movementID }?.level
    }

    /// English for the length of one test.
    private func english() -> LanguageState {
        let language = LanguageState.shared
        let previous = language.language
        addTeardownBlock { @MainActor in language.language = previous }
        language.language = .english
        return language
    }

    func testEveryOneOfThe29SkillAndBalanceDrillsHasARowInTheThresholdTable() {
        let catalogue = Set(MovementTiming.cataloguedMovements
            .filter { ["skill_drill", "balance_drill"].contains($0.entityType) }.map(\.id))
        XCTAssertEqual(catalogue.count, 29)
        XCTAssertEqual(Set(SkillMedals.drills.map(\.movementID)), catalogue)
        XCTAssertEqual(SkillMedals.drills.count, 29, "One row per drill")
        XCTAssertEqual(SkillMedals.total, 87)
        for drill in SkillMedals.drills {
            XCTAssertTrue(0 < drill.silver && drill.silver < drill.gold, drill.movementID)
        }
    }

    func testNextChapterRequiresAll87ThenUsesOnlySubsequentWorkouts() throws {
        let full = APEXDebugFixture.skillMedalHistory(userID: owner, planDay: planDay, amount: "all")
        let day = try XCTUnwrap(full.sessions.last)
        let logs = full.logs + [drill("plank", in: day, seconds: 130)]
        XCTAssertEqual(standings(full.sessions, logs.filter { $0.movementID != "german_hang" }).count, 29)
        let unlocked = standings(full.sessions, logs)
        XCTAssertEqual(unlocked.count, 58)
        XCTAssertEqual(SkillMedals.earned(unlocked), 87)
        let later = workout(day.date)
        let laterLogs = logs + [drill("l_sit", in: later, seconds: 34), drill("plank", in: later, seconds: 30),
                                drill("bird_dog", in: later, reps: 8), drill("bird_dog", in: later, reps: 5)]
        let chapter = Array(standings(full.sessions + [later], laterLogs).dropFirst(29))
        XCTAssertEqual(chapter.first { $0.drill.movementID == "bird_dog" }?.practiceDays, 1)
        XCTAssertEqual(chapter.first { $0.drill.movementID == "plank" }?.level, .bronze)
        XCTAssertEqual(SkillMedals.next(in: chapter)?.missing, 1)
        let newGold = workout(Date().apexDateKey)
        let awards = SkillMedals.raised(by: newGold.id, ownerID: owner, sessions: full.sessions + [later, newGold],
                                       logs: laterLogs + [drill("l_sit", in: newGold, seconds: 60)], exercises: [])
        XCTAssertEqual(awards.map { $0.gained }, [[.bronze, .silver, .gold]])
    }

    func testBothChaptersHaveDemonstrationsAndReach174Medals() throws {
        let full = APEXDebugFixture.skillMedalHistory(userID: owner, planDay: planDay, amount: "all")
        let days = (1...20).map { workout(String(format: "2099-01-%02d", $0)) }
        var logs = full.logs
        for challenge in SkillMedals.drills + SkillMedals.chapterTwo {
            let id = challenge.movementID
            let art = GuidedArtwork.reference(id)
            XCTAssertNotNil(GuidedArtwork.challengePose(id), id)
            if ["plank", "rkc_plank"].contains(id) { XCTAssertNotNil(GuidedArtwork.image(id + "-challenge")) }
            if challenge.measure == .practiceDays {
                let duration = try XCTUnwrap(art.previewSeconds, id)
                XCTAssertEqual(art.motionFrames()?.count, 8, id)
                let frames = (0..<160).compactMap { art.demonstrationFrame(seconds: duration, elapsed: duration * Double($0) / 80) }
                XCTAssertEqual(Set(frames), Set(0..<8), id)
            }
            guard let bronze = challenge.bronze else { continue }
            XCTAssertLessThan(bronze, challenge.silver)
            XCTAssertLessThan(challenge.silver, challenge.gold)
            if let previous = SkillMedals.drills.first(where: { $0.movementID == id }) {
                XCTAssertGreaterThan(bronze, previous.gold)
            }
            if challenge.measure == .practiceDays {
                logs += days.prefix(challenge.gold).map { drill(id, in: $0, reps: 8) }
            } else {
                logs.append(drill(id, in: days[0], seconds: challenge.gold))
            }
        }
        let all = standings(full.sessions + days, logs.reversed())
        XCTAssertEqual(SkillMedals.earned(all), 174)
        XCTAssertNil(SkillMedals.next(in: all))
        XCTAssertEqual(all.first { $0.drill.movementID == "bird_dog" }?.earnedOn, [days[2].date, days[9].date, days[19].date])
    }

    func testNameOnlyReceiptsKeepCanonicalExerciseVariantsDistinct() {
        for row in MovementTiming.cataloguedMovements {
            let name = " " + row.name.uppercased() + " "
            XCTAssertEqual(MovementTiming.movement(named: name)?.id, row.id, row.name)
        }
        XCTAssertEqual(MovementTiming.movement(named: "Turkish Get-Up", movementID: "l_sit")?.id, "l_sit")
    }

    func testDatesTrackTheFirstHoldOrDistinctPracticeDayThatEarnedEachMedal() throws {
        let days = (1...8).map { workout("2026-11-0" + String($0)) }
        var logs = [drill("l_sit", in: days[0]), drill("l_sit", in: days[1], seconds: 10),
                    drill("l_sit", in: days[2], seconds: 20), drill("l_sit", in: days[3], seconds: 30),
                    drill("l_sit", in: days[4], seconds: 41), drill("crow_pose", in: days[5], seconds: 45)]
        for day in days {
            logs += [drill("turkish_get_up", in: day), drill("turkish_get_up", in: day)]
        }
        let rows = standings(days.reversed(), logs.reversed())
        XCTAssertEqual(rows.first { $0.drill.movementID == "l_sit" }?.earnedOn, [days[0].date, days[1].date, days[3].date])
        XCTAssertEqual(rows.first { $0.drill.movementID == "crow_pose" }?.earnedOn, Array(repeating: days[5].date, count: 3))
        XCTAssertEqual(rows.first { $0.drill.movementID == "turkish_get_up" }?.earnedOn, [days[0].date, days[7].date])
        XCTAssertEqual(rows.flatMap(\.earnedOn).count, SkillMedals.earned(rows))
    }

    func testAFirstDoneTickWithoutATimeEarnsBronze() {
        let first = workout("2026-03-02")
        let logs = [drill("l_sit", in: first), drill("heel_toe_walk", in: first)]
        let all = standings([first], logs)

        XCTAssertEqual(level("l_sit", [first], logs), .bronze)
        XCTAssertEqual(level("heel_toe_walk", [first], logs), .bronze)
        XCTAssertNil(level("crow_pose", [first], logs), "A drill never done has no medal")
        XCTAssertEqual(SkillMedals.earned(all), 2)
    }

    func testAHoldThatReachesTheSilverTimeEarnsSilverAndTheSameHoldSkippedEarnsNothing() throws {
        let silver = try table("l_sit").silver
        let session = workout("2026-03-02")

        XCTAssertEqual(level("l_sit", [session], [drill("l_sit", in: session, seconds: silver - 1)]), .bronze)
        XCTAssertEqual(level("l_sit", [session], [drill("l_sit", in: session, seconds: silver)]), .silver)
        XCTAssertNil(level("l_sit", [session], [drill("l_sit", in: session, seconds: silver, skipped: true)]),
                     "A skipped set counts nowhere")
    }

    func testAnEarlyPlayersHoldSavedAsRepsOfAPlanInSecondsCountsAsThatHold() throws {
        let silver = try table("l_sit").silver
        let session = workout("2025-01-10")
        let planned = Exercise(
            id: UUID(), userID: owner, programDayID: planDay, name: "L-Sit", sets: 3, repMin: silver, repMax: silver,
            repUnit: "seconds", perSide: false, restSeconds: 60, tempoUp: 0, tempoDown: 0, tempoPause: 0,
            tempoNote: "", notes: "", incrementKG: 0, isLite: false, optional: false, sortOrder: 1
        )
        let early = drill("l_sit", in: session, exerciseID: planned.id, reps: silver)

        XCTAssertEqual(level("l_sit", [session], [early], exercises: [planned]), .silver)
    }

    func testAReplayedWorkoutDoesNotCountTwice() throws {
        let silver = try table("turkish_get_up").silver
        let dates = (1..<silver).map { String(format: "2026-04-%02d", $0) }
        let sessions = dates.map { workout($0) }
        var logs = sessions.map { drill("turkish_get_up", in: $0) }
        // The last workout replayed by a client after midnight: same plan day and start, filed a day later.
        let last = try XCTUnwrap(sessions.last)
        let replay = workout(String(format: "2026-04-%02d", silver), startedAt: last.startedAt)
        logs.append(drill("turkish_get_up", in: replay))

        let standing = try XCTUnwrap(standings(sessions + [replay], logs).first { $0.drill.movementID == "turkish_get_up" })
        XCTAssertEqual(standing.practiceDays, silver - 1)
        XCTAssertEqual(standing.level, .bronze)
    }

    func testAOneSidedHoldIsDecidedByTheWeakerSide() throws {
        let stand = try table("single_leg_stand")
        let exercise = Exercise(
            id: UUID(), userID: owner, programDayID: planDay, name: "Single-Leg Stand", movementID: "single_leg_stand",
            sets: 1, repMin: stand.silver + 10, repMax: stand.silver + 10, repUnit: "seconds", perSide: true,
            restSeconds: 30, tempoUp: 0, tempoDown: 0, tempoPause: 0, tempoNote: "", notes: "", incrementKG: 0,
            isLite: false, optional: false, sortOrder: 1
        )
        var execution = GuidedSetExecution(perSide: true)
        let left = execution.finish(work: stand.silver + 10, skipped: false)
        XCTAssertEqual(left, .switchSide, "Left side held past Silver")
        execution.beginRightSide()
        guard case let .record(work, skipped) = execution.finish(work: stand.silver - 5, skipped: false) else {
            return XCTFail("Both sides done")
        }
        let input = GuidedWorkout.setInput(for: exercise, setNumber: 1, measuredWork: work, signedLoadKG: 0, skipped: skipped)
        let session = workout("2026-05-01")
        let log = drill("single_leg_stand", in: session, seconds: input.durationSeconds)

        let standing = try XCTUnwrap(standings([session], [log]).first { $0.drill.movementID == "single_leg_stand" })
        XCTAssertEqual(standing.bestHoldSeconds, stand.silver - 5)
        XCTAssertEqual(standing.level, .bronze, "The right side held short of Silver")
        XCTAssertEqual(SkillMedals.next(in: [standing])?.missing, 5)
    }

    func testTheClosestNextMedalIsTheNearestOneAndNamesWhatIsMissingInItsOwnUnit() throws {
        let lSit = try table("l_sit"), getUp = try table("turkish_get_up"), stand = try table("single_leg_stand")
        let sessions = (1...getUp.silver).map { workout(String(format: "2026-06-%02d", $0)) }
        var logs = [drill("l_sit", in: sessions[0], seconds: lSit.gold - 8)]
        logs += sessions.prefix(getUp.silver - 3).map { drill("turkish_get_up", in: $0) }
        logs.append(drill("single_leg_stand", in: sessions[0], seconds: stand.silver / 3))

        let next = try XCTUnwrap(SkillMedals.next(in: standings(sessions, logs)))
        XCTAssertEqual(next, SkillMedals.Next(drill: lSit, level: .gold, missing: 8))
        XCTAssertEqual(SkillMedals.nextStep(next, language: english()), "8\u{00A0}more\u{00A0}seconds on your L-Sit for Gold")

        let withoutLSit = logs.filter { $0.movementID != "l_sit" }
        let days = try XCTUnwrap(SkillMedals.next(in: standings(sessions, withoutLSit)))
        XCTAssertEqual(days, SkillMedals.Next(drill: getUp, level: .silver, missing: 3))
        XCTAssertEqual(SkillMedals.nextStep(days, language: english()), "3\u{00A0}more\u{00A0}days of Turkish Get-Up for Silver")
        XCTAssertEqual(SkillMedals.nextStep(SkillMedals.Next(drill: lSit, level: .silver, missing: 1), language: english()),
                       "1\u{00A0}more\u{00A0}second on your L-Sit for Silver")
    }

    func testAPersonWithOnlyDoneTicksOnAHoldIsToldToTimeIt() throws {
        let lSit = try table("l_sit")
        let sessions = ["2026-07-01", "2026-07-03"].map { workout($0) }
        let logs = sessions.map { drill("l_sit", in: $0) }

        let next = try XCTUnwrap(SkillMedals.next(in: standings(sessions, logs)))
        XCTAssertEqual(next, SkillMedals.Next(drill: lSit, level: .silver, missing: nil))
        XCTAssertEqual(SkillMedals.nextStep(next, language: english()), "Time your next L-Sit. Silver starts at \(lSit.silver)\u{00A0}seconds.")
    }

    func testGoldCelebratesOnlyLevelsEarnedInThisWorkoutEvenWhenTwoWereOnTheSameDate() {
        let earlier = workout("2026-12-06", startedAt: "2026-12-06T06:00:00Z")
        let now = workout("2026-12-06")
        let logs = [drill("l_sit", in: earlier, seconds: 4), drill("l_sit", in: now, seconds: 32)]
        func gained(_ sessions: [WorkoutSession]) -> [SkillMedals.Level] {
            SkillMedals.raised(by: now.id, ownerID: owner, sessions: sessions, logs: logs, exercises: []).first?.gained ?? []
        }
        XCTAssertEqual(gained([now]), [.bronze, .silver, .gold])
        XCTAssertEqual(gained([earlier, now]), [.silver, .gold])
    }

    func testAWorkoutThatCrossesALevelReportsItAsNewAndTheNextWorkoutDoesNot() throws {
        let silver = try table("l_sit").silver
        let first = workout("2026-08-01"), second = workout("2026-08-03"), third = workout("2026-08-05")
        let logs = [
            drill("l_sit", in: first, seconds: silver - 4),
            drill("l_sit", in: second, seconds: silver + 2),
            drill("l_sit", in: third, seconds: silver + 2),
            drill("crow_pose", in: third),
        ]
        let sessions = [first, second, third]
        func raised(_ session: WorkoutSession, among sessions: [WorkoutSession]) -> [String] {
            SkillMedals.raised(by: session.id, ownerID: owner, sessions: sessions, logs: logs, exercises: [])
                .map { "\($0.standing.drill.movementID) \($0.gained.last?.name ?? "none")" }
        }

        XCTAssertEqual(raised(first, among: [first]), ["l_sit Bronze"])
        XCTAssertEqual(raised(second, among: [first, second]), ["l_sit Silver"])
        XCTAssertEqual(raised(third, among: sessions), ["crow_pose Bronze"], "Silver is not new a second time")
        let replay = WorkoutSession(id: UUID(), userID: owner, date: second.date, programDayID: planDay, isLite: false,
                                isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
                                startedAt: second.startedAt, completedAt: "2026-08-03T23:00:00Z", notes: "")
        XCTAssertEqual(raised(replay, among: sessions + [replay]), [], "A replayed receipt announces nothing")
    }

    func testTheSimplePageNamesTheClosestMedalOnlyWhenThereIsOneToSomeoneWhoMayOpenTheAvatar() throws {
        let app = AppSession(developerSandboxRole: .coach)
        let ownerID = try XCTUnwrap(app.accountOperationLease()).ownerID
        XCTAssertTrue(app.portalDestinationIsAllowed(.avatar))
        XCTAssertNil(app.closestMedal, "Workouts without a skill or balance drill leave nothing to say")

        // Holds of 22 s L-Sit, 10 s Crow and 35 s single-leg stand, and three days of Turkish get-ups.
        let few = APEXDebugFixture.skillMedalHistory(userID: ownerID, planDay: planDay, amount: "few")
        app.data.workoutSessions += few.sessions
        app.data.workoutLogs += few.logs
        XCTAssertEqual(app.closestMedal, SkillMedals.Next(drill: try table("l_sit"), level: .gold, missing: 8))

        XCTAssertEqual(SkillMedals.earned(app.medalStandings(for: ownerID)), 6)
        XCTAssertEqual(SkillMedals.earned(app.medalStandings(for: UUID())), 0)
        let index = try XCTUnwrap(app.data.workoutLogs.firstIndex { $0.movementID == "l_sit" })
        app.data.workoutLogs[index].durationSeconds = 30
        XCTAssertEqual(SkillMedals.earned(app.medalStandings(for: ownerID)), 7)
        app.data.workoutLogs[index].skipped = true
        XCTAssertEqual(SkillMedals.earned(app.medalStandings(for: ownerID)), 4)

        let all = APEXDebugFixture.skillMedalHistory(userID: ownerID, planDay: planDay, amount: "all")
        app.data.workoutSessions = all.sessions
        app.data.workoutLogs = all.logs
        XCTAssertEqual(SkillMedals.earned(SkillMedals.standings(
            ownerID: ownerID, sessions: all.sessions, logs: all.logs, exercises: [])), SkillMedals.total)
        XCTAssertNil(app.closestMedal, "Every medal earned leaves nothing to say")

        let locked = AppSession(developerSandboxRole: .unsubscribed)
        let lockedOwner = try XCTUnwrap(locked.accountOperationLease()).ownerID
        let theirs = APEXDebugFixture.skillMedalHistory(userID: lockedOwner, planDay: planDay, amount: "few")
        locked.data.workoutSessions += theirs.sessions
        locked.data.workoutLogs += theirs.logs
        XCTAssertFalse(locked.portalDestinationIsAllowed(.avatar))
        XCTAssertNil(locked.closestMedal, "An account that cannot open the Avatar is not shown its medals")
    }
}

extension WorkoutReceiptTests {
    @MainActor
    func testQuickLogsWithTheSameStartKeepTheirOwnCardsTimesAndSets() async throws {
        let fixture = try await queuedReceipt()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let app = fixture.app, owner = fixture.owner
        app.data.settings?.addons["time_zone"] = .string("UTC")
        let day = ManualWorkout.receiptParents(in: app.data, ownerID: owner).day.id
        let completedAt = "2026-08-26T09:00:00Z"
        let upper = workout(id: fixture.receipt.id, userID: owner, dayID: day,
                            completedAt: completedAt, notes: ManualWorkout.notes(title: "Upper body"))
        let core = workout(userID: owner, dayID: day,
                           completedAt: completedAt, notes: ManualWorkout.notes(title: "Core"))
        let plank = WorkoutLog(id: UUID(), userID: owner, sessionID: core.id, exerciseID: nil,
            exerciseName: "Plank", setNumber: 1, weightKG: nil, reps: nil, rir: nil,
            durationSeconds: 60, skipped: false, overrideFlag: false, createdAt: completedAt)
        app.data.workoutSessions = [upper, core]
        app.data.workoutLogs.append(plank)
        let cards = WorkoutReceipt.history(sessions: app.data.workoutSessions, days: [], date: upper.date, ownerID: owner)
        XCTAssertEqual(Set(cards.map(\.title)), ["Upper body", "Core"])

        let finish = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp("2026-08-26T10:00:00Z"))
        try await app.updateWorkoutCompletedAt(upper.id, to: finish, operation: fixture.operation)
        XCTAssertEqual(app.data.workoutSessions.last, core)
        let moved = try await app.updateCompletedWorkoutTiming(id: upper.id, date: upper.date,
            startedAt: finish.addingTimeInterval(-1800), completedAt: finish, operation: fixture.operation)
        XCTAssertTrue(moved)
        XCTAssertEqual(app.data.workoutSessions.last, core)
        XCTAssertEqual(app.data.workoutLogs.last, plank)
        XCTAssertEqual(app.data.workoutSessions.first?.notes, upper.notes + "\nFITR_WORKOUT_TIMING_V1|" + upper.date)

        app.data.workoutSessions = [upper, core]
        app.data.workoutSessions[1].notes = upper.notes
        let deleted = try await app.deleteCompletedWorkoutSession(id: upper.id, operation: fixture.operation)
        XCTAssertTrue(deleted)
        XCTAssertEqual(app.data.workoutSessions.map(\.id), [core.id])
        XCTAssertEqual(app.data.workoutLogs, [plank])
    }

    @MainActor
    func testReplayedReceiptEditsAndDeletionIncludeOnlyItsCopiesAndTheirOwnedRows() async throws {
        let fixture = try await queuedReceipt()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let app = fixture.app, owner = fixture.owner, original = fixture.receipt
        let copy = workout(userID: owner, dayID: original.programDayID, completedAt: "2026-08-26T09:04:00Z")
        let unrelated = [
            workout(userID: UUID(), dayID: original.programDayID, completedAt: copy.completedAt!),
            workout(userID: owner, dayID: UUID(), completedAt: copy.completedAt!),
            workout(userID: owner, dayID: original.programDayID, completed: false, completedAt: copy.completedAt!)
        ]
        app.data.workoutSessions += [copy] + unrelated
        app.data.workoutLogs.append(WorkoutLog(id: UUID(), userID: owner, sessionID: copy.id, exerciseID: nil,
            exerciseName: "Bench Press", setNumber: 1, weightKG: 60, reps: 8, rir: 2,
            skipped: false, overrideFlag: false, createdAt: copy.completedAt!))
        app.data.activityLogs = [original, copy].map { session in
            ActivityLog(id: WorkoutReceipt.generatedActivityID(for: session), userID: owner, date: session.date,
                typeID: "apex-strength", quantity: 1, durationMinutes: 60, computedKcal: 200, source: "workout_module",
                reconciled: false, createdAt: session.completedAt!, updatedAt: session.completedAt!)
        }
        app.data.importedActivities = [ImportedActivity(id: UUID(), userID: owner, date: copy.date, kind: "strength",
            activity: "Strength Training", durationMinutes: 60, source: "Apple Watch", healthKitWorkoutID: UUID(),
            sourceBundleIdentifier: "com.apple.health", apexWorkoutSessionID: copy.id)]
        let finish = try XCTUnwrap(ExternalWorkoutImport.parseTimestamp("2026-08-26T10:00:00Z"))
        try await app.updateWorkoutCompletedAt(original.id, to: finish, operation: fixture.operation)
        XCTAssertEqual(app.data.workoutSessions.prefix(2).map(\.completedAt), [finish.ISO8601Format(), finish.ISO8601Format()])
        for start in [finish.addingTimeInterval(-1_800), nil] {
            let saved = try await app.updateCompletedWorkoutTiming(id: original.id, date: original.date,
                startedAt: start, completedAt: finish, operation: fixture.operation)
            XCTAssertTrue(saved)
            let copies = Array(app.data.workoutSessions.prefix(2))
            XCTAssertEqual(StrengthProgress.withoutReplays(copies).map(\.id), [original.id])
            XCTAssertTrue(copies.allSatisfy { ExternalWorkoutImport.parseTimestamp($0.startedAt) == start })
            XCTAssertEqual(app.data.activityLogs.map(\.durationMinutes), [30, 30])
            XCTAssertEqual(Array(app.data.workoutSessions.dropFirst(2)), unrelated)
        }
        let deleted = try await app.deleteCompletedWorkoutSession(id: original.id, operation: fixture.operation)
        XCTAssertTrue(deleted)
        XCTAssertEqual(app.data.workoutSessions, unrelated)
        XCTAssertTrue(app.data.workoutLogs.isEmpty)
        XCTAssertTrue(app.data.activityLogs.isEmpty)
        XCTAssertEqual(app.data.importedActivities.count, 1)
        XCTAssertNil(app.data.importedActivities.first?.apexWorkoutSessionID)
        let queue = try await fixture.store.pendingOperations(for: owner)
        let deletes = queue.filter { $0.table == "workout_sessions" && $0.kind == .delete }
        XCTAssertEqual(Set(deletes.compactMap(\.recordID)), Set([original.id, copy.id]))
    }
}
