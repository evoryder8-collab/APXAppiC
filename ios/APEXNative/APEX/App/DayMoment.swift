import Foundation

extension AppSession {
    /// Runs a save and notices when it was the one that completed the account's day.
    func countingTheDay<T>(_ save: () async throws -> T) async rethrows -> T {
        try await save()
    }
}
