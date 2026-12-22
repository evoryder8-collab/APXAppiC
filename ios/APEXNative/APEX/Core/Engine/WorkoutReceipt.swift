import Foundation

/*
 * The numbers behind the end-of-workout receipt, matching the web's
 * WorkoutStatsSheet.
 *
 * Loaded volume is the honest measure of what a session cost: every working
 * set's positive external load multiplied by its reps. Added load on a
 * bodyweight movement counts; assistance is negative on that same axis and
 * therefore contributes zero. A skipped set contributes nothing, and Focus
 * T25 is excluded because a conditioning episode has no load to report.
 */
enum WorkoutReceipt {
    struct HistoryItem: Identifiable, Hashable, Sendable {
        let session: WorkoutSession
        let title: String
        let isQuickLog: Bool
        var linkedWearables: [ImportedActivity] = []

        var id: UUID { session.id }
        var linkedWearable: ImportedActivity? { linkedWearables.last }
    }

    struct Summary: Hashable, Sendable {
        /// Kilograms moved: the sum of weight times reps across working sets.
        let loadedVolumeKG: Double
        let workingSets: Int
        let movements: Int
        /// A loaded set saved without its load or reps makes the total a lower bound.
        var partialVolume = false
        /// Body weight moved in push-ups, estimated from the day's body weight; none without push-ups or a body weight.
        /// Kept beside loaded volume and never added to it.
        var bodyweightWorkKG: Double?
        var bodyweightReps = 0
        /// The volume counts both dumbbells or both sides of a set, so it is more than the typed load × reps.
        var volumeBeyondTyped = false

        var hasLoad: Bool { loadedVolumeKG > 0 }
        var volumeMarker: String { partialVolume ? "*" : "" }
        /// No recorded load and a blank one: the volume is unknown, not zero.
        var volumeUnknown: Bool { !hasLoad && partialVolume }
    }

    struct DeletionPlan: Equatable, Sendable {
        let sessionID: UUID
        let logIDs: [UUID]
        var activityLogIDs: [UUID] = []
        var replayIDs: [UUID] = []
        var sessionIDs: [UUID] { [sessionID] + replayIDs }
    }

    /// Shared with the web player; an exact persisted identity, not a date/source guess.
    static func generatedActivityID(for session: WorkoutSession, suffix: String = "") -> UUID {
        APEXStableID.scopedUUID(
            namespace: "activity-log:workout:\(session.id.uuidString.lowercased())\(suffix)",
            date: originalActivityDate(session),
            userID: session.userID
        )
    }

    /// A resting compact receipt has no destructive tray in its hierarchy.
    /// The tray exists only during or after a deliberate leftward reveal;
    /// expanded cards use their separate compact corner action.
    static func collapsedDeleteTrayVisible(isExpanded: Bool, revealOffset: CGFloat) -> Bool {
        !isExpanded && revealOffset < 0
    }

    /// Resolve deletion from the authenticated owner rather than trusting the
    /// id supplied by a card. Independently owner-check every child set row.
    static func deletionPlan(
        sessions: [WorkoutSession],
        logs: [WorkoutLog],
        activities: [ActivityLog] = [],
        sessionID: UUID,
        ownerID: UUID
    ) -> DeletionPlan? {
        guard let session = sessions.first(where: {
            $0.id == sessionID && $0.userID == ownerID && $0.completed
        }) else { return nil }
        let copies = StrengthProgress.workoutCopies(of: session, in: sessions)
        let sessionIDs = copies.map(\.id)
        let generatedIDs = Set(copies.flatMap { [generatedActivityID(for: $0), generatedActivityID(for: $0, suffix: ":focus-t25")] })
        return DeletionPlan(
            sessionID: session.id,
            logIDs: logs
                .filter { sessionIDs.contains($0.sessionID) && $0.userID == ownerID }
                .map(\.id),
            activityLogIDs: activities
                .filter { $0.userID == ownerID && $0.source == "workout_module" && generatedIDs.contains($0.id) }
                .map(\.id),
            replayIDs: sessionIDs.filter { $0 != session.id }
        )
    }

    /// Body weight on a workout's day for the bodyweight-work estimate; none for someone else's profile or the
    /// database default nobody typed.
    static func bodyKG(ownerID: UUID?, data: DashboardData, on day: String) -> Double? {
        guard let profile = data.weighedProfile(on: day), profile.userID == ownerID,
              (10...500).contains(profile.weightKG) else { return nil }
        if profile.weightKG == 70, ProfileIntegrityPolicy.authorizedProtocol(for: profile) == nil,
           !Bodyweight.weighIns(ownerID: profile.userID, data: data).contains(where: { $0.kg == 70 }) { return nil }
        return profile.weightKG
    }

    static func summarize(_ logs: [WorkoutLog], exercises: [Exercise] = [], bodyKG: Double? = nil) -> Summary {
        let working = logs.filter { !FocusT25.isFocusName($0.exerciseName) }
        // The receipt, Insights and the Avatar report share one volume rule: nominal band resistance,
        // assistance and substitutes are not lifted mass.
        let receipts = Dictionary(grouping: working, by: \.sessionID).compactMap { id, rows -> WorkoutSession? in
            rows.first.map { WorkoutSession(id: id, userID: $0.userID, date: "", programDayID: id, isLite: false,
                                            isDeload: false, isEventRecovery: false, completed: true, qualityScore: 1,
                                            startedAt: nil, completedAt: nil, notes: "") }
        }
        var bodyweightReps = 0
        var bodyweightWork = 0.0
        let recorded = receipts.reduce(into: StrengthProgress.LifetimeTotals()) { totals, receipt in
            for exercise in StrengthProgress.exerciseHistory(ownerID: receipt.userID, sessions: [receipt],
                                                             logs: working, exercises: exercises) {
                totals.add(exercise.totals)
                for row in exercise.sessions {
                    bodyweightReps += row.pushUpReps
                    if let bodyKG { bodyweightWork += row.bodyweightWorkKG(bodyKG: bodyKG) }
                }
            }
        }
        /* Movements count every exercise performed, conditioning included,
           because the session did contain them even without a load.
           One with every set marked not completed was not performed. */
        var names: [String] = []
        for log in logs where !log.skipped && !names.contains(log.exerciseName) { names.append(log.exerciseName) }
        return Summary(
            loadedVolumeKG: recorded.liftedVolumeKG ?? 0,
            // The sets the volume above was read from, so the receipt and Insights count the same ones.
            workingSets: recorded.sets,
            movements: names.count,
            partialVolume: recorded.missingVolume,
            bodyweightWorkKG: bodyKG != nil && bodyweightReps > 0 ? bodyweightWork : nil,
            bodyweightReps: bodyweightReps,
            volumeBeyondTyped: recorded.volumeBeyondTyped
        )
    }

    /// Completed work belongs to its calendar date, not to whichever generated
    /// plan happens to be active now. That makes regenerated tracked sessions
    /// and ad-hoc Quick Logs equally discoverable afterwards.
    static func history(
        sessions: [WorkoutSession],
        days: [ProgramDay],
        date: String?,
        ownerID: UUID?,
        limit: Int? = nil
    ) -> [HistoryItem] {
        let dayNames = Dictionary(uniqueKeysWithValues: days.map { ($0.id, $0.name) })
        let history = StrengthProgress.withoutReplays(sessions)
            .filter { item in
                item.completed
                    && (date == nil || item.date == date)
                    && (ownerID == nil || item.userID == ownerID)
            }
            .sorted { left, right in
                let leftTime = left.completedAt ?? left.startedAt ?? left.date
                let rightTime = right.completedAt ?? right.startedAt ?? right.date
                if leftTime == rightTime { return left.id.uuidString > right.id.uuidString }
                return leftTime > rightTime
            }
            .map { item in
                let quickTitle = ManualWorkout.title(fromNotes: item.notes)
                return HistoryItem(
                    session: item,
                    title: quickTitle ?? PlayerTimeline.WarmupOnly(notes: item.notes)?.title ?? dayNames[item.programDayID] ?? "Completed workout",
                    isQuickLog: quickTitle != nil
                )
            }
        guard let limit else { return history }
        return Array(history.prefix(max(0, limit)))
    }

    static func editInput(_ log: WorkoutLog, plannedUnit: String? = nil) -> WorkoutSetInput {
        WorkoutSetInput(
            exerciseID: log.exerciseID,
            exerciseName: log.exerciseName,
            setNumber: log.setNumber,
            weightKG: log.weightKG,
            reps: log.reps,
            rir: log.rir,
            rirDefaulted: log.rirDefaulted,
            movementID: log.movementID,
            repUnit: ExerciseLogging.repUnit(of: log, planned: plannedUnit),
            durationSeconds: log.durationSeconds,
            distanceMeters: log.distanceMeters,
            contacts: log.contacts,
            rounds: log.rounds,
            workSeconds: log.workSeconds,
            recoverySeconds: log.recoverySeconds,
            skipped: log.skipped
        )
    }

    /// Apply corrected measured facts without changing the durable identity or
    /// chronology of the recorded set.
    static func correctedLog(_ log: WorkoutLog, with draft: WorkoutSetInput) -> WorkoutLog {
        let value = draft.normalizedForPersistence()
        var updated = log
        updated.weightKG = value.weightKG
        updated.reps = value.reps
        updated.rir = value.rir
        if let provenance = value.rirDefaulted {
            updated.rirDefaulted = provenance
        } else if value.rir != log.rir {
            updated.rirDefaulted = false
        }
        updated.movementID = value.movementID
        updated.durationSeconds = value.durationSeconds
        updated.distanceMeters = value.distanceMeters
        updated.contacts = value.contacts
        updated.rounds = value.rounds
        updated.workSeconds = value.workSeconds
        updated.recoverySeconds = value.recoverySeconds
        updated.skipped = value.skipped
        return updated
    }

    /// What a set is saved as when "Not completed" is switched. Marking it clears its numbers,
    /// so switching back needs `remembered`: the set as it stood before.
    static func skipInput(for log: WorkoutLog, skipped: Bool, remembered: WorkoutSetInput?) -> WorkoutSetInput {
        var draft = skipped ? editInput(log) : remembered ?? editInput(log)
        draft.skipped = skipped
        return draft
    }

    private static func sets(ofTheExerciseOf log: WorkoutLog, in logs: [WorkoutLog]) -> [WorkoutLog] {
        logs.filter {
            $0.sessionID == log.sessionID
                && (log.exerciseID == nil ? $0.exerciseName == log.exerciseName : $0.exerciseID == log.exerciseID)
        }
    }

    /// The one set of `log`'s exercise that can be removed from a finished workout: its last, and never a planned exercise's only one.
    /// Taking the last leaves the numbering whole; keeping one keeps a planned exercise in the workout.
    /// A movement added beyond the plan can leave whole, as long as the workout keeps another set.
    static func removableSet(ofTheExerciseOf log: WorkoutLog, in logs: [WorkoutLog]) -> WorkoutLog? {
        let sets = sets(ofTheExerciseOf: log, in: logs)
        let extra = log.exerciseID == nil && logs.contains { $0.sessionID == log.sessionID && $0.exerciseName != log.exerciseName }
        // Older quick logs repeat a set number when a movement was logged twice: the later one is the last.
        return sets.count > 1 || extra ? sets.max { ($0.setNumber, $0.createdAt) < ($1.setNumber, $1.createdAt) } : nil
    }

    /// One more set of an exercise in a finished workout, numbered after its last and starting from `template`'s numbers.
    static func addedSet(after template: WorkoutLog, in logs: [WorkoutLog], now: String) -> WorkoutLog {
        let sameExercise = sets(ofTheExerciseOf: template, in: logs)
        return WorkoutLog(
            id: UUID(), userID: template.userID, sessionID: template.sessionID, exerciseID: template.exerciseID,
            exerciseName: template.exerciseName,
            setNumber: (sameExercise.map(\.setNumber).max() ?? template.setNumber) + 1,
            weightKG: template.weightKG, reps: template.reps, rir: nil, movementID: template.movementID,
            durationSeconds: template.durationSeconds, distanceMeters: template.distanceMeters,
            contacts: template.contacts, rounds: template.rounds, workSeconds: template.workSeconds,
            recoverySeconds: template.recoverySeconds, skipped: false, overrideFlag: false, createdAt: now
        )
    }

    /// The first set of a movement added to a finished workout, starting from the library's suggestion.
    /// A movement the workout already holds gets one more set instead, so no set number repeats.
    static func addedExercise(
        _ item: ExerciseCatalogItem, to parent: WorkoutSession, in logs: [WorkoutLog], now: Date
    ) -> WorkoutLog {
        if let existing = logs.last(where: { $0.sessionID == parent.id && $0.exerciseName == item.name }) {
            return addedSet(after: existing, in: logs, now: now.ISO8601Format())
        }
        let draft = ManualWorkout.draft(picking: item)
        // A movement with nothing suggested (a run with no time yet) still gets its row, ready to fill in.
        return ManualWorkout.logs(userID: parent.userID, sessionID: parent.id, exercises: [draft], base: now).first
            ?? WorkoutLog(
                id: UUID(), userID: parent.userID, sessionID: parent.id, exerciseID: nil, exerciseName: item.name,
                setNumber: 1, weightKG: nil, reps: nil, rir: nil, movementID: item.movementID,
                skipped: false, overrideFlag: false, createdAt: now.ISO8601Format()
            )
    }

    /// One sentence per movement, in the language the app is running in.
    static func insightText(
        _ insight: StrengthProgress.SessionInsight,
        language: AppLanguage
    ) -> String {
        guard insight.reference != nil,
              let loadDelta = insight.loadDelta,
              let days = insight.daysCompared else {
            return firstBaseline(language)
        }
        let delta = formatted(abs(loadDelta))
        let estimated = String(format: "%.1f", abs(insight.estimated1RMDelta ?? 0))
        switch language {
        case .romanian:
            if loadDelta > 0 {
                return "Ai crescut greutatea de lucru pentru \(insight.name) cu \(delta) kg în \(days) zile. Forța estimată a urcat cu \(estimated) kg."
            }
            if loadDelta < 0 {
                return "\(insight.name) a fost cu \(delta) kg sub reperul de acum \(days) zile. Contextul de deload, repetările și RIR-ul contează înainte de următoarea creștere."
            }
            return "\(insight.name) a rămas stabil timp de \(days) zile. Următoarea creștere se câștigă prin repetări curate și RIR controlat."
        case .thai:
            if loadDelta > 0 {
                return "น้ำหนักฝึก \(insight.name) เพิ่มขึ้น \(delta) กก. ใน \(days) วัน ความแข็งแรงโดยประมาณเพิ่ม \(estimated) กก."
            }
            if loadDelta < 0 {
                return "\(insight.name) ต่ำกว่าค่าอ้างอิงเมื่อ \(days) วันก่อน \(delta) กก. ควรดูช่วงลดโหลด จำนวนครั้ง และ RIR ก่อนเพิ่มครั้งถัดไป"
            }
            return "\(insight.name) คงที่ตลอด \(days) วัน เพิ่มระดับเมื่อทำซ้ำได้คมชัดและควบคุม RIR ได้"
        /* English also serves the languages whose receipts are not written
           yet: these sentences are interpolated, so they cannot come from a
           table, and a half-translated sentence is worse than an English one. */
        default:
            if loadDelta > 0 {
                return "You increased \(insight.name) by \(delta) kg across \(days) days. Estimated strength rose \(estimated) kg."
            }
            if loadDelta < 0 {
                return "\(insight.name) was \(delta) kg below the \(days)-day reference. Deload context, reps and RIR matter before the next increase."
            }
            return "\(insight.name) held steady across \(days) days. The next increase is earned through clean reps and controlled RIR."
        }
    }

    static func distinctInsightTexts(
        _ insights: [StrengthProgress.SessionInsight],
        language: AppLanguage,
        limit: Int = 3
    ) -> [String] {
        guard limit > 0 else { return [] }
        var seen: Set<String> = []
        var result: [String] = []
        for insight in insights {
            let text = insightText(insight, language: language)
            if seen.insert(text).inserted {
                result.append(text)
                if result.count == limit { break }
            }
        }
        return result
    }

    private static func firstBaseline(_ language: AppLanguage) -> String {
        switch language {
        case .romanian: "Primul reper curat a fost înregistrat. Acesta devine comparația pentru următoarea sesiune."
        case .thai: "บันทึกค่าฐานครั้งแรกแล้ว ค่านี้จะใช้เทียบกับการฝึกครั้งถัดไป"
        default: "First clean baseline recorded. This becomes the comparison point for your next session."
        }
    }

    /// Whole kilograms read better than 2.5000000001.
    private static func formatted(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// Grouped in the order the sets were actually performed.
    static func grouped(_ logs: [WorkoutLog]) -> [(name: String, logs: [WorkoutLog])] {
        var order: [String] = []
        var byName: [String: [WorkoutLog]] = [:]
        for log in logs {
            if byName[log.exerciseName] == nil { order.append(log.exerciseName) }
            byName[log.exerciseName, default: []].append(log)
        }
        return order.compactMap { name in
            byName[name].map { (name: name, logs: $0) }
        }
    }
}

extension WorkoutReceipt {
    static let timingMetadataPrefix = "FITR_WORKOUT_TIMING_V1|"
    private static let replayPrefix = timingMetadataPrefix + "replay="

    static func replayReceiptID(_ notes: String) -> UUID? {
        guard notes.contains(replayPrefix),
              let line = notes.components(separatedBy: "\n").first(where: { $0.hasPrefix(replayPrefix) }) else { return nil }
        return UUID(uuidString: String(line.dropFirst(replayPrefix.count)))
    }

    static func retimedNotes(_ session: WorkoutSession, original: UUID?) -> String {
        let replay = original.map { "\n" + replayPrefix + $0.uuidString.lowercased() } ?? ""
        return notesWithoutTimingMetadata(session.notes) + replay + "\n" + timingMetadataPrefix + originalActivityDate(session)
    }

    static func canComplete(on day: String, today: String = Date().apexDateKey) -> Bool {
        validDateKey(day) && day <= today
    }

    static func validDateKey(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }

    static func originalActivityDate(_ session: WorkoutSession) -> String {
        session.notes.components(separatedBy: "\n").compactMap { line -> String? in
            guard line.hasPrefix(timingMetadataPrefix) else { return nil }
            let value = String(line.dropFirst(timingMetadataPrefix.count))
            return validDateKey(value) ? value : nil
        }.first ?? session.date
    }

    static func notesWithoutTimingMetadata(_ notes: String) -> String {
        notes.components(separatedBy: "\n").filter { line in
            !(line.hasPrefix(timingMetadataPrefix)
                && (replayReceiptID(line) != nil || validDateKey(String(line.dropFirst(timingMetadataPrefix.count)))))
        }.joined(separator: "\n")
    }

    struct TimingCorrection: Sendable {
        let sessions: [WorkoutSession]
        let logs: [WorkoutLog]
        let activities: [ActivityLog]
    }

    /// Corrects only this account's existing receipt graph. The imported
    /// HealthKit record and its association are never rewritten here.
    /// The start that gives a workout finished at `finish` a duration typed in minutes; none for no duration.
    /// Capped at the six hours a workout can count for (`WorkoutInsights.validDurationMinutes`).
    static func start(finishing finish: Date, afterMinutes minutes: Int) -> Date? {
        minutes > 0 ? finish.addingTimeInterval(-Double(min(minutes, 360)) * 60) : nil
    }

    static func timingCorrection(
        data: DashboardData, sessionID: UUID, ownerID: UUID,
        date: String, startedAt: Date?, completedAt: Date, now: Date = .now
    ) -> TimingCorrection? {
        guard validDateKey(date), completedAt.timeIntervalSince1970.isFinite,
              completedAt <= now.addingTimeInterval(60),
              startedAt.map({
                  let elapsed = completedAt.timeIntervalSince($0)
                  return $0.timeIntervalSince1970.isFinite && elapsed.isFinite && elapsed >= 0 && elapsed < Double(Int.max)
              }) ?? true,
              let old = data.workoutSessions.first(where: {
                  $0.id == sessionID && $0.userID == ownerID && $0.completed
              }) else { return nil }
        let dayFormatter = DateFormatter()
        dayFormatter.calendar = Calendar(identifier: .gregorian)
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        let configuredZone = data.settings?.userID == ownerID
            ? data.settings?.addons["time_zone"]?.stringValue.flatMap(TimeZone.init(identifier:)) : nil
        dayFormatter.timeZone = configuredZone ?? .current
        dayFormatter.dateFormat = "yyyy-MM-dd"
        guard date <= dayFormatter.string(from: now),
              date == dayFormatter.string(from: startedAt ?? completedAt) else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let finish = formatter.string(from: completedAt)
        let copies = StrengthProgress.workoutCopies(of: old, in: data.workoutSessions)
        let original = copies.count > 1 ? StrengthProgress.withoutReplays(copies).first?.id : nil
        let sessions = copies.map { row in
            WorkoutSession(
                id: row.id, userID: row.userID, date: date, programDayID: row.programDayID,
                isLite: row.isLite, isDeload: row.isDeload, isEventRecovery: row.isEventRecovery,
                completed: row.completed, qualityScore: row.qualityScore,
                startedAt: startedAt.map(formatter.string(from:)), completedAt: finish,
                notes: retimedNotes(row, original: original)
            )
        }
        let changes = copies.map {
            retimedRows(data: data, old: $0, date: date, startedAt: startedAt, completedAt: completedAt,
                        now: now, formatter: formatter)
        }
        return TimingCorrection(sessions: sessions, logs: changes.flatMap { $0.logs }, activities: changes.flatMap { $0.activities })
    }

    private static func retimedRows(
        data: DashboardData, old: WorkoutSession, date: String, startedAt: Date?, completedAt: Date,
        now: Date, formatter: ISO8601DateFormatter
    ) -> (logs: [WorkoutLog], activities: [ActivityLog]) {
        let ownerID = old.userID
        let ownedLogs = data.workoutLogs.filter { $0.userID == ownerID && $0.sessionID == old.id }
        let oldAnchor = ExternalWorkoutImport.parseTimestamp(old.completedAt)
            ?? ownedLogs.compactMap { ExternalWorkoutImport.parseTimestamp($0.createdAt) }.max()
        let delta = oldAnchor.map { completedAt.timeIntervalSince($0) }
        let logs = ownedLogs.map { row in
            var row = row
            if let delta, let instant = ExternalWorkoutImport.parseTimestamp(row.createdAt) {
                row.createdAt = formatter.string(from: instant.addingTimeInterval(delta))
            }
            return row
        }
        let generated = Set([generatedActivityID(for: old), generatedActivityID(for: old, suffix: ":focus-t25")])
        let ownedActivities = data.activityLogs.filter {
            $0.userID == ownerID && $0.source == "workout_module" && generated.contains($0.id)
        }
        let totalOldMinutes = ownedActivities.reduce(0) { $0 + max(0, $1.durationMinutes ?? 0) }
        // The receipt's own rule: rounded, and nothing for a span that cannot be one workout.
        let totalNewMinutes = startedAt.flatMap {
            WorkoutInsights.validDurationMinutes(startedAt: $0.ISO8601Format(), completedAt: completedAt.ISO8601Format())
        }
        var allocatedMinutes = 0
        let activities = ownedActivities.enumerated().map { index, activity in
            var activity = activity
            activity.date = date
            activity.updatedAt = now.ISO8601Format()
            if let delta, let instant = ExternalWorkoutImport.parseTimestamp(activity.createdAt) {
                activity.createdAt = formatter.string(from: instant.addingTimeInterval(delta))
            }
            if let totalNewMinutes, ownedActivities.count == 1 || totalOldMinutes > 0 {
                let minutes = index == ownedActivities.count - 1
                    ? totalNewMinutes - allocatedMinutes
                    : Int(Double(totalNewMinutes) * Double(max(0, activity.durationMinutes ?? 0)) / Double(totalOldMinutes))
                allocatedMinutes += minutes
                activity.durationMinutes = minutes
                if activity.watchKcal == nil, let profile = data.weighedProfile(), profile.userID == ownerID,
                   let type = data.activityTypes.first(where: { $0.id == activity.typeID }) {
                    activity.computedKcal = EnergyEngine.blockCalories(
                        type: type, quantity: activity.quantity, durationMinutes: minutes,
                        distanceKM: activity.distanceKM, watchKcal: nil, weightKG: profile.weightKG
                    )
                }
            }
            return activity
        }
        return (logs, activities)
    }
}

extension WorkoutReceipt {
    static func externalDateText(
        _ value: String,
        locale: Locale,
        timeZone: TimeZone = .current
    ) -> String {
        if let date = ExternalWorkoutImport.parseTimestamp(value) {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = timeZone
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter.string(from: date)
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.calendar = Calendar(identifier: .gregorian)
        day.timeZone = timeZone
        day.dateFormat = "yyyy-MM-dd"
        guard let date = day.date(from: value) else { return value }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    enum FinishedHistoryItem: Identifiable, Hashable, Sendable {
        case apex(HistoryItem)
        case external(ImportedActivity)

        var id: UUID {
            switch self {
            case let .apex(item): item.id
            case let .external(item): item.id
            }
        }

        fileprivate var chronologicalKey: String {
            switch self {
            case let .apex(item):
                // A workout without its own time is placed where its Watch recording says it was done.
                (WearableWorkoutLinking.ownTime(of: item.session) == nil ? item.linkedWearable?.endedAt : nil)
                    ?? item.session.completedAt ?? item.session.startedAt ?? item.session.date
            case let .external(item):
                item.startedAt ?? item.date
            }
        }
    }

    static func finishedHistory(
        sessions: [WorkoutSession],
        days: [ProgramDay],
        importedActivities: [ImportedActivity],
        logs: [WorkoutLog] = [],
        exercises: [Exercise] = [],
        separations: [UUID: Set<UUID>] = [:],
        date: String?,
        ownerID: UUID?,
        limit: Int?
    ) -> [FinishedHistoryItem] {
        let baseAPEXItems = history(
            sessions: sessions,
            days: days,
            date: date,
            ownerID: ownerID,
            limit: nil
        )

        let apexSessionIdentities = sessions.compactMap { session -> ExternalWorkoutImport.APEXSessionIdentity? in
            guard session.userID == ownerID,
                  let startedAt = ExternalWorkoutImport.parseTimestamp(
                    session.startedAt ?? session.completedAt
                  ) else { return nil }
            return .init(id: session.id, startedAt: startedAt)
        }

        let apexItems: [FinishedHistoryItem]
        let externalItems: [FinishedHistoryItem]
        if let ownerID {
            let visibleExternal = WearableWorkoutLinking.visibleActivities(
                sessions: sessions, logs: logs, activities: importedActivities,
                exercises: exercises, ownerID: ownerID, separations: separations
            ).filter {
                $0.healthKitWorkoutID != nil && !ExternalWorkoutImport.isAPEXMirror($0, apexSessions: apexSessionIdentities)
            }
            var linkedBySession: [UUID: [ImportedActivity]] = [:]
            for activity in visibleExternal {
                if let sessionID = activity.apexWorkoutSessionID {
                    linkedBySession[sessionID, default: []].append(activity)
                }
            }
            apexItems = baseAPEXItems.map { base in
                var item = base
                item.linkedWearables = linkedBySession[base.id]?.sorted(by: WearableWorkoutLinking.earlier) ?? []
                return .apex(item)
            }
            let visibleAPEXSessionIDs = Set(sessions.filter { $0.userID == ownerID && $0.completed }.map(\.id))
            externalItems = visibleExternal
                .filter {
                    guard date == nil || $0.date == date else { return false }
                    guard let linkedID = $0.apexWorkoutSessionID else { return true }
                    return visibleAPEXSessionIDs.contains(linkedID) == false
                }
                .map(FinishedHistoryItem.external)
        } else {
            apexItems = baseAPEXItems.map(FinishedHistoryItem.apex)
            externalItems = []
        }

        let merged = (apexItems + externalItems).sorted {
            if $0.chronologicalKey == $1.chronologicalKey {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.chronologicalKey > $1.chronologicalKey
        }
        guard let limit else { return merged }
        return Array(merged.prefix(max(0, limit)))
    }
}
