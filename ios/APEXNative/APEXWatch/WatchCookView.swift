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
                        ForEach(ready: [58, 46, 38]) { time(first, size: $0) }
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
            ForEach(ready: calls.dropFirst()) { call in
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

/// One thing to do, now. The photo lies behind the words. Where they need its room it comes below them, one turn of the Digital Crown
/// away. The answers stay on the screen, except at the largest text sizes.
private struct WatchCookCall: View {
    let call: CookSign.Call
    let isLate: Bool
    @EnvironmentObject private var cook: WatchCookStore
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        Group {
            if textSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: 8) {
                        words()
                        answer(call.yes, isDone: true)
                        if let no = call.no { answer(no, isDone: false) }
                        photo
                    }
                    .padding(.bottom, 14)
                }
            } else {
                VStack(spacing: 6) {
                    ViewThatFits(in: .vertical) {
                        onPhoto()
                        onPhoto(isTight: true)
                        ScrollView {
                            VStack(spacing: 8) {
                                words(isTight: true)
                                photo
                            }
                            .padding(.bottom, 10)
                        }
                    }
                    HStack(spacing: 6) {
                        if let no = call.no {
                            // Half of the screen without the margin: a little wider, because its words are the longer ones.
                            answer(call.yes, isDone: true).containerRelativeFrame(.horizontal, count: 2, spacing: 0)
                            answer(no, isDone: false)
                        } else {
                            answer(call.yes, isDone: true)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .onAppear { AccessibilityNotification.Announcement("\(call.food). \(call.title)").post() }
    }

    private func onPhoto(isTight: Bool = false) -> some View {
        let room: CGFloat = image == nil || isTight ? 0 : 14
        return VStack(spacing: 0) {
            Color.clear.frame(minHeight: room, idealHeight: room)
            // Calm ground for the first lines, which can lie on the photo.
            words(isTight: isTight).background {
                if image != nil {
                    LinearGradient(colors: [.clear, .black.opacity(0.7), .black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                        .padding(.top, -28).padding(.horizontal, -8)
                }
            }
        }
        .background(alignment: .top) { backdrop }
    }

    private var image: UIImage? {
        _ = cook.photoCount
        return call.photo.flatMap(WatchCookPhotos.image)
    }

    /// Always the whole photograph.
    @ViewBuilder
    private var photo: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    /// Across the screen, thinning out towards the words.
    @ViewBuilder
    private var backdrop: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFit()
                .fixedSize(horizontal: false, vertical: true)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.35), .init(color: .clear, location: 0.95)], startPoint: .top, endPoint: .bottom))
                // The clock of the Watch stands on it.
                .overlay(alignment: .top) { LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 34) }
                // The page's own margin, and the one that large Watches add to it.
                .padding(.horizontal, -8)
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }

    /// Tight on a small Watch, so that what to do stands there whole without a turn of the Digital Crown.
    private func words(isTight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            WatchCookFood(call: call).lineLimit(isTight ? 1 : nil)
            Text(verbatim: call.title)
                .font(.system(size: (isTight ? 17 : 20) * scale, weight: .bold, design: .rounded))
            Text(verbatim: isLate ? call.late : call.look)
                .font(.system(size: 14 * scale, weight: isLate ? .bold : .medium, design: .rounded))
                .foregroundStyle(isLate ? WatchTint.gold : .white.opacity(0.85))
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }

    private func answer(_ words: String, isDone: Bool) -> some View {
        Button { cook.answer(call.id, isDone: isDone) } label: {
            Text(verbatim: words)
                .font(.system(size: 15 * scale, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(isDone ? .black : .white)
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background {
                    if isDone {
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(LinearGradient(colors: [WatchTint.gold, WatchTint.ember], startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
        }
        .buttonStyle(WatchGlassButtonStyle(tint: isDone ? WatchTint.ember : .white, cornerRadius: 26, isLit: isDone))
        .handGestureAnswer(isDone)
    }
}

/// What it is about.
private struct WatchCookFood: View {
    let call: CookSign.Call
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        Text(verbatim: call.food)
            .font(.system(size: 13 * scale, weight: .semibold, design: .rounded))
            .foregroundStyle(WatchTint.ember)
    }
}

private extension View {
    /// Two taps of finger and thumb press this button, so nobody has to touch the Watch with wet hands.
    @ViewBuilder
    func handGestureAnswer(_ isFirst: Bool) -> some View {
        if #available(watchOS 11, *) { handGestureShortcut(.primaryAction, isEnabled: isFirst) } else { self }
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
