import Foundation

/// The one thing worth doing now on the Simple page, so logging a day takes a tap at a time.
enum NextStep {
    enum MealOffer: Equatable, Sendable {
        case usual(UsualMeal.Suggestion)
        case planned(AdaptiveMeal)
        /// Nothing is known about this meal, so the card opens the meal page instead of making one up.
        case unknown
    }

    enum Kind: Equatable, Sendable {
        case meal(MealBlocks.Block, MealOffer)
        case supplements(label: String, open: [Supplement])
        case workout(UUID)
        /// What an even day would hold by now, or nil when the person is not behind.
        case water(evenML: Int?)
    }

    struct Step: Identifiable, Equatable, Sendable {
        /// Stays the same all day, so "Not now" can remember it.
        let id: String
        /// Minutes after the account's midnight.
        let minute: Int
        let isDue: Bool
        let kind: Kind
    }

    enum Outcome: Equatable, Sendable {
        case step(Step)
        case allDone
    }

    struct Water: Equatable, Sendable {
        let intakeML: Int
        let targetML: Int
        let glassML: Int
    }

    struct Input {
        let data: DashboardData
        let ownerID: UUID
        let day: String
        let minute: Int
        var planned: [AdaptiveMeal] = []
        /// The day's unfinished workouts in their order.
        var workouts: [UUID] = []
        /// Nil when the person does not want water offered.
        var water: Water?
        var skipped: Set<String> = []
    }

    private struct Candidate {
        let id: String
        let minute: Int
        /// From this minute on the step no longer makes sense.
        var until = 1_440
        /// Among the steps that are due, the lowest goes first.
        var rank = 1
        let kind: Kind
    }

    /// The steps put off with "Not now". They stay on this phone and only for one day of one account.
    static func skipped(on day: String, ownerID: UUID, defaults: UserDefaults = .standard) -> Set<String> {
        Set((defaults.dictionary(forKey: skippedKey(ownerID))?[day] as? [String]) ?? [])
    }

    static func skip(_ id: String, on day: String, ownerID: UUID, defaults: UserDefaults = .standard) {
        let ids = skipped(on: day, ownerID: ownerID, defaults: defaults).union([id])
        defaults.set([day: ids.sorted()], forKey: skippedKey(ownerID))
    }

    private static func skippedKey(_ ownerID: UUID) -> String {
        "apex.simple.next-card-skipped.\(ownerID.uuidString.lowercased())"
    }

    /// The minute of the account's day, wherever the phone is.
    static func minute(at now: Date, in data: DashboardData) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = data.accountTimeZone
        let clock = calendar.dateComponents([.hour, .minute], from: now)
        return (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
    }

    /// The step to show, "all done", or nil when what is left was missed or put off.
    static func current(_ input: Input) -> Outcome? {
        let open = meals(input) + supplements(input) + workouts(input)
        let offered = open.filter { input.minute < $0.until && !input.skipped.contains($0.id) }
        func step(_ candidate: Candidate) -> Outcome {
            .step(Step(id: candidate.id, minute: candidate.minute, isDue: candidate.minute <= input.minute, kind: candidate.kind))
        }
        let due = offered.filter { $0.minute <= input.minute }
        if let first = due.min(by: { $0.rank == $1.rank ? isEarlier($0, $1) : $0.rank < $1.rank }) { return step(first) }

        let waterOpen = input.water.map { $0.intakeML < $0.targetML } ?? false
        let even = waterOpen ? input.water.flatMap { evenWater($0, input) } : nil
        let coming = offered.min(by: isEarlier)
        if waterOpen, !input.skipped.contains("water"), even != nil || coming == nil {
            return .step(Step(id: "water", minute: input.minute, isDue: true, kind: .water(evenML: even)))
        }
        if let coming { return step(coming) }
        return open.isEmpty && !waterOpen ? .allDone : nil
    }

    private static func isEarlier(_ left: Candidate, _ right: Candidate) -> Bool {
        left.minute == right.minute ? left.id < right.id : left.minute < right.minute
    }

    // MARK: - Meals

    private static func meals(_ input: Input) -> [Candidate] {
        let logged = Set(input.data.loggedMeals.lazy
            .filter { $0.userID == input.ownerID && $0.localDate == input.day }
            .map { MealBlocks.kind(for: $0) })
        let ticked = Set(input.data.mealLogs.lazy
            .filter { $0.userID == input.ownerID && $0.date == input.day }
            .map(\.mealID))
        let planned = Dictionary(grouping: input.planned) { MealBlocks.kind(for: $0.source) }
        func isDone(_ kind: String) -> Bool {
            logged.contains(kind) || planned[kind]?.contains { ticked.contains($0.id) } == true
        }
        func offer(_ kind: String) -> MealOffer {
            if let plan = planned[kind]?.min(by: { $0.source.time < $1.source.time }) { return .planned(plan) }
            return UsualMeal.suggestions(block: kind, on: input.day, ownerID: input.ownerID, data: input.data, limit: 1)
                .first.map(MealOffer.usual) ?? .unknown
        }
        // Not everyone has a snack or an evening meal: those count only for a person who eats or plans them.
        let meals = MealBlocks.enabled(input.data.settings?.addons["meal_blocks"])
            .map { (block: $0, offer: offer($0.kind)) }
            .filter { !["snack", "post_workout"].contains($0.block.kind) || isDone($0.block.kind) || $0.offer != .unknown }
        let leavesFoodOut = leavesFoodOut(input)
        return meals.filter { !isDone($0.block.kind) && !($0.offer == .unknown && leavesFoodOut) }.map { block, offer in
            let start = minutes(block.time) ?? 0
            return Candidate(
                id: "meal:\(block.kind)", minute: start,
                until: meals.compactMap { minutes($0.block.time) }.filter { $0 > start }.min() ?? 1_440,
                // A known meal is one tap and soon too late. An unknown one must not hide what the person does use.
                rank: offer == .unknown ? 2 : 0, kind: .meal(block, offer)
            )
        }
    }

    /// Someone who has used the app for more than two weeks and logged no meal in them does not log food.
    private static func leavesFoodOut(_ input: Input) -> Bool {
        let (data, owner, start) = (input.data, input.ownerID, APEXDateMath.adding(days: -14, to: input.day))
        let meals = data.loggedMeals.lazy.filter { $0.userID == owner }.map(\.localDate)
        let ticks = data.mealLogs.lazy.filter { $0.userID == owner }.map(\.date)
        if meals.contains(where: { $0 >= start }) || ticks.contains(where: { $0 >= start }) { return false }
        // Workouts from Apple Health do not count: a new account receives them with old dates.
        return !meals.isEmpty || !ticks.isEmpty
            || data.workoutSessions.contains { $0.userID == owner && $0.date < start }
            || data.orbitRuns.contains { $0.userID == owner && $0.localDate < start }
            || data.supplementLogs.contains { $0.userID == owner && $0.date < start }
    }

    // MARK: - Supplements and training

    private static func supplements(_ input: Input) -> [Candidate] {
        let taken = Set(input.data.supplementLogs.lazy
            .filter { $0.userID == input.ownerID && $0.date == input.day }
            .map(\.supplementID))
        let training = trainingMinute(input)
        let waking = wakingMinutes(input)
        /// Supplements added from the catalogue have no clock of their own, only a part of the day as their group.
        func time(_ supplement: Supplement) -> (minute: Int, isLoose: Bool) {
            if let clock = supplement.clockTime.flatMap(minutes) { return (clock, false) }
            if let offset = supplement.offsetMinutes, offset != 0 { return (training + offset, false) }
            return switch supplement.groupLabel {
            case "Morning", "Any time", "With food": (waking.lowerBound, true)
            case "Evening", "Before bed": (min(waking.upperBound, 1_440) - 60, true)
            default: (training, false)
            }
        }
        let groups = Dictionary(grouping: input.data.supplements.filter { $0.userID == input.ownerID && !$0.archived }, by: \.groupLabel)
            .map { label, items in
                let times = items.map(time)
                return (label: label, items: items.sorted { $0.sortOrder < $1.sortOrder },
                        minute: min(1_439, max(0, times.map(\.minute).min() ?? 0)), isLoose: times.contains(where: \.isLoose))
            }
        return groups.compactMap { group in
            let open = group.items.filter { !taken.contains($0.id) }
            guard !open.isEmpty else { return nil }
            // Nobody is asked about the morning's supplements in the evening.
            return Candidate(id: "supplements:\(group.label)", minute: group.minute,
                             until: group.isLoose ? 1_440 : group.minute + 360,
                             kind: .supplements(label: group.label, open: open))
        }
    }

    private static func workouts(_ input: Input) -> [Candidate] {
        guard let first = input.workouts.first(where: { !input.skipped.contains("workout:\($0)") }) ?? input.workouts.first
        else { return [] }
        return [Candidate(id: "workout:\(first)", minute: trainingMinute(input), kind: .workout(first))]
    }

    private static func trainingMinute(_ input: Input) -> Int {
        minutes(input.data.profile?.trainingTime ?? "") ?? 19 * 60
    }

    // MARK: - Water

    /// The hours the water reminder of this account counts as awake.
    private static func wakingMinutes(_ input: Input) -> ClosedRange<Int> {
        let stored = input.data.hydrationPreferences.flatMap { $0.userID == input.ownerID ? $0 : nil }
        let wake = stored?.quietHoursEndMinutes ?? WatchHydrationPreferences.default.quietHoursEndMinutes
        let sleep = stored?.quietHoursStartMinutes ?? WatchHydrationPreferences.default.quietHoursStartMinutes
        return wake...(sleep > wake ? sleep : sleep + 1_440)
    }

    /// What an even spread of the goal would hold by now, once the person is at least one glass behind it.
    private static func evenWater(_ water: Water, _ input: Input) -> Int? {
        let waking = wakingMinutes(input)
        let share = Double(input.minute - waking.lowerBound) / Double(waking.upperBound - waking.lowerBound)
        let even = Int(Double(water.targetML) * min(1, max(0, share)))
        let behind = even - water.intakeML
        return behind > 0 && behind >= min(water.glassML, water.targetML - water.intakeML) ? even : nil
    }

    private static func minutes(_ clock: String) -> Int? {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        return parts.count >= 2 ? parts[0] * 60 + parts[1] : nil
    }
}
