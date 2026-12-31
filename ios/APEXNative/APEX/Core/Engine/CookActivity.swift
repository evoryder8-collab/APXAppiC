import ActivityKit
import AppIntents
import Foundation

/// The running clocks on the lock screen. What they say is the sign of the stove, cut to what fits there.
struct CookActivity: ActivityAttributes {
    typealias ContentState = CookSign
}

extension CookSign {
    /// The next thing at each place of the stove, and the three soonest of those.
    var onLockScreen: CookSign {
        var cards: Set<Int> = [], sign = self
        sign.calls = Array(calls.filter { cards.insert($0.card).inserted }.prefix(3))
        return sign
    }

    /// When the lock screen has to look different: a call begins, or nobody came for a minute.
    func nextChange(after now: Date) -> Date? { calls.flatMap { [$0.at, $0.at + 60] }.filter { $0 > now }.min() }
}

/// An answer from an alarm or the lock screen. A `LiveActivityIntent` runs in the app, also when the app was closed, and never
/// brings it to the front.
struct CookAnswer: LiveActivityIntent {
    static let title: LocalizedStringResource = "Done"
    static let isDiscoverable = false

    /// The app says here who takes the answer. In the widgets it stays empty.
    @MainActor static var tell: (@MainActor (_ call: String, _ owner: UUID, _ isDone: Bool) async -> Void)?

    @Parameter(title: "Next step") var call: String
    @Parameter(title: "Next step") var owner: String
    @Parameter(title: "Done") var isDone: Bool

    init() {}

    init(_ call: String, of owner: UUID, isDone: Bool) {
        self.call = call
        self.owner = owner.uuidString
        self.isDone = isDone
    }

    func perform() async throws -> some IntentResult {
        if let owner = UUID(uuidString: owner) { await Self.tell?(call, owner, isDone) }
        return .result()
    }
}
