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
        var minute: Int
        var planned: [AdaptiveMeal] = []
        /// The meals of the meal plan.
        var plan: PlanMenu?
        /// The day's unfinished workouts in their order.
        var workouts: [UUID] = []
        /// How many of the day's workouts are done.
        var finishedWorkouts = 0
        /// False on a rest day.
        var trains = true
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
        let clock = data.accountCalendar.dateComponents([.hour, .minute], from: now)
        return (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
    }

    /// The step to show, "all done", or nil when what is left was missed or put off.
    static func current(_ input: Input) -> Outcome? { current(input, open: open(input)) }

    /// What the card says from this minute until midnight if nothing is logged, each with the minute it begins.
    static func restOfDay(_ input: Input) -> [(minute: Int, outcome: Outcome?)] {
        let open = open(input)
        var changes = Set(open.flatMap { [$0.minute, $0.until] })
        if let water = input.water, water.intakeML < water.targetML {
            var later = input
            changes.formUnion((input.minute..<1_440).first { later.minute = $0; return evenWater(water, later) != nil }.map { [$0] } ?? [])
        }
        var rest: [(minute: Int, outcome: Outcome?)] = [(input.minute, current(input, open: open))]
        for minute in changes.sorted() where minute > input.minute && minute < 1_440 {
            var later = input
            later.minute = minute
            rest.append((minute, current(later, open: open)))
        }
        return rest
    }

    private static func open(_ input: Input) -> [Candidate] { meals(input) + supplements(input) + workouts(input) }

    private static func current(_ input: Input, open: [Candidate]) -> Outcome? {
        let waterOpen = input.water.map { $0.intakeML < $0.targetML } ?? false
        // The first thing a new person logs takes one tap, and nobody is behind on the day they arrive.
        if isFirstStep(input), waterOpen, !input.skipped.contains("water") {
            return .step(Step(id: "water", minute: input.minute, isDue: true, kind: .water(evenML: nil)))
        }
        let offered = open.filter { input.minute < $0.until && !input.skipped.contains($0.id) }
        func step(_ candidate: Candidate) -> Outcome {
            .step(Step(id: candidate.id, minute: candidate.minute, isDue: candidate.minute <= input.minute, kind: candidate.kind))
        }
        let due = offered.filter { $0.minute <= input.minute }
        if let first = due.min(by: { $0.rank == $1.rank ? isEarlier($0, $1) : $0.rank < $1.rank }) { return step(first) }

        let even = waterOpen ? input.water.flatMap { evenWater($0, input) } : nil
        let coming = offered.min(by: isEarlier)
        if waterOpen, !input.skipped.contains("water"), even != nil || coming == nil {
            return .step(Step(id: "water", minute: input.minute, isDue: true, kind: .water(evenML: even)))
        }
        if let coming { return step(coming) }
        return open.isEmpty && !waterOpen && hasLogged(input) ? .allDone : nil
    }

    /// How many things the card asked for on a day that is done, each counted the way the card asks for it: a meal,
    /// the supplements of one time, a workout, the water.
    static func steps(_ input: Input) -> Int {
        let answered = MealBlocks.answered(on: input.day, ownerID: input.ownerID, data: input.data)
        // A first snack was never asked for, but from the moment it is eaten it counts as a habit.
        var before = input.data
        before.loggedMeals.removeAll { $0.localDate == input.day }
        return MealBlocks.asked(on: input.day, ownerID: input.ownerID, data: before, plan: input.plan).filter { answered.contains($0.kind) }.count
            + SupplementGroup.all(ownerID: input.ownerID, data: input.data, trains: input.trains).count
            + input.finishedWorkouts + (input.water == nil ? 0 : 1)
    }

    /// The day the person joined, until the first thing is logged.
    static func isFirstStep(_ input: Input) -> Bool {
        input.data.profile?.baselineDate == input.day && !hasLogged(input)
    }

    /// A day that asked for nothing is not a day on which everything was logged.
    private static func hasLogged(_ input: Input) -> Bool {
        let (data, owner, day) = (input.data, input.ownerID, input.day)
        return (input.water?.intakeML ?? 0) > 0
            || !MealBlocks.answered(on: day, ownerID: owner, data: data).isEmpty
            || data.supplementLogs.contains { $0.userID == owner && $0.date == day }
            || data.workoutSessions.contains { $0.userID == owner && $0.date == day && $0.completed }
    }

    private static func isEarlier(_ left: Candidate, _ right: Candidate) -> Bool {
        left.minute == right.minute ? left.id < right.id : left.minute < right.minute
    }

    // MARK: - What a person asks for by its name

    /// One meal as the card would offer it, also before and after its time.
    static func meal(_ kind: String, _ input: Input) -> Step? {
        MealBlocks.normalized(input.data.settings?.addons["meal_blocks"]).first { $0.kind == kind }.map {
            Step(id: "meal:\(kind)", minute: DayClock.minutes($0.time) ?? 0, isDue: true, kind: .meal($0, offer(kind, input)))
        }
    }

    /// The meal of this hour. Once it is logged, an hour early is already the next one. Nobody has eaten before the
    /// first, so that one counts three hours early. At night there is none.
    static func mealNow(_ input: Input) -> String? {
        let meals = MealBlocks.asked(on: input.day, ownerID: input.ownerID, data: input.data, plan: input.plan)
            .map { (kind: $0.kind, start: DayClock.minutes($0.time) ?? 0) }
        let begun = meals.last { $0.start <= input.minute }
        if let begun, !MealBlocks.answered(on: input.day, ownerID: input.ownerID, data: input.data).contains(begun.kind) { return begun.kind }
        if let next = meals.first(where: { $0.start > input.minute }), next.start - input.minute <= (begun == nil ? 180 : 60) { return next.kind }
        return begun?.kind
    }

    /// Every supplement whose time it is, as one step, because the order names none of them. Empty once they are taken.
    static func supplementsNow(_ input: Input) -> Step? {
        let due = SupplementGroup.all(ownerID: input.ownerID, data: input.data, trains: input.trains)
            .filter { $0.minute <= input.minute && input.minute < end(of: $0) }
            .sorted { ($0.minute, $0.label) < ($1.minute, $1.label) }
        guard let last = due.last else { return nil }
        let taken = taken(input), open = due.flatMap(\.items).filter { !taken.contains($0.id) }
        return Step(id: "supplements", minute: last.minute, isDue: true, kind: .supplements(label: last.label, open: open))
    }

    static func workoutNow(_ input: Input) -> Step? {
        workouts(input).first.map { Step(id: $0.id, minute: $0.minute, isDue: true, kind: $0.kind) }
    }

    // MARK: - Meals

    private static func offer(_ kind: String, _ input: Input) -> MealOffer {
        let planned = input.planned.filter { MealBlocks.kind(for: $0.source) == kind }
        if let plan = planned.min(by: { $0.source.time < $1.source.time }) { return .planned(plan) }
        return UsualMeal.suggestions(block: kind, on: input.day, ownerID: input.ownerID, data: input.data, plan: input.plan, limit: 1)
            .first.map(MealOffer.usual) ?? .unknown
    }

    private static func meals(_ input: Input) -> [Candidate] {
        let done = MealBlocks.answered(on: input.day, ownerID: input.ownerID, data: input.data)
        let meals = MealBlocks.asked(on: input.day, ownerID: input.ownerID, data: input.data, plan: input.plan)
            .map { (block: $0, offer: offer($0.kind, input)) }
        let leavesFoodOut = leavesFoodOut(input)
        return meals.filter { !done.contains($0.block.kind) && !($0.offer == .unknown && leavesFoodOut) }.map { block, offer in
            let start = DayClock.minutes(block.time) ?? 0
            return Candidate(
                id: "meal:\(block.kind)", minute: start,
                until: meals.compactMap { DayClock.minutes($0.block.time) }.filter { $0 > start }.min() ?? 1_440,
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
        let taken = taken(input)
        return SupplementGroup.all(ownerID: input.ownerID, data: input.data, trains: input.trains).compactMap { group in
            let open = group.items.filter { !taken.contains($0.id) }
            guard !open.isEmpty else { return nil }
            return Candidate(id: ["supplements", String(group.minute), group.label].joined(separator: ":"), minute: group.minute,
                             until: end(of: group), kind: .supplements(label: group.label, open: open))
        }
    }

    /// Nobody is asked about the morning's supplements in the evening.
    private static func end(of group: SupplementGroup) -> Int { group.isLoose ? 1_440 : group.minute + 360 }

    private static func taken(_ input: Input) -> Set<UUID> {
        Set(input.data.supplementLogs.lazy.filter { $0.userID == input.ownerID && $0.date == input.day }.map(\.supplementID))
    }

    private static func workouts(_ input: Input) -> [Candidate] {
        guard let first = input.workouts.first(where: { !input.skipped.contains("workout:\($0)") }) ?? input.workouts.first
        else { return [] }
        return [Candidate(id: "workout:\(first)", minute: DayClock.trainingMinute(input.data), kind: .workout(first))]
    }

    // MARK: - Water

    /// What an even spread of the goal would hold by now, once the person is at least one glass behind it.
    private static func evenWater(_ water: Water, _ input: Input) -> Int? {
        let waking = DayClock.waking(ownerID: input.ownerID, data: input.data)
        let share = Double(input.minute - waking.lowerBound) / Double(waking.upperBound - waking.lowerBound)
        let even = Int(Double(water.targetML) * min(1, max(0, share)))
        let behind = even - water.intakeML
        return behind > 0 && behind >= min(water.glassML, water.targetML - water.intakeML) ? even : nil
    }
}
