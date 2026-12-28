import SwiftUI

/// The object of a big moment. A flat stand-in with the names of the real one, which replaces this whole file.
enum Trophy: Equatable, Sendable {
    case firstWorkout
    case rank(track: String, tier: Int)
    case chapter(Int)
    /// Monday to Sunday, true where the person trained.
    case week([Bool])

    /// The light behind the object and the accent of the page.
    var tint: Color {
        switch self {
        case .firstWorkout, .week: APEXColor.teal
        case .rank(_, let tier): RankBadge.tint(tier)
        case .chapter: SkillMedals.Level.gold.metal.mid
        }
    }

    /// The finished object, still, on a clear background, for the share card. Nil when this device cannot draw it.
    @MainActor func picture(side: CGFloat) async -> UIImage? { nil }
}

/// Turns in once, lands, stands still. A finger can turn it and it swings back. Decoration for VoiceOver.
/// With Reduce Motion it stands finished from the first frame. `onLanded` comes once, also with Reduce Motion.
struct TrophyView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trophy: Trophy
    var onLanded: () -> Void = {}

    var body: some View {
        GeometryReader { space in
            let side = min(space.size.width, space.size.height) * 0.62
            Group {
                switch trophy {
                case .firstWorkout: APEXMark(size: side)
                case .rank(_, let tier): RankBadge(tier: tier, size: side)
                case .chapter: MedalDisc(level: .gold, size: side)
                case .week: Image(systemName: "calendar").font(.system(size: side * 0.8, weight: .bold)).foregroundStyle(trophy.tint)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
        .task {
            if !reduceMotion { do { try await Task.sleep(for: .seconds(1.6)) } catch { return } }
            onLanded()
        }
    }
}
