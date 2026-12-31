import SwiftUI

/// Opens the place a reminder is about, over whatever page the app is on.
private struct ReminderFlow: ViewModifier {
    @Environment(AppSession.self) private var session
    @State private var meal: MealComposerRequest?
    @State private var stack: StackDay?
    @State private var workout: Workout?
    @State private var showsReminders = false

    private struct StackDay: Identifiable {
        let id: String
        let date: Date
    }

    private struct Workout: Identifiable {
        let id: UUID
        let day: String
        let lite: Bool
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: session.popUp) { _, popUp in if popUp == .reminderVisit { Task { await open() } } }
            .fullScreenCover(item: $meal) { MealComposerView(request: $0) }
            .fullScreenCover(item: $workout) { item in
                DailyWorkoutPlayer(dayID: item.id, date: item.day, lite: item.lite) { workout = nil }
            }
            .apexPopover(item: $stack) { day in
                SupplementStackEditor(date: day.date, onClose: { stack = nil })
            }
            .sheet(isPresented: $showsReminders) {
                NudgeSheet(nudges: NudgeCenter.shared) { showsReminders = false }
                    .apexTransientSheet(.fraction(0.62))
            }
    }

    private func open() async {
        await session.readPlanMenu()
        guard let topic = session.reminderVisit else { return }
        session.reminderVisit = nil
        guard session.accountOperationLease()?.ownerID == topic.ownerID else { return }
        switch topic.place(in: session.data, plan: session.planMenu) {
        case .meal(let day, let kind, let usual):
            meal = usual.map { .usual($0, date: date(day)) }
                ?? .create(date: date(day), slot: kind, name: MealBlocks.label(for: kind))
        case .day(let day):
            session.browsingDate = date(day)
            session.navigationPath = session.interfaceMode == .simple ? [] : [.nutrition]
        case .supplements(let day): stack = StackDay(id: day, date: date(day))
        case .workout(let day, let id):
            guard let item = session.dailyTrainingSessions(on: day).first(where: { $0.id == id }) else { return }
            workout = Workout(id: id, day: day, lite: item.resumeLite ?? false)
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

    /// The page in front of the eyes. Nil while one is coming or going, or while an alert wants its answer.
    var topPage: UIViewController? {
        var top = connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        while let next = top?.presentedViewController { top = next }
        return top.flatMap { $0 is UIAlertController || $0.isBeingPresented || $0.isBeingDismissed ? nil : $0 }
    }
}

extension View {
    func reminderFlow() -> some View { modifier(ReminderFlow()) }
}
