import Foundation

struct TrainingProfile90: Sendable {
    enum Mode: String, CaseIterable, Sendable {
        case resistance = "Resistance"
        case cardio = "Cardio"
        case mobility = "Mobility"
    }

    struct MatchedLoad: Sendable {
        let exercise: String
        let reps: Int
        let earlierKG: Double
        let recentKG: Double
    }

    let from: String
    let to: String
    var dayCount: Int { APEXDateMath.calendarDaysBetween(from: from, to: to) + 1 }
    var laterStart: String { APEXDateMath.adding(days: dayCount / 2, to: from) }
    let classifiedWorkouts: Int
    let counts: [Mode: Int]
    let runs: Int
    let recentMedianReps: Double?
    let matchedLoad: MatchedLoad?
    var muscleGrowthGoal = false

    var athleteTitle: String {
        switch category {
        case "Resistance-focused": muscleGrowthGoal ? "Bodybuilder" : "Strength athlete"
        case "Running-focused": "Runner"
        case "Cardio-focused": "Endurance athlete"
        case "Mobility-focused": "Mobility athlete"
        case "Mixed training": "All-rounder"
        default: Self.baselineTitle
        }
    }

    /// The title of a span with too few workouts to name an identity.
    static let baselineTitle = "Building your baseline"

    // These describe the mix of logged sessions. Rep counts and loads are
    // reported independently because neither establishes a person's training goal.
    var category: String {
        guard classifiedWorkouts >= 3 else { return "Limited history" }
        let contributions = counts.values.reduce(0, +)
        func dominates(_ count: Int) -> Bool { count * 5 >= contributions * 3 }
        if dominates(runs) { return "Running-focused" }
        if dominates(counts[.resistance, default: 0]) { return "Resistance-focused" }
        if dominates(counts[.cardio, default: 0]) { return "Cardio-focused" }
        if dominates(counts[.mobility, default: 0]) { return "Mobility-focused" }
        return "Mixed training"
    }

    var note: String? {
        if classifiedWorkouts < 3 { return "A pattern needs at least three classified workouts." }
        if counts.values.reduce(0, +) > classifiedWorkouts { return "Mixed workouts can count in more than one category." }
        return nil
    }

    struct Metric {
        let key: String
        let value: String
    }

    @MainActor func metrics(language: LanguageState) -> [Metric] {
        var rows = [Metric(key: "Classified workouts", value: String(classifiedWorkouts))]
        // A weekly rate from less than a week of history would extrapolate, not describe.
        if dayCount >= 7 {
            let weekly = (Double(classifiedWorkouts) * 7 / Double(dayCount)).formatted(.number.locale(language.language.locale).precision(.fractionLength(0...1)))
            rows.append(Metric(key: "Workouts per week", value: weekly))
        }
        rows += Mode.allCases.map { Metric(key: $0.rawValue, value: String(counts[$0, default: 0])) }
        if runs > 0 { rows.append(Metric(key: "Running", value: String(runs))) }
        if let recentMedianReps {
            let value = recentMedianReps.formatted(.number.locale(language.language.locale).precision(.fractionLength(0...1)))
            rows.append(Metric(key: "Recent median reps per resistance session", value: value))
        }
        return rows
    }

    private static func median(_ values: [Double]) -> Double? {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    private enum Receipt: Hashable {
        case session(UUID), external(UUID), orbit(UUID)
    }

    private static let catalogUnits = Dictionary(ExerciseCatalog.all.map { ($0.movementID, $0.unit) },
                                                uniquingKeysWith: { first, _ in first })

    static func summarize(ownerID: UUID, data: DashboardData, from start: String? = nil, through to: String) -> Self {
        // A newer account's rolling profile starts at its first evidence, so rates are not diluted by days before it existed.
        var evidence: [String] = data.workoutSessions.filter { $0.userID == ownerID && $0.completed }.map(\.date)
        evidence += data.importedActivities.filter { $0.userID == ownerID && $0.hiddenAt == nil }.map(\.date)
        evidence += data.orbitRuns.filter { $0.userID == ownerID && $0.status == "completed" }.map(\.localDate)
        if let creation = data.accountCreation, creation.userID == ownerID { evidence.append(creation.date.apexDateKey) }
        let firstEvidence = evidence.filter { FBDate.validDate($0) != nil && $0 <= to }.min()
        let from = start ?? max(APEXDateMath.adding(days: -89, to: to), firstEvidence ?? to)
        let days = APEXDateMath.calendarDaysBetween(from: from, to: to) + 1
        let split = APEXDateMath.adding(days: days / 2, to: from)
        let window = from...to
        let sessions = StrengthProgress.finishedWorkouts(of: ownerID, in: data.workoutSessions)
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let units = Dictionary(data.exercises.filter { $0.userID == ownerID }.map { ($0.id, $0.repUnit) },
                               uniquingKeysWith: { first, _ in first })
        var modes: [Receipt: Set<Mode>] = [:]
        var runs: Set<Receipt> = []
        var seen = Set<UUID>()
        var performed = Set<UUID>()
        var repsBySession: [UUID: Int] = [:]
        var loadLogs: [Int: [WorkoutLog]] = [:]

        for log in data.workoutLogs where log.userID == ownerID && !log.skipped {
            guard let session = byID[log.sessionID], window.contains(session.date), seen.insert(log.id).inserted else { continue }
            performed.insert(session.id)
            let movement = MovementTiming.movement(named: log.exerciseName, movementID: log.movementID)
            let descriptor = ExerciseLogging.descriptor(for: movement)
            if log.exerciseName.contains(" · "), let treadmill = ManualWorkout.parseTreadmill(log.exerciseName),
               treadmill.metrics.durationMinutes > 0, treadmill.metrics.distanceKM > 0 {
                modes[.session(session.id), default: []].insert(.cardio)
                if movement?.id == "run_outdoor" || treadmill.name.lowercased().split(whereSeparator: { !$0.isLetter }).contains(where: { $0 == "run" || $0 == "running" }) { runs.insert(.session(session.id)) }
                continue
            }
            guard ExerciseLogging.isValid(WorkoutReceipt.editInput(log), descriptor: descriptor) else { continue }
            switch movement?.entityType {
            case "cardio_modality", "conditioning_complex":
                modes[.session(session.id), default: []].insert(.cardio)
                if movement?.id == "run_outdoor" { runs.insert(.session(session.id)) }
            case "yoga_pose", "mobility_drill", "balance_drill":
                modes[.session(session.id), default: []].insert(.mobility)
            case "resistance_isometric":
                modes[.session(session.id), default: []].insert(.resistance)
            case "resistance_dynamic", nil:
                let load = log.weightKG ?? 0
                guard movement != nil || StrengthProgress.isKnownFamilyAlias(log.exerciseName) || (load.isFinite && load > 0),
                      let reps = log.reps, reps > 0, descriptor.fields.contains(.reps),
                      [log.exerciseID.flatMap { units[$0] }, movement.flatMap { catalogUnits[$0.id] }]
                        .compactMap({ $0 }).allSatisfy({ $0 == "reps" || $0 == "max" }) else { continue }
                modes[.session(session.id), default: []].insert(.resistance)
                if session.date >= split { repsBySession[session.id, default: 0] += reps }
                if load.isFinite && load > 0 { loadLogs[reps, default: []].append(log) }
            default: break
            }
        }

        // Performed work the catalogue cannot identify is the day it was planned as, the rule the Avatar scores use.
        let dayTypes = Dictionary(data.programDays.map { ($0.id, $0.dayType) }, uniquingKeysWith: { first, _ in first })
        for id in performed where modes[.session(id)] == nil {
            switch byID[id].flatMap({ dayTypes[$0.programDayID] }).flatMap(FBDayType.init(rawValue:))?.activityDomain {
            case .upper, .legsA: modes[.session(id)] = [.resistance]
            case .mobility: modes[.session(id)] = [.mobility]
            case .cardio: modes[.session(id)] = [.cardio]
            default: break
            }
        }

        let ownedImports = data.importedActivities.filter { $0.userID == ownerID }
        let hidden = Set(ownedImports.filter { $0.hiddenAt != nil }.map { $0.healthKitWorkoutID ?? $0.id })
        let visible = ownedImports.filter { !ExternalWorkoutImport.isAPEXBundleIdentifier($0.sourceBundleIdentifier ?? "") }
            .sorted { $0.apexWorkoutSessionID != nil && $1.apexWorkoutSessionID == nil }
        var importedIDs = Set<UUID>()
        var importedRuns: [String: [Date]] = [:]
        let sessionsByDay = WearableWorkoutLinking.sessionsByRecordingDay(sessions)
        // A receipt filed before the window can still own a recording dated inside it; its kinds were not gathered above.
        func kinds(of session: WorkoutSession) -> Set<Mode> {
            window.contains(session.date) ? modes[.session(session.id)] ?? []
                : Self.modes(of: data.workoutLogs.filter { $0.userID == ownerID && $0.sessionID == session.id })
        }
        let orbitRuns = data.orbitRuns.filter { $0.userID == ownerID && $0.status == "completed" }
        let standIns = orbitStandIns(of: orbitRuns, ownerID: ownerID)
        for row in visible {
            let identity = row.healthKitWorkoutID ?? row.id
            let linked = row.apexWorkoutSessionID.flatMap { byID[$0] }
                ?? (row.apexWorkoutSessionID == nil ? sessionsByDay[row.date]?.first {
                    recordsSameWorkout(row, as: $0, modes: kinds(of: $0))
                } : nil)
            guard !hidden.contains(identity), row.durationMinutes > 0, let activity = activityType(row),
                  row.apexWorkoutSessionID == nil || linked != nil, window.contains(linked?.date ?? row.date),
                  importedIDs.insert(identity).inserted else { continue }
            let id = linked.map { Receipt.session($0.id) } ?? standIns[row.id].map { .orbit($0.id) } ?? .external(identity)
            modes[id, default: []].insert(activity.mode)
            if activity.running {
                runs.insert(id)
                if let start = ExternalWorkoutImport.parseTimestamp(row.startedAt) {
                    importedRuns[row.date, default: []].append(start)
                }
            }
        }

        var orbitKeys = Set<String>()
        for run in orbitRuns where window.contains(run.localDate) {
            guard let distance = run.metrics["distance_m"]?.numberValue, distance.isFinite, distance > 0,
                  let start = ExternalWorkoutImport.parseTimestamp(run.startedAt),
                  let end = ExternalWorkoutImport.parseTimestamp(run.endedAt), end > start,
                  orbitKeys.insert(run.clientIdempotencyKey.isEmpty ? run.id.uuidString : run.clientIdempotencyKey).inserted
            else { continue }
            // The Watch recorded this run as well: that recording is the workout, so the run and its stand-in add nothing.
            if recorded(run, among: importedRuns) {
                modes[.orbit(run.id)] = nil
                continue
            }
            runs.insert(.orbit(run.id))
            modes[.orbit(run.id), default: []].insert(.cardio)
        }
        let counts = modes.values.reduce(into: [Mode: Int]()) { result, contributions in
            for mode in contributions { result[mode, default: 0] += 1 }
        }
        return Self(from: from, to: to, classifiedWorkouts: modes.count, counts: counts, runs: runs.count,
                    recentMedianReps: median(repsBySession.values.map(Double.init)),
                    matchedLoad: compareLoads(loadLogs, split: split, ownerID: ownerID, sessions: sessions, exercises: data.exercises),
                    muscleGrowthGoal: data.settings?.userID == ownerID && NutritionGoalPolicy.context(from: data.settings)?.trainingGoal == "muscle")
    }

    /// Every finished Orbit run's stand-in row among the imports, by the row's id. The run is saved beside such a row so
    /// that Workout insights and the Avatar see it; the iPhone and the website name the row differently.
    static func orbitStandIns(of runs: [OrbitRunRecord], ownerID: UUID) -> [UUID: OrbitRunRecord] {
        runs.reduce(into: [:]) { rows, run in
            guard run.userID == ownerID, run.status == "completed" else { return }
            rows[APEXStableID.orbitStandInID(runID: run.id, userID: ownerID)] = run
            rows[APEXStableID.scopedUUID(namespace: "imported-activity:orbit:" + run.id.uuidString.lowercased(),
                                         date: run.localDate, userID: ownerID)] = run
        }
    }

    /// A running recording that began within two minutes of an Orbit run, on its day, is that run: the recording is the workout.
    static func recorded(_ run: OrbitRunRecord, among runningStarts: [String: [Date]]) -> Bool {
        guard let start = ExternalWorkoutImport.parseTimestamp(run.startedAt) else { return false }
        return (runningStarts[run.localDate] ?? []).contains { abs($0.timeIntervalSince(start)) <= 120 }
    }

    /// One person's imports without the stand-in of any Orbit run the Watch recorded as well, so the run is one workout.
    static func withoutRecordedRuns(_ imports: [ImportedActivity], standIns: [UUID: OrbitRunRecord]) -> [ImportedActivity] {
        guard !standIns.isEmpty else { return imports }
        let runningStarts = imports.reduce(into: [String: [Date]]()) { starts, row in
            guard row.hiddenAt == nil, row.durationMinutes > 0, activityType(row)?.running == true,
                  !ExternalWorkoutImport.isAPEXBundleIdentifier(row.sourceBundleIdentifier ?? ""),
                  let start = ExternalWorkoutImport.parseTimestamp(row.startedAt) else { return }
            starts[row.date, default: []].append(start)
        }
        return imports.filter { row in standIns[row.id].map { !recorded($0, among: runningStarts) } ?? true }
    }

    /// The kinds of training a receipt's performed sets contain.
    static func modes(of logs: [WorkoutLog]) -> Set<Mode> {
        Set(logs.compactMap { log -> Mode? in
            guard !log.skipped else { return nil }
            if log.exerciseName.contains(" · "), ManualWorkout.parseTreadmill(log.exerciseName) != nil { return .cardio }
            switch MovementTiming.movement(named: log.exerciseName, movementID: log.movementID)?.entityType {
            case "cardio_modality", "conditioning_complex": return .cardio
            case "yoga_pose", "mobility_drill", "balance_drill": return .mobility
            case "resistance_isometric": return .resistance
            default: return (log.reps ?? 0) > 0 || (log.weightKG ?? 0) > 0 ? .resistance : nil
            }
        })
    }

    /// An unlinked Watch recording describes an app receipt when it is dated a day the receipt was filed or done on,
    /// covers at least half of the shorter of the two, and records a kind of training the receipt itself contains.
    static func recordsSameWorkout(_ row: ImportedActivity, as session: WorkoutSession, modes: Set<Mode>) -> Bool {
        guard WearableWorkoutLinking.recordingDays(of: session).contains(row.date),
              let mode = activityType(row)?.mode, modes.contains(mode),
              let start = ExternalWorkoutImport.parseTimestamp(row.startedAt),
              let end = ExternalWorkoutImport.parseTimestamp(row.endedAt),
              let sessionStart = ExternalWorkoutImport.parseTimestamp(session.startedAt),
              let sessionEnd = ExternalWorkoutImport.parseTimestamp(session.completedAt),
              end > start, sessionEnd > sessionStart else { return false }
        let shared = min(end, sessionEnd).timeIntervalSince(max(start, sessionStart))
        return shared > 0 && shared * 2 >= min(end.timeIntervalSince(start), sessionEnd.timeIntervalSince(sessionStart))
    }

    private static func activityType(_ row: ImportedActivity) -> (mode: Mode, running: Bool)? {
        let mode: Mode
        switch HealthWorkoutCatalog.kind(of: row) {
        case "strength": mode = .resistance
        case "endurance": mode = .cardio
        case "mobility": mode = .mobility
        default: return nil
        }
        let running = [row.workoutNameKey, row.activity].compactMap { $0 }.contains { label in
            ["running", "run", "indoorrun", "outdoorrun"].contains(
                label.lowercased().replacingOccurrences(of: "health.workout.", with: "").filter(\.isLetter))
        }
        return (mode, running)
    }

    private static func compareLoads(_ logsByReps: [Int: [WorkoutLog]], split: String, ownerID: UUID,
                                     sessions: [WorkoutSession], exercises: [Exercise]) -> MatchedLoad? {
        var best: (support: Int, key: String, load: MatchedLoad)?
        for (reps, logs) in logsByReps {
            for variation in StrengthProgress.exerciseHistory(ownerID: ownerID, sessions: sessions, logs: logs, exercises: exercises) {
                let points = variation.points
                guard let earlier = median(points.filter { $0.date < split }.map(\.topWeight)),
                      let recent = median(points.filter { $0.date >= split }.map(\.topWeight)) else { continue }
                if let best, points.count < best.support
                    || (points.count == best.support && (variation.key > best.key || (variation.key == best.key && reps >= best.load.reps))) {
                    continue
                }
                best = (points.count, variation.key, MatchedLoad(exercise: variation.name, reps: reps, earlierKG: earlier, recentKG: recent))
            }
        }
        return best?.load
    }
}
