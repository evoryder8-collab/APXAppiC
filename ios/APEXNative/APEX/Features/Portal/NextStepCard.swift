import SwiftUI

/// Offers the one step that is due now. The person says yes with one tap, changes it, or puts it off.
struct NextStepCard: View {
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
        let topic: ReminderTopic
    }

    /// One line under the card that saves this meal a tap or a wrong hour.
    private struct Hint {
        let tip: Tip
        let block: MealBlocks.Block
        /// The hour to move the meal to, or the one its reminder would ring at.
        let time: String
    }

    private struct Face {
        var welcome: String?
        let words: StepWords
        let icon: String
        let color: Color
    }

    private struct Inputs: Equatable {
        let revision: UInt64
        let plan: Int
        let isToday: Bool
    }

    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liesUnderPopover) private var liesUnderPopover
    @Environment(\.scenePhase) private var scenePhase
    @State private var language = LanguageState.shared
    @State private var outcome: NextStep.Outcome?
    @State private var workout: StepWorkout?
    @State private var receipt: Receipt?
    @State private var failure: String?
    @State private var isBusy = false
    /// The first day, until something is logged.
    @State private var isFirstStep = false
    @State private var hint: Hint?
    @State private var playing: Celebration.Moment?
    @State private var isInView = true

    let date: Date
    let open: (Opening) -> Void

    private var day: String { date.apexDateKey }
    private var isToday: Bool { day == session.data.accountDay() }

    /// The day's moment, once nothing of this page keeps it from being seen.
    private var ready: Celebration.Moment? {
        outcome == .allDone && receipt == nil && !isBusy && isInView && !liesUnderPopover ? session.dayMoment : nil
    }

    /// A workout, a sheet, an alert or another page lies over the card.
    private var isCovered: Bool {
        liesUnderPopover || session.openWorkoutScreens > 0 || !session.navigationPath.isEmpty
            || UIApplication.shared.somethingIsOpen || UIApplication.shared.applicationState != .active
    }

    /// Long enough to read and to reach a button, longer with VoiceOver.
    private var stay: Duration { .seconds(UIAccessibility.isVoiceOverRunning ? 20 : 6) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // The last face has its room from the first, so the page below stays where it is under a thumb.
                if outcome == .allDone, receipt != nil || playing != nil {
                    GlassCard(radius: 31, padding: 18) { done }.padding(.bottom, 15).hidden()
                }
                if let playing {
                    // A little taller than the last face, which the gap below takes up.
                    CelebrationCard(moment: playing, style: .light)
                        .padding(.bottom, 8)
                        .transition(.opacity)
                } else if receipt != nil || outcome != nil {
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
            if playing == nil, let hint { row(hint) }
        }
        .onGeometryChange(for: Bool.self) { card in
            let middle = card.size.height / 2
            return card.bounds(of: .scrollView).map { $0.minY <= middle && middle <= $0.maxY } ?? true
        } action: { isInView = $0 }
        .onChange(of: Inputs(revision: session.dataRevision, plan: session.planRevision, isToday: isToday), initial: true) { refresh() }
        .task {
            // The hour decides what is due, so the step is worked out again with every new minute.
            while !Task.isCancelled {
                let second = Calendar.current.component(.second, from: .now)
                do { try await Task.sleep(for: .seconds(60 - second)) } catch { return }
                refresh()
            }
        }
        // The time stands still while Undo is on its way.
        .task(id: isBusy ? nil : receipt?.id) {
            guard receipt != nil, !isBusy else { return }
            // VoiceOver needs time to read the result and to reach Undo.
            do { try await Task.sleep(for: stay) } catch { return }
            animate { receipt = nil }
        }
        .task(id: ready?.id) { if ready != nil { await playMoment() } }
        .task(id: playing?.id) {
            guard playing != nil else { return }
            do { try await Task.sleep(for: stay) } catch { return }
            withAnimation(APEXMotion.calm) { playing = nil }
        }
        .task {
            // iOS answers at once, or so late that a new row would move the page under a thumb.
            guard let ownerID = session.data.profile?.userID else { return }
            let asked = ContinuousClock.now
            await NudgeCenter.shared.readPermission(ownerID: ownerID)
            if asked.duration(to: .now) < .milliseconds(300) { chooseHint() }
        }
        .onChange(of: scenePhase) { before, _ in
            guard before == .background else { return }
            refresh()
            chooseHint()
        }
        .onDisappear { playing = nil }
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
            if let welcome = face.welcome {
                Text(welcome)
                    .font(APEXFont.body(16, weight: .bold, cap: 37))
                    .foregroundStyle(APEXColor.ink)
                    .padding(.bottom, 5)
            }
            StackingRow(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: face.icon).foregroundStyle(face.color).accessibilityHidden(true)
                Text(face.words.eyebrow).foregroundStyle(APEXColor.secondaryInk)
            }
            .font(APEXFont.body(13, weight: .semibold))
            Text(face.words.title)
                .font(APEXFont.display(21, cap: 37))
                .foregroundStyle(APEXColor.ink)
                // The names of foods end after two lines. The last face says one whole sentence.
                .lineLimit(textSize.isAccessibilitySize || outcome == .allDone || face.words.isDish ? nil : 2)
            if let detail = face.words.detail {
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
        if let primary = face.words.primary {
            let button = Button(primary) { accept(step) }.accessibilityIdentifier("next-card-yes")
            // The colour says "now". A step that is still to come can be taken early, but does not ask for it.
            if step.isDue {
                button.buttonStyle(APEXPrimaryButtonStyle(color: face.color))
            } else {
                button.buttonStyle(QuietButtonStyle())
            }
        }
        if let secondary = face.words.secondary {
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
                    Text(language.text("Logged")).font(APEXFont.display(18, cap: 37)).foregroundStyle(APEXColor.ink)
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
            words(Face(words: StepWords(eyebrow: language.text("Routine complete"),
                                        title: language.text("Everything essential is logged")),
                       icon: "checkmark.circle.fill", color: APEXColor.green))
            Button(language.text("View progress")) { open(.progress) }
                .buttonStyle(QuietButtonStyle())
                .fixedSize(horizontal: textSize < .xxxLarge, vertical: false)
        }
    }

    private func row(_ hint: Hint) -> some View {
        TipRow(
            text: language.format(hint.block.sentence(for: hint.tip), hint.time, hint.block.time),
            action: (title: hint.tip == .mealTime ? language.format("Move it to %@", hint.time) : language.text("Turn on reminders"),
                     perform: { follow(hint) }),
            topic: hint.tip.topic,
            close: { close(hint) }
        )
        .disabled(isBusy)
        .padding(.bottom, 15)
        .transition(.opacity)
        .onAppear {
            guard let ownerID = session.data.profile?.userID else { return }
            Tip.show(hint.tip, on: day, ownerID: ownerID, defaults: session.defaults)
        }
    }

    // MARK: - What the card says

    private func face(of step: NextStep.Step) -> Face {
        let (icon, color) = switch step.kind {
        case .meal: ("fork.knife", APEXColor.amber)
        case .supplements: ("sparkles", APEXColor.violet)
        case .workout: ("figure.strengthtraining.traditional", APEXColor.teal)
        case .water: ("drop.fill", APEXColor.cyan)
        }
        let welcome = !isFirstStep ? nil : PersonName.given(session.data.profile?.displayName)
            .map { language.format("Welcome, %@. Start with this.", $0) } ?? language.text("Welcome. Start with this.")
        return Face(welcome: welcome, words: session.words(for: step, on: day, workout: workout), icon: icon, color: color)
    }

    // MARK: - What the buttons do

    private func animate(_ update: () -> Void) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3), update)
    }

    private func refresh() {
        guard !isBusy else { return }
        guard isToday, let input = session.nextStepInput(), input.day == day else {
            if outcome != nil { animate { outcome = nil } }
            return
        }
        let next = NextStep.current(input)
        var shown: StepWorkout?
        if case .step(let step) = next { shown = session.stepWorkout(step, on: day) }
        if stepID(next) != stepID(outcome) { failure = nil }
        if next != .allDone {
            // The day is open again: its moment belongs to the save that completes it.
            if session.dayMoment != nil { session.dayMoment = nil }
            if playing != nil { withAnimation(APEXMotion.calm) { playing = nil } }
        }
        let isFirst = NextStep.isFirstStep(input)
        if outcome == nil, receipt == nil {
            (outcome, workout, isFirstStep) = (next, shown, isFirst)
            chooseHint()
        } else {
            animate { (outcome, workout, isFirstStep) = (next, shown, isFirst) }
        }
        if let hint, receipt != nil || !stillHolds(hint) { animate { self.hint = nil } }
    }

    /// The hint names an hour and offers a change. Both can happen elsewhere: on the day line below or in Settings.
    private func stillHolds(_ hint: Hint) -> Bool {
        guard hint.block == meal, let ownerID = session.data.profile?.userID else { return false }
        return hint.tip != .mealReminder || NudgeCenter.shared.remindersWereNeverAsked(ownerID: ownerID)
    }

    /// The meal the card asks for now.
    private var meal: MealBlocks.Block? {
        if case .step(let step) = outcome, case .meal(let block, _) = step.kind { block } else { nil }
    }

    // MARK: - The day's moment and the hint

    /// Waits until the person can see the card. The moment is remembered as it starts: it may be lost, but never comes twice.
    private func playMoment() async {
        while isCovered {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        }
        guard let moment = ready, let ownerID = session.data.profile?.userID else { return }
        session.dayMoment = nil
        guard moment.id == Celebration.Event.day(day, steps: 0).id else { return }
        Celebration.remember(moment, today: day, ownerID: ownerID, defaults: session.defaults)
        withAnimation(APEXMotion.calm) { playing = moment }
    }

    /// Only called while the page is being drawn, so nothing moves under a thumb that is on its way.
    private func chooseHint() {
        guard hint == nil, receipt == nil, isToday, let meal, let ownerID = session.data.profile?.userID,
              !UIApplication.shared.somethingIsOpen, !liesUnderPopover else { return }
        let (day, data) = (day, session.data)
        func mayShow(_ tip: Tip) -> Bool { Tip.mayShow(tip, on: day, ownerID: ownerID, defaults: session.defaults) }
        // The meal moves first, or its reminder would ring at the wrong time.
        if mayShow(.mealTime), let time = Tip.mealTime(of: meal, on: day, ownerID: ownerID, data: data) {
            hint = Hint(tip: .mealTime, block: meal, time: time)
        } else if mayShow(.mealReminder), NudgeCenter.shared.remindersWereNeverAsked(ownerID: ownerID),
                  Tip.mealReminder(of: meal, on: day, ownerID: ownerID, data: data) {
            hint = Hint(tip: .mealReminder, block: meal, time: meal.time)
        }
    }

    private func close(_ hint: Hint) {
        guard let ownerID = session.data.profile?.userID else { return }
        Tip.close(hint.tip, on: day, ownerID: ownerID, defaults: session.defaults)
        animate { self.hint = nil }
    }

    private func follow(_ hint: Hint) {
        guard !isBusy, let operation = session.accountOperationLease() else { return }
        isBusy = true
        Task {
            do {
                if hint.tip == .mealTime {
                    try await session.updateMealBlockTime(hint.block.id, to: hint.time, operation: operation)
                } else {
                    // Whatever the person answers iOS, the question was asked and does not come back.
                    _ = try await session.setMealReminders(true, operation: operation)
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                isBusy = false
                close(hint)
                refresh()
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                isBusy = false
                refresh()
                if !(error is CancellationError) { session.showAlert(for: error) }
            }
        }
    }

    private func stepID(_ outcome: NextStep.Outcome?) -> String? {
        if case .step(let step) = outcome { step.id } else { nil }
    }

    private func putOff(_ step: NextStep.Step) {
        guard !isBusy, let ownerID = session.data.profile?.userID else { return }
        NextStep.skip(step.id, on: day, ownerID: ownerID, defaults: session.defaults)
        session.publishNextStep()
        refresh()
    }

    private func change(_ step: NextStep.Step) {
        switch step.kind {
        case .meal(_, .usual(let suggestion)): open(.meal(.usual(suggestion, date: date)))
        case .meal(let block, _): open(.meal(.create(date: date, slot: block.kind, name: block.label)))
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
        guard !isBusy, isToday, let operation = session.accountOperationLease(), let offer = session.offer(of: step, on: day)
        else { return refresh() }
        isBusy = true
        failure = nil
        let topic = ReminderTopic(ownerID: operation.ownerID, subject: offer), what = session.summary(of: step)
        Task {
            do {
                let saved = try await session.countingTheDay {
                    try await session.saveReminderAnswer(topic, with: offer.yes, body: what, operation: operation)
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                isBusy = false
                // Logged elsewhere a moment ago: nothing was added, so there is nothing to take back.
                guard let saved, saved.subject != offer else { return refresh() }
                animate { receipt = Receipt(what: what, topic: ReminderTopic(ownerID: operation.ownerID, subject: saved.subject)) }
                refresh()
                let isDrink = if case .water = step.kind { true } else { false }
                if !isDrink || session.confirmsDrinks { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                UIAccessibility.post(notification: .announcement, argument: "\(language.text("Logged")). \(what)")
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
                _ = try await session.saveReminderAnswer(receipt.topic, with: .undo, body: "", operation: operation)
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
}

private extension MealBlocks.Block {
    func sentence(for tip: Tip) -> String {
        let moves = tip == .mealTime
        return switch kind {
        case "breakfast": moves ? "You eat breakfast around %@. It is planned for %@." : "A reminder at %@ lets you log breakfast from the lock screen."
        case "lunch": moves ? "You eat lunch around %@. It is planned for %@." : "A reminder at %@ lets you log lunch from the lock screen."
        case "dinner": moves ? "You eat dinner around %@. It is planned for %@." : "A reminder at %@ lets you log dinner from the lock screen."
        case "snack": moves ? "You eat your snack around %@. It is planned for %@." : "A reminder at %@ lets you log your snack from the lock screen."
        default: moves ? "You eat your evening recovery around %@. It is planned for %@."
            : "A reminder at %@ lets you log your evening recovery from the lock screen."
        }
    }
}

extension EnvironmentValues {
    /// A card of `apexPopover` lies over this view. iOS does not count it as presented.
    @Entry var liesUnderPopover = false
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
