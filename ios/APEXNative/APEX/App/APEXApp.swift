import Combine
import SwiftUI

@main
struct APEXApp: App {
    @State private var session: AppSession
    @State private var language = LanguageState.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let session = AppSession()
        _session = State(initialValue: session)
        ReminderRouter.shared.start(for: session)
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
                #if DEBUG
                .overlay { if CelebrationGallery.first != nil { CelebrationGallery() } }
                .overlay { if TrophyGallery.first != nil { TrophyGallery() } }
                #endif
                .background { ScrollPressesNothing() }
                .environment(session)
                .environment(\.locale, language.language.locale)
                .environment(\.calendar, .apexGregorian)
                .preferredColorScheme(.light)
                .task { await session.bootstrap() }
                // The phone's midnight notification can be hours away from midnight in Settings.
                .task(id: session.data.accountTimeZone) {
                    var calendar = Calendar(identifier: .gregorian)
                    calendar.timeZone = session.data.accountTimeZone
                    while !Task.isCancelled {
                        session.followTodayAcrossMidnight()
                        guard let midnight = calendar.dateInterval(of: .day, for: .now)?.end else { return }
                        do { try await Task.sleep(for: .seconds(max(1, midnight.timeIntervalSinceNow))) }
                        catch { return }
                    }
                }
                .onOpenURL { session.open($0) }
                .onChange(of: language.language) {
                    session.publishNextStep()
                    CookStove.shared.renew()
                    Task { await session.readCookbook() }
                }
                // Midnight with the app open: a screen left on today moves to the new day.
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                    session.followTodayAcrossMidnight()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Calls can have been allowed or forbidden in Settings meanwhile.
                CookStove.shared.renew()
                Task { await session.onAppBecameActive() }
            } else {
                if phase == .background { session.onAppEnteredBackground() }
                OrbitLocationManager.shared.persistForAppTransition()
            }
        }
    }
}
