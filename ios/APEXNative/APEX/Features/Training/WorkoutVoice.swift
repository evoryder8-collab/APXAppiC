import AVFoundation
import CryptoKit
import Foundation

/// One piece of a spoken line: a recorded clip when the app has it, otherwise the phone's own voice says `fallback`.
struct VoicePart {
    let clip: URL?
    let fallback: String

    /// The parts of a line that are said. Where the recorded coach speaks, the phone's own voice stays out, so the
    /// two are never heard in one workout: a part with no recording (an exercise name not downloaded yet) is unsaid.
    static func said(_ parts: [VoicePart], recordedCoach: Bool) -> [VoicePart] {
        recordedCoach ? parts.filter { $0.clip != nil } : parts
    }

    /// A line recorded for every language (`Tools/workout-voice/lines.mjs`), e.g. `count.3` or `set.set.2.4`.
    @MainActor
    static func line(_ id: String, fallback: String) -> VoicePart {
        let language = LanguageState.shared.language.rawValue
        return VoicePart(clip: Bundle.main.url(forResource: id, withExtension: "m4a", subdirectory: "WorkoutVoice/\(language)"),
                         fallback: fallback)
    }

    /// An exercise name, once its clip has been downloaded to this phone.
    @MainActor
    static func exercise(spoken: String) -> VoicePart {
        let file = WorkoutVoiceNames.file(spoken: spoken, language: LanguageState.shared.language.rawValue)
        return VoicePart(clip: FileManager.default.fileExists(atPath: file.path) ? file : nil, fallback: spoken)
    }

    /// A motivational take from one pool: the take heard least recently. Nothing when this language has none
    /// recorded, so the phone's voice never reads a pep talk. Picking moves the rotation on, so only call it for a
    /// take that will play.
    @MainActor
    static func boost(_ kind: BoostKind) -> VoicePart? {
        let folder = "WorkoutVoice/\(LanguageState.shared.language.rawValue)"
        var takes: [URL] = []
        while let take = Bundle.main.url(forResource: "boost.\(kind.rawValue).\(takes.count + 1)", withExtension: "m4a", subdirectory: folder) {
            takes.append(take)
        }
        guard !takes.isEmpty else { return nil }
        return VoicePart(clip: takes[WorkoutVoiceRotation.next(kind.rawValue, takes: takes.count) - 1], fallback: "")
    }

    /// How long this part takes to say: the clip's own length, or an estimate for the phone's voice.
    var expectedMilliseconds: Int {
        if let clip, let file = try? AVAudioFile(forReading: clip) {
            return Int(Double(file.length) / file.processingFormat.sampleRate * 1_000)
        }
        return fallback.count * 65
    }
}

/// The pep-talk pools (`Tools/workout-voice/boosts/<lang>.json`).
enum BoostKind: String, CaseIterable {
    case start, warm, final, finale, done

    /// Which pep talk a set call ends with: more of it the closer the finish line.
    static func forSet(_ set: Int, of sets: Int, firstOfWorkout: Bool, lastOfWorkout: Bool) -> BoostKind? {
        if lastOfWorkout { return .finale }
        if firstOfWorkout { return .start }
        if sets >= 2, set == sets { return .final }
        if sets >= 3, set == 2 { return .warm }
        return nil
    }
}

/// Remembers the order each pool's takes were heard in on this phone, so a take comes back only after every
/// other take in its pool has played.
enum WorkoutVoiceRotation {
    static let key = "apex.workout-voice.boost-history"

    /// The next take (1-based): one not heard yet, else the one heard longest ago.
    static func next(_ kind: String, takes: Int, defaults: UserDefaults = .standard) -> Int {
        var history = defaults.dictionary(forKey: key) as? [String: [Int]] ?? [:]
        let heard = (history[kind] ?? []).filter { (1...takes).contains($0) }
        let pick = (1...takes).filter { !heard.contains($0) }.randomElement() ?? heard[0]
        history[kind] = heard.filter { $0 != pick } + [pick]
        defaults.set(history, forKey: key)
        return pick
    }
}

/// Exercise names are voiced once by the `workout-voice` server function and kept on this phone, so the
/// gym needs no signal. Names in a workout are fetched when it opens.
enum WorkoutVoiceNames {
    // shortcut: the file is named by language and words only, so a phone keeps a name it already has after the
    // server's voice changes; change "WorkoutVoice" below to a new folder whenever voices.json changes.
    static func file(spoken: String, language: String) -> URL {
        let digest = SHA256.hash(data: Data("\(language)|\(spoken)".utf8)).map { String(format: "%02x", $0) }.joined()
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "WorkoutVoice/\(language)/\(digest.prefix(32)).mp3")
    }

    /// Fetches the names this phone does not have yet, one at a time; a name that fails is tried next time.
    static func prefetch(_ names: [(name: String, spoken: String)], language: String) async {
        var seen = Set<String>()
        for entry in names where seen.insert(entry.spoken).inserted {
            let destination = file(spoken: entry.spoken, language: language)
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            guard let data = try? await SupabaseService.shared.workoutVoiceClip(name: entry.name, spoken: entry.spoken, language: language),
                  !data.isEmpty else { continue }
            try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: destination, options: .atomic)
        }
    }
}

/// What makes the sound: the audio session, one engine and its two players. iOS answers these calls on the thread that
/// asks, and the audio service can take seconds. So they are made with the first word or beep, on a queue of their own,
/// and never on the main thread.
private final class WorkoutSound: @unchecked Sendable {
    let engine = AVAudioEngine()
    let voicePlayer = AVAudioPlayerNode()
    // A fixed format: the hardware's can read 0 Hz before the session is set up, and connecting to that traps.
    // The recorded clips are made at this rate in mono.
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)
    private let tickPlayer = AVAudioPlayerNode()
    private let tickBuffer: AVAudioPCMBuffer?

    private init() {
        tickBuffer = format.flatMap(Self.tick)
        engine.attach(tickPlayer)
        engine.attach(voicePlayer)
        if let format {
            engine.connect(tickPlayer, to: engine.mainMixerNode, format: format)
            engine.connect(voicePlayer, to: engine.mainMixerNode, format: format)
        }
        tickPlayer.volume = 0.55
    }

    func beep() {
        guard let tickBuffer, engine.isRunning else { return }
        tickPlayer.scheduleBuffer(tickBuffer, at: nil, options: .interrupts)
        if !tickPlayer.isPlaying { tickPlayer.play() }
    }

    /// A short, soft-edged click: two tones that decay in 60 ms, quiet enough to sit under the voice.
    private static func tick(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        guard rate > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 0.06)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = buffer.frameCapacity
        for frame in 0 ..< Int(buffer.frameLength) {
            let t = Double(frame) / rate
            let envelope = min(1, t / 0.002) * exp(-t * 70)
            let value = Float(envelope * (0.7 * sin(2 * .pi * 1_760 * t) + 0.3 * sin(2 * .pi * 2_640 * t)) * 0.8)
            for channel in 0 ..< Int(format.channelCount) { channels[channel][frame] = value }
        }
        return buffer
    }

    private static let queue = DispatchQueue(label: "workout-sound", qos: .userInitiated)
    // Both are touched on `queue` only.
    nonisolated(unsafe) private static var made: WorkoutSound?
    nonisolated(unsafe) private static var sessionActive = false

    /// The running sound, or nothing while iOS refuses it, as during a call.
    static func start() async -> WorkoutSound? {
        await withCheckedContinuation { started in
            queue.async {
                if !sessionActive {
                    let session = AVAudioSession.sharedInstance()
                    try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
                    sessionActive = (try? session.setActive(true)) != nil
                }
                let sound = made ?? WorkoutSound()
                made = sound
                if !sound.engine.isRunning { try? sound.engine.start() }
                // An engine from before a restart of the audio service never runs again. The next word gets a new one.
                if !sound.engine.isRunning { made = nil }
                started.resume(returning: sound.engine.isRunning ? sound : nil)
            }
        }
    }

    /// Other apps' audio comes back to full volume.
    static func end() {
        queue.async {
            made?.tickPlayer.stop()
            made?.engine.stop()
            guard sessionActive else { return }
            sessionActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // The recorded sound of a big moment, touched on `queue` only.
    nonisolated(unsafe) private static var chime: AVAudioPlayer?

    /// `.ambient` keeps to the silent switch and leaves other apps' music alone.
    static func prepareChime(_ file: URL) {
        queue.async {
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
            chime = try? AVAudioPlayer(contentsOf: file)
            chime?.prepareToPlay()
        }
    }

    static func ringChime() { queue.async { chime?.play() } }

    static func isChiming() async -> Bool {
        await withCheckedContinuation { answer in queue.async { answer.resume(returning: chime?.isPlaying == true) } }
    }

    static func fadeChime() {
        queue.async {
            guard let fading = chime else { return }
            chime = nil
            fading.setVolume(0, fadeDuration: 0.3)
            queue.asyncAfter(deadline: .now() + 0.35) { fading.stop() }
        }
    }
}

/// The rep beep and the spoken lines share one audio session and one engine, so they mix instead of ducking
/// each other. Only other apps' music is lowered while the workout talks.
@MainActor
final class WorkoutAudioCoach: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = WorkoutAudioCoach()
    private lazy var speaker: AVSpeechSynthesizer = {
        let speaker = AVSpeechSynthesizer()
        speaker.delegate = self
        return speaker
    }()
    /// Here only while it runs. It belongs to its own queue while it starts and stops.
    private var sound: WorkoutSound?
    private var queue: [VoicePart] = []
    /// Bumped by every stop, so a clip or sentence finishing late cannot start the next part of an old line.
    private var generation = 0
    /// Bumped when the player closes, so a sound that starts late stays unused.
    private var closings = 0
    private var completion: (@MainActor () -> Void)?
    private var speaking: ObjectIdentifier?
    /// From the first word of a line to its last, recorded or not.
    private var isTalking = false
    /// Set per line: the recorded coach is speaking it, so the phone's own voice says none of it.
    private var recordedCoach = false

    /// Starts with the first word or beep, so a muted coach never lowers anyone's music; it then holds for the
    /// whole workout, so music is lowered once, not per rep.
    private func begin() async {
        if sound?.engine.isRunning == true { return }
        sound = nil
        let opened = closings
        let started = await WorkoutSound.start()
        if opened == closings { sound = started }
    }

    /// Called when the player closes.
    func end() {
        stop()
        sound = nil
        closings += 1
        WorkoutSound.end()
    }

    func tick() {
        if let sound, sound.engine.isRunning { sound.beep(); return }
        // A call or another app can stop the engine; the next rep picks it back up.
        let opened = closings
        Task {
            guard opened == closings else { return }
            await begin()
            sound?.beep()
        }
    }

    /// Gets the sound of a big moment ready. While the coach has the word, the moment stays silent.
    func prepareChime(_ file: URL?) {
        // Cut off by a call it has nothing to say any more, though its line never reported an end.
        if let sound, !sound.engine.isRunning { stop() }
        guard let file, !isTalking else { return }
        // The coach's session ignores the silent switch.
        end()
        WorkoutSound.prepareChime(file)
    }

    func ringChime() { WorkoutSound.ringChime() }

    /// For the tests.
    func isChiming() async -> Bool { await WorkoutSound.isChiming() }

    func fadeChime() { WorkoutSound.fadeChime() }

    func stop() {
        generation += 1
        queue = []
        completion = nil
        isTalking = false
        sound?.voicePlayer.stop()
        if speaking != nil { speaker.stopSpeaking(at: .immediate) }
        speaking = nil
    }

    /// A breath between "Bulgarian split squat", "Set two of four" and "Right side".
    static let breath = 140

    /// How long `parts` take to say, breaths included, for the player's fail-safe. Bluetooth headphones finish each
    /// part a few hundred milliseconds late, and the next part waits for that.
    static func expectedMilliseconds(_ parts: [VoicePart]) -> Int {
        parts.reduce(0) { $0 + $1.expectedMilliseconds + breath + 400 }
    }

    /// Speaks the parts in order with a breath between them, then calls `onFinished`.
    func speak(_ parts: [VoicePart], enabled: Bool, onFinished: (@MainActor () -> Void)? = nil) {
        stop()
        guard enabled, !parts.isEmpty else { onFinished?(); return }
        completion = onFinished
        isTalking = true
        let current = generation
        Task {
            guard current == generation else { return }
            await begin()
            guard current == generation else { return }
            recordedCoach = sound != nil && VoicePart.line("cue.rest", fallback: "").clip != nil
            queue = VoicePart.said(parts, recordedCoach: recordedCoach)
            playNext()
        }
    }

    private func playNext() {
        guard !queue.isEmpty else {
            let callback = completion
            completion = nil
            isTalking = false
            callback?()
            return
        }
        let part = queue.removeFirst()
        let current = generation
        if let sound, let url = part.clip, let file = try? AVAudioFile(forReading: url), file.processingFormat == sound.format,
           sound.engine.isRunning {
            sound.voicePlayer.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in self?.partFinished(current) }
            }
            if !sound.voicePlayer.isPlaying { sound.voicePlayer.play() }
            return
        }
        // A pep talk whose clip will not play is skipped, not read out by the phone; so is any part of a recorded line.
        guard !recordedCoach, !part.fallback.isEmpty else { partFinished(current); return }
        let utterance = AVSpeechUtterance(string: part.fallback)
        utterance.rate = 0.48
        utterance.volume = 0.82
        // A voice is found by language and region only, without the calendar part of the Thai locale.
        utterance.voice = AVSpeechSynthesisVoice(language: LanguageState.shared.language.speechCode)
        speaking = ObjectIdentifier(utterance)
        speaker.speak(utterance)
    }

    private func partFinished(_ finishedGeneration: Int) {
        guard finishedGeneration == generation else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.breath))
            guard let self, finishedGeneration == self.generation else { return }
            self.playNext()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.utteranceEnded(identifier) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.utteranceEnded(identifier) }
    }

    private func utteranceEnded(_ identifier: ObjectIdentifier) {
        guard speaking == identifier else { return }
        speaking = nil
        partFinished(generation)
    }
}
