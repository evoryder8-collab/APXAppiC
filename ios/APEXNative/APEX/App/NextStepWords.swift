import Foundation

/// What a step says, the same on the Next card, on the Watch and from Siri.
struct StepWords {
    var eyebrow: String
    var title: String
    /// The name of one dish is never cut. A list of foods may be.
    var isDish = false
    var detail: String?
    /// The yes. Nil only on the card's last face.
    var primary: String?
    var secondary: String?
}

struct StepWorkout {
    let day: ProgramDay
    let exercises: [Exercise]
    let isStarted: Bool
}

extension AppSession {
    func stepWorkout(_ step: NextStep.Step, on day: String) -> StepWorkout? {
        guard case .workout(let id) = step.kind else { return nil }
        return dailyTrainingSessions(on: day).first { $0.id == id }.map {
            StepWorkout(day: $0.day, exercises: workoutExercises(for: id, lite: $0.resumeLite ?? false, on: day),
                        isStarted: $0.resumeLite != nil)
        }
    }

    /// What one tap would save, exactly as the words say it. Nil for a step that needs the app.
    func offer(of step: NextStep.Step, on day: String) -> ReminderTopic.Subject? {
        switch step.kind {
        case .meal(let block, .usual(let suggestion)): .meal(day: day, kind: block.kind, usual: suggestion.offer)
        case .meal(let block, .planned(let meal)): .plannedMeal(day: day, kind: block.kind, id: meal.id)
        case .supplements(_, let open): .supplements(
            day: day, slot: MealReminders.Slot(day: day, minute: step.minute, subject: .supplements([])).key, ids: open.map(\.id)
        )
        case .water: .water(day: day, amountML: glassML, id: UUID())
        case .meal(_, .unknown), .workout: nil
        }
    }

    var glassML: Int { waterGlass?.amountML ?? 250 }

    /// What is saved, in a few words: the meal with its calories, the supplements by name, the glass.
    func summary(of step: NextStep.Step, language: LanguageState = .shared) -> String {
        func meal(_ block: MealBlocks.Block, kcal: Int) -> String {
            "\(language.text(block.label)) · \(language.format("%d kcal", kcal).unbroken)"
        }
        return switch step.kind {
        case .meal(let block, .usual(let suggestion)): meal(block, kcal: Int(suggestion.kcal.rounded()))
        case .meal(let block, .planned(let planned)): meal(block, kcal: planned.kcal)
        case .meal(let block, .unknown): language.text(block.label)
        case .supplements(_, let open): language.list(open.map { language.text($0.name) })
        case .water: "\(language.text("Water")) · \(language.format("%d ml", glassML).unbroken)"
        case .workout: language.text("Today’s workout")
        }
    }

    func words(for step: NextStep.Step, on day: String, workout: StepWorkout?, language: LanguageState = .shared) -> StepWords {
        var words: StepWords
        switch step.kind {
        case .meal(let block, let offer): words = self.words(for: block, offer, on: day, language)
        case .supplements(let label, let open):
            words = StepWords(
                eyebrow: "\(language.text("Supplements")) · \(language.text(label))",
                title: language.list(open.map { language.text($0.name) }),
                detail: open.count == 1 ? SupplementCatalogue.localizedDose(open[0].dose, language: language)
                    : language.format("%d supplements", open.count),
                primary: language.text("Taken"), secondary: language.text("Open")
            )
        case .workout:
            let exercises = workout?.exercises ?? []
            let minutes = workout.map { $0.day.estimatedMinutes > 0 ? $0.day.estimatedMinutes : SimpleHomeLogic.estimatedMinutes($0.exercises) } ?? 0
            words = StepWords(
                eyebrow: language.text("Today’s workout"),
                title: language.text(workout?.day.name ?? "Training"),
                detail: [
                    exercises.count == 1 ? language.format("~%d min · 1 exercise", minutes)
                        : exercises.isEmpty ? language.format("~%d min", minutes)
                        : language.format("~%d min · %d exercises", minutes, exercises.count),
                    exercises.map { language.text($0.name) }.joined(separator: ", "),
                ].filter { !$0.isEmpty }.joined(separator: "\n"),
                primary: language.text(workout?.isStarted == true ? "Continue" : "Start"), secondary: language.text("Preview training")
            )
        case .water(let evenML):
            let date = ISO8601DateFormatter.apexDateOnly.date(from: day) ?? data.accountCalendarDate()
            let intake = Double(hydrationIntakeML(on: date)) / 1_000
            let target = Double(hydrationTargetResolution(on: date).targetML) / 1_000
            words = StepWords(
                eyebrow: language.text(evenML == nil ? "Water" : "Time for some water"),
                title: language.format("%.2f of %.2f L", intake, target),
                detail: evenML.map { language.format("Spread evenly over the day, it would be %.2f L by now.", Double($0) / 1_000) },
                primary: "+ " + language.format("%d ml", glassML).unbroken, secondary: language.text("Custom amount")
            )
        }
        if !step.isDue { words.eyebrow = announced(words.eyebrow, at: step.clock, language) }
        return words
    }

    private func announced(_ eyebrow: String, at clock: String, _ language: LanguageState) -> String {
        "\(language.format("Next at %@", clock)) · \(eyebrow)"
    }

    private func words(
        for block: MealBlocks.Block, _ offer: NextStep.MealOffer, on day: String, _ language: LanguageState
    ) -> StepWords {
        let name = language.text(block.label)
        var words = StepWords(eyebrow: name, title: name)
        switch offer {
        case .usual(let suggestion):
            words.eyebrow = if case .usual = suggestion.basis { language.text(block.usualTitle) }
                else { "\(name) · \(suggestion.reason(on: day, language: language))" }
            words.isDish = suggestion.planned != nil
            words.title = words.isDish ? suggestion.name
                : language.list(suggestion.items.foodNames(in: data.foods, language: language.language))
            words.detail = language.format("%d kcal", Int(suggestion.kcal.rounded()))
        case .planned(let meal):
            words.eyebrow = "\(language.text("Planned meal")) · \(name)"
            words.title = language.text(meal.source.foods.isEmpty ? meal.source.name : meal.source.foods)
            words.detail = language.format("%d kcal", meal.kcal)
            // A plan names its meal in words, without foods that could be changed.
            words.primary = language.text("Yes, log it")
            words.secondary = language.text("Log something else")
            return words
        case .unknown:
            words.eyebrow = language.text("Next meal")
            words.detail = language.text("Log it once and next time it takes one tap.")
            words.primary = language.text(block.logTitle)
            return words
        }
        words.primary = language.text("Yes, log it")
        words.secondary = language.text("Change")
        return words
    }
}

extension AppSession {
    /// The rest of today for places outside the app. Nil when the person switched the Next card off.
    func nextStepDay(now: Date = .now, language: LanguageState = .shared) -> NextStepDay? {
        guard showsNextCard, let input = nextStepInput(now: now) else { return nil }
        let calendar = data.accountCalendar, midnight = calendar.startOfDay(for: now)
        guard let until = calendar.date(byAdding: .day, value: 1, to: midnight) else { return nil }
        return NextStepDay(ownerID: input.ownerID, day: input.day, until: until, moments: NextStep.restOfDay(input).map { minute, outcome in
            let from = minute == input.minute ? now
                : calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: midnight) ?? until
            return moment(outcome, from: from, on: input.day, ownerID: input.ownerID, language: language)
        })
    }

    private func moment(
        _ outcome: NextStep.Outcome?, from: Date, on day: String, ownerID: UUID, language: LanguageState
    ) -> NextStepDay.Moment {
        guard case .step(let step) = outcome else {
            // Steps that were put off or missed are not "logged", so that day says nothing.
            guard outcome != nil else {
                return NextStepDay.Moment(from: from, kind: .nothing, isDue: true, eyebrow: "", title: "", detail: nil, yes: nil, offer: nil)
            }
            return NextStepDay.Moment(
                from: from, kind: .done, isDue: true, eyebrow: language.text("Routine complete"),
                title: language.text("Everything essential is logged"), detail: nil, yes: nil, offer: nil
            )
        }
        let words = words(for: step, on: day, workout: stepWorkout(step, on: day), language: language)
        let offer = offer(of: step, on: day).map { ReminderTopic(ownerID: ownerID, subject: $0).data }
        let kind: NextStepDay.Kind = switch step.kind {
        case .meal: .meal
        case .supplements: .supplements
        case .workout: .workout
        case .water: .water
        }
        var moment = NextStepDay.Moment(
            from: from, kind: kind, isDue: step.isDue, eyebrow: words.eyebrow, title: words.title, detail: words.detail,
            yes: offer == nil ? nil : words.primary, offer: offer
        )
        moment.early = step.isDue ? announced(words.eyebrow, at: step.clock, language) : nil
        switch step.kind {
        case .meal(let block, _): moment.block = block.kind
        case .supplements(_, let open): moment.supplementIDs = open.map(\.id)
        case .water: moment.amountML = glassML
        case .workout: break
        }
        return moment
    }
}

extension NextStep.Step {
    var clock: String { String(format: "%02d:%02d", minute / 60, minute % 60) }
}

extension LanguageState {
    func list(_ names: [String]) -> String { names.formatted(.list(type: .and).locale(language.locale)) }
}

private extension MealBlocks.Block {
    var usualTitle: String {
        switch kind {
        case "breakfast": "Your usual breakfast"
        case "lunch": "Your usual lunch"
        case "dinner": "Your usual dinner"
        case "snack": "Your usual snack"
        default: "Your usual evening recovery"
        }
    }

    var logTitle: String {
        switch kind {
        case "breakfast": "Log breakfast"
        case "lunch": "Log lunch"
        case "dinner": "Log dinner"
        default: "Log meal"
        }
    }
}
