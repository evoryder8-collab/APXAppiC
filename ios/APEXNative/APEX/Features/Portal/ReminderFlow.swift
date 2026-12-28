import SwiftUI

/// Opens the place a reminder is about, over whatever page the app is on.
private struct ReminderFlow: ViewModifier {
    @Environment(AppSession.self) private var session
    @State private var meal: MealComposerRequest?
    @State private var stack: StackDay?
    @State private var showsReminders = false

    private struct StackDay: Identifiable {
        let id: String
        let date: Date
    }

    func body(content: Content) -> some View {
        content
            .task(id: session.reminderVisit) { await open() }
            .fullScreenCover(item: $meal) { MealComposerView(request: $0) }
            .apexPopover(item: $stack) { day in
                SupplementStackEditor(date: day.date, onClose: { stack = nil })
            }
            .sheet(isPresented: $showsReminders) {
                NudgeSheet(nudges: NudgeCenter.shared) { showsReminders = false }
                    .apexTransientSheet(.fraction(0.62))
            }
    }

    private func open() async {
        guard let topic = session.reminderVisit else { return }
        // A workout or a half-typed meal stays open. The reminder's place follows once the person closes it.
        while session.openWorkoutScreens > 0 || UIApplication.shared.somethingIsOpen || session.accountOperationLease() == nil {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        }
        session.reminderVisit = nil
        guard session.accountOperationLease()?.ownerID == topic.ownerID else { return }
        switch topic.place(in: session.data) {
        case .meal(let day, let kind, let usual):
            meal = usual.map { .usual($0, date: date(day)) }
                ?? .create(date: date(day), slot: kind, name: MealBlocks.label(for: kind))
        case .day(let day):
            session.browsingDate = date(day)
            session.navigationPath = session.interfaceMode == .simple ? [] : [.nutrition]
        case .supplements(let day): stack = StackDay(id: day, date: date(day))
        case .reminders: showsReminders = true
        }
    }

    private func date(_ day: String) -> Date {
        ISO8601DateFormatter.apexDateOnly.date(from: day) ?? session.data.accountCalendarDate()
    }
}

extension UIApplication {
    /// A sheet, a cover or an alert lies over the page.
    var somethingIsOpen: Bool {
        connectedScenes.contains { scene in
            (scene as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil
        }
    }
}

extension View {
    func reminderFlow() -> some View { modifier(ReminderFlow()) }
}
