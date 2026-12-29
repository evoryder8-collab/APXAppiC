import XCTest
@testable import APEX

@MainActor
final class WidgetTests: XCTestCase {
    private let owner = UUID()

    override func setUp() async throws {
        let language = LanguageState.shared.language
        addTeardownBlock { @MainActor in LanguageState.shared.language = language }
        LanguageState.shared.language = .english
    }

    private func signedIn(_ data: DashboardData? = nil) async throws -> (AppSession, AccountOperationLease) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { @MainActor in
            try? FileManager.default.removeItem(at: root)
            EntitlementStore.shared.resetAccount()
            NudgeCenter.shared.clearAccountBoundary()
        }
        let session = AppSession(offlineStore: OfflineStore(rootURL: root), service: SupabaseService(localOnly: true))
        // The start of the app is over. A tap from outside waits for it, and it would find nobody signed in.
        await session.bootstrap()
        session.data = data ?? APEXDebugFixture.dashboard(userID: owner)
        session.debugConfigureSignedInOwner(owner)
        session.debugReplayOverride = { _ in }
        session.route = .portal
        return (session, try XCTUnwrap(session.accountOperationLease()))
    }

    // MARK: A tap from outside

    /// Every link but an invitation used to be taken for the return from a sign-in, which puts the account off the screen
    /// and with it whatever is open on it.
    func testOnlyTheReturnFromASignInTouchesTheAccount() async throws {
        for link in ["apex://next", "apex://join/nonsense", "apex://workout", "apex:///"] {
            let (session, _) = try await signedIn()
            session.open(try XCTUnwrap(URL(string: link)))
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(session.isAuthenticated, link)
            XCTAssertEqual(session.route, .portal, link)
            XCTAssertEqual(session.data.profile?.userID, owner, link)
        }
        let (session, _) = try await signedIn()
        session.open(try XCTUnwrap(URL(string: "apex://auth-callback?error=access_denied")))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(session.isAuthenticated, "A sign-in that comes back still ends the account before it")
    }
}
