#if DEBUG
import SwiftUI

/// Every kind of moment, one after the other, in both kinds of glass, with the small tick and the hint.
/// Launch with `-apex-ui-test -fitr-ui-test-celebration workout` to open it on that kind, and with
/// `-fitr-ui-test-celebration-style light` for the light glass or `big` for the four rare ones over the whole page.
struct CelebrationGallery: View {
    static let first = UserDefaults.standard.string(forKey: "fitr-ui-test-celebration")

    @State private var kind = Self.moments.firstIndex { $0.name == Self.first } ?? (Self.first == "small" ? Self.moments.count : 0)
    @State private var style = UserDefaults.standard.string(forKey: "fitr-ui-test-celebration-style") == "light" ? CelebrationCard.Style.light : .dark
    @State private var plays = 0
    @State private var ticked = false
    @State private var showsTip = true
    @State private var isBig = UserDefaults.standard.string(forKey: "fitr-ui-test-celebration-style") == "big"

    var body: some View {
        ZStack {
            APEXBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if kind == Self.moments.count {
                        small
                    } else {
                        Text(verbatim: "Workout").font(APEXFont.display(27))
                        CelebrationCard(moment: Self.moments[kind].moment, style: style).id([kind, plays])
                        // Stands in for the page below, so a push would show.
                        ForEach(0..<6, id: \.self) { _ in
                            GlassCard {
                                Text(verbatim: "Workout date and time").font(APEXFont.body(16, weight: .semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .foregroundStyle(APEXColor.ink)
                .apexPageMargins()
                .padding(.vertical, 18)
            }
            .safeAreaInset(edge: .bottom) { controls }
        }
        .bigMoment(isBig && kind < Self.moments.count && Self.moments[kind].moment.trophy != nil ? Self.moments[kind].moment : nil,
                   on: "2026-12-28") { isBig = false }
        .transformEnvironment(\._accessibilityReduceMotion) { reduced in
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-reduce-motion") { reduced = true }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { kind = (kind + 1) % (Self.moments.count + 1) } label: {
                Text(verbatim: kind == Self.moments.count ? "small" : Self.moments[kind].name).frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityIdentifier("gallery-next")
            Button { plays += 1 } label: { Image(systemName: "play.fill").frame(width: 60, height: 44) }
                .accessibilityIdentifier("gallery-play")
            Button { style = style == .dark ? .light : .dark; plays += 1 } label: { Image(systemName: "circle.lefthalf.filled").frame(width: 60, height: 44) }
                .accessibilityIdentifier("gallery-style")
            Button { isBig = true } label: { Image(systemName: "sparkles").frame(width: 60, height: 44) }
                .accessibilityIdentifier("gallery-big")
        }
        .dynamicTypeSize(.large)
        .padding(.horizontal, 18)
        .background(.bar)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 16) {
            GlassCard {
                HStack(spacing: 18) {
                    ForEach([APEXColor.green, APEXColor.cyan, APEXColor.amber, APEXColor.violet, APEXColor.teal], id: \.self) { tint in
                        DrawnTick(isOn: ticked, tint: tint)
                    }
                    DrawnTick(isOn: ticked, size: 44)
                }
                .frame(maxWidth: .infinity)
            }
            .onTapGesture { ticked.toggle() }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("gallery-ticks")
            let words = LanguageState.shared
            if showsTip {
                TipRow(text: words.text("Everything essential is logged"), action: (words.text("View progress"), {})) { showsTip = false }
            }
            TipRow(text: words.text("Log it once and next time it takes one tap.")) {}
        }
    }

    static let moments: [(name: String, moment: Celebration.Moment)] = {
        let id = UUID()
        let volume = Celebration.Event.workout(id, .volume(kg: 4_320))
        let best = Celebration.Event.newBest(exercise: "Dumbbell Overhead Press", kg: 22.5, reps: 8, workout: id)
        return [
            ("workout", [volume]),
            ("sets", [.workout(id, .sets(18))]),
            ("nosets", [.workout(id, .none)]),
            ("best", [best, volume]),
            ("first", [.firstWorkout(id), .medal(movementID: "l_sit", level: .bronze), volume]),
            ("bronze", [.medal(movementID: "l_sit", level: .bronze), volume]),
            ("silver", [.medal(movementID: "crow_pose", level: .silver), .workout(id, .sets(12))]),
            ("gold", [.medal(movementID: "wall_handstand_hold", level: .gold), best, volume]),
            ("rank", [.rank(track: "push_up", tier: 3), best, volume]),
            ("chapter", [.chapter(1), .medal(movementID: "single_leg_stand", level: .gold), volume]),
            ("week", [.fullWeek(monday: "2026-12-28", done: 3, planned: 3, trained: [true, false, true, false, false, true, false]), volume]),
            ("day", [.day("2026-12-28", steps: 9)]),
            ("many", [.rank(track: "pull_up", tier: 5), .fullWeek(monday: "2026-12-28", done: 4, planned: 4, trained: [true, true, false, true, false, true, false]),
                      .medal(movementID: "planche_lean", level: .silver), best, volume, .day("2026-12-28", steps: 9)]),
        ].map { ($0.0, Celebration.Moment(events: $0.1)) }
    }()
}
#endif
