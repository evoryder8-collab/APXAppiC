import AVFoundation
import SwiftUI

/// Motion sheets follow the starting pose of the movement. Paired photographs
/// are always ordered by phase, independent of which phase comes first.
struct GuidedPoseCadence: Decodable {
    enum Phase: String, Decodable { case eccentric, concentric }
    enum Hold: String, Decodable { case eccentric, concentric, mid }

    let first: Phase
    let pause: Hold
    // Throws, jumps and rotations have different paths on the way back.
    var cycle: Bool?
    var turn: Int?
    // Each row of a per-side sheet independently shows one arm's outward travel.
    var firstSide: PlayerTimeline.Side?

    var outwardEnd: Int { firstSide != nil ? 3 : cycle == true ? (turn ?? 4) : 7 }

    func rowOffset(side: PlayerTimeline.Side?, elapsed: Double, duration: Double, target: Int? = nil) -> Int {
        guard let firstSide else { return 0 }
        if let side { return side == firstSide ? 0 : 4 }
        let repIndex = floor(max(0, elapsed) / duration)
        let visibleRep = target.map { min(repIndex, Double(max(0, $0 - 1))) } ?? repIndex
        return visibleRep.truncatingRemainder(dividingBy: 2) == 0 ? 0 : 4
    }

    struct Cue {
        let concentricOpacity: Double
        // The sheet starts at the prescribed starting position in either direction.
        let frame: Int
        let label: String
    }

    func cue(for exercise: Exercise, elapsed: Double, reduceMotion: Bool, hasMotion: Bool = false,
             side: PlayerTimeline.Side? = nil, strides: Int? = nil) -> Cue? {
        guard PlayerTimeline.usesAutomaticCadence(for: exercise),
              exercise.tempoDown > 0, exercise.tempoUp > 0,
              exercise.tempoPause >= 0, elapsed.isFinite,
              exercise.tempoPause == 0 || pause != .mid || (hasMotion && !reduceMotion) else { return nil }

        let duration = PlayerTimeline.repDuration(exercise)
        guard duration.isFinite else { return nil }
        // The counter allows a final fraction of a second to finish the set.
        // Keep the last endpoint visible until the player actually advances.
        let target = strides ?? PlayerTimeline.repTarget(exercise)
        let finished = target.map {
            elapsed >= Double($0) * duration
        } ?? false
        var time = finished ? duration : max(0, elapsed).truncatingRemainder(dividingBy: duration)

        let turn = outwardEnd
        let row = rowOffset(side: side, elapsed: elapsed, duration: duration, target: target)
        for phase in [first, first == .eccentric ? .concentric : .eccentric] {
            let isUp = phase == .concentric
            let travel = isUp ? exercise.tempoUp : exercise.tempoDown
            if phase == first, pause == .mid, time >= travel / 2 {
                if time < travel / 2 + exercise.tempoPause {
                    return Cue(concentricOpacity: 0.5, frame: row + (turn + 1) / 2, label: "Hold")
                }
                time -= exercise.tempoPause
            }
            if time < travel {
                let fraction = time / travel
                let frame = cycle == true
                    ? min(7, phase == first ? Int(fraction * Double(turn)) : turn + Int(fraction * Double(8 - turn)))
                    : row + Int(((phase == first ? fraction : 1 - fraction) * Double(turn)).rounded())
                // Retain the short dissolve for movements with only two photos.
                let progress = min(1, time / min(0.42, travel))
                let mix = reduceMotion && time > 0 ? 1 : progress * progress * (3 - 2 * progress)
                return Cue(concentricOpacity: isUp ? mix : 1 - mix,
                           frame: frame,
                           label: isUp ? "Concentric phase" : "Eccentric phase")
            }
            time -= travel
            if (isUp && pause == .concentric) || (!isUp && pause == .eccentric) {
                if time < exercise.tempoPause {
                    return Cue(concentricOpacity: isUp ? 1 : 0, frame: row + (phase == first ? turn : 0), label: "Hold")
                }
                time -= exercise.tempoPause
            }
        }
        return Cue(concentricOpacity: first == .eccentric ? 1 : 0, frame: row, label: "Hold")
    }
}

enum GuidedArtwork {
    case reference(String)
    case pair(String, GuidedPoseCadence?)

    static let directory = "GuidedArtwork"

    private static let files = Dictionary(uniqueKeysWithValues: (Bundle.main.urls(
        forResourcesWithExtension: "webp", subdirectory: directory
    ) ?? []).map { ($0.deletingPathExtension().lastPathComponent, $0) })

    private static func metadata<Value: Decodable>(_ name: String) -> [String: Value] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: directory),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Value].self, from: data)) ?? [:]
    }

    private static let cadence: [String: GuidedPoseCadence] = metadata("cadence")
    private static let loopDurations: [String: Double] = metadata("loop-seconds")
    private static let repDemoDurations: [String: Double] = metadata("demo-seconds")

    static func movement(_ exercise: Exercise) -> Self? {
        guard let id = ExerciseCatalog.artworkMovementID(for: exercise) else { return nil }
        if files[id] != nil { return .reference(id) }
        guard files[id + "-1"] != nil, files[id + "-2"] != nil else { return nil }
        return .pair(id, cadence[id])
    }

    static var waterBreak: Self? { files["breaktime"] != nil ? .reference("breaktime") : nil }

    var stem: String {
        switch self {
        case .pair(let id, _), .reference(let id): return id
        }
    }

    var poseCadence: GuidedPoseCadence? {
        switch self {
        case .pair(_, let cadence): return cadence
        case .reference(let id): return Self.cadence[id]
        }
    }

    var loopSeconds: Double? {
        guard let seconds = Self.loopDurations[stem], seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }

    func demonstrationSeconds(for exercise: Exercise) -> Double? {
        if let circuit = ExerciseCatalog.postureCircuit, stem == circuit.stem { return circuit.duration }
        if let loopSeconds { return loopSeconds }
        guard poseCadence != nil, !PlayerTimeline.usesAutomaticCadence(for: exercise)
                || !(exercise.tempoDown > 0 && exercise.tempoUp > 0) else { return nil }
        return Self.repDemoDurations[stem] ?? 4
    }

    func demonstrationFrame(for exercise: Exercise, elapsed: Double, reduceMotion: Bool, side: PlayerTimeline.Side? = nil) -> Int? {
        guard poseCadence != nil || loopSeconds != nil else { return nil }
        guard let seconds = demonstrationSeconds(for: exercise) else { return nil }
        return demonstrationFrame(seconds: seconds, elapsed: elapsed, reduceMotion: reduceMotion, side: side)
    }

    var previewSeconds: Double? {
        loopSeconds ?? (poseCadence == nil ? nil : Self.repDemoDurations[stem] ?? 4)
    }

    func demonstrationFrame(seconds: Double, elapsed: Double, reduceMotion: Bool = false, side: PlayerTimeline.Side? = nil) -> Int? {
        guard seconds.isFinite, seconds > 0, elapsed.isFinite else { return nil }
        let row = poseCadence?.rowOffset(side: side, elapsed: reduceMotion ? 0 : elapsed, duration: seconds) ?? 0
        if reduceMotion { return row }
        let time = max(0, elapsed).truncatingRemainder(dividingBy: seconds)
        let phase = time / seconds
        if loopSeconds != nil || poseCadence?.cycle == true { return min(7, Int(phase * 8)) }
        return row + Int((Double(poseCadence?.outwardEnd ?? 7) * (1 - abs(1 - 2 * phase))).rounded())
    }

    // Each movement has one optional 4 × 2 sheet. Reuse the decoded frames
    // across ticks and reps without retaining the entire library in memory.
    @MainActor private static let motionCache: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 2
        return cache
    }()

    @MainActor func motionFrames() -> [UIImage]? {
        let key = (stem + "-motion") as NSString
        guard let url = Self.files[key as String] else { return nil }
        if let frames = Self.motionCache.object(forKey: key) as? [UIImage] { return frames }
        guard let sheet = UIImage(contentsOfFile: url.path)?.cgImage,
              sheet.width.isMultiple(of: 4), sheet.height.isMultiple(of: 2) else { return nil }
        let width = sheet.width / 4
        let height = sheet.height / 2
        var frames = [UIImage]()
        for index in 0..<8 {
            let rect = CGRect(x: index % 4 * width, y: index / 4 * height, width: width, height: height)
            guard let frame = sheet.cropping(to: rect) else { return nil }
            frames.append(UIImage(cgImage: frame))
        }
        Self.motionCache.setObject(frames as NSArray, forKey: key)
        return frames
    }

    @MainActor private static let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 6
        return cache
    }()

    @MainActor static func image(_ stem: String) -> UIImage? {
        let key = stem as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        guard let url = files[stem], let image = UIImage(contentsOfFile: url.path) else { return nil }
        imageCache.setObject(image, forKey: key)
        return image
    }
}

/// The film has its own ascent. Map the workout clock into the two travels,
/// holding at full depth only when a pause was prescribed.
struct FlyingLungePlayback {
    static let url = Bundle.main.url(forResource: "flying_lunge", withExtension: "mp4", subdirectory: GuidedArtwork.directory)
    let seconds: Double
    let rate: Float

    init(elapsed: Double, down: Double = 2, hold: Double = 0, up: Double = 1,
         duration: Double = 3.4, target: Int? = nil) {
        guard elapsed.isFinite, duration.isFinite, duration > 0, down > 0, up > 0, hold >= 0,
              target.map({ elapsed < Double($0) * duration }) ?? true else {
            seconds = 0
            rate = 0
            return
        }
        let t = max(0, elapsed).truncatingRemainder(dividingBy: duration)
        if t < down {
            seconds = 2 * t / down
            rate = Float(2 / down)
        } else if t < down + hold {
            seconds = 2
            rate = 0
        } else if t < down + hold + up {
            seconds = 2 + (t - down - hold) / up
            rate = Float(1 / up)
        } else {
            seconds = min(3.39, 3 + (t - down - hold - up))
            rate = 1
        }
    }
}

/// Run smoothly between player ticks. Seek on a pause, rep boundary or clock correction.
struct GuidedVideo: UIViewRepresentable {
    let url: URL
    let seconds: Double
    let speed: Float

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        let player = AVPlayer()
    }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        let player = surface.player
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        (surface.layer as? AVPlayerLayer)?.player = player
        surface.isUserInteractionEnabled = false
        return surface
    }

    func updateUIView(_ surface: Surface, context: Context) {
        let player = surface.player
        let drift = abs(player.currentTime().seconds - seconds)
        if speed == 0 { player.pause() }
        if drift > (speed == 0 ? 0.04 : 0.13) {
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if speed > 0 && player.rate != speed { player.playImmediately(atRate: speed) }
    }

    static func dismantleUIView(_ surface: Surface, coordinator: ()) {
        surface.player.pause()
        surface.player.replaceCurrentItem(with: nil)
    }
}

struct GuidedArtworkView: View {
    let artwork: GuidedArtwork
    var exercise: Exercise?
    var elapsed: Double = 0
    var advancing = false
    /// Room lead-in holds playback at frame 0 while still showing the exercise clip and step 1.
    var inLeadIn = false
    var mediaMaxHeight: CGFloat?
    var side: PlayerTimeline.Side?
    /// Strides in the set when it is not the planned reps: an alternating lunge runs both legs in one go.
    var strides: Int?
    /// The circuit movement the athlete is on. Without it the clock runs through all of them, as a preview.
    var circuitStep: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared

    func accessibilityValueText(reduceMotion: Bool) -> String {
        if let circuitItem = ExerciseCatalog.postureCircuit, artwork.stem == circuitItem.stem {
            guard advancing || elapsed > 0 || inLeadIn || circuitStep != nil, circuitItem.url != nil else { return "" }
            return circuitItem.caption(at: circuitItem.position(at: elapsed, step: circuitStep).index, language: language)
        }
        let loopFrame = exercise.flatMap { artwork.demonstrationFrame(for: $0, elapsed: elapsed, reduceMotion: reduceMotion, side: side) }
        let frames = exercise == nil ? nil : artwork.motionFrames()
        let cue = exercise.flatMap {
            artwork.poseCadence?.cue(for: $0, elapsed: reduceMotion ? 0 : elapsed,
                                    reduceMotion: reduceMotion && frames == nil, hasMotion: frames != nil, side: side, strides: strides)
        }
        if loopFrame != nil && frames != nil { return language.text("Example pace") }
        return cue.map { language.text($0.label) } ?? ""
    }

    var body: some View { content(reduceMotion: reduceMotion) }

    @ViewBuilder
    func content(reduceMotion: Bool) -> some View {
        let circuitItem = ExerciseCatalog.postureCircuit.flatMap { item in
            artwork.stem == item.stem ? item : nil
        }
        let circuit = circuitItem.flatMap { item in
            (advancing || elapsed > 0 || inLeadIn || circuitStep != nil) ? item : nil
        }
        let position = circuit?.position(at: elapsed, step: circuitStep)
        let loopFrame = exercise.flatMap { artwork.demonstrationFrame(for: $0, elapsed: elapsed, reduceMotion: reduceMotion, side: side) }
        let frames = exercise == nil ? nil : artwork.motionFrames()
        let cue = exercise.flatMap {
            artwork.poseCadence?.cue(for: $0, elapsed: reduceMotion ? 0 : elapsed,
                                    reduceMotion: reduceMotion && frames == nil, hasMotion: frames != nil, side: side, strides: strides)
        }
        Group {
            if let circuit, let url = circuit.url, let position {
                VStack(spacing: 4) {
                    if reduceMotion {
                        originalArtwork(cue)
                            .frame(maxHeight: mediaMaxHeight)
                    } else {
                        GuidedVideo(url: url, seconds: position.seconds, speed: advancing ? 1 : 0)
                            .aspectRatio(4.0 / 3.0, contentMode: .fit)
                            .frame(maxHeight: mediaMaxHeight)
                            .clipShape(.rect(cornerRadius: 18))
                    }
                    Text(circuit.caption(at: position.index, language: language))
                        .font(APEXFont.body(17, weight: .bold, cap: 40))
                        .foregroundStyle(APEXColor.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if artwork.stem == "flying_lunge", let url = FlyingLungePlayback.url, let exercise,
               !reduceMotion, (advancing || elapsed > 0 || inLeadIn), cue != nil || loopFrame != nil {
                let playback = cue == nil ? FlyingLungePlayback(elapsed: elapsed)
                    : FlyingLungePlayback(elapsed: elapsed, down: exercise.tempoDown, hold: exercise.tempoPause,
                                         up: exercise.tempoUp, duration: PlayerTimeline.repDuration(exercise),
                                         target: strides ?? PlayerTimeline.repTarget(exercise))
                VStack(spacing: 0) {
                    GuidedVideo(url: url, seconds: playback.seconds, speed: advancing ? playback.rate : 0)
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        .frame(maxHeight: mediaMaxHeight)
                        .clipShape(.rect(cornerRadius: 18))
                    if loopFrame != nil {
                        Text(language.text("Example pace"))
                            .font(APEXFont.mono(11))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                }
            } else if let frames, let frame = loopFrame ?? cue?.frame {
                VStack(spacing: 0) {
                    photo(frames[frame])
                        .frame(maxHeight: mediaMaxHeight)
                    if loopFrame != nil {
                        Text(language.text("Example pace"))
                            .font(APEXFont.mono(11))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                }
            } else {
                originalArtwork(cue)
                    .frame(maxHeight: mediaMaxHeight)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(language.text(exercise?.name ?? "Water break"))
        .accessibilityValue(accessibilityValueText(reduceMotion: reduceMotion))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier(exercise == nil ? "workout-break-artwork" : "workout-movement-artwork")
    }

    @ViewBuilder
    private func originalArtwork(_ cue: GuidedPoseCadence.Cue?) -> some View {
        switch artwork {
        case .reference(let stem):
            photo(stem)
        case .pair(let stem, _):
            if let cue {
                ZStack {
                    photo(stem + "-1").opacity(1 - cue.concentricOpacity)
                    photo(stem + "-2").opacity(cue.concentricOpacity)
                }
                .animation(advancing && !reduceMotion ? .linear(duration: 0.1) : nil, value: cue.concentricOpacity)
                .id(advancing)
            } else {
                HStack(spacing: 0) {
                    photo(stem + "-1")
                    photo(stem + "-2")
                }
            }
        }
    }

    @ViewBuilder
    private func photo(_ stem: String) -> some View {
        if let image = GuidedArtwork.image(stem) {
            photo(image)
        }
    }

    private func photo(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The overview uses the player's bundled photographs without starting its cadence clock.
struct GuidedPreviewPhoto: View {
    let exercise: Exercise
    var height: CGFloat = 108

    var body: some View {
        if let artwork = GuidedArtwork.movement(exercise) {
            GuidedArtworkView(artwork: artwork)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .accessibilityHidden(true)
        }
    }
}

struct GuidedExerciseLineup: View {
    let exercises: [Exercise]
    let accent: Color
    let prescription: (Exercise) -> String
    @State private var language = LanguageState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                VStack(alignment: .leading, spacing: 6) {
                    StackingRow(alignment: .firstTextBaseline, spacing: 9) {
                        Text((index + 1).formatted(.number.precision(.integerLength(2...))))
                            .font(APEXFont.mono(12, weight: .bold))
                            .foregroundStyle(accent)
                        Text(language.text(exercise.name))
                            .font(APEXFont.body(16, weight: .bold, cap: 25))
                            .foregroundStyle(APEXColor.ink)
                            .accessibilityIdentifier("simple-training-exercise-\(exercise.id.uuidString.lowercased())")
                    }
                    Text(prescription(exercise))
                        .font(APEXFont.mono(12))
                        .foregroundStyle(APEXColor.secondaryInk)
                    GuidedPreviewPhoto(exercise: exercise, height: 150)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if index < exercises.count - 1 { Divider() }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("training-lineup-list")
    }
}
