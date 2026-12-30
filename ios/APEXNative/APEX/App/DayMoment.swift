import Foundation

extension AppSession {
    /// What the Next card works with today. The card and the day moment both ask here, so they never disagree.
    func nextStepInput(now: Date = .now) -> NextStep.Input? {
        guard let ownerID = data.profile?.userID else { return nil }
        let day = data.accountDay(at: now), date = data.accountCalendarDate(at: now)
        let sessions = dailyTrainingSessions(on: day)
        let offersWater = data.settings?.addons["simple_next_card_water"]?.boolValue != false
        return NextStep.Input(
            data: data, ownerID: ownerID, day: day, minute: NextStep.minute(at: now, in: data),
            planned: plannedMeals(on: day), plan: planMenu,
            workouts: sessions.filter { $0.completedSessionID == nil }.map(\.id),
            finishedWorkouts: sessions.filter { $0.completedSessionID != nil }.count,
            trains: trains(on: day),
            water: offersWater ? NextStep.Water(
                intakeML: hydrationIntakeML(on: date), targetML: hydrationTargetResolution(on: date).targetML,
                glassML: waterGlass?.amountML ?? 250
            ) : nil,
            skipped: NextStep.skipped(on: day, ownerID: ownerID, defaults: defaults)
        )
    }

    /// The switch "Show the Next card", which also counts outside the app.
    var showsNextCard: Bool { data.settings?.addons["simple_show_next_card"]?.boolValue != false }

    /// The switch "Confirmation haptics" of the water settings, on until the person says otherwise.
    var confirmsDrinks: Bool { hydrationPreferences?.confirmationHaptics ?? true }

    /// The person's own button for plain water. The Next card offers its amount.
    var waterGlass: HydrationPreset? { hydrationPresets.first { $0.kind == .water } }

    /// Runs a save and notices when it was the one that completed the account's day.
    func countingTheDay<T>(_ save: () async throws -> T) async rethrows -> T {
        let open = openDay()
        let result = try await save()
        if let open, accountOperationIsCurrent(open.operation), let input = nextStepInput(), input.day == open.day,
           NextStep.current(input) == .allDone, NextStep.steps(input) > 0, !skippedAWorkout(on: input.day, ownerID: input.ownerID) {
            dayMoment = Celebration.moment([.day(input.day, steps: NextStep.steps(input))],
                                           shown: Celebration.shown(ownerID: input.ownerID, defaults: defaults))
        }
        return result
    }

    /// A workout saved with every set skipped closes its step, but its day is not praised for something nobody did.
    private func skippedAWorkout(on day: String, ownerID: UUID) -> Bool {
        let skipped = Celebration.skippedThroughout(data.workoutLogs, owner: ownerID)
        return data.workoutSessions.contains { $0.userID == ownerID && $0.date == day && $0.completed && skipped.contains($0.id) }
    }

    /// Today while something is still open on it, or nil where no moment can come: only the Next card plays one.
    private func openDay() -> (day: String, operation: AccountOperationLease)? {
        guard interfaceMode == .simple, showsNextCard,
              let operation = accountOperationLease(),
              !Celebration.shown(ownerID: operation.ownerID, defaults: defaults)
                .contains(Celebration.Event.day(data.accountDay(), steps: 0).id),
              let input = nextStepInput(), NextStep.current(input) != .allDone else { return nil }
        return (input.day, operation)
    }
}
