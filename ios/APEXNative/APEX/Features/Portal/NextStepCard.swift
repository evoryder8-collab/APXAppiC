import SwiftUI

/// Offers the one step that is due now. The person says yes with one tap, changes it, or puts it off.
struct NextStepCard: View {
    struct Workout {
        let day: ProgramDay
        let exercises: [Exercise]
        let isStarted: Bool
    }

    enum Opening {
        case meal(MealComposerRequest)
        case supplements
        case workout(UUID)
        case workoutPreview(UUID)
        case water
        case progress
    }

    /// What was just saved, and how to take exactly that back.
    private struct Receipt {
        let id = UUID()
        let what: String
        let undo: (AccountOperationLease) async throws -> Void
    }

    private struct Face {
        var eyebrow: String
        var icon: String
        var color: Color
        var title: String
        var detail: String?
        var primary: String?
        var secondary: String?
    }

    private struct Inputs: Equatable {
        let revision: UInt64
        let isToday: Bool
    }

    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var outcome: NextStep.Outcome?
    @State private var workout: Workout?
    @State private var receipt: Receipt?
    @State private var failure: String?
    @State private var isBusy = false

    let date: Date
    /// Both are asked for only when the step is worked out again, not each time the page is drawn.
    let planned: () -> [AdaptiveMeal]
    let workouts: () -> [Workout]
    let open: (Opening) -> Void

    private var day: String { date.apexDateKey }
    private var isToday: Bool { day == session.data.accountDay() }
    private var glass: HydrationPreset? { session.hydrationPresets.first { $0.kind == .water } }
    private var glassML: Int { glass?.amountML ?? 250 }

    var body: some View {
        VStack(spacing: 0) {
            if receipt != nil || outcome != nil {
                GlassCard(radius: 31, padding: 18) {
                    ZStack(alignment: .topLeading) {
                        content.id(faceID).transition(.opacity)
                    }
                    .animation(.easeOut(duration: 0.2), value: faceID)
                }
                .padding(.bottom, 15)
                .transition(.opacity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("next-card")
            }
        }
        .onChange(of: Inputs(revision: session.dataRevision, isToday: isToday), initial: true) { refresh() }
        .task {
            // The hour decides what is due, so the step is worked out again with every new minute.
            while !Task.isCancelled {
                let second = Calendar.current.component(.second, from: .now)
                do { try await Task.sleep(for: .seconds(60 - second)) } catch { return }
                refresh()
            }
        }
        .task(id: receipt?.id) {
            guard receipt != nil else { return }
            // VoiceOver needs time to read the result and to reach Undo.
            do { try await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 20 : 6)) } catch { return }
            animate { receipt = nil }
        }
    }

    private var faceID: String {
        if let receipt { return receipt.id.uuidString }
        if case .step(let step) = outcome { return step.id }
        return "done"
    }

    @ViewBuilder
    private var content: some View {
        if let receipt {
            saved(receipt)
        } else if case .step(let step) = outcome {
            offer(step)
        } else {
            done
        }
    }

    // MARK: - The three faces of the card

    private func offer(_ step: NextStep.Step) -> some View {
        let face = face(of: step)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                words(face)
                Button { putOff(step) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, -10)
                .padding(.trailing, -10)
                .accessibilityLabel(language.text("Not now"))
                .accessibilityIdentifier("next-card-not-now")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { buttons(step, face, isStacked: false) }
                VStack(spacing: 9) { buttons(step, face, isStacked: true) }
            }
            .disabled(isBusy)
            if let failure {
                Text(failure)
                    .font(APEXFont.body(13, weight: .semibold))
                    .foregroundStyle(APEXColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("next-card-failure")
            }
        }
    }

    private func words(_ face: Face) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            StackingRow(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: face.icon).foregroundStyle(face.color).accessibilityHidden(true)
                Text(face.eyebrow).foregroundStyle(APEXColor.secondaryInk)
            }
            .font(APEXFont.body(13, weight: .semibold))
            Text(face.title)
                .font(APEXFont.display(21, cap: 37))
                .foregroundStyle(APEXColor.ink)
                .lineLimit(textSize.isAccessibilitySize ? nil : 2)
            if let detail = face.detail {
                Text(detail)
                    .font(APEXFont.body(14, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .lineLimit(textSize.isAccessibilitySize ? nil : 3)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("next-card-words")
    }

    @ViewBuilder
    private func buttons(_ step: NextStep.Step, _ face: Face, isStacked: Bool) -> some View {
        if let primary = face.primary {
            let button = Button(primary) { accept(step) }.accessibilityIdentifier("next-card-yes")
            // The colour says "now". A step that is still to come can be taken early, but does not ask for it.
            if step.isDue {
                button.buttonStyle(APEXPrimaryButtonStyle(color: face.color))
            } else {
                button.buttonStyle(QuietButtonStyle())
            }
        }
        if let secondary = face.secondary {
            Button(secondary) { change(step) }
                .buttonStyle(QuietButtonStyle())
                .fixedSize(horizontal: !isStacked, vertical: false)
                .accessibilityIdentifier("next-card-change")
        }
    }

    private func saved(_ receipt: Receipt) -> some View {
        StackingRow(spacing: 12, from: .xxxLarge) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(APEXColor.green)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text("Saved")).font(APEXFont.display(18, cap: 37)).foregroundStyle(APEXColor.ink)
                    Text(receipt.what)
                        .font(APEXFont.body(14, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                    if let failure {
                        Text(failure).font(APEXFont.body(13, weight: .semibold)).foregroundStyle(APEXColor.danger)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("next-card-saved")
            Button(language.text("Undo")) { undo(receipt) }
                .buttonStyle(QuietButtonStyle())
                .fixedSize(horizontal: textSize < .xxxLarge, vertical: false)
                .disabled(isBusy)
                .accessibilityIdentifier("next-card-undo")
        }
    }

    private var done: some View {
        StackingRow(spacing: 12, from: .xxxLarge) {
            words(Face(eyebrow: language.text("Routine complete"), icon: "checkmark.circle.fill", color: APEXColor.green,
                       title: language.text("Everything essential is logged")))
            Button(language.text("View progress")) { open(.progress) }
                .buttonStyle(QuietButtonStyle())
                .fixedSize(horizontal: textSize < .xxxLarge, vertical: false)
        }
    }

    // MARK: - What the card says

    private func face(of step: NextStep.Step) -> Face {
        var face: Face
        switch step.kind {
        case .meal(let block, let offer): face = meal(block, offer)
        case .supplements(let label, let open):
            face = Face(
                eyebrow: "\(language.text("Supplements")) · \(language.text(label))", icon: "sparkles", color: APEXColor.violet,
                title: list(open.map { language.text($0.name) }),
                detail: open.count == 1 ? SupplementCatalogue.localizedDose(open[0].dose, language: language)
                    : language.format("%d supplements", open.count),
                primary: language.text("Taken"), secondary: language.text("Open")
            )
        case .workout:
            let exercises = workout?.exercises ?? []
            let minutes = workout.map { $0.day.estimatedMinutes > 0 ? $0.day.estimatedMinutes : SimpleHomeLogic.estimatedMinutes($0.exercises) } ?? 0
            face = Face(
                eyebrow: language.text("Today’s workout"), icon: "figure.strengthtraining.traditional", color: APEXColor.teal,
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
            let intake = Double(session.hydrationIntakeML(on: date)) / 1_000
            let target = Double(session.hydrationTargetResolution(on: date).targetML) / 1_000
            face = Face(
                eyebrow: language.text(evenML == nil ? "Water" : "Time for some water"), icon: "drop.fill", color: APEXColor.cyan,
                title: language.format("%.2f of %.2f L", intake, target),
                detail: evenML.map { language.format("Spread evenly over the day, it would be %.2f L by now.", Double($0) / 1_000) },
                primary: "+ " + language.format("%d ml", glassML).unbroken, secondary: language.text("Custom amount")
            )
        }
        if !step.isDue {
            let clock = String(format: "%02d:%02d", step.minute / 60, step.minute % 60)
            face.eyebrow = "\(language.format("Next at %@", clock)) · \(face.eyebrow)"
        }
        return face
    }

    private func meal(_ block: MealBlocks.Block, _ offer: NextStep.MealOffer) -> Face {
        let name = language.text(block.label)
        var face = Face(eyebrow: name, icon: "fork.knife", color: APEXColor.amber, title: name)
        switch offer {
        case .usual(let suggestion):
            face.eyebrow = switch suggestion.basis {
            case .usual: language.text(block.usualTitle)
            case .last(let day):
                "\(name) · \(language.text(day == APEXDateMath.adding(days: -1, to: self.day) ? "Same as yesterday" : "Same as last time"))"
            }
            face.title = list(suggestion.items.foodNames(in: session.data.foods, language: language.language))
            face.detail = language.format("%d kcal", Int(suggestion.kcal.rounded()))
        case .planned(let meal):
            face.eyebrow = "\(language.text("Planned meal")) · \(name)"
            face.title = language.text(meal.source.foods.isEmpty ? meal.source.name : meal.source.foods)
            face.detail = language.format("%d kcal", meal.kcal)
        case .unknown:
            face.eyebrow = language.text("Next meal")
            face.detail = language.text("Log it once and next time it takes one tap.")
            face.primary = language.text(block.logTitle)
            return face
        }
        face.primary = language.text("Yes, log it")
        face.secondary = language.text("Change")
        return face
    }

    private func list(_ names: [String]) -> String {
        names.formatted(.list(type: .and).locale(language.language.locale))
    }

    // MARK: - What the buttons do

    private func animate(_ update: () -> Void) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3), update)
    }

    private func refresh() {
        guard !isBusy else { return }
        guard isToday, let ownerID = session.data.profile?.userID else {
            if outcome != nil { animate { outcome = nil } }
            return
        }
        let addons = session.data.settings?.addons
        let sessions = workouts()
        let now = Date.now
        let next = NextStep.current(NextStep.Input(
            data: session.data, ownerID: ownerID, day: day, minute: NextStep.minute(at: now, in: session.data),
            planned: planned(), workouts: sessions.map(\.day.id), trains: session.trains(on: day),
            water: addons?["simple_next_card_water"]?.boolValue == false ? nil : NextStep.Water(
                intakeML: session.hydrationIntakeML(on: date),
                targetML: session.hydrationTargetResolution(on: date).targetML, glassML: glassML
            ),
            skipped: NextStep.skipped(on: day, ownerID: ownerID)
        ))
        var shown: Workout?
        if case .step(let step) = next, case .workout(let id) = step.kind { shown = sessions.first { $0.day.id == id } }
        if stepID(next) != stepID(outcome) { failure = nil }
        if outcome == nil, receipt == nil {
            (outcome, workout) = (next, shown)
        } else {
            animate { (outcome, workout) = (next, shown) }
        }
    }

    private func stepID(_ outcome: NextStep.Outcome?) -> String? {
        if case .step(let step) = outcome { step.id } else { nil }
    }

    private func putOff(_ step: NextStep.Step) {
        guard !isBusy, let ownerID = session.data.profile?.userID else { return }
        NextStep.skip(step.id, on: day, ownerID: ownerID)
        refresh()
    }

    private func change(_ step: NextStep.Step) {
        switch step.kind {
        case .meal(let block, .usual(let suggestion)):
            let draft = UsualMeal.draft(suggestion, on: day, now: .now, data: session.data)
            open(.meal(.create(date: date, slot: block.kind, name: suggestion.name, finishedAt: draft.finishedAt,
                               startingItems: suggestion.items)))
        case .meal(let block, _):
            open(.meal(.create(date: date, slot: block.kind, name: language.text(block.label))))
        case .supplements: open(.supplements)
        case .workout(let id): open(.workoutPreview(id))
        case .water: open(.water)
        }
    }

    private func accept(_ step: NextStep.Step) {
        switch step.kind {
        case .meal(_, .unknown): change(step)
        case .workout(let id): open(.workout(id))
        default: save(step)
        }
    }

    private func save(_ step: NextStep.Step) {
        // The day the card shows may have ended since it was drawn.
        guard !isBusy, isToday, let operation = session.accountOperationLease() else { return refresh() }
        isBusy = true
        failure = nil
        Task {
            do {
                let result = try await write(step, operation: operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                isBusy = false
                animate { receipt = result }
                refresh()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UIAccessibility.post(notification: .announcement, argument: "\(language.text("Saved")). \(result.what)")
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                fail("That could not be saved. Please try again.")
            }
        }
    }

    private func undo(_ receipt: Receipt) {
        guard !isBusy, let operation = session.accountOperationLease() else { return }
        isBusy = true
        failure = nil
        Task {
            do {
                try await receipt.undo(operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                isBusy = false
                animate { self.receipt = nil }
                refresh()
                UIAccessibility.post(notification: .announcement, argument: language.format("%@ removed", receipt.what))
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                fail("That could not be undone. Please try again.")
            }
        }
    }

    private func fail(_ sentence: String) {
        isBusy = false
        refresh()
        let message = language.text(sentence)
        animate { failure = message }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    /// Saves the step and returns what was saved. Nothing that is already there is written or cleared.
    private func write(_ step: NextStep.Step, operation: AccountOperationLease) async throws -> Receipt {
        let (session, date, day) = (session, date, day)
        switch step.kind {
        case .meal(let block, .usual(let suggestion)):
            guard let saved = try await session.logUsualMeal(suggestion, on: day, operation: operation) else {
                throw CancellationError()
            }
            return Receipt(what: summary(block, kcal: Int(suggestion.kcal.rounded()))) { operation in
                guard let meal = session.data.loggedMeals.first(where: { $0.id == saved.id }) else { return }
                try await session.deleteLoggedMeal(meal, operation: operation)
            }
        case .meal(let block, .planned(let prescription)):
            func isLogged() -> Bool {
                session.data.mealLogs.contains { $0.date == day && $0.mealID == prescription.id }
                    || session.data.loggedMeals.contains { $0.localDate == day && $0.sourcePlannedMealID == prescription.id }
            }
            if !isLogged() { try await session.togglePlannedMeal(prescription, on: date, operation: operation) }
            return Receipt(what: summary(block, kcal: prescription.kcal)) { operation in
                if isLogged() { try await session.togglePlannedMeal(prescription, on: date, operation: operation) }
            }
        case .supplements(_, let supplements):
            func isTaken(_ supplement: Supplement) -> Bool {
                session.data.supplementLogs.contains { $0.date == day && $0.supplementID == supplement.id }
            }
            let ticked = supplements.filter { !isTaken($0) }
            try await session.toggleSupplementGroup(ticked, on: date, operation: operation)
            return Receipt(what: list(supplements.map { language.text($0.name) })) { operation in
                try await session.toggleSupplementGroup(ticked.filter(isTaken), on: date, operation: operation)
            }
        case .water:
            let (id, amount) = (UUID(), glassML)
            try await session.logHydration(
                amountML: amount, paletteToken: glass?.paletteToken ?? "aqua", iconToken: glass?.iconToken ?? "drop.fill",
                on: date, eventID: id, operation: operation
            )
            return Receipt(what: "\(language.text("Water")) · \(language.format("%d ml", amount).unbroken)") { operation in
                guard let event = session.data.hydrationEvents?.first(where: { $0.id == id }) else { return }
                try await session.deleteHydrationEvent(event, on: date, operation: operation)
            }
        case .meal(_, .unknown), .workout: throw CancellationError()
        }
    }

    private func summary(_ block: MealBlocks.Block, kcal: Int) -> String {
        "\(language.text(block.label)) · \(language.format("%d kcal", kcal).unbroken)"
    }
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

/// The app's quiet glass button, as tall as the primary one it stands beside.
private struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(APEXFont.body(15, weight: .semibold, cap: 40))
            .foregroundStyle(APEXColor.ink)
            .multilineTextAlignment(.center)
            .padding(.vertical, 6)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(.white.opacity(configuration.isPressed ? 0.42 : 0.62), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(.white.opacity(0.85)))
            .opacity(isEnabled ? 1 : 0.5)
    }
}
