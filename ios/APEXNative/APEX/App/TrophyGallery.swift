#if DEBUG
import SceneKit
import SwiftUI

/// The four objects of the big moments on the real view, with what they cost.
/// Launch with `-apex-ui-test -fitr-ui-test-trophy first|rank1…rank7|chapter|week` and, if wanted,
/// `-fitr-ui-test-trophy-page light`, `-fitr-ui-test-trophy-pause 0.3` (stands still that long after its first frame),
/// `-fitr-ui-test-trophy-flat YES` (as on a device without Metal), `-fitr-ui-test-reduce-motion`
/// or `-fitr-ui-test-trophy-measure YES` (opens it six times and prints what that cost).
struct TrophyGallery: View {
    static let first = UserDefaults.standard.string(forKey: "fitr-ui-test-trophy")
    static let measures = UserDefaults.standard.bool(forKey: "fitr-ui-test-trophy-measure")
    static let trophies: [(name: String, trophy: Trophy)] = [("first", .firstWorkout)]
        + (1...7).map { ("rank\($0)", .rank(track: "push_up", tier: $0)) }
        + [("chapter", .chapter(1)), ("week", .week([true, false, true, false, true, false, false]))]

    @State private var kind = Self.trophies.firstIndex { $0.name == Self.first } ?? 0
    @State private var plays = 0
    @State private var isOpen = !Self.measures
    @State private var landings = 0
    @State private var taps = 0
    @State private var picture: UIImage?
    @State private var probe = TrophyProbe()
    @State private var costs: [String] = []

    private let isLight = UserDefaults.standard.string(forKey: "fitr-ui-test-trophy-page") == "light"
    private let isFlat = UserDefaults.standard.bool(forKey: "fitr-ui-test-trophy-flat")

    var body: some View {
        let item = Self.trophies[kind]
        ZStack {
            if isLight { APEXBackground() } else { Color(red: 0.03, green: 0.03, blue: 0.055).ignoresSafeArea() }
            if !isLight {
                EllipticalGradient(stops: [.init(color: item.trophy.tint.opacity(0.5), location: 0), .init(color: item.trophy.tint.opacity(0.2), location: 0.4),
                                           .init(color: .clear, location: 1)])
                    .frame(height: 620)
                    .padding(.horizontal, -110)
            }
            VStack(spacing: 14) {
                Group {
                    if let picture {
                        Image(uiImage: picture).resizable().scaledToFit()
                    } else if isOpen {
                        TrophyView(trophy: item.trophy, isSolid: !isFlat && Trophy.isSolid) { landings += 1 }
                            .id([kind, plays])
                            .onAppear { probe.start() }
                    } else {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                    }
                }
                .frame(maxWidth: 360)
                Text(verbatim: "landed \(landings) tapped \(taps)\(taps > 0 ? probe.turned : "")").accessibilityIdentifier("trophy-events")
                Text(verbatim: costs.joined(separator: "\n")).accessibilityIdentifier("trophy-costs")
            }
            .font(APEXFont.mono(10))
            .foregroundStyle(isLight ? APEXColor.ink : .white.opacity(0.7))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .contentShape(.rect)
        .onTapGesture { taps += 1 }
        .safeAreaInset(edge: .bottom) { controls }
        .task { if Self.measures { await measure() } }
        .transformEnvironment(\._accessibilityReduceMotion) { reduced in
            if ProcessInfo.processInfo.arguments.contains("-fitr-ui-test-reduce-motion") { reduced = true }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { kind = (kind + 1) % Self.trophies.count; landings = 0; picture = nil } label: {
                Text(verbatim: Self.trophies[kind].name).frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityIdentifier("trophy-next")
            Button { plays += 1; landings = 0; picture = nil } label: { Image(systemName: "play.fill").frame(width: 56, height: 44) }
                .accessibilityIdentifier("trophy-play")
            Button { Task { picture = await Self.trophies[kind].trophy.picture(side: 1080) } } label: { Image(systemName: "photo").frame(width: 56, height: 44) }
                .accessibilityIdentifier("trophy-picture")
        }
        .dynamicTypeSize(.large)
        .padding(.horizontal, 18)
        .background(.bar)
    }

    /// Six openings of the same object, one after the other, and what each one cost and left behind.
    private func measure() async {
        try? await Task.sleep(for: .seconds(3))
        costs = ["closed \(TrophyProbe.megabytes)"]
        for opening in 1...6 {
            landings = 0
            isOpen = true
            try? await Task.sleep(for: .seconds(2.6))
            let open = probe.report
            let atRest = probe.frames
            try? await Task.sleep(for: .seconds(1))
            let idle = probe.frames - atRest
            isOpen = false
            try? await Task.sleep(for: .seconds(1))
            costs.append("\(opening): \(open), idle frames \(idle), landed \(landings), left \(TrophyProbe.megabytes), views \(probe.view == nil ? 0 : 1)")
        }
        costs.append("done")
        print(costs.joined(separator: "\n"))
    }
}

/// Watches the view from outside, so the real one carries nothing for it.
@MainActor private final class TrophyProbe: NSObject {
    private(set) weak var view: SCNView?
    private var link: CADisplayLink?
    private var began = 0.0, last = 0.0, longest = 0.0, most = 0
    private let counter = FrameCounter()
    var frames: Int { counter.values.frames }
    /// How far a finger turned it at most, and how far it still is from its place, in degrees.
    var turned: String { " turned \(Int(counter.values.furthest * 180 / .pi)) now \(Int(counter.values.turn * 180 / .pi))" }

    var report: String {
        let first = counter.values.first.map { String(format: "%.0f", ($0 - began) * 1000) } ?? "none"
        return "first frame \(first) ms, longest stop of the page \(String(format: "%.0f", longest * 1000)) ms, frames \(frames), most \(most)"
    }

    func start() {
        link?.invalidate()
        counter.reset()
        view = nil
        began = CACurrentMediaTime()
        (last, longest, most) = (began, 0, 0)
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        longest = max(longest, now - last)
        last = now
        most = max(most, Self.megabytes)
        if view == nil, let found = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first.flatMap(Self.scene) {
            view = found
            found.delegate = counter
        }
        let pause = UserDefaults.standard.double(forKey: "fitr-ui-test-trophy-pause")
        if pause > 0, let first = counter.values.first, now - first >= pause { view?.scene?.isPaused = true }
        if now - began > 2.5 { link?.invalidate() }
    }

    private static func scene(in view: UIView) -> SCNView? {
        view as? SCNView ?? view.subviews.lazy.compactMap(scene).first
    }

    static var megabytes: Int {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Int(info.phys_footprint / 1_048_576)
    }
}

private final class FrameCounter: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0, first: Double?, turn: Float = 0, furthest: Float = 0
    var values: (frames: Int, first: Double?, turn: Float, furthest: Float) { lock.withLock { (frames, first, turn, furthest) } }
    func reset() { lock.withLock { (frames, first, turn, furthest) = (0, nil, 0, 0) } }

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        let angle = abs(scene.rootNode.childNode(withName: "hand", recursively: true)?.presentation.eulerAngles.y ?? 0)
        lock.withLock {
            frames += 1
            turn = angle
            furthest = max(furthest, angle)
            if first == nil { first = CACurrentMediaTime() }
        }
    }
}
#endif
