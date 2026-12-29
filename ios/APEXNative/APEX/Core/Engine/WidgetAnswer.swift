import AppIntents
import Foundation

/// The yes and the undo of a widget. A `LiveActivityIntent` runs in the app, also when the app was closed, and never
/// brings it to the front.
struct WidgetAnswer: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log"
    static let isDiscoverable = false

    /// The app says here how it saves. In the widgets it stays empty.
    @MainActor static var save: (@MainActor (Data, _ undo: Bool) async -> Void)?

    @Parameter(title: "Log") var topic: String
    @Parameter(title: "Undo") var undo: Bool

    init() {}

    init(_ topic: Data, undo: Bool = false) {
        self.topic = topic.base64EncodedString()
        self.undo = undo
    }

    func perform() async throws -> some IntentResult {
        if let topic = Data(base64Encoded: topic) { await Self.save?(topic, undo) }
        return .result()
    }
}
