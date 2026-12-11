import Foundation

/*
 * Port of the decision-making half of src/lib/progressComparison.ts.
 *
 * The poster is drawn on a canvas in the browser; on iOS that belongs to Core
 * Graphics, so only the content rules are ported. The figures it carries are
 * the journey totals between the two photos (ProgressPhotoEngine.Journey).
 */
enum ProgressComparison {
    enum ExportMode: String, Sendable {
        case detailed
        case minimal
    }

    struct PosterContent: Hashable, Sendable {
        let stats: Bool
        let athlete: Bool
        let pose: Bool
        let privateFooter: Bool
    }

    static func resolveExportMode(_ value: JSONValue?) -> ExportMode {
        if case .string("minimal") = value { return .minimal }
        return .detailed
    }

    static func posterContent(_ mode: ExportMode, includeStats: Bool = true) -> PosterContent {
        let detailed = mode == .detailed
        return PosterContent(stats: detailed && includeStats, athlete: detailed, pose: detailed, privateFooter: detailed)
    }
}
