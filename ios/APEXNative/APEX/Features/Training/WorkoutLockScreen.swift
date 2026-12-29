import ActivityKit
import UIKit

/// Shows the guided workout on the lock screen while its page is open. The page says what it shows as often as it likes,
/// and iOS hears of it only when something changed.
@MainActor
final class WorkoutLockScreen {
    typealias State = WorkoutActivity.ContentState
    static let shared = WorkoutLockScreen()

    private let tell: @Sendable (_ state: State?, _ isNew: Bool, _ isLast: Bool) async -> Void
    private var shown: State?
    private var wasLast = false
    private var telling: Task<Void, Never>?

    init(tell: @escaping @Sendable (State?, Bool, Bool) async -> Void = WorkoutLockScreen.tellSystem) {
        self.tell = tell
        // Closed in the app switcher: the countdown would stand there for hours. The app ends when this returns.
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            let done = DispatchSemaphore(value: 0)
            Task.detached { await tell(nil, false, false); done.signal() }
            _ = done.wait(timeout: .now() + 2)
        }
    }

    /// Nil takes it away. While the app sleeps a countdown goes on by itself. What only stands there may be the last word
    /// of an app that never wakes again.
    func show(_ state: State?, asleep: Bool = false) {
        let isLast = asleep && state != nil && state?.countdown == nil
        if let state, let shown, state.looksLike(shown), isLast == wasLast { return }
        guard state != nil || shown != nil else { return }
        send(state, isNew: shown == nil || wasLast, isLast: isLast)
    }

    /// What a crash left standing. Only when the app starts, before a workout can be open.
    func clear() { send(nil, isNew: false, isLast: false) }

    private func send(_ state: State?, isNew: Bool, isLast: Bool) {
        (shown, wasLast) = (state, isLast)
        let earlier = telling
        telling = Task { [tell] in
            await earlier?.value
            await tell(state, isNew, isLast)
        }
    }

    nonisolated static func tellSystem(_ state: State?, isNew: Bool, isLast: Bool) async {
        if isNew || state == nil {
            for activity in Activity<WorkoutActivity>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        guard let state else { return }
        // iOS draws it again at that moment, by itself, with "Rest over".
        let content = ActivityContent(state: state, staleDate: state.countdown?.upperBound)
        if isNew {
            // Not allowed in Settings, or too many already: the workout goes on without it.
            _ = try? Activity.request(attributes: WorkoutActivity(), content: content)
        } else {
            // One the person has swiped away is no longer among these, and stays away.
            for activity in Activity<WorkoutActivity>.activities {
                if isLast {
                    await activity.end(content, dismissalPolicy: .after(.now + 3_600))
                } else {
                    await activity.update(content)
                }
            }
        }
    }
}
