import ActivityKit
import SwiftUI
import WidgetKit
#if !APEX_WIDGETS
@testable import APEX
#endif

/// What is on at the stove. While the clocks run it is calm and blue, and when one calls it is warm and has the two answers on it.
struct CookLiveActivity: Widget {
    /// The cooking page, see `AppSession.open`.
    private static let page = URL(string: "apex://cook")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CookActivity.self) { context in
            CookLockFace(sign: context.state, isStale: context.isStale)
                .activityBackgroundTint(APEXColor.ink.opacity(0.9))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(Self.page)
        } dynamicIsland: { context in
            let sign = context.state, now = sign.now(context.isStale), call = sign.callNow(now), next = call ?? sign.calls.first
            let color = call == nil ? Self.calm : APEXColor.amber
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if let next { FoodPhoto(name: next.photo, side: 48).padding(.leading, 4) }
                }
                DynamicIslandExpandedRegion(.center) {
                    if let next { CallWords(call: next, isLate: next.isLate(now), look: call != nil).frame(maxWidth: .infinity, alignment: .leading) }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if call == nil, let next { TimeLeft(call: next, now: now).font(.rounded(.title2, .bold)).foregroundStyle(Self.calm) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let call { Answers(call: call, owner: sign.owner) }
                    else if sign.calls.count > 1 { CookRows(calls: Array(sign.calls.dropFirst()), now: now, side: 30) }
                }
            } compactLeading: {
                Image(systemName: "frying.pan.fill").foregroundStyle(color)
            } compactTrailing: {
                if call == nil, let next {
                    TimeLeft(call: next, now: now).font(.rounded(.subheadline, .bold)).foregroundStyle(color)
                } else {
                    Image(systemName: "bell.fill").foregroundStyle(color).accessibilityLabel(call?.title ?? "")
                }
            } minimal: {
                Image(systemName: call == nil ? "frying.pan.fill" : "bell.fill").foregroundStyle(color)
            }
            .keylineTint(color)
            .widgetURL(Self.page)
        }
    }

    static let calm = Color(red: 0.62, green: 0.84, blue: 1)
}

extension CookSign {
    /// iOS draws it once more when the first call begins. It may do so a little early, and then that moment counts.
    func now(_ isStale: Bool) -> Date { isStale ? max(.now, calls.first?.at ?? .now) : .now }
}

struct CookLockFace: View {
    @Environment(\.isLuminanceReduced) private var isDimmed
    let sign: CookSign
    let isStale: Bool

    var body: some View {
        let now = sign.now(isStale), call = sign.callNow(now)
        Group {
            if let call {
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        CallWords(call: call, isLate: call.isLate(now), look: true).frame(maxWidth: .infinity, alignment: .leading)
                        FoodPhoto(name: call.photo, side: 66)
                    }
                    .frame(height: 66)
                    Answers(call: call, owner: sign.owner)
                }
                .padding(.vertical, 14)
            } else {
                CookRows(calls: sign.calls, now: now, side: sign.calls.count > 2 ? 36 : 54).padding(.vertical, 14)
            }
        }
        .padding(.horizontal, 14)
        .foregroundStyle(.white)
        .background {
            if !isDimmed {
                RadialGradient(stops: Glow.stops(call == nil ? CookLiveActivity.calm : APEXColor.amber, call == nil ? 0.26 : 0.5),
                               center: .topTrailing, startRadius: 0, endRadius: 330)
            }
        }
        .environment(\.colorScheme, .dark)
        // iOS cuts at 160 points.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The running clocks, the soonest first.
private struct CookRows: View {
    @Environment(\.dynamicTypeSize) private var size
    let calls: [CookSign.Call]
    let now: Date
    let side: CGFloat

    var body: some View {
        // Three rows of the largest letters would be cut off, and then the soonest ones count.
        ViewThatFits(in: .vertical) {
            ForEach(Array((1...max(1, calls.count)).reversed()), id: \.self) { rows(calls.prefix($0)) }
        }
    }

    private func rows(_ calls: ArraySlice<CookSign.Call>) -> some View {
        VStack(spacing: 8) {
            ForEach(calls) { call in
                HStack(spacing: 11) {
                    FoodPhoto(name: call.photo, side: side)
                    VStack(spacing: side > 36 ? 7 : 3) {
                        HStack(spacing: 8) {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) { food(call); what(call) }.lineLimit(1)
                                VStack(alignment: .leading, spacing: 0) { food(call); what(call) }.lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            TimeLeft(call: call, now: now).font(.rounded(side > 36 ? .title2 : .headline, .bold)).foregroundStyle(CookLiveActivity.calm)
                        }
                        ProgressView(timerInterval: call.from...max(call.from, call.at), countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                            .tint(CookLiveActivity.calm)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func food(_ call: CookSign.Call) -> some View {
        Text(call.food.isEmpty ? call.title : call.food).font(.rounded(.subheadline, .bold))
    }

    @ViewBuilder private func what(_ call: CookSign.Call) -> some View {
        if !call.food.isEmpty { Text(call.title).font(.rounded(.footnote, .medium)).foregroundStyle(.white.opacity(0.72)) }
    }
}

/// What it is about, what to do and how it should look. The longest words that fit whole.
private struct CallWords: View {
    let call: CookSign.Call
    let isLate: Bool
    let look: Bool

    var body: some View {
        if look {
            ViewThatFits(in: .vertical) {
                words(.title3, .subheadline)
                words(.headline, .subheadline)
                words(.headline, .footnote)
                words(.subheadline, .footnote)
                words(.subheadline, .caption)
                words(.headline, nil)
                words(.subheadline, nil)
            }
        } else {
            words(.headline, nil)
        }
    }

    private func words(_ title: Font.TextStyle, _ look: Font.TextStyle?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            // Late words say what to do by themselves.
            if isLate, look != nil {
                heading.font(.rounded(.footnote, .heavy))
                Text(call.late).font(.rounded(title, .bold))
            } else {
                if !call.food.isEmpty { Text(call.food).font(.rounded(.footnote, .heavy)).foregroundStyle(APEXColor.amber) }
                Text(call.title).font(.rounded(title, .bold))
                if let look { Text(call.look).font(.rounded(look, .medium)).foregroundStyle(.white.opacity(0.8)) }
            }
        }
    }

    private var heading: some View {
        Text(call.food.isEmpty ? call.title : call.food).foregroundStyle(APEXColor.amber)
    }
}

/// The yes shines. Both are large enough for a finger with flour on it.
private struct Answers: View {
    let call: CookSign.Call
    let owner: UUID

    var body: some View {
        HStack(spacing: 8) {
            answer(call.yes, isDone: true)
            if let no = call.no { answer(no, isDone: false) }
        }
    }

    private func answer(_ words: String, isDone: Bool) -> some View {
        Button(intent: CookAnswer(call.id, of: owner, isDone: isDone)) {
            Text(words)
                .font(.rounded(.headline, .bold))
                .multilineTextAlignment(.center)
                .foregroundStyle(isDone ? APEXColor.ink : .white)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                    if isDone {
                        shape.fill(LinearGradient(colors: [Color(red: 1, green: 0.76, blue: 0.3), Color(red: 1, green: 0.42, blue: 0.24)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
                    } else {
                        shape.fill(.white.opacity(0.14))
                    }
                    shape.strokeBorder(.white.opacity(isDone ? 0.5 : 0.24), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
    }
}

/// Runs by itself while the app sleeps.
private struct TimeLeft: View {
    let call: CookSign.Call
    let now: Date

    var body: some View {
        let left = call.at.timeIntervalSince(now)
        // A running number takes all the width there is. The still one beneath it says how much it needs.
        Text(left >= 3_600 ? "0:00:00" : left >= 600 ? "00:00" : "0:00")
            .hidden()
            .overlay(alignment: .trailing) {
                Text(timerInterval: min(now, call.at)...call.at, countsDown: true).multilineTextAlignment(.trailing)
            }
            .monospacedDigit()
    }
}

/// Always a photo of the food, never a sign for it.
private struct FoodPhoto: View {
    @Environment(\.displayScale) private var scale
    let name: String?
    let side: CGFloat

    var body: some View {
        if let name, let photo = CookPhoto.image(name, pixels: Int(side * scale), isSquare: true) {
            Image(decorative: photo, scale: scale)
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: side * 0.28, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: side * 0.28, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1) }
        }
    }
}
