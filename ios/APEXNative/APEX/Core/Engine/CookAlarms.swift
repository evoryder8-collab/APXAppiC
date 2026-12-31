@preconcurrency import AlarmKit
import Foundation
import SwiftUI

/// The alarms of iOS 26: they ring through silent mode and Focus. Tests put their own in place of it.
protocol CookAlarms: Sendable {
    func permission() async -> NudgeNotificationPermission
    func requestPermission() async -> Bool
    /// Those that are set and those that ring right now.
    func standing() async -> Set<UUID>
    func set(_ ring: CookRing) async throws
    func remove(_ id: UUID) async
}

/// Nil before iOS 26.
func systemCookAlarms() -> (any CookAlarms)? {
    if #available(iOS 26, *) { SystemCookAlarms() } else { nil }
}

/// Away from the main thread, because iOS answers from another process. Only one button can carry words of the app. The other one is
/// the Stop of iOS, which the side button and a swipe press too. So it only makes quiet and answers nothing.
@available(iOS 26, *)
private actor SystemCookAlarms: CookAlarms {
    private struct Nothing: AlarmMetadata {}

    func permission() -> NudgeNotificationPermission {
        let state = AlarmManager.shared.authorizationState
        return NudgeNotificationPermission(authorised: state == .authorized, canAsk: state == .notDetermined)
    }

    func requestPermission() async -> Bool { (try? await AlarmManager.shared.requestAuthorization()) == .authorized }

    func standing() -> Set<UUID> { Set(((try? AlarmManager.shared.alarms) ?? []).map(\.id)) }

    func set(_ ring: CookRing) async throws {
        let call = ring.call, title = Self.exactly(ring.words)
        let yes = AlarmButton(text: Self.exactly(call.yes), textColor: APEXColor.ink, systemImageName: "checkmark")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = .init(title: title, secondaryButton: yes, secondaryButtonBehavior: .custom)
        } else {
            let stop = await LanguageState.shared.text("Stop")
            alert = .init(
                title: title, stopButton: .init(text: Self.exactly(stop), textColor: .white, systemImageName: "stop.fill"),
                secondaryButton: yes, secondaryButtonBehavior: .custom
            )
        }
        _ = try await AlarmManager.shared.schedule(id: ring.id, configuration: .alarm(
            schedule: .fixed(ring.at),
            attributes: AlarmAttributes<Nothing>(presentation: .init(alert: alert), tintColor: APEXColor.amber),
            secondaryIntent: CookAnswer(call.id, of: ring.owner, isDone: true)
        ))
    }

    /// One that rings has to be stopped, one that waits is deleted.
    func remove(_ id: UUID) {
        try? AlarmManager.shared.stop(id: id)
        try? AlarmManager.shared.cancel(id: id)
    }

    /// The words are ready. iOS must not look them up once more.
    private static func exactly(_ words: String) -> LocalizedStringResource { "\(words)" }
}
