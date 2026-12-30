import Foundation

/// What a person can ask for by voice, in the Shortcuts app or with the Action button.
enum StepOrder: Hashable, Sendable {
    /// Nil asks for the meal of this hour.
    case meal(String?)
    case water, supplements, nextStep, workout
}

struct StepAnswer: Equatable, Sendable {
    var words: String
    /// The place waits in `reminderVisit` and the app has to come to the front.
    var opensApp = false
}

struct OrderRefusal: Error, Equatable {
    /// An English sentence of the tables.
    let reason: String
}

extension AppSession {
    func answer(_ order: StepOrder, language: LanguageState) async -> StepAnswer {
        // A workout is planned on this phone and nothing is saved, so it does not wait for the server.
        await loadForAnswer(newest: order != .workout)
        return await answerLoaded(order, language: language)
    }

    /// The order is the yes, and nobody sees a screen. So the answer names what was saved, or says why nothing was.
    func answerLoaded(
        _ order: StepOrder, now: Date = .now, centre: NudgeCenter = .shared, language: LanguageState
    ) async -> StepAnswer {
        func nothing(_ why: String) -> StepAnswer {
            StepAnswer(words: order == .workout ? language.text(why) : language.text("Nothing was saved.") + " " + language.text(why))
        }
        let operation: AccountOperationLease
        switch operationForOrder() {
        case .success(let lease): operation = lease
        case .failure(let refusal): return nothing(refusal.reason)
        }
        guard let input = nextStepInput(now: now) else { return nothing("Your account is not set up yet.") }

        let step: NextStep.Step
        switch order {
        case .meal(let kind):
            guard let kind = kind ?? NextStep.mealNow(input), let meal = NextStep.meal(kind, input) else { return nothing("No meal is due right now.") }
            // Also a meal of its own, for which there is no usual one to offer.
            guard !MealBlocks.answered(on: input.day, ownerID: input.ownerID, data: data).contains(kind) else { return alreadyLogged(meal, language) }
            step = meal
        case .water:
            step = NextStep.Step(id: "water", minute: input.minute, isDue: true, kind: .water(evenML: nil))
        case .supplements:
            guard let due = NextStep.supplementsNow(input) else { return nothing("No supplements are due right now.") }
            step = due
        case .workout:
            guard let workout = NextStep.workoutNow(input) else {
                return nothing(input.finishedWorkouts > 0 ? "Today’s workout is done." : "No workout is planned for today.")
            }
            step = workout
        case .nextStep:
            guard showsNextCard else { return nothing("The Next card is switched off in FITR MAX.") }
            switch NextStep.current(input) {
            case .step(let due) where due.isDue: step = due
            // Nobody sees what a press would log, so a meal that is still to come stays open.
            case .step(let coming):
                return StepAnswer(words: "\(language.text("There is nothing to log right now.")) \(language.format("Next at %@", coming.clock)): \(name(of: coming, language))")
            case .allDone: return StepAnswer(words: language.text("Everything essential is logged"))
            case nil: return StepAnswer(words: language.text("There is nothing to log right now."))
            }
        }
        guard let offer = offer(of: step, on: input.day) else { return open(step, on: input.day, ownerID: operation.ownerID, language) }
        return await save(step, offer, on: input.day, operation: operation, centre: centre, language)
    }

    private func save(
        _ step: NextStep.Step, _ offer: ReminderTopic.Subject, on day: String, operation: AccountOperationLease,
        centre: NudgeCenter, _ language: LanguageState
    ) async -> StepAnswer {
        // Read first: a saved meal can change what the foods of the next one are.
        let words = words(for: step, on: day, workout: nil, language: language), name = name(of: step, language)
        let topic = ReminderTopic(ownerID: operation.ownerID, subject: offer), what = summary(of: step)
        do {
            let saved = try await countingTheDay {
                try await saveReminderAnswer(topic, with: offer.yes, body: what, operation: operation)
            }
            guard let saved, saved.subject != offer else { return alreadyLogged(step, language) }
            await centre.readPermission(ownerID: operation.ownerID)
            if centre.authorised, accountOperationIsCurrent(operation) {
                await centre.post(title: self.name(of: step, .shared), body: saved.body,
                                  topic: ReminderTopic(ownerID: operation.ownerID, subject: saved.subject))
            }
            let said = switch step.kind {
            case .supplements: language.format("Taken: %@", words.title)
            case .water: language.format("Logged: %@", "\(name), \(language.format("%d ml", glassML))")
            case .meal(_, .usual(let meal)) where meal.planned != nil:
                language.format("Logged from your plan: %@", [name, words.title, words.detail ?? ""].joined(separator: ", "))
            default: language.format("Logged: %@", [name, words.title, words.detail ?? ""].reduce(into: [String]()) {
                    if !$1.isEmpty, !$0.contains($1) { $0.append($1) }
                }.joined(separator: ", "))
            }
            return StepAnswer(words: said)
        } catch {
            return StepAnswer(words: language.text("That could not be saved. Please try again."))
        }
    }

    /// A workout and a meal nobody knows need the app. The place waits there until nothing else is open.
    private func open(_ step: NextStep.Step, on day: String, ownerID: UUID, _ language: LanguageState) -> StepAnswer {
        let subject: ReminderTopic.Subject, words: String
        switch step.kind {
        case .workout(let id):
            let title = self.words(for: step, on: day, workout: stepWorkout(step, on: day), language: language).title
            (subject, words) = (.workout(day: day, id: id), "\(name(of: step, language)): \(title)")
        case .meal(let block, _):
            subject = .meal(day: day, kind: block.kind, usual: nil)
            words = [language.text("Nothing was saved."), language.text("Your usual meal is not known yet. Log it once in FITR MAX.")].joined(separator: " ")
        case .supplements, .water: return StepAnswer(words: language.text("That could not be saved. Please try again."))
        }
        reminderVisit = ReminderTopic(ownerID: ownerID, subject: subject)
        return StepAnswer(words: words, opensApp: true)
    }

    private func alreadyLogged(_ step: NextStep.Step, _ language: LanguageState) -> StepAnswer {
        StepAnswer(words: "\(name(of: step, language)): \(language.text("Already logged. Nothing was added."))")
    }

    private func name(of step: NextStep.Step, _ language: LanguageState) -> String {
        switch step.kind {
        case .meal(let block, _): language.text(block.label)
        case .supplements: language.text("Supplements")
        case .water: language.text("Water")
        case .workout: language.text("Today’s workout")
        }
    }
}
