import SwiftUI

/// Decides when something may open by itself. It looks only while something waits, and only here.
private struct PopUpFlow: ViewModifier {
    @Environment(AppSession.self) private var session
    @State private var reveal: PlanReveal?
    @State private var openedAt = Date.now
    @State private var isTyping = false

    private var waiting: Set<PopUp> {
        var waiting: Set<PopUp> = []
        if CookStove.shared.wantsPage { waiting.insert(.cook) }
        if reveal != nil { waiting.insert(.reveal) }
        if session.reminderVisit != nil { waiting.insert(.reminderVisit) }
        if session.pendingTrainTogetherCode != nil { waiting.insert(.joinWorkout) }
        if session.healthLinkQuestion != nil { waiting.insert(.healthLink) }
        if session.healthAccessWaits { waiting.insert(.healthAccess) }
        return waiting
    }

    /// The person is doing something, or the page belongs to something else.
    private var isBusy: Bool {
        UIApplication.shared.applicationState != .active
            || session.isTraining || isTyping || APEXPopoverCount.open > 0 || UIApplication.shared.somethingIsOpen
            || session.alertMessage != nil || session.greetingPersona != nil
            || session.route != .portal || session.accountOperationLease() == nil
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: session.profile?.userID, initial: true) { reveal = session.planReveal }
            .task(id: waiting) { await look() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in openedAt = .now }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isTyping = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in isTyping = false }
            .fullScreenCover(isPresented: Binding(get: { session.popUp == .cook }, set: { if !$0 { CookStove.shared.wantsPage = false } })) {
                CookAlong().environment(session)
            }
            .fullScreenCover(isPresented: Binding(get: { session.popUp == .reveal && reveal != nil }, set: { _ in })) {
                if let reveal {
                    // The guide can change the energy choice, so the numbers are read again.
                    PlanRevealView(reveal: session.planReveal ?? reveal) {
                        session.closePlanReveal()
                        self.reveal = nil
                    }
                    .environment(session)
                }
            }
            .onChange(of: session.popUp) { _, popUp in
                guard popUp == .healthAccess, let operation = session.accountOperationLease() else { return }
                Task { await session.askForHealthAccess(operation: operation) }
            }
    }

    private func look() async {
        // As long as the Next card leaves its receipt and the day's moment standing.
        let stay: TimeInterval = UIAccessibility.isVoiceOverRunning ? 20 : 6
        var waitedForTheDay: TimeInterval = 0
        while !waiting.isEmpty {
            // The pause comes first: a page the person has just asked for opens before the look.
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            var isBusy = self.isBusy
            if !isBusy, PopUps.holdsForTheDay(waits: session.dayMoment != nil, waitedFor: waitedForTheDay,
                                              beganAgo: Date.now.timeIntervalSince(session.dayMomentBegan), stay: stay) {
                isBusy = true
                waitedForTheDay += 0.3
            }
            let next = PopUps.next(waiting, showing: session.popUp,
                                   at: .init(isBusy: isBusy, secondsOpen: Date.now.timeIntervalSince(openedAt),
                                             healthWasNeverAsked: session.healthWasNeverAsked))
            if session.popUp != next { session.popUp = next }
            // It keeps its turn until it is answered, and the answer changes what waits.
            if next != nil { return }
        }
        session.popUp = nil
    }
}

extension View {
    func popUpFlow() -> some View { modifier(PopUpFlow()) }
}
