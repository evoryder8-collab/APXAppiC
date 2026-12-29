import Foundation

/// What the person just achieved. Only the line after their own save on this phone may ask for it,
/// so sync, imports and corrections of old workouts stay quiet.
enum Celebration {
    /// In the order in which they lead: the first one a save earned is the main one.
    enum Event: Equatable, Sendable {
        case firstWorkout(UUID)
        case rank(track: String, tier: Int)
        case chapter(Int)
        /// `trained` holds Monday to Sunday.
        case fullWeek(monday: String, done: Int, planned: Int, trained: [Bool])
        case medal(movementID: String, level: SkillMedals.Level)
        case newBest(exercise: String, kg: Double, reps: Int?, workout: UUID)
        case workout(UUID, Figure)
        case day(String, steps: Int)

        /// What this phone remembers, so the same achievement is shown once.
        var id: String {
            switch self {
            case .firstWorkout: "first-workout"
            case .rank(let track, let tier): "rank:" + track + ":\(tier)"
            case .chapter(let number): "chapter:\(number)"
            case .fullWeek(let monday, _, _, _): "week:\(monday)"
            case .medal(let movement, let level): "medal:" + movement + ":\(level.rawValue)"
            case .newBest(let exercise, _, _, let workout): "best:" + workout.uuidString.lowercased() + ":" + exercise
            case .workout(let id, _): "workout:\(id.uuidString.lowercased())"
            case .day(let day, _): "day:\(day)"
            }
        }

        fileprivate var place: Int {
            switch self {
            case .firstWorkout: 0
            case .rank: 1
            case .chapter: 2
            case .fullWeek: 3
            case .medal: 4
            case .newBest: 5
            case .workout: 6
            case .day: 7
            }
        }

        fileprivate var isRare: Bool {
            switch self {
            case .firstWorkout, .rank, .chapter, .fullWeek: true
            case .medal, .newBest, .workout, .day: false
            }
        }

        /// A higher rank of the same exercise or a higher medal of the same movement stands for the ones below it.
        fileprivate func outranks(_ other: Event) -> Bool {
            switch (self, other) {
            case (.rank(let mine, let tier), .rank(let track, let lower)): mine == track && tier > lower
            case (.medal(let mine, let level), .medal(let movement, let lower)): mine == movement && level > lower
            default: false
            }
        }

        /// A workout and its bests carry an id that is saved once. The others can be true again after an undo.
        fileprivate var canComeBack: Bool {
            switch self {
            case .workout, .newBest: false
            default: true
            }
        }
    }

    /// The workout's own number, as the receipt below shows it.
    enum Figure: Equatable, Sendable {
        case volume(kg: Double)
        case sets(Int)
        case none
    }

    /// One card. The first event is the main one, the others are lines under it.
    struct Moment: Identifiable, Equatable, Sendable {
        let events: [Event]
        /// Opens over the whole page. Every other moment is a card in it.
        fileprivate(set) var isBig = false
        var id: String { events.first?.id ?? "" }
    }

    /// One moment for everything a save earned, or nil when all of it was shown before.
    static func moment(_ events: [Event], shown: Set<String>) -> Moment? {
        let new = events.filter { event in !shown.contains(event.id) && !events.contains { $0.outranks(event) } }.enumerated()
            .sorted { ($0.element.place, $0.offset) < ($1.element.place, $1.offset) }.map(\.element)
        return new.isEmpty ? nil : Moment(events: new)
    }

    /// The way of everything a save earned to the screen: only what is new, remembered at once, and in its size.
    /// Big is one of the four rare things, once a day. Everything else is the card. No page decides this itself.
    static func take(_ events: [Event], today: String, ownerID: UUID, defaults: UserDefaults = .standard) -> Moment? {
        guard var moment = moment(events, shown: shown(ownerID: ownerID, defaults: defaults)) else { return nil }
        moment.isBig = moment.events.contains(where: \.isRare) && isBigFree(today: today, ownerID: ownerID, defaults: defaults)
        // With the lower steps it passed on the way, so an undo cannot bring one of them.
        remember(Moment(events: events), today: today, ownerID: ownerID, defaults: defaults)
        return moment
    }

    /// Everything a finished workout earned, from the rules the Avatar and the receipt already use.
    /// `awards` is off for someone who has no Avatar. `trainsOn` says whether the plan asks for training on a date.
    static func afterWorkout(_ id: UUID, owner: UUID, data: DashboardData, awards: Bool,
                             trainsOn: (String) -> Bool) -> [Event] {
        guard let workout = data.workoutSessions.first(where: { $0.id == id && $0.userID == owner && $0.completed }),
              !isWarmUp(workout) else { return [] }
        let logs = data.workoutLogs.filter { $0.userID == owner && $0.sessionID == id }
        var events = [Event.workout(id, figure(WorkoutReceipt.summarize(logs, exercises: data.exercises)))]
        let finished = StrengthProgress.finishedWorkouts(of: owner, in: data.workoutSessions)
        let sets = Dictionary(grouping: data.workoutLogs.filter { $0.userID == owner && !$0.skipped }, by: \.sessionID)
        // The other copy of a workout saved twice is the one that counts, and it brings nothing new.
        guard sets[id] != nil, finished.contains(where: { $0.id == id }) else { return events }

        let skipped = skippedThroughout(data.workoutLogs, owner: owner)
        let training = finished.filter { !isWarmUp($0) && !isTest($0, sets[$0.id] ?? []) && !skipped.contains($0.id) }
        if training.contains(where: { $0.id == id }) {
            if training.count == 1 { events.append(.firstWorkout(id)) }
            if let week = fullWeek(workout, training: training.filter { sets[$0.id] != nil }, trainsOn: trainsOn) { events.append(week) }
        }
        if let best = newBest(id, owner: owner, data: data) { events.append(best) }
        guard awards else { return events }
        events += ExerciseRanks.raised(by: id, ownerID: owner, data: data).flatMap { rank in
            rank.promotions.map { .rank(track: rank.id, tier: $0) }
        }
        // shortcut: four movements are in both chapters and share one id, so their chapter 2 medals stay quiet here
        // once chapter 1 was shown. Give the event its chapter when somebody gets there.
        let medals = SkillMedals.raised(by: id, ownerID: owner, sessions: data.workoutSessions, logs: data.workoutLogs,
                                        exercises: data.exercises)
        events += medals.compactMap { award in
            award.gained.max().map { .medal(movementID: award.standing.drill.movementID, level: $0) }
        }
        if medals.contains(where: { $0.gained.contains(.gold) }) { events += chapters(without: id, owner: owner, data: data) }
        return events
    }

    /// The workouts saved with every set skipped. One whose sets are not on the phone is not among them.
    static func skippedThroughout(_ logs: [WorkoutLog], owner: UUID) -> Set<UUID> {
        let mine = logs.filter { $0.userID == owner }
        return Set(mine.filter(\.skipped).map(\.sessionID)).subtracting(mine.filter { !$0.skipped }.map(\.sessionID))
    }

    /// A warm-up done alone is stored as a finished workout.
    private static func isWarmUp(_ session: WorkoutSession) -> Bool {
        PlayerTimeline.WarmupOnly(notes: session.notes) != nil
    }

    /// A quest or a rank test is stored as a quick log with one set. It earns its medal, but it is no day of training.
    private static func isTest(_ session: WorkoutSession, _ sets: [WorkoutLog]) -> Bool {
        guard sets.count == 1, let movement = sets[0].movementID, ManualWorkout.title(fromNotes: session.notes) != nil else { return false }
        return SkillMedals.challengeIDs.contains(movement) || ExerciseRanks.movementIDs.contains(movement)
    }

    /// A weight only when it is complete. Body weight is an estimate and never the number.
    private static func figure(_ summary: WorkoutReceipt.Summary) -> Figure {
        if summary.hasLoad, !summary.partialVolume { return .volume(kg: summary.loadedVolumeKG) }
        return summary.workingSets > 0 ? .sets(summary.workingSets) : .none
    }

    /// The best with the largest step up over the record before it. This workout stands last, so a tie is none.
    private static func newBest(_ id: UUID, owner: UUID, data: DashboardData) -> Event? {
        StrengthProgress.exerciseHistory(ownerID: owner, sessions: data.workoutSessions, logs: data.workoutLogs,
                                         exercises: data.exercises)
            .compactMap { history -> (event: Event, step: (Double, Double))? in
                let loads = history.workingLoads.filter { $0.kg > 0 }
                let before = loads.filter { $0.sessionID != id }.map { ($0.kg, $0.reps) }
                guard let mine = loads.first(where: { $0.sessionID == id }), let old = StrengthProgress.recordIndex(before),
                      StrengthProgress.recordIndex(before + [(mine.kg, mine.reps)]) == before.count else { return nil }
                return (.newBest(exercise: history.name, kg: mine.kg, reps: mine.reps, workout: id),
                        (mine.kg / before[old].0, Double(mine.reps ?? 0) / Double(max(1, before[old].1 ?? 1))))
            }
            .max { $0.step < $1.step }?.event
    }

    /// Counted over the week of the workout's date. A workout moved to another day of that week counts.
    private static func fullWeek(_ workout: WorkoutSession, training: [WorkoutSession], trainsOn: (String) -> Bool) -> Event? {
        let week = week(of: workout.date)
        let planned = week.filter(trainsOn).count
        guard planned >= 2 else { return nil }
        let others = Set(training.filter { $0.id != workout.id && week.contains($0.date) }.map(\.date))
        let trained = others.union([workout.date])
        guard others.count < planned, trained.count == planned else { return nil }
        return .fullWeek(monday: week[0], done: planned, planned: planned, trained: week.map(trained.contains))
    }

    /// Monday to Sunday around a date.
    static func week(of date: String) -> [String] {
        (1...7).map { APEXDateMath.adding(days: $0 - APEXDateMath.isoWeekday(date), to: date) }
    }

    private static func chapters(without id: UUID, owner: UUID, data: DashboardData) -> [Event] {
        func standings(_ sessions: [WorkoutSession]) -> [SkillMedals.Standing] {
            SkillMedals.standings(ownerID: owner, sessions: sessions, logs: data.workoutLogs, exercises: data.exercises)
        }
        return chapters(completedFrom: standings(data.workoutSessions.filter { $0.id != id }), to: standings(data.workoutSessions))
            .map { .chapter($0) }
    }

    /// Chapter 2 opens with the last medal of chapter 1, so its rows are the sign that chapter 1 is complete.
    static func chapters(completedFrom before: [SkillMedals.Standing], to after: [SkillMedals.Standing]) -> [Int] {
        func complete(_ standings: [SkillMedals.Standing]) -> Set<Int> {
            let rows = standings.dropFirst(SkillMedals.drills.count)
            return rows.isEmpty ? [] : rows.allSatisfy { $0.level == .gold } ? [1, 2] : [1]
        }
        return complete(after).subtracting(complete(before)).sorted(by: >)
    }

    static func shown(ownerID: UUID, defaults: UserDefaults = .standard) -> Set<String> {
        Set(memory(ownerID, defaults).keys)
    }

    /// Remembered when the moment starts: closing the app in that second may lose it, but it never comes twice.
    static func remember(_ moment: Moment, today: String, ownerID: UUID, defaults: UserDefaults = .standard) {
        var kept = memory(ownerID, defaults)
        for event in moment.events where event.canComeBack { kept[event.id] = today }
        defaults.set(kept, forKey: key(ownerID))
    }

    static func isBigFree(today: String, ownerID: UUID, defaults: UserDefaults = .standard) -> Bool {
        memory(ownerID, defaults)[bigDay] != today
    }

    /// The big moment of the day is used up when it was really on the screen, not when it was earned.
    static func rememberBig(today: String, ownerID: UUID, defaults: UserDefaults = .standard) {
        var kept = memory(ownerID, defaults)
        kept[bigDay] = today
        defaults.set(kept, forKey: key(ownerID))
    }

    /// Stands among the event ids and is none of them. Build 480 showed nothing big and wrote no such day.
    private static let bigDay = "big"

    /// Event id to the account's day on which it was shown.
    private static func memory(_ ownerID: UUID, _ defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: key(ownerID)) as? [String: String] ?? [:]
    }

    private static func key(_ ownerID: UUID) -> String {
        "apex.celebrations.shown.v1.\(ownerID.uuidString.lowercased())"
    }
}
