import ActivityKit
import SwiftUI
import WidgetKit
#if !APEX_WIDGETS
@testable import APEX
#endif

/// The running workout. It has no buttons: a tap opens the app at the set.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivity.self) { context in
            WorkoutLockFace(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(APEXColor.ink.opacity(0.9))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state, isOver = state.isOver(context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(state.headline(isOver))
                        .font(.rounded(.subheadline, .bold))
                        .foregroundStyle(APEXColor.teal)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(state: state, isOver: isOver)
                        .font(.rounded(.title, .heavy))
                        .foregroundStyle(APEXColor.teal)
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.exercise).font(.rounded(.title3, .bold)).lineLimit(2)
                        if let detail = state.detail {
                            Text(detail).font(.rounded(.footnote, .semibold)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(APEXColor.teal)
            } compactTrailing: {
                Countdown(state: state, isOver: isOver)
                    .font(.rounded(.subheadline, .bold))
                    .foregroundStyle(APEXColor.teal)
            } minimal: {
                Image(systemName: state.isPaused ? "pause.fill" : "figure.strengthtraining.traditional")
                    .foregroundStyle(APEXColor.teal)
            }
            .keylineTint(APEXColor.teal)
        }
    }
}

extension WorkoutActivity.ContentState {
    func isOver(_ isStale: Bool) -> Bool {
        countdown.map { isStale || $0.upperBound <= .now } ?? false
    }

    func headline(_ isOver: Bool) -> String { (isOver ? over : heading) ?? detail ?? "" }
}

struct WorkoutLockFace: View {
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.dynamicTypeSize) private var size
    let state: WorkoutActivity.ContentState
    let isStale: Bool

    var body: some View {
        let isOver = state.isOver(isStale)
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                // The number is what is read from the bench, so the words give way first.
                ViewThatFits(in: .vertical) {
                    words(isOver, .title3, detail: true)
                    words(isOver, .headline, detail: true)
                    words(isOver, .subheadline, detail: true)
                    words(isOver, .subheadline)
                    words(isOver, .footnote)
                    words(isOver, .subheadline, heading: false)
                    words(isOver, .footnote, heading: false)
                    words(isOver, .title3, lines: 2)
                    words(isOver, .title3, lines: 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Countdown(state: state, isOver: isOver)
                    .font(.system(size: 50, weight: .heavy, design: .rounded))
                    .foregroundStyle(APEXColor.teal)
                    .accessibilityIdentifier("workout-lock-countdown")
            }
            // At the largest letters the number says it alone.
            if let countdown = state.countdown, !isOver, !size.isAccessibilitySize {
                ProgressView(timerInterval: countdown, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .tint(APEXColor.teal)
                    .accessibilityHidden(true)
            }
        }
        .padding(16)
        .foregroundStyle(.white)
        .background {
            if !isDimmed {
                RadialGradient(stops: Glow.stops(APEXColor.teal, 0.42), center: .topTrailing, startRadius: 0, endRadius: 330)
            }
        }
        .environment(\.colorScheme, .dark)
        // iOS cuts at 160 points. Letters beyond this size would leave half a word of the exercise.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func words(_ isOver: Bool, _ style: Font.TextStyle, lines: Int? = nil, heading: Bool = true, detail: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if heading, let heading = isOver ? state.over : state.heading {
                Text(heading)
                    .font(.rounded(.footnote, .heavy))
                    .foregroundStyle(APEXColor.teal)
            }
            Text(state.exercise)
                .font(.rounded(style, .bold))
                .lineLimit(lines)
            if detail, let detail = state.detail {
                Text(detail)
                    .font(.rounded(.subheadline, .semibold))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
    }
}

/// The seconds that are left, or a sign for what the workout waits for.
struct Countdown: View {
    let state: WorkoutActivity.ContentState
    let isOver: Bool

    var body: some View {
        if let countdown = state.countdown, !isOver {
            // A running number takes all the width there is. The still one beneath it says how much it needs.
            Text(countdown.upperBound.timeIntervalSince(countdown.lowerBound) >= 600 ? "00:00" : "0:00")
                .hidden()
                .overlay(alignment: .trailing) {
                    Text(timerInterval: countdown, countsDown: true).multilineTextAlignment(.trailing)
                }
                .monospacedDigit()
        } else if let standing = state.standing {
            Text(Duration.seconds(standing), format: .time(pattern: .minuteSecond)).monospacedDigit()
        } else {
            Image(systemName: isOver ? "figure.strengthtraining.traditional" : state.isPaused ? "pause.fill" : "bolt.fill")
        }
    }
}
