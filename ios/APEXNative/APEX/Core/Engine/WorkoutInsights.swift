import Foundation

enum WorkoutInsights {
    struct Summary: Equatable, Sendable {
        let from: String
        let to: String
        let workouts: Int
        let activeDays: Int
        let durationMinutes: Int
        let activeEnergyKcal: Double?
        let sets: Int
        let reps: Int
        let volumeKG: Double?
        let partialVolume: Bool
        var volumeMarker: String { partialVolume ? "*" : "" }
        var noteKey: String {
            partialVolume ? "Volume sums each recorded load × reps. An asterisk marks incomplete records."
                : "Only recorded workout facts. Linked wearable energy is counted once."
        }
        let distanceKM: Double?
        let anniversaryYears: Int?
        /// Body weight moved in push-ups, estimated from each day's body weight; beside the volume, never in it.
        var bodyweightWorkKG: Double?
        /// The reps or the volume count both dumbbells or both sides of a set, beyond the figures typed.
        var countsBeyondTyped = false

        func localizedRange(locale: Locale) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = .gmt
            formatter.dateStyle = .medium
            guard let start = APEXDateMath.date(from: from), let end = APEXDateMath.date(from: to) else {
                return from == to ? from : from + " – " + to
            }
            return from == to ? formatter.string(from: start) : formatter.string(from: start).unbroken + " – " + formatter.string(from: end).unbroken
        }
    }

    static func summarize(
        ownerID: UUID,
        from requestedFrom: String,
        to requestedTo: String,
        sessions allSessions: [WorkoutSession],
        logs allLogs: [WorkoutLog],
        importedActivities allImportedActivities: [ImportedActivity],
        orbitRuns: [OrbitRunRecord] = [],
        exercises: [Exercise] = [],
        separations: [UUID: Set<UUID>] = [:],
        bodyKG: (String) -> Double? = { _ in nil }
    ) -> Summary {
        let from = min(requestedFrom, requestedTo)
        let to = max(requestedFrom, requestedTo)
        let allOwnedSessions = StrengthProgress.finishedWorkouts(of: ownerID, in: allSessions)
        // An Orbit run reaches this card as its stand-in row; when the Watch recorded the run too, that recording is the workout.
        let standIns = TrainingProfile90.orbitStandIns(of: orbitRuns, ownerID: ownerID)
        // Resolve against every workout before filtering by date, so late recordings follow their workout's day.
        let visible = WearableWorkoutLinking.visibleActivities(
            sessions: allSessions, logs: allLogs, activities: allImportedActivities,
            exercises: exercises, ownerID: ownerID, separations: separations)
        let allExternal = TrainingProfile90.withoutRecordedRuns(visible.filter { activity in
            !ExternalWorkoutImport.isAPEXBundleIdentifier(activity.sourceBundleIdentifier ?? "")
        }, standIns: standIns)
        let sessions = allOwnedSessions.filter { $0.date >= from && $0.date <= to }
        let sessionIDs = Set(sessions.map(\.id))
        let ownedDates = Dictionary(allOwnedSessions.map { ($0.id, $0.date) }, uniquingKeysWith: { first, _ in first })
        func attributedDate(_ activity: ImportedActivity) -> String {
            activity.apexWorkoutSessionID.flatMap { ownedDates[$0] } ?? activity.date
        }
        let performed = allLogs.filter { $0.userID == ownerID && !$0.skipped }
        let logs = performed.filter { sessionIDs.contains($0.sessionID) }
        let external = allExternal.filter { attributedDate($0) >= from && attributedDate($0) <= to }
        let linkedSessionIDs = Set(external.compactMap { activity -> UUID? in
            guard let sessionID = activity.apexWorkoutSessionID, sessionIDs.contains(sessionID) else { return nil }
            return sessionID
        })

        let totals = WearableWorkoutLinking.totals(of: external) { activity in
            // A stand-in is stored without a distance: its run has it.
            activity.distanceKM ?? standIns[activity.id]?.metrics["distance_m"]?.numberValue.map { $0 / 1_000 }
        }
        var durationMinutes = totals.durationMinutes
        // A recording credited to yesterday can still cover the first workout after midnight.
        let recordingsByStart = allExternal.compactMap { row -> DateInterval? in
            guard row.durationMinutes > 0, let start = ExternalWorkoutImport.parseTimestamp(row.startedAt),
                  let end = ExternalWorkoutImport.parseTimestamp(row.endedAt), end > start else { return nil }
            return DateInterval(start: start, end: end)
        }.sorted { $0.start < $1.start }
        for session in sessions where !linkedSessionIDs.contains(session.id) {
            let minutes = validDurationMinutes(startedAt: session.startedAt, completedAt: session.completedAt,
                                               recordingsByStart: recordingsByStart)
            if let warmup = PlayerTimeline.WarmupOnly(notes: session.notes) {
                let active = max(1, Int((Double(warmup.seconds) / 60).rounded()))
                durationMinutes += min(active, minutes ?? active)
            } else if let minutes {
                durationMinutes += minutes
            } else {
                let seconds = logs
                    .filter { $0.sessionID == session.id }
                    .reduce(0) { $0 + max(0, $1.durationSeconds ?? 0) }
                if seconds > 0 { durationMinutes += max(1, Int((Double(seconds) / 60).rounded())) }
            }
        }

        let loggedDistanceFacts = logs.compactMap { log -> Double? in
            guard !linkedSessionIDs.contains(log.sessionID),
                  let value = log.distanceMeters, value.isFinite, value >= 0 else { return nil }
            return value
        }
        // Sets, reps and volume share the report's rules, so a timed hold stored in the reps field is not a repetition.
        let history = StrengthProgress.exerciseHistory(ownerID: ownerID, sessions: sessions, logs: logs, exercises: exercises)
        let recorded = history.reduce(into: StrengthProgress.LifetimeTotals()) { $0.add($1.totals) }
        var bodyByDay: [String: Double?] = [:]
        var bodyweightWork: Double?
        for row in history.flatMap(\.sessions) where row.pushUpReps > 0 {
            if bodyByDay[row.date] == nil { bodyByDay[row.date] = bodyKG(row.date) }
            if let kg = bodyByDay[row.date] ?? nil { bodyweightWork = (bodyweightWork ?? 0) + row.bodyweightWorkKG(bodyKG: kg) }
        }
        let activeDates = Set(sessions.map(\.date) + external.map(attributedDate))
        let standaloneExternal = external.filter { activity in
            guard let sessionID = activity.apexWorkoutSessionID else { return true }
            return !sessionIDs.contains(sessionID)
        }
        let oldestEvidenceDate = (allOwnedSessions.map(\.date) + allExternal.map(attributedDate)).min()
        let distanceFacts = (totals.distanceKM ?? 0) + loggedDistanceFacts.reduce(0, +) / 1_000

        return Summary(
            from: from,
            to: to,
            workouts: sessions.count + standaloneExternal.count,
            activeDays: activeDates.count,
            durationMinutes: durationMinutes,
            activeEnergyKcal: totals.activeEnergyKcal,
            sets: recorded.sets,
            reps: recorded.recordedReps ?? 0,
            volumeKG: recorded.liftedVolumeKG,
            partialVolume: recorded.liftedVolumeKG != nil && recorded.missingVolume,
            distanceKM: totals.distanceKM == nil && loggedDistanceFacts.isEmpty ? nil : distanceFacts,
            anniversaryYears: anniversaryYears(oldestEvidenceDate: oldestEvidenceDate, from: from, to: to),
            bodyweightWorkKG: bodyweightWork,
            countsBeyondTyped: recorded.repsBeyondTyped || recorded.volumeBeyondTyped
        )
    }

    static func anniversaryYears(oldestEvidenceDate: String?, from: String, to: String) -> Int? {
        guard let oldestEvidenceDate,
              let oldest = ISO8601DateFormatter.apexDateOnly.date(from: oldestEvidenceDate),
              let start = ISO8601DateFormatter.apexDateOnly.date(from: from),
              let end = ISO8601DateFormatter.apexDateOnly.date(from: to),
              start <= end else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for years in [10, 5, 1] {
            guard let boundary = calendar.date(byAdding: .year, value: -years, to: end) else { continue }
            if start <= boundary && oldest <= boundary { return years }
        }
        return nil
    }

    static func validDurationMinutes(startedAt: String?, completedAt: String?,
                                     recordingsByStart: [DateInterval] = []) -> Int? {
        guard let startedAt, let completedAt,
              let start = parseTimestamp(startedAt), let end = parseTimestamp(completedAt), end > start,
              // A draft reopened the next day keeps its first start; that span is not training time.
              end.timeIntervalSince(start) <= 6 * 3_600 else { return nil }
        // A single Watch recording can cover parts of several workouts. Advance past each covered stretch once.
        var cursor = start, uncovered: TimeInterval = 0
        for recording in recordingsByStart {
            if recording.start >= end || cursor >= end { break }
            if recording.end <= cursor { continue }
            uncovered += max(0, recording.start.timeIntervalSince(cursor))
            cursor = recording.end
        }
        uncovered += max(0, end.timeIntervalSince(cursor))
        return uncovered > 0 ? max(1, Int((uncovered / 60).rounded())) : 0
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
