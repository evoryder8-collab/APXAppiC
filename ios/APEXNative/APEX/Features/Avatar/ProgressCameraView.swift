import AVFoundation
import SwiftUI
import UIKit

/*
 * The progress camera, matching the web's ProgressCamera.
 *
 * The stock system picker cannot do the one thing this feature needs: show
 * the previous photo underneath the live preview so the next one can be
 * aligned to it. That ghost, the pose guides and the self-timer are the whole
 * reason two photos taken weeks apart are comparable at all.
 *
 * The microphone is never configured, and the session is torn down on the way
 * out, so the camera runs only while this screen is on screen.
 */
@MainActor
@Observable
final class ProgressCameraController: NSObject {
    /* AVCaptureSession is not Sendable, and starting it blocks. It is driven
       from one serial queue, which is the arrangement AVFoundation expects,
       and never touched concurrently from anywhere else. */
    nonisolated(unsafe) let session = AVCaptureSession()
    nonisolated private let sessionQueue = DispatchQueue(label: "ch.apexperformance.progress-camera")
    nonisolated(unsafe) private let output = AVCapturePhotoOutput()
    nonisolated(unsafe) private let videoOutput = AVCaptureVideoDataOutput()
    nonisolated(unsafe) private let depthOutput = AVCaptureDepthDataOutput()
    @ObservationIgnored nonisolated(unsafe) private var synchronizer: AVCaptureDataOutputSynchronizer?
    @ObservationIgnored nonisolated(unsafe) private var input: AVCaptureDeviceInput?
    nonisolated private let analyzer = ProgressFrameAnalyzer()
    private(set) var position: AVCaptureDevice.Position = .front
    private(set) var isReady = false
    /// The person refused the camera, or the device forbids it.
    private(set) var accessDenied = false
    /// Live distance and subject reading, when the device can measure it.
    let reading = ProgressDepthAnalyzer()
    private var captured: ((UIImage?) -> Void)?
    /// How the photo being taken is to be cut. Session queue only.
    @ObservationIgnored nonisolated(unsafe) private var cut: (framing: ProgressPhotoEngine.FramingMode, previewAspectRatio: Double)?
    private var lifecycleGeneration: UInt64 = 0
    /* Stands in for the system prompt where there is no camera and nobody to
       answer it, so the screen can be laid out and checked without one. */
    private let accessAnswer: (@Sendable () async -> Bool)?
    /* Stands in for the shutter where there is no camera: the file a shot
       produces, or nil for a shot that fails. */
    nonisolated private let shotAnswer: (@Sendable () -> Data?)?

    init(
        accessAnswer: (@Sendable () async -> Bool)? = nil,
        shotAnswer: (@Sendable () -> Data?)? = nil
    ) {
        self.accessAnswer = accessAnswer
        self.shotAnswer = shotAnswer
        super.init()
    }

    func start(position: AVCaptureDevice.Position = .front) async {
        lifecycleGeneration &+= 1
        let requestGeneration = lifecycleGeneration
        isReady = false
        let granted: Bool
        if let accessAnswer {
            granted = await accessAnswer()
        } else {
            granted = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard Task.isCancelled == false,
              lifecycleGeneration == requestGeneration else { return }
        accessDenied = !granted
        guard granted else { return }
        self.position = position
        await withCheckedContinuation { continuation in
            sessionQueue.async { [self] in
                configureOnQueue(position: position)
                if !session.isRunning { session.startRunning() }
                continuation.resume()
            }
        }
        guard Task.isCancelled == false,
              lifecycleGeneration == requestGeneration else { return }
        isReady = true
    }

    func stop() {
        lifecycleGeneration &+= 1
        isReady = false
        captured = nil
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    /// The camera in use, as the label beside the shutter names it.
    var lensName: String { position == .front ? "FRONT" : "REAR" }

    func flip() {
        let next: AVCaptureDevice.Position = position == .front ? .back : .front
        position = next
        sessionQueue.async { [self] in configureOnQueue(position: next) }
    }

    nonisolated private func configureOnQueue(position: AVCaptureDevice.Position) {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        if let input { session.removeInput(input) }
        /* Video only. The microphone is never requested, which is what lets
           the screen promise camera only, microphone off. */
        /* Prefer a camera that can measure depth: LiDAR on the back of a Pro
           device, TrueDepth on the front. A plain wide-angle still works, it
           simply reports no distance rather than a made-up one. */
        let preferred: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInLiDARDepthCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInTrueDepthCamera, .builtInWideAngleCamera]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: preferred, mediaType: .video, position: position
        )
        guard let device = discovery.devices.first,
              let next = try? AVCaptureDeviceInput(device: device) else { return }
        if session.canAddInput(next) {
            session.addInput(next)
            input = next
        }
        if !session.outputs.contains(output), session.canAddOutput(output) {
            session.addOutput(output)
        }
        if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) {
            videoOutput.alwaysDiscardsLateVideoFrames = true
            session.addOutput(videoOutput)
        }
        if !session.outputs.contains(depthOutput), session.canAddOutput(depthOutput) {
            depthOutput.isFilteringEnabled = true
            session.addOutput(depthOutput)
        }
        configureAnalysis()
    }

    nonisolated private func configureAnalysis() {
        let depthConnected = depthOutput.connection(with: .depthData)?.isEnabled ?? false
        let outputs: [AVCaptureOutput] = depthConnected ? [videoOutput, depthOutput] : [videoOutput]
        let sync = AVCaptureDataOutputSynchronizer(dataOutputs: outputs)
        sync.setDelegate(self, queue: sessionQueue)
        synchronizer = sync
        analyzer.onReading = { [weak self] distance, subject, hasDepth in
            Task { @MainActor [weak self] in
                self?.reading.update(distance: distance, subject: subject, hasDepth: hasDepth)
            }
        }
    }

    /// Takes a photo, cut to the picture that was framed, and answers once:
    /// with it, or with nil when there is none.
    func capture(
        framing: ProgressPhotoEngine.FramingMode,
        previewAspectRatio: Double,
        _ completion: @escaping (UIImage?) -> Void
    ) {
        captured = completion
        sessionQueue.async { [self] in
            cut = (framing, previewAspectRatio)
            if let shotAnswer { return photoTaken(shotAnswer()) }
            /* A session with no live video connection raises an exception
               when asked for a photo, rather than failing. */
            guard output.connection(with: .video)?.isActive == true else { return photoTaken(nil) }
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    /* The session queue's half of the photo delegate. The camera's file is
       decoded and cut here, because on the main actor a full sensor frame
       froze the screen after the countdown. The picture is handed on as the
       sensor saw it. A selfie is not flipped to match its mirrored preview,
       so every saved photo has the person's true left and right and a front
       and a rear photo of one pose can be compared. */
    nonisolated private func photoTaken(_ file: Data?) {
        let image = cut.flatMap { cut in
            file.flatMap { UIImage(data: $0) }?
                .progressCapture(framing: cut.framing, previewAspectRatio: cut.previewAspectRatio)
        }
        Task { @MainActor [weak self] in
            self?.captured?(image)
            self?.captured = nil
        }
    }
}

extension ProgressCameraController: AVCaptureDataOutputSynchronizerDelegate {
    nonisolated func dataOutputSynchronizer(
        _ synchronizer: AVCaptureDataOutputSynchronizer,
        didOutput collection: AVCaptureSynchronizedDataCollection
    ) {
        guard let video = collection.synchronizedData(for: videoOutput) as? AVCaptureSynchronizedSampleBufferData,
              !video.sampleBufferWasDropped,
              let buffer = CMSampleBufferGetImageBuffer(video.sampleBuffer) else { return }
        let depth = (collection.synchronizedData(for: depthOutput) as? AVCaptureSynchronizedDepthData)
            .flatMap { $0.depthDataWasDropped ? nil : $0.depthData }
        analyzer.analyze(pixelBuffer: buffer, depth: depth)
    }
}

extension ProgressCameraController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let file = photo.fileDataRepresentation()
        sessionQueue.async { [self] in photoTaken(file) }
    }
}

extension UIImage {
    /* The picture a capture is saved as. The preview fills the screen with
       the middle of a wider sensor frame, so the photo is cut to the shape
       that was on screen (or to the roomier torso frame) and stored upright.
       Saving the whole frame kept a wider picture than the one lined up. */
    func progressCapture(framing: ProgressPhotoEngine.FramingMode, previewAspectRatio: Double) -> UIImage {
        let ratio = ProgressPhotoEngine.captureAspectRatio(framing, previewAspectRatio: previewAspectRatio)
        guard let crop = ProgressPhotoEngine.coverCrop(
            width: size.width, height: size.height, targetAspectRatio: ratio
        ) else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let target = CGSize(width: crop.width.rounded(), height: crop.height.rounded())
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(at: CGPoint(x: -crop.sx, y: -crop.sy))
        }
    }
}

struct CameraPreviewLayer: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}

/* Where a named control landed on screen. The camera, the comparison and the
   review card each fill the screen with a photo of any shape, and the only
   proof that the photo has not pushed a control off it is to lay the real
   screen out at phone sizes and read these back. */
struct ProgressLayoutFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /* Only a debug build reports frames, which is the build the layout
       tests run. In the app people use, a marked view is the view itself:
       nothing is measured for it and its name is never put together. */
    func layoutFrame(_ name: @autoclosure () -> String) -> some View {
        #if DEBUG
        let name = name()
        return background(GeometryReader { proxy in
            Color.clear.preference(key: ProgressLayoutFrames.self, value: [name: proxy.frame(in: .global)])
        })
        #else
        return self
        #endif
    }
}

struct ProgressCameraView: View {
    @State private var language = LanguageState.shared
    @State private var controller: ProgressCameraController
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var timerSeconds = 5
    @State private var ghost: Double = 0.25
    @State private var showLibrary = false
    @State private var captureFailed = false
    /// Width over height of the live preview, which fills the screen.
    @State private var previewAspectRatio = 9.0 / 19.5
    @State private var libraryImage: UIImage?
    @State private var libraryTakenAt: Date?

    var intent: ProgressCaptureIntent
    /// Every photo the ghost may be chosen from.
    var photos: [ProgressPhoto]
    /// The previous photo in the same pose, shown underneath for alignment.
    private var reference: ProgressPhoto? {
        ProgressPhotoEngine.reference(
            pose: pose, framing: framing, photos: photos, ownerID: operation.ownerID
        )
    }
    let operation: AccountOperationLease
    /// Replaces the signed download of the previous photo, for layout checks.
    var loadReferenceImage: ((ProgressPhoto) async throws -> UIImage?)?
    var onClose: () -> Void

    /// Whether the user has allowed the front camera for progress scans.
    private var allowsFrontCamera: Bool {
        session.data.settings?.addons["allow_front_camera_scanning"]?.boolValue ?? false
    }
    /// The photo, what was chosen for it, and when it was taken if it came
    /// from the library and says so. Nil means now.
    var onCaptured: (UIImage, ProgressCaptureIntent, Date?) -> Void

    @Environment(AppSession.self) private var session
    @State private var referenceImage: UIImage?

    @State private var pose: String
    @State private var framing: ProgressPhotoEngine.FramingMode

    init(
        intent: ProgressCaptureIntent,
        photos: [ProgressPhoto] = [],
        operation: AccountOperationLease,
        controller: ProgressCameraController = ProgressCameraController(),
        loadReferenceImage: ((ProgressPhoto) async throws -> UIImage?)? = nil,
        onClose: @escaping () -> Void,
        onCaptured: @escaping (UIImage, ProgressCaptureIntent, Date?) -> Void
    ) {
        self.intent = intent
        self.photos = photos
        self.operation = operation
        _controller = State(initialValue: controller)
        self.loadReferenceImage = loadReferenceImage
        self.onClose = onClose
        self.onCaptured = onCaptured
        _pose = State(initialValue: intent.pose)
        _framing = State(initialValue: intent.framing)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreviewLayer(session: controller.session)
                .onGeometryChange(for: Double.self) { $0.size.width / max($0.size.height, 1) } action: {
                    previewAspectRatio = $0
                }
                .layoutFrame("preview")
                .ignoresSafeArea()

            if let referenceImage, ghost > 0 {
                /* Drawn over a layer that is exactly the screen. A filled
                   image placed straight in the stack reports its own width,
                   and the stack then lays every control out that wide. */
                Color.clear
                    .overlay {
                        Image(uiImage: referenceImage)
                            .resizable()
                            .scaledToFill()
                            /* The selfie preview is a mirror and saved photos
                               are not, so under it the ghost is mirrored. */
                            .scaleEffect(x: controller.position == .front ? -1 : 1, y: 1)
                            .scaleEffect(reference.map { ProgressPhotoEngine.ghostScale($0) } ?? 1)
                    }
                    .clipped()
                    .opacity(ghost)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }

            if controller.accessDenied { accessNotice } else { guides }
            chrome
            liveReading

            if captureFailed {
                Text(language.text("The camera missed that shot. Tap the shutter to try again."))
                    .font(APEXFont.body(13, weight: .bold, cap: 35))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 28)
                    .allowsHitTesting(false)
            }

            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 96, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(radius: 20)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .task {
            /* Honour the setting. It has existed in Settings since the camera
               did, and nothing has ever read it: the scanner opened on the
               front camera regardless of what the switch said. */
            guard session.accountOperationIsCurrent(operation) else { return }
            await controller.start(position: allowsFrontCamera ? .front : .back)
            guard session.accountOperationIsCurrent(operation) else {
                controller.stop()
                return
            }
        }
        .task(id: reference?.id) {
            /* Switching pose in the camera changes the reference. The old
               pose's photo must not linger while the new one loads, or when
               there is none. */
            referenceImage = nil
            guard session.accountOperationIsCurrent(operation),
                  let reference else { return }
            do {
                let image: UIImage?
                if let loadReferenceImage {
                    image = try await loadReferenceImage(reference)
                } else {
                    let url = try await session.signedProgressURL(
                        for: reference,
                        thumbnail: false,
                        operation: operation
                    )
                    let (data, _) = try await URLSession.shared.data(from: url)
                    image = UIImage(data: data)
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                referenceImage = image
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                referenceImage = nil
            }
        }
        .onDisappear {
            countdownTask?.cancel()
            countdownTask = nil
            countdown = nil
            controller.stop()
        }
        .animation(.snappy(duration: 0.2), value: countdown)
        .sheet(isPresented: $showLibrary) {
            ProgressLibraryPicker(image: $libraryImage, takenAt: $libraryTakenAt)
        }
        .onChange(of: libraryImage) { _, image in
            guard session.accountOperationIsCurrent(operation), let image else { return }
            onCaptured(image, resolvedIntent, libraryTakenAt)
        }
    }

    /* The one number that makes two photos comparable, and what the camera
       can actually see. Placed high and out of the guide so it never sits
       over the body being framed. */
    private var liveReading: some View {
        let reading = controller.reading
        return VStack {
            Spacer().frame(height: 108)
            // Two capsules side by side, or one below the other where their words are too wide for the screen.
            let capsules = Group {
                if let distance = reading.distanceText.map(language.decimal) {
                    HStack(spacing: 6) {
                        Image(systemName: "ruler")
                            .font(.system(size: 10, weight: .bold))
                        Text(distance)
                            .font(APEXFont.mono(12, weight: .bold, cap: 18))
                        if let hint = reading.placementHint {
                            Text(language.text(hint).uppercased())
                                .font(APEXFont.mono(8, weight: .bold, cap: 12))
                                .tracking(0.8)
                        }
                    }
                    .foregroundStyle(reading.isWellPlaced ? APEXColor.green : Color(red: 0.99, green: 0.90, blue: 0.54))
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(.black.opacity(0.45), in: Capsule())
                }
                if reading.subject != .none {
                    HStack(spacing: 6) {
                        Image(systemName: reading.subject.systemImage)
                            .font(.system(size: 10, weight: .bold))
                        Text(language.text(reading.subject.label).uppercased())
                            .font(APEXFont.mono(8, weight: .bold, cap: 12))
                            .tracking(0.8)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(.black.opacity(0.45), in: Capsule())
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { capsules }
                VStack(spacing: 8) { capsules }
            }
            Spacer()
        }
        .allowsHitTesting(false)
        .animation(.snappy(duration: 0.2), value: reading.subject)
    }

    private var resolvedIntent: ProgressCaptureIntent {
        var next = intent
        next.pose = pose
        next.framing = framing
        return next
    }

    @ViewBuilder
    private var guides: some View {
        switch framing {
        case .full:
            ZStack {
                FullBodyGuideShape().stroke(.white.opacity(0.88), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                FullBodyCentreLine().stroke(Color(red: 0.77, green: 0.71, blue: 0.99).opacity(0.42), style: .init(lineWidth: 1, dash: [5, 8]))
                FullBodyFloorLine().stroke(Color(red: 0.99, green: 0.90, blue: 0.54), style: .init(lineWidth: 2, dash: [7, 7]))
            }
            .layoutFrame("guide")
            .padding(.horizontal, 44)
            .padding(.top, 118)
            .padding(.bottom, 168)
            .allowsHitTesting(false)
            .overlay(alignment: .bottom) { hint("HEAD AND FEET INSIDE THE GUIDE") }
        case .torso:
            ZStack {
                TorsoGuideShape().stroke(.white.opacity(0.9), style: .init(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                TorsoCentreLine().stroke(Color(red: 0.77, green: 0.71, blue: 0.99).opacity(0.48), style: .init(lineWidth: 1.5, dash: [6, 9]))
                TorsoBoundsShape().stroke(Color(red: 0.99, green: 0.90, blue: 0.54).opacity(0.78), style: .init(lineWidth: 1.5, dash: [8, 10]))
            }
            .layoutFrame("guide")
            .padding(.horizontal, 24)
            .padding(.top, 130)
            .padding(.bottom, 180)
            .allowsHitTesting(false)
            .overlay(alignment: .bottom) { hint("HEAD, SHOULDERS AND WAIST INSIDE THE GUIDE") }
        case .free:
            EmptyView()
        }
    }

    /* Without the camera there is nothing to frame, so the outline gives way
       to the reason and the one tap that fixes it. Close and Library still
       work underneath. */
    private var accessNotice: some View {
        VStack(spacing: 10) {
            Text(language.text("Camera access is off"))
                .font(APEXFont.display(20, cap: 36))
            Text(language.text("Enable Camera for FITR MAX in Settings to take progress photos."))
                .font(APEXFont.body(13, weight: .medium, cap: 25))
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(language.text("Open Settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(APEXFont.body(14, weight: .bold, cap: 24))
            .foregroundStyle(.black)
            .padding(.horizontal, 18)
            .frame(height: 42)
            .background(.white, in: Capsule())
            .buttonStyle(.plain)
            .padding(.top, 4)
            .layoutFrame("openSettings")
        }
        .foregroundStyle(.white)
        .padding(22)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .layoutFrame("cameraDenied")
        .padding(.horizontal, 28)
    }

    private func hint(_ text: String) -> some View {
        Text(language.text(text).uppercased())
            .font(APEXFont.mono(8, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(Color(red: 0.99, green: 0.95, blue: 0.82))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.35), in: Capsule())
            .layoutFrame("hint")
            /* Clear of the timer row, which starts 168 points up. */
            .padding(.bottom, 175)
            .allowsHitTesting(false)
    }

    /// The controls lie over a live picture of the whole body, in rows of a set height, so their words grow only as
    /// far as those rows hold them.
    private var chrome: some View {
        VStack {
            VStack(spacing: 10) {
                HStack {
                    Button(language.text("Close"), action: closeCamera)
                        .font(APEXFont.body(14, weight: .bold, cap: 18))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(.black.opacity(0.4), in: Capsule())
                        .layoutFrame("close")
                    Spacer()
                    segmented(
                        options: [("FRONT", "front"), ("SIDE", "side"), ("BACK", "back")],
                        selected: pose
                    ) { pose = $0 }
                    .layoutFrame("pose")
                }
                segmented(
                    options: [
                        ("FULL BODY", ProgressPhotoEngine.FramingMode.full.rawValue),
                        ("TORSO", ProgressPhotoEngine.FramingMode.torso.rawValue),
                        ("FREE", ProgressPhotoEngine.FramingMode.free.rawValue),
                    ],
                    selected: framing.rawValue,
                    tint: Color(red: 0.83, green: 0.78, blue: 1.0)
                ) { raw in
                    if let mode = ProgressPhotoEngine.FramingMode(rawValue: raw) { framing = mode }
                }
                .layoutFrame("framing")
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            Spacer()

            VStack(spacing: 14) {
                // Beside the slider "Kamera wechseln" has no room for a whole word on a narrow phone: the symbol then.
                ViewThatFits(in: .horizontal) {
                    timerRow(cap: 16) { WholeWordText(text: language.text("Flip camera")) }
                    ForEach([16, 13.5, 11] as [CGFloat], id: \.self) { cap in
                        timerRow(cap: cap) {
                            Image(systemName: "arrow.triangle.2.circlepath.camera").frame(width: 24, height: 38)
                        }
                    }
                }
                .layoutFrame("timerRow")
                Text(language.text("CAMERA ONLY · MICROPHONE OFF").uppercased())
                    .font(APEXFont.mono(8, weight: .bold, cap: 12))
                    .tracking(1.3)
                    .foregroundStyle(APEXColor.green)

                HStack {
                    Button(language.text("Library")) { showLibrary = true }
                        .font(APEXFont.body(12, weight: .bold, cap: 24))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15)
                        .frame(height: 38)
                        .background(.white.opacity(0.15), in: Capsule())
                        .layoutFrame("library")
                    Spacer()
                    Button(action: beginCountdown) {
                        Circle()
                            .fill(.white.opacity(0.2))
                            .frame(width: 76, height: 76)
                            .overlay(Circle().stroke(.white, lineWidth: 4))
                    }
                    .disabled(!controller.isReady || countdown != nil)
                    .accessibilityLabel(language.format("Take photo in %d seconds", timerSeconds))
                    .accessibilityIdentifier("progress-camera-shutter")
                    .layoutFrame("shutter")
                    Spacer()
                    if allowsFrontCamera {
                        Text(language.text(controller.lensName))
                            .font(APEXFont.mono(10, weight: .bold, cap: 15))
                            .foregroundStyle(.white.opacity(0.6))
                            .fixedSize()
                            .frame(width: 74, alignment: .trailing)
                    } else {
                        /* A height as well as a width. A bare colour takes all
                           the height on offer, which stretched this row up the
                           screen and left the shutter over the outline. */
                        Color.clear.frame(width: 74, height: 1)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .buttonStyle(.plain)
    }

    private func closeCamera() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
        controller.stop()
        onClose()
    }

    private func timerRow(cap: CGFloat, @ViewBuilder flip: () -> some View) -> some View {
        HStack(spacing: 12) {
            timerPicker
            if referenceImage != nil { ghostSlider(cap: cap) }
            Button { controller.flip() } label: { flip() }
                .font(APEXFont.body(11, weight: .bold, cap: cap))
                .foregroundStyle(.white)
                .accessibilityLabel(language.text("Flip camera"))
        }
    }

    private var timerPicker: some View {
        HStack(spacing: 4) {
            ForEach([3, 5, 10], id: \.self) { value in
                Button { timerSeconds = value } label: {
                    Text("\(value)s")
                        .font(APEXFont.mono(11, weight: .bold, cap: 18))
                        .foregroundStyle(timerSeconds == value ? .black : .white.opacity(0.75))
                        .frame(width: 38, height: 32)
                        .background(timerSeconds == value ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: Capsule())
                }
            }
        }
        .padding(3)
        .background(.black.opacity(0.4), in: Capsule())
    }

    private func ghostSlider(cap: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(language.text("Ghost"))
                .font(APEXFont.body(11, weight: .bold, cap: cap))
                .foregroundStyle(.white)
                .lineLimit(1)
                .layoutFrame("ghostLabel")
                .layoutPriority(1)
            /* On a narrow phone the slider gives way, not the word. With a
               fixed slider the row squeezed the word to nothing, and its
               letters stacked into a capsule tall enough to cover the hint. */
            Slider(value: $ghost, in: 0...0.55, step: 0.05)
                .tint(.white)
                .frame(minWidth: 44, idealWidth: 44, maxWidth: 96)
                .accessibilityLabel(language.text("Ghost opacity"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black.opacity(0.4), in: Capsule())
        .layoutFrame("ghostSlider")
    }

    private func segmented(
        options: [(String, String)],
        selected: String,
        tint: Color = .white,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.1) { label, value in
                Button { onSelect(value) } label: {
                    Text(language.text(label))
                        .font(APEXFont.mono(10, weight: .bold, cap: 13.5))
                        .foregroundStyle(selected == value ? .black : .white.opacity(0.72))
                        .padding(.horizontal, 13)
                        .frame(height: 34)
                        .background(selected == value ? AnyShapeStyle(tint) : AnyShapeStyle(.clear), in: Capsule())
                }
            }
        }
        .padding(3)
        .background(.black.opacity(0.45), in: Capsule())
    }

    private func beginCountdown() {
        countdownTask?.cancel()
        captureFailed = false
        countdown = timerSeconds
        countdownTask = Task {
            while let value = countdown, value > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard Task.isCancelled == false,
                      session.accountOperationIsCurrent(operation) else { return }
                countdown = value - 1
            }
            guard Task.isCancelled == false,
                  session.accountOperationIsCurrent(operation) else { return }
            countdown = nil
            /* What was chosen when the shutter fired: the photo is cut to it
               and saved as it. */
            let shot = resolvedIntent
            controller.capture(framing: shot.framing, previewAspectRatio: previewAspectRatio) { image in
                guard session.accountOperationIsCurrent(operation) else { return }
                guard let image else {
                    captureFailed = true
                    return
                }
                onCaptured(image, shot, nil)
            }
        }
    }
}

struct ProgressLibraryPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    @Binding var image: UIImage?
    @Binding var takenAt: Date?

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ProgressLibraryPicker
        init(parent: ProgressLibraryPicker) { self.parent = parent }
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            /* The date lives in the file, not in the decoded image, and it is
               set first so the photo arrives with it. */
            parent.takenAt = (info[.imageURL] as? URL).flatMap { ProgressPhotoEngine.takenAt(fileURL: $0) }
            parent.image = info[.originalImage] as? UIImage
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
