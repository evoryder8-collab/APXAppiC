import Foundation

/*
 * Port of src/lib/healthImport.ts.
 *
 * The web imports Apple Health by stream-parsing a near-gigabyte export.xml.
 * Native does not need the file: HealthKit holds the same history on device
 * and can be queried directly, so only the shape and the merge policy are
 * ported. The policy is the part that matters and it is unchanged:
 *
 *   - absence of data never penalises anything; an import is a positive
 *     signal only, so a day without the watch stays a day without the watch
 *   - a manual entry in APEX always wins; imports only fill what is empty
 *   - water may rise but never fall, because a drink logged by hand that
 *     HealthKit never saw is still a drink
 *   - re-importing is safe: a workout already recorded is not duplicated
 */
enum HealthImport {
    struct Nutrition: Hashable, Sendable {
        var kcal: Double = 0
        var protein: Double = 0
        var fat: Double = 0
        var carbs: Double = 0
    }

    struct Workout: Hashable, Sendable {
        let date: String
        let activity: String
        let kind: String
        let durationMinutes: Int
        let source: String
    }

    struct Parsed: Sendable {
        var nutrition: [String: Nutrition] = [:]
        /// Litres per date.
        var water: [String: Double] = [:]
        /// Kilograms, last reading of the day.
        var weight: [String: Double] = [:]
        var vo2Max: [String: Double] = [:]
        var restingHeartRate: [String: Double] = [:]
        var workouts: [Workout] = []
    }

    /// Anything shorter is a stray reading, not a session worth importing.
    static let minimumWorkoutMinutes = 8

    struct Result: Hashable, Sendable {
        let dailyLogsTouched: Int
        let metricsTouched: Int
        let workoutsAdded: Int
        let latestWeight: Double?
        let latestVO2Max: Double?
        let dateRange: [String]?
    }

    struct Rows: Sendable {
        let dailyLogs: [DailyLog]
        let metrics: [HealthMetric]
        let activities: [ImportedActivity]
        let result: Result
    }

    static func buildRows(
        parsed: Parsed,
        userID: UUID,
        dailyLogs existingLogs: [DailyLog],
        metrics existingMetrics: [HealthMetric],
        activities existingActivities: [ImportedActivity],
        makeActivityID: () -> UUID = { UUID() }
    ) -> Rows {
        var byDate: [String: DailyLog] = [:]
        for log in existingLogs { byDate[log.date] = log }

        var dailyLogs: [DailyLog] = []
        let nutritionDates = Set(parsed.nutrition.keys).union(parsed.water.keys)
        for date in nutritionDates.sorted() {
            var next = byDate[date] ?? DailyLog(
                id: APEXStableID.scopedUUID(namespace: "daily-log", date: date, userID: userID),
                userID: userID,
                date: date,
                kcal: nil, proteinG: nil, fatG: nil, carbsG: nil,
                waterL: 0, estimatedTDEE: nil, computedPAL: nil,
                activityMode: "quick", weightKG: nil
            )
            var changed = false

            /* A manual entry always wins, so only an empty field is filled. */
            if let nutrition = parsed.nutrition[date], nutrition.kcal > 0, next.kcal == nil {
                next.kcal = Int(nutrition.kcal.rounded())
                next.proteinG = next.proteinG ?? Int(nutrition.protein.rounded())
                next.fatG = next.fatG ?? Int(nutrition.fat.rounded())
                next.carbsG = next.carbsG ?? Int(nutrition.carbs.rounded())
                changed = true
            }
            /* Water rises but never falls: a glass logged by hand that
               HealthKit never saw was still drunk. */
            if let water = parsed.water[date], water > next.waterL {
                next.waterL = (water * 4).rounded() / 4
                changed = true
            }
            if changed { dailyLogs.append(next) }
        }

        var existingMetricByDate: [String: HealthMetric] = [:]
        for metric in existingMetrics { existingMetricByDate[metric.date] = metric }
        let metricDates = Set(parsed.weight.keys)
            .union(parsed.vo2Max.keys)
            .union(parsed.restingHeartRate.keys)
        var metrics: [HealthMetric] = []
        for date in metricDates.sorted() {
            let previous = existingMetricByDate[date]
            let row = HealthMetric(
                id: previous?.id ?? APEXStableID.scopedUUID(namespace: "health-metric", date: date, userID: userID),
                userID: userID,
                date: date,
                weightKG: parsed.weight[date] ?? previous?.weightKG,
                vo2Max: parsed.vo2Max[date] ?? previous?.vo2Max,
                restingHeartRate: parsed.restingHeartRate[date] ?? previous?.restingHeartRate
            )
            if previous == nil
                || previous?.weightKG != row.weightKG
                || previous?.vo2Max != row.vo2Max
                || previous?.restingHeartRate != row.restingHeartRate {
                metrics.append(row)
            }
        }

        /* Re-import safe: a workout on the same date, of the same kind and
           length, is the one already recorded. */
        var seen = Set(existingActivities.map { "\($0.date)|\($0.kind)|\($0.durationMinutes)" })
        var activities: [ImportedActivity] = []
        for workout in parsed.workouts {
            let key = "\(workout.date)|\(workout.kind)|\(workout.durationMinutes)"
            guard seen.insert(key).inserted else { continue }
            activities.append(ImportedActivity(
                id: makeActivityID(),
                userID: userID,
                date: workout.date,
                kind: workout.kind,
                activity: workout.activity,
                durationMinutes: workout.durationMinutes,
                source: workout.source
            ))
        }

        let weightDates = parsed.weight.keys.sorted()
        let vo2Dates = parsed.vo2Max.keys.sorted()
        let allDates = (nutritionDates.union(metricDates)).sorted()
        return Rows(
            dailyLogs: dailyLogs,
            metrics: metrics,
            activities: activities,
            result: Result(
                dailyLogsTouched: dailyLogs.count,
                metricsTouched: metrics.count,
                workoutsAdded: activities.count,
                latestWeight: weightDates.last.flatMap { parsed.weight[$0] },
                latestVO2Max: vo2Dates.last.flatMap { parsed.vo2Max[$0] },
                dateRange: allDates.isEmpty ? nil : [allDates[0], allDates[allDates.count - 1]]
            )
        )
    }
}

struct HealthWorkoutChangeSet: Hashable, Sendable {
    let workouts: [HealthWorkoutSnapshot]
    let deletedWorkoutIDs: Set<UUID>
    let anchorData: Data?

    init(
        workouts: [HealthWorkoutSnapshot],
        deletedWorkoutIDs: Set<UUID>,
        anchorData: Data? = nil
    ) {
        self.workouts = workouts
        self.deletedWorkoutIDs = deletedWorkoutIDs
        self.anchorData = anchorData
    }
}

enum ExternalWorkoutImport {
    struct APEXSessionIdentity: Hashable, Sendable {
        let id: UUID
        let startedAt: Date
    }

    struct Reconciliation: Equatable, Sendable {
        let upserts: [ImportedActivity]
        let importedActivityIDsToDelete: [UUID]
        let activityLogIDsToDelete: [UUID]

        static let unchanged = Reconciliation(
            upserts: [],
            importedActivityIDsToDelete: [],
            activityLogIDsToDelete: []
        )
    }

    static func reconcile(
        changeSet: HealthWorkoutChangeSet?,
        existing: [ImportedActivity],
        apexSessions: [APEXSessionIdentity],
        ownerID: UUID,
        legacyActivityLogIDs: Set<UUID>
    ) -> Reconciliation {
        guard let changeSet else { return .unchanged }

        let existingForOwner = existing.filter { $0.userID == ownerID }
        let existingRowsByWorkoutID = Dictionary(
            grouping: existingForOwner.compactMap { row in
                row.healthKitWorkoutID.map { ($0, row) }
            },
            by: \.0
        )
        let affectedWorkoutIDs = Set(changeSet.workouts.map(\.id))
            .union(changeSet.deletedWorkoutIDs)
        var rowIDsToDelete = Set(existingForOwner.compactMap { row -> UUID? in
            if isAPEXMirror(row, apexSessions: apexSessions) { return row.id }
            if let workoutID = row.healthKitWorkoutID {
                return changeSet.deletedWorkoutIDs.contains(workoutID) ? row.id : nil
            }
            return affectedWorkoutIDs.contains(row.id) ? row.id : nil
        })
        var seenWorkoutIDs = Set<UUID>()
        var upserts: [ImportedActivity] = []

        for workout in changeSet.workouts {
            guard seenWorkoutIDs.insert(workout.id).inserted else { continue }
            guard changeSet.deletedWorkoutIDs.contains(workout.id) == false else { continue }

            let existingRows = existingRowsByWorkoutID[workout.id]?.map(\.1) ?? []
            let legacyRows = existingForOwner.filter {
                $0.healthKitWorkoutID == nil && $0.id == workout.id
            }
            if isAPEXMirror(workout, apexSessions: apexSessions) {
                rowIDsToDelete.formUnion(existingRows.map(\.id))
                rowIDsToDelete.formUnion(legacyRows.map(\.id))
                continue
            }

            let preservedLink = (existingRows + legacyRows)
                .filter { isAPEXBundleIdentifier($0.sourceBundleIdentifier ?? "") == false }
                .compactMap(\.apexWorkoutSessionID)
                .sorted { $0.uuidString < $1.uuidString }
                .first
            let replacement = importedActivity(
                from: workout,
                ownerID: ownerID,
                hiddenAt: (existingRows + legacyRows).compactMap(\.hiddenAt).max(),
                preservingLinkedSessionID: preservedLink
            )
            rowIDsToDelete.formUnion(
                existingRows.lazy.filter { $0.id != replacement.id }.map(\.id)
            )
            let canonicalRows = existingRows.filter { $0.id == replacement.id }
            if canonicalRows.count != 1 || canonicalRows[0] != replacement || legacyRows.isEmpty == false {
                upserts.append(replacement)
            }
        }

        let rowsToDelete = rowIDsToDelete
            .sorted { $0.uuidString < $1.uuidString }

        let logsToDelete = legacyActivityLogIDs
            .intersection(affectedWorkoutIDs)
            .sorted { $0.uuidString < $1.uuidString }

        return Reconciliation(
            upserts: upserts,
            importedActivityIDsToDelete: rowsToDelete,
            activityLogIDsToDelete: logsToDelete
        )
    }

    static func persistenceBatches(
        _ rows: [ImportedActivity],
        maximumCount: Int = 100
    ) -> [[ImportedActivity]] {
        guard rows.isEmpty == false else { return [] }
        let size = max(1, maximumCount)
        return stride(from: 0, to: rows.count, by: size).map { lowerBound in
            Array(rows[lowerBound..<min(lowerBound + size, rows.count)])
        }
    }

    static func importedActivity(
        from workout: HealthWorkoutSnapshot,
        ownerID: UUID,
        hiddenAt: String? = nil,
        preservingLinkedSessionID: UUID? = nil
    ) -> ImportedActivity {
        ImportedActivity(
            id: accountScopedID(ownerID: ownerID, workoutID: workout.id),
            userID: ownerID,
            date: workout.date,
            kind: avatarKind(for: workout.kind),
            activity: workout.activityName,
            durationMinutes: workout.durationMinutes,
            source: workout.sourceName,
            healthKitWorkoutID: workout.id,
            startedAt: workout.startedAt.ISO8601Format(),
            endedAt: workout.endedAt.ISO8601Format(),
            workoutNameKey: workout.activityNameKey,
            distanceKM: workout.distanceKM,
            activeEnergyKcal: workout.activeEnergyKcal,
            sourceBundleIdentifier: workout.sourceBundleIdentifier,
            activityTypeRaw: workout.activityTypeRaw,
            apexWorkoutSessionID: workout.apexSessionID ?? preservingLinkedSessionID,
            hiddenAt: hiddenAt
        )
    }

    static func isAPEXMirror(
        _ workout: HealthWorkoutSnapshot,
        apexSessions: [APEXSessionIdentity]
    ) -> Bool {
        guard isAPEXBundleIdentifier(workout.sourceBundleIdentifier) else { return false }
        if let apexSessionID = workout.apexSessionID,
           apexSessions.contains(where: { $0.id == apexSessionID }) {
            return true
        }
        return apexSessions.contains {
            abs($0.startedAt.timeIntervalSince(workout.startedAt)) < 5 * 60
        }
    }

    static func isAPEXMirror(
        _ activity: ImportedActivity,
        apexSessions: [APEXSessionIdentity]
    ) -> Bool {
        guard activity.sourceBundleIdentifier.map(isAPEXBundleIdentifier) == true else { return false }
        if let sessionID = activity.apexWorkoutSessionID,
           apexSessions.contains(where: { $0.id == sessionID }) {
            return true
        }
        guard let startedAt = parseTimestamp(activity.startedAt) else { return false }
        return apexSessions.contains {
            abs($0.startedAt.timeIntervalSince(startedAt)) < 5 * 60
        }
    }

    static func isAPEXBundleIdentifier(_ value: String) -> Bool {
        value == "ch.apexperformance.APEX"
            || value.hasPrefix("ch.apexperformance.APEX.")
    }

    static func parseTimestamp(_ value: String?) -> Date? {
        guard let value else { return nil }
        return fractionalSeconds.date(from: value) ?? wholeSeconds.date(from: value)
    }

    // Made once: two new formatters for every timestamp were most of the time spent pairing a long Watch history.
    // Their options are set here and never changed, so any thread can read dates with them.
    nonisolated(unsafe) private static let fractionalSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) private static let wholeSeconds = ISO8601DateFormatter()

    static func parseDay(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    private static func avatarKind(for workoutKind: String) -> String {
        switch workoutKind {
        case "run", "walk", "hiit", "endurance": return "endurance"
        case "strength": return "strength"
        case "mobility": return "mobility"
        default: return "mobility"
        }
    }

    private static func accountScopedID(ownerID: UUID, workoutID: UUID) -> UUID {
        let owner = ownerID.uuid
        let workout = workoutID.uuid
        var bytes: [UInt8] = [
            owner.0 ^ workout.0, owner.1 ^ workout.1,
            owner.2 ^ workout.2, owner.3 ^ workout.3,
            owner.4 ^ workout.4, owner.5 ^ workout.5,
            owner.6 ^ workout.6, owner.7 ^ workout.7,
            owner.8 ^ workout.8, owner.9 ^ workout.9,
            owner.10 ^ workout.10, owner.11 ^ workout.11,
            owner.12 ^ workout.12, owner.13 ^ workout.13,
            owner.14 ^ workout.14, owner.15 ^ workout.15,
        ]
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

enum WearableWorkoutLinking {
    /// During a refresh a Health workout can appear under more than one import id.
    /// A hidden copy hides them all, and a stored join wins over a free copy.
    static func uniqueActivities(_ activities: [ImportedActivity], ownerID: UUID) -> [ImportedActivity] {
        func priority(_ row: ImportedActivity) -> (Int, Int, Int, String) {
            (row.isVisibleInAPEX ? 1 : 0, row.apexWorkoutSessionID == nil ? 1 : 0,
             row.healthKitWorkoutID == nil ? 1 : 0, row.id.uuidString)
        }
        var indices: [UUID: Int] = [:]
        var unique: [ImportedActivity] = []
        for row in activities where row.userID == ownerID {
            let identity = row.healthKitWorkoutID ?? row.id
            if let index = indices[identity] {
                if priority(row) < priority(unique[index]) { unique[index] = row }
            } else {
                indices[identity] = unique.count
                unique.append(row)
            }
        }
        return unique
    }

    static func earlier(_ left: ImportedActivity, _ right: ImportedActivity) -> Bool {
        func time(_ row: ImportedActivity) -> Date {
            ExternalWorkoutImport.parseTimestamp(row.startedAt) ?? ExternalWorkoutImport.parseTimestamp(row.endedAt)
                ?? ExternalWorkoutImport.parseDay(row.date) ?? .distantPast
        }
        let start = time(left), other = time(right)
        return start == other ? left.id.uuidString < right.id.uuidString : start < other
    }

    static func candidatesForDay(
        activities: [ImportedActivity],
        ownerID: UUID,
        date: String
    ) -> [ImportedActivity] {
        uniqueActivities(activities, ownerID: ownerID)
            .filter {
                selectable($0, ownerID: ownerID, date: date)
            }
            .sorted { earlier($1, $0) }
    }

    static func explicitLink(
        _ activity: ImportedActivity,
        to session: WorkoutSession
    ) -> ImportedActivity? {
        guard activity.userID == session.userID, activity.isVisibleInAPEX else { return nil }
        if activity.apexWorkoutSessionID == session.id { return activity }
        guard recordingDays(of: session).contains(activity.date),
              selectable(activity, ownerID: session.userID, date: activity.date) else { return nil }
        return activity.linkingToAPEXSession(session.id)
    }

    /// Settings addon: each Health workout id (lowercase) to the workouts the person said it is not.
    static let separationsKey = "separated_watch_recordings"

    /// The pairs the person separated, by Health workout id. Kept in the account's settings so every phone honours them.
    static func separations(in settings: UserSettings?, ownerID: UUID) -> [UUID: Set<UUID>] {
        guard let settings, settings.userID == ownerID,
              let stored = settings.addons[separationsKey]?.objectValue else { return [:] }
        return stored.reduce(into: [:]) { result, entry in
            let sessions = Set((entry.value.arrayValue ?? []).compactMap { $0.stringValue.flatMap(UUID.init(uuidString:)) })
            if let recording = UUID(uuidString: entry.key), !sessions.isEmpty { result[recording] = sessions }
        }
    }

    /// The workout's own start and finish. A quick log has none: it is saved without a start, or with its finish as its start.
    static func ownTime(of session: WorkoutSession) -> DateInterval? {
        guard let start = ExternalWorkoutImport.parseTimestamp(session.startedAt),
              let end = ExternalWorkoutImport.parseTimestamp(session.completedAt), end > start else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// Which finished workout each free recording is, by recording id: the one rule behind the stored join and every screen.
    /// A recording can be a timed workout of its day it shares at least half of the shorter of the two with, unless the
    /// person separated them. Of those, it is the one it shares most time with among the workouts its kind fits: a kind
    /// the workout's sets name, or any kind when the sets name none (done checks, a warm-up, a day closed as already
    /// finished). When none fits it is the only one there is, whatever its kind (a lift the Watch recorded as HIIT or
    /// Other), when the time they share is also at least half of that workout's own. With several, or with less of the
    /// workout (a run late in a lift left open all day), it stays free. A workout without its own time takes a recording of
    /// its day only when that is the single pairing possible: one free recording of a kind its sets name, and no other
    /// workout of that kind that day.
    static func pairs(
        sessions: [WorkoutSession],
        logs: [WorkoutLog],
        activities: [ImportedActivity],
        exercises: [Exercise],
        ownerID: UUID,
        separations: [UUID: Set<UUID>]
    ) -> [UUID: WorkoutSession] {
        let free = activities.filter { selectable($0, ownerID: ownerID, date: $0.date) }
        guard !free.isEmpty else { return [:] }
        let workouts = StrengthProgress.finishedWorkouts(of: ownerID, in: sessions)
        let logsBySession = Dictionary(grouping: logs.filter { $0.userID == ownerID }, by: \.sessionID)
        let units = TrainingProfile90.units(of: exercises, ownerID: ownerID)
        // Read on every history render: a workout's kinds are worked out only when a recording could be it.
        var kinds: [UUID: Set<TrainingProfile90.Mode>] = [:]
        func named(_ session: WorkoutSession) -> Set<TrainingProfile90.Mode> {
            if let known = kinds[session.id] { return known }
            let found = TrainingProfile90.modes(of: logsBySession[session.id] ?? [], units: units)
            kinds[session.id] = found
            return found
        }
        func contains(_ mode: TrainingProfile90.Mode, _ session: WorkoutSession) -> Bool { named(session).contains(mode) }
        func separated(_ activity: ImportedActivity, _ session: WorkoutSession) -> Bool {
            separations[activity.healthKitWorkoutID ?? activity.id]?.contains(session.id) == true
        }
        func fits(_ activity: ImportedActivity, _ session: WorkoutSession) -> Bool {
            guard let mode = TrainingProfile90.activityType(activity)?.mode, !separated(activity, session) else { return false }
            // A plan day's type is no evidence against what the Watch recorded: a T25 day can be recorded as Cross Training.
            return named(session).isEmpty ? ownTime(of: session) != nil : contains(mode, session)
        }

        var paired: [UUID: WorkoutSession] = [:]
        let timedByDay = sessionsByRecordingDay(workouts.filter { ownTime(of: $0) != nil })
        for activity in free {
            // Most recordings share no day with a timed workout: they are not read further.
            guard let sameDay = timedByDay[activity.date],
                  let start = ExternalWorkoutImport.parseTimestamp(activity.startedAt),
                  let end = ExternalWorkoutImport.parseTimestamp(activity.endedAt), end > start else { continue }
            typealias Share = (session: WorkoutSession, span: DateInterval, seconds: TimeInterval)
            let shares = sameDay.compactMap { session -> Share? in
                guard let span = ownTime(of: session) else { return nil }
                let seconds = min(end, span.end).timeIntervalSince(max(start, span.start))
                guard seconds > 0, seconds * 2 >= min(end.timeIntervalSince(start), span.duration),
                      !separated(activity, session) else { return nil }
                return (session, span, seconds)
            }
            let fitting = shares.filter { fits(activity, $0.session) }
            // Equal shares: the shorter workout, which the recording covers more of, then the one that began first, then the id.
            paired[activity.id] = (fitting.isEmpty && shares.count == 1
                ? shares.filter { $0.seconds * 2 >= $0.span.duration } : fitting).max {
                $0.seconds != $1.seconds ? $0.seconds < $1.seconds
                    : ($0.span.duration, $0.span.start, $0.session.id.uuidString.lowercased())
                        > ($1.span.duration, $1.span.start, $1.session.id.uuidString.lowercased())
            }?.session
        }

        let linked = Set(activities.compactMap { $0.userID == ownerID ? $0.apexWorkoutSessionID : nil })
        let unclaimed = free.filter { paired[$0.id] == nil }
        let workoutsByDay = sessionsByRecordingDay(workouts)
        for session in workouts where ownTime(of: session) == nil && !linked.contains(session.id) {
            let candidates = unclaimed.filter { $0.date == session.date && fits($0, session) }
            guard candidates.count == 1, let recording = candidates.first,
                  let mode = TrainingProfile90.activityType(recording)?.mode,
                  !(workoutsByDay[session.date] ?? []).contains(where: { $0.id != session.id && contains(mode, $0) })
            else { continue }
            paired[recording.id] = session
        }
        return paired
    }

    /// The day's free recordings a quick log can be, latest first, not another workout's and not one the person separated
    /// from it: those of a kind its movements contain first, then the others, so a lift the Watch recorded as HIIT can
    /// still be kept. Until a movement the catalogue knows is added any kind fits.
    static func suggestions(for logs: [WorkoutLog], on date: String, sessionID: UUID, in data: DashboardData,
                            ownerID: UUID) -> WatchOffers {
        let modes = TrainingProfile90.modes(of: logs, units: TrainingProfile90.units(of: data.exercises, ownerID: ownerID))
        let separated = separations(in: data.settings, ownerID: ownerID)
        let activities = uniqueActivities(data.importedActivities, ownerID: ownerID)
        let claimed = pairs(sessions: data.workoutSessions.filter { $0.id != sessionID }, logs: data.workoutLogs,
                            activities: activities, exercises: data.exercises, ownerID: ownerID,
                            separations: separated)
        let offered = activities.filter { activity in
            selectable(activity, ownerID: ownerID, date: date) && claimed[activity.id] == nil
                && separated[activity.healthKitWorkoutID ?? activity.id]?.contains(sessionID) != true
        }.sorted { earlier($1, $0) }
        func fits(_ activity: ImportedActivity) -> Bool {
            guard let mode = TrainingProfile90.activityType(activity)?.mode else { return false }
            return modes.isEmpty || modes.contains(mode)
        }
        return WatchOffers(fitting: offered.filter(fits), others: offered.filter { !fits($0) })
    }

    /// Resolve inferred joins on copies so every screen counts them exactly like stored joins.
    static func visibleActivities(
        sessions: [WorkoutSession], logs: [WorkoutLog], activities: [ImportedActivity],
        exercises: [Exercise], ownerID: UUID, separations: [UUID: Set<UUID>]
    ) -> [ImportedActivity] {
        let owned = uniqueActivities(activities, ownerID: ownerID)
        let paired = pairs(sessions: sessions, logs: logs, activities: owned, exercises: exercises,
                           ownerID: ownerID, separations: separations)
        return owned.compactMap { row in
            guard row.isVisibleInAPEX else { return nil }
            return paired[row.id].map { row.linkingToAPEXSession($0.id) } ?? row
        }
    }

    /// Offer free recordings on the workout's recording days. Project automatic matches first so picking
    /// an earlier segment can never take a recording from another receipt.
    static func receiptRecordings(of session: WorkoutSession, in data: DashboardData)
        -> (linked: [ImportedActivity], available: [ImportedActivity]) {
        let excluded = separations(in: data.settings, ownerID: session.userID)
        let rows = visibleActivities(sessions: data.workoutSessions, logs: data.workoutLogs,
                                     activities: data.importedActivities, exercises: data.exercises,
                                     ownerID: session.userID, separations: excluded)
        let linked = rows.filter {
            $0.apexWorkoutSessionID == session.id && $0.healthKitWorkoutID != nil
                && !ExternalWorkoutImport.isAPEXBundleIdentifier($0.sourceBundleIdentifier ?? "")
        }.sorted(by: earlier)
        let days = recordingDays(of: session)
        let available = rows.filter {
            days.contains($0.date) && selectable($0, ownerID: session.userID, date: $0.date)
                && excluded[$0.healthKitWorkoutID ?? $0.id]?.contains(session.id) != true
        }.sorted(by: earlier)
        return (linked, available)
    }

    static func recordings(of session: WorkoutSession, in data: DashboardData) -> [ImportedActivity] {
        receiptRecordings(of: session, in: data).linked
    }

    static func recording(of session: WorkoutSession, in data: DashboardData) -> ImportedActivity? {
        recordings(of: session, in: data).last
    }

    /// The joins to store: the shared pairs whose workout has its own time. A workout without one is paired when read only.
    static func automaticLinks(
        sessions: [WorkoutSession],
        logs: [WorkoutLog],
        activities: [ImportedActivity],
        exercises: [Exercise],
        ownerID: UUID,
        separations: [UUID: Set<UUID>]
    ) -> [ImportedActivity] {
        let owned = uniqueActivities(activities, ownerID: ownerID)
        let paired = pairs(sessions: sessions, logs: logs, activities: owned, exercises: exercises,
                           ownerID: ownerID, separations: separations)
        return owned.compactMap { row -> ImportedActivity? in
            guard let session = paired[row.id], ownTime(of: session) != nil else { return nil }
            return row.linkingToAPEXSession(session.id)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    struct Totals: Equatable, Sendable {
        let durationMinutes: Int
        let activeEnergyKcal: Double?
        let distanceKM: Double?
    }

    /// Use the recorded minutes, never the elapsed span across a Watch restart.
    static func totals(
        of recordings: [ImportedActivity],
        distanceKM: (ImportedActivity) -> Double? = { $0.distanceKM }
    ) -> Totals {
        let parts = unsharedParts(of: recordings)
        func sum(_ metric: (ImportedActivity) -> Double?) -> Double? {
            let facts = recordings.compactMap { row -> (row: ImportedActivity, value: Double)? in
                guard let value = metric(row), value.isFinite, value >= 0 else { return nil }
                return (row, value)
            }
            guard !facts.isEmpty else { return nil }
            // A recording without this measurement cannot cover up another source's reading.
            let shares = facts.count == recordings.count ? parts : unsharedParts(of: facts.map(\.row))
            return facts.reduce(0.0) { $0 + $1.value * shares[$1.row.id, default: 1] }
        }
        let minutes = sum { Double($0.durationMinutes) } ?? 0
        return Totals(durationMinutes: Int(minutes.rounded()), activeEnergyKcal: sum(\.activeEnergyKcal),
                      distanceKM: sum(distanceKM))
    }

    /// The part of each joined recording no earlier recording of its workout already covers, by recording id. The Watch and
    /// another app can both write one session to Health: the time they share is the workout's once, and so are its energy
    /// and distance, each recording's taken at its own rate for the time only it covers.
    static func unsharedParts(of recordings: [ImportedActivity]) -> [UUID: Double] {
        coverage(of: recordings, clock: nil).parts
    }

    static func coverage(of recordings: [ImportedActivity], clock: DateInterval?, excludeTime: Bool = true,
                         performed: Set<TrainingProfile90.Mode> = [])
        -> (parts: [UUID: Double], creditParts: [UUID: Double], mirrors: Set<UUID>) {
        typealias Timed = (workout: UUID, span: DateInterval, id: UUID, mode: TrainingProfile90.Mode?)
        let timed = recordings.compactMap { recording -> Timed? in
            guard let workout = recording.apexWorkoutSessionID,
                  let start = ExternalWorkoutImport.parseTimestamp(recording.startedAt),
                  let end = ExternalWorkoutImport.parseTimestamp(recording.endedAt), end > start else { return nil }
            return (workout, DateInterval(start: start, end: end), recording.id,
                    clock == nil ? nil : TrainingProfile90.activityType(recording)?.mode)
        }
        var mirrors = Set<UUID>()
        var parts: [UUID: Double] = [:]
        var creditParts: [UUID: Double] = [:]
        for rows in Dictionary(grouping: timed, by: \.workout).values {
            let group = rows.sorted { ($0.span.start, $0.id.uuidString) < ($1.span.start, $1.id.uuidString) }
            var coveredUntil = Date.distantPast
            for recording in group {
                // The unshared suffix can itself overlap the workout's own clock.
                let start = min(recording.span.end, max(recording.span.start, coveredUntil))
                let suffix = DateInterval(start: start, end: recording.span.end)
                let overlap = excludeTime ? (clock?.intersection(with: suffix)?.duration ?? 0) : 0
                let share = (suffix.duration - overlap) / recording.span.duration
                parts[recording.id] = share
                creditParts[recording.id] = share
                coveredUntil = max(coveredUntil, recording.span.end)
            }
            guard let clock else { continue }
            let allowance: TimeInterval = 600
            if !excludeTime {
                let first = group.filter { row in
                    let offset = abs(row.span.start.timeIntervalSince(clock.start))
                    guard row.span.start < clock.end, row.span.end > clock.start, offset <= allowance else { return false }
                    return performed.isEmpty || offset < 60 || (row.mode.map(performed.contains) ?? true)
                }.min { abs($0.span.start.timeIntervalSince(clock.start)) < abs($1.span.start.timeIntervalSince(clock.start)) }
                guard let first else { continue }
                // Sorted starts let us find the whole cluster, even when the nearest piece was a restart.
                var pieces: Set<UUID> = []
                var end = Date.distantPast
                for row in group where row.mode == first.mode || row.mode.map(performed.contains) == true {
                    if row.span.start.timeIntervalSince(end) > allowance {
                        if pieces.contains(first.id) { break }
                        pieces.removeAll()
                    }
                    pieces.insert(row.id)
                    end = max(end, row.span.end)
                }
                mirrors.formUnion(pieces)
                continue
            }
            for (kind, mode) in Dictionary(grouping: group, by: \.mode) {
                guard performed.isEmpty || (kind.map { performed.contains($0) } ?? false) else { continue }
                // Merge touching files, then share one allowance across the runs that intersect the workout.
                // Gaps between restarts and time recorded twice do not add to the overlap.
                var shared = 0.0
                var joined: [Timed] = []
                var i = 0
                while i < mode.count {
                    let first = i, start = mode[i].span.start
                    var end = mode[i].span.end
                    i += 1
                    while i < mode.count && mode[i].span.start <= end {
                        end = max(end, mode[i].span.end)
                        i += 1
                    }
                    let overlap = min(end, clock.end).timeIntervalSince(max(start, clock.start))
                    guard overlap > 0 else { continue }
                    shared += overlap
                    joined.append(contentsOf: mode[first..<i])
                }
                let unshared = joined.reduce(0.0) { $0 + $1.span.duration * (parts[$1.id] ?? 0) }
                guard unshared > 0 else { continue }
                let keep = max(0, (unshared - min(shared, allowance)) / unshared)
                for item in joined { creditParts[item.id] = (parts[item.id] ?? 0) * keep }
            }
        }
        return (parts, creditParts, mirrors)
    }

    /// The days a recording of this workout can be dated: the day it is filed under, and the local days it began and ended.
    /// A plan day done on another day, or a workout that runs past midnight, is filed under one and recorded under the other.
    static func recordingDays(of session: WorkoutSession) -> Set<String> {
        Set([session.date] + [session.startedAt, session.completedAt].compactMap {
            ExternalWorkoutImport.parseTimestamp($0)?.apexDateKey
        })
    }

    /// Every workout under each day a recording of it can be dated, for the screens that pair recordings when read.
    static func sessionsByRecordingDay(_ sessions: [WorkoutSession]) -> [String: [WorkoutSession]] {
        sessions.reduce(into: [:]) { index, session in
            for day in recordingDays(of: session) { index[day, default: []].append(session) }
        }
    }

    private static func selectable(
        _ activity: ImportedActivity,
        ownerID: UUID,
        date: String
    ) -> Bool {
        activity.userID == ownerID
            && activity.date == date
            && activity.healthKitWorkoutID != nil
            && activity.hiddenAt == nil
            && activity.apexWorkoutSessionID == nil
            && ExternalWorkoutImport.isAPEXBundleIdentifier(
                activity.sourceBundleIdentifier ?? ""
            ) == false
    }
}

/// The Watch recordings offered to a quick log: those of its kind, then the others, each latest first.
struct WatchOffers: Equatable, Sendable {
    var fitting: [ImportedActivity] = []
    var others: [ImportedActivity] = []
    var all: [ImportedActivity] { fitting + others }
}

enum WearableLinkRequest: Equatable, Sendable {
    case automatic
    case none
    case activity(UUID)

    /// The recording kept with a quick log: the latest of its kind, until the person picks one or removes it.
    /// A recording of another kind is kept only when picked. A pick no longer offered keeps none.
    func recording(among offers: WatchOffers) -> ImportedActivity? {
        switch self {
        case .none: nil
        case .automatic: offers.fitting.first
        case let .activity(id): offers.all.first { $0.id == id }
        }
    }
}

/// Which iPhones an account has said hold its own Apple Health. Kept in the account's settings,
/// so a phone signed in to someone else's account knows its Health and Watch are not theirs.
enum HealthDeviceLink {
    static let addonKey = "apple_health_devices"
    static let deviceIDKey = "apex.health-device-id"

    static func declinedKey(ownerID: UUID) -> String {
        "apex.health-link.declined.\(ownerID.uuidString.lowercased())"
    }

    /// Linked before the account's settings row was on this phone; written to the row once it is.
    static func pendingKey(ownerID: UUID) -> String {
        "apex.health-link.pending.\(ownerID.uuidString.lowercased())"
    }

    /// This install's own name in an account's list. It names no person or phone model.
    static func deviceID(in defaults: UserDefaults) -> String {
        if let id = defaults.string(forKey: deviceIDKey) { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: deviceIDKey)
        return id
    }

    enum Moment { case signIn, launch, foreground }

    /// Whether to ask an account that has not linked this iPhone: after every sign-in, on a fresh launch after
    /// "Not this session", and whenever an account that read Health in here before the link existed comes back.
    static func shouldAsk(at moment: Moment, declined: Bool, optedIn: Bool) -> Bool {
        switch moment {
        case .signIn: true
        case .launch: declined || optedIn
        case .foreground: !declined && optedIn
        }
    }

    /// Whether this iPhone's Apple Health and Watch may serve the account: it said so on this phone or in its
    /// settings, and has not answered "Not this session" since signing in.
    static func isConfirmed(ownerID: UUID, settings: UserSettings?, defaults: UserDefaults) -> Bool {
        guard !defaults.bool(forKey: declinedKey(ownerID: ownerID)) else { return false }
        if defaults.bool(forKey: pendingKey(ownerID: ownerID)) { return true }
        guard let settings, settings.userID == ownerID else { return false }
        return devices(in: settings.addons).contains(deviceID(in: defaults))
    }

    static func devices(in addons: [String: JSONValue]) -> [String] {
        addons[addonKey]?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    /// Adds a device and keeps every other; another person's phone never unlinks the owner's.
    static func adding(_ device: String, to addons: [String: JSONValue]) -> [String: JSONValue] {
        let current = devices(in: addons)
        guard !current.contains(device) else { return addons }
        var updated = addons
        updated[addonKey] = .array((current + [device]).map(JSONValue.string))
        return updated
    }
}
