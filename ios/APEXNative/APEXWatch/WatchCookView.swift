import SwiftUI

/// The stove on the wrist: what runs, how long, and what comes then. When something needs the person the page is that one thing, with a
/// photo of how it should look and two answers for wet fingers.
struct WatchCookPage: View {
    @EnvironmentObject private var cook: WatchCookStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.explicit(cook.state.moments)) { time in
            let face = cook.state.face(at: time.date)
            Group {
                switch face {
                case .call(let call, let isLate): WatchCookCall(call: call, isLate: isLate).id(call.id)
                case .clocks(let calls): WatchCookClocks(calls: calls, isWaiting: cook.state.isWaitingForPhone(at: time.date))
                case .quiet, nil: quiet
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: face)
        }
        .background { WatchLight(tint: WatchTint.ember, strength: 0.36) }
        .task(id: cook.state.calls.isEmpty) { await cook.askToRing() }
    }

    private var quiet: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(WatchTint.ember)
                .accessibilityHidden(true)
            Text("Nothing is on a clock right now. Your iPhone shows the next step.")
                .font(.system(.body, design: .rounded, weight: .semibold))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What runs by itself, the soonest large.
private struct WatchCookClocks: View {
    let calls: [CookSign.Call]
    let isWaiting: Bool
    @EnvironmentObject private var cook: WatchCookStore
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        ViewThatFits(in: .vertical) {
            clocks.frame(maxHeight: .infinity, alignment: .center)
            ScrollView { clocks.padding(.bottom, 14) }
        }
        .padding(.horizontal, 8)
    }

    private var clocks: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let first = calls.first {
                VStack(alignment: .leading, spacing: 2) {
                    WatchCookFood(call: first)
                    ViewThatFits(in: .horizontal) {
                        ForEach([58, 46, 38], id: \.self) { time(first, size: $0) }
                    }
                    ProgressView(timerInterval: first.from...max(first.from, first.at), countsDown: false) {} currentValueLabel: {}
                        .tint(WatchTint.ember)
                        .accessibilityHidden(true)
                    Text(verbatim: first.title)
                        .font(.system(size: 18 * scale, weight: .bold, design: .rounded))
                        .padding(.top, 2)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(calls.dropFirst()) { call in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    time(call, size: 20 * scale).foregroundStyle(WatchTint.gold)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: call.food).font(.system(size: 14 * scale, weight: .bold, design: .rounded))
                        Text(verbatim: call.title).font(.system(size: 13 * scale, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Group {
                if !cook.mayRing { Text("Notifications are off. I can only tap your wrist while this is open.") }
                if isWaiting { Text("Waiting for iPhone", tableName: "WatchMeals") }
            }
            .font(.system(size: 12 * scale, weight: .semibold, design: .rounded))
            .foregroundStyle(WatchTint.gold)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func time(_ call: CookSign.Call, size: Double) -> some View {
        Text(timerInterval: call.from...max(call.from, call.at))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }
}

/// One thing to do, now.
private struct WatchCookCall: View {
    let call: CookSign.Call
    let isLate: Bool
    @EnvironmentObject private var cook: WatchCookStore
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        VStack(spacing: 6) {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 4) {
                    if let photo { WatchCookPhoto(image: photo).frame(minHeight: 54, maxHeight: .infinity) }
                    words.frame(maxHeight: photo == nil ? .infinity : nil)
                }
                ScrollView {
                    VStack(spacing: 4) {
                        if let photo { WatchCookPhoto(image: photo).frame(height: 70) }
                        words
                    }
                    .padding(.bottom, 14)
                }
            }
            answers
        }
        .padding(.bottom, -10)
        .ignoresSafeArea(edges: photo == nil ? [] : .top)
        .onAppear { AccessibilityNotification.Announcement("\(call.food). \(call.title)").post() }
    }

    private var photo: UIImage? {
        _ = cook.photoCount
        return call.photo.flatMap(WatchCookPhotos.image)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            WatchCookFood(call: call)
            Text(verbatim: call.title)
                .font(.system(size: 20 * scale, weight: .bold, design: .rounded))
            Text(verbatim: isLate ? call.late : call.look)
                .font(.system(size: 14 * scale, weight: isLate ? .bold : .medium, design: .rounded))
                .foregroundStyle(isLate ? WatchTint.gold : .white.opacity(0.82))
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }

    private var answers: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            button(call.yes, isDone: true).handGestureAnswer()
            if let no = call.no { button(no, isDone: false) }
        }
        .padding(.horizontal, 6)
    }

    private func button(_ words: String, isDone: Bool) -> some View {
        Button { cook.answer(call.id, isDone: isDone) } label: {
            Text(verbatim: words)
                .font(.system(size: 16 * scale, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 58)
        }
        .buttonStyle(WatchGlassButtonStyle(tint: isDone ? WatchTint.ember : .white, cornerRadius: 26, isLit: isDone))
    }
}

/// A whole photograph, thinning out towards the words below it.
private struct WatchCookPhoto: View {
    let image: UIImage

    var body: some View {
        Color.clear
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            // The clock of the Watch stands on it.
            .overlay(alignment: .top) { LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 34) }
            .accessibilityHidden(true)
    }
}

/// What it is about.
private struct WatchCookFood: View {
    let call: CookSign.Call
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        (Text(Image(systemName: "flame.fill")) + Text(verbatim: " " + call.food))
            .font(.system(size: 13 * scale, weight: .semibold, design: .rounded))
            .foregroundStyle(WatchTint.ember)
            .accessibilityLabel(Text(verbatim: call.food))
    }
}

private extension View {
    /// Two taps of finger and thumb press this button, so nobody has to touch the Watch with wet hands.
    @ViewBuilder
    func handGestureAnswer() -> some View {
        if #available(watchOS 11, *) { handGestureShortcut(.primaryAction) } else { self }
    }
}

#if DEBUG
extension WatchCookState {
    /// Launch with APEX_WATCH_PREVIEW_COOK set to a file on the Mac that holds a `WatchCookNews` to see the stove without a phone.
    static let preview: WatchCookState? = ProcessInfo.processInfo.environment["APEX_WATCH_PREVIEW_COOK"]
        .flatMap { try? JSONDecoder().decode(WatchCookNews.self, from: Data(contentsOf: URL(filePath: $0))) }
        .map { news in
            var state = WatchCookState()
            state.accept(news)
            return state
        }
}
#endif
