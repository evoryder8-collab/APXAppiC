@preconcurrency import AVFoundation
import SwiftUI

enum BarcodeScannerPhase: Equatable {
    case scanning
    case lookingUp
    case foodFound
    case message
    case choosingPortion

    var shouldRunCamera: Bool { self == .scanning }

    /// A product whose calories are not known is told as that, never shown or logged as 0 kcal.
    static func result(of response: FoodLookupEnvelope) -> (food: Food?, message: String?) {
        guard let food = response.food else {
            return (nil, response.message ?? "This product is not in the nutrition database yet.")
        }
        return FoodPortionMath.isComplete(food) ? (food, nil) : (nil, FoodPortionMath.problem(food))
    }

    static func resolve(
        codeCaptured: Bool,
        lookingUp: Bool,
        hasFood: Bool,
        hasMessage: Bool,
        choosingPortion: Bool
    ) -> Self {
        if choosingPortion { return .choosingPortion }
        if hasFood { return .foodFound }
        if hasMessage { return .message }
        if lookingUp || codeCaptured { return .lookingUp }
        return .scanning
    }
}

struct BarcodeResultRGB: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    var color: Color { Color(red: red, green: green, blue: blue) }

    fileprivate var relativeLuminance: Double {
        func linear(_ component: Double) -> Double {
            component <= 0.04045
                ? component / 12.92
                : pow((component + 0.055) / 1.055, 2.4)
        }
        return (0.2126 * linear(red)) + (0.7152 * linear(green)) + (0.0722 * linear(blue))
    }
}

enum BarcodeFoundFoodPalette {
    static let statsForeground = BarcodeResultRGB(red: 0.98, green: 0.99, blue: 1.00)
    static let statsBackground = BarcodeResultRGB(red: 0.055, green: 0.065, blue: 0.09)

    static var statsContrastRatio: Double {
        let lighter = max(statsForeground.relativeLuminance, statsBackground.relativeLuminance)
        let darker = min(statsForeground.relativeLuminance, statsBackground.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

struct BarcodeScannerView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    let date: Date
    var onAdd: ((Food, Double, String) -> Void)? = nil
    @State private var code: String?
    @State private var permissionDenied = false
    @State private var food: Food?
    @State private var isLookingUp = false
    @State private var lookupMessage: String?
    @State private var showPortion = false
    /// A product whose label is only partly known, so the rest is completed instead of typed again.
    @State private var incomplete: Food?
    @State private var newFood: OwnFood?
    @State private var correcting: OwnFood?
    @State private var lookupTask: Task<Void, Never>?

    private var scannerPhase: BarcodeScannerPhase {
        BarcodeScannerPhase.resolve(
            codeCaptured: code != nil,
            lookingUp: isLookingUp,
            hasFood: food != nil,
            hasMessage: lookupMessage != nil,
            choosingPortion: showPortion
        )
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !session.isDeveloperSandbox && scannerPhase.shouldRunCamera && Self.testCode == nil {
                CameraBarcodeScanner(
                    code: $code,
                    permissionDenied: $permissionDenied,
                    isActive: true
                )
                    .ignoresSafeArea()
            }

            LinearGradient(colors: [.black.opacity(0.7), .clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack {
                if session.isDeveloperSandbox { DeveloperSandboxNotice().foregroundStyle(.white) }
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(.black.opacity(0.48), in: Circle())
                    }
                    .accessibilityLabel(language.text("Close"))
                    Spacer()
                    Text(language.text("SCAN FOOD BARCODE"))
                        .font(APEXFont.mono(11))
                        .tracking(1.5)
                        .foregroundStyle(.white)
                    Spacer()
                    Color.clear.frame(width: 46, height: 46)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)

                Spacer()

                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(APEXColor.amber, style: StrokeStyle(lineWidth: 3, dash: [25, 8]))
                    .frame(width: 304)
                    .frame(minHeight: 100, maxHeight: 194)
                    .overlay {
                        Image(systemName: "barcode")
                            .font(.system(size: 88, weight: .ultraLight))
                            .foregroundStyle(.white.opacity(0.16))
                    }

                Spacer()

                GlassCard(radius: 28, padding: 19) {
                    VStack(spacing: 8) {
                        if permissionDenied {
                            Text(language.text("Camera access is off"))
                                .font(APEXFont.display(20, cap: 35))
                            Text(language.text("Enable Camera for FITR MAX in Settings to scan food labels."))
                                .font(APEXFont.body(13, weight: .medium, cap: 25))
                                .multilineTextAlignment(.center)
                        } else if isLookingUp {
                            ProgressView()
                            Text(language.text("Reading nutrition data"))
                                .font(APEXFont.display(20, cap: 35))
                            Text(language.text("Checking FITR MAX Food Memory and Open Food Facts"))
                                .font(APEXFont.body(12, weight: .medium, cap: 23))
                                .foregroundStyle(APEXColor.secondaryInk)
                        } else if let food {
                            Text(food.localizedName(language.language))
                                .font(APEXFont.display(20, cap: 35))
                            Text(language.format(
                                "%d kcal · P %d · C %d · F %d per 100",
                                Int((food.kcal100 ?? 0).rounded()),
                                Int((food.protein100 ?? 0).rounded()),
                                Int((food.carbs100 ?? 0).rounded()),
                                Int((food.fat100 ?? 0).rounded())
                            ).replacingOccurrences(of: " ", with: "\u{00A0}").replacingOccurrences(of: "·\u{00A0}", with: "· "))
                                .font(APEXFont.mono(11, weight: .bold))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(BarcodeFoundFoodPalette.statsForeground.color)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 9)
                                .background(
                                    BarcodeFoundFoodPalette.statsBackground.color,
                                    in: Capsule(style: .continuous)
                                )
                                .accessibilityIdentifier("barcode-found-macros")
                            Button(language.text("Choose portion")) { showPortion = true }
                                .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.amber))
                        } else if let lookupMessage {
                            Text(language.text("Barcode read"))
                                .font(APEXFont.display(20, cap: 35))
                            Text(language.text(lookupMessage))
                                .font(APEXFont.body(12, weight: .medium, cap: 23))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(APEXColor.secondaryInk)
                            Button(language.text("Add your own food")) {
                                newFood = incomplete.map {
                                    OwnFood(completing: $0, barcode: code, locale: language.language.locale)
                                } ?? OwnFood(barcode: code)
                            }
                            .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.amber))
                            .accessibilityIdentifier("own-food-add")
                            Button(language.text("Scan another")) { scanAgain() }
                                .buttonStyle(.bordered)
                                .tint(APEXColor.amberDeep)
                                .controlSize(.large)
                        } else {
                            Text(language.text("Hold the barcode inside the frame"))
                                .font(APEXFont.display(18, cap: 32))
                            Text(language.text("FITR MAX detects EAN-8, EAN-13 and UPC labels automatically."))
                                .font(APEXFont.body(12, weight: .medium, cap: 23))
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                // Glass over the black page is too dark for its words.
                .background(APEXColor.canvas, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2) // the page is the camera and does not scroll
                .padding(18)
                .padding(.bottom, 8)
                .layoutPriority(1) // on a small phone the frame gives way, not the words
            }
        }
        .onChange(of: code) { _, newCode in
            guard let newCode else { return }
            guard let operation = session.accountOperationLease() else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            lookupTask?.cancel()
            lookupTask = Task { await lookup(newCode, operation: operation) }
        }
        .onChange(of: session.profile?.userID) { _, _ in
            cancelLookupAndClearResult()
        }
        .onAppear { if let test = Self.testCode, code == nil { code = test } }
        .sheet(item: $newFood, onDismiss: { showPortion = food != nil }) { draft in
            OwnFoodSheet(draft) { saved in
                if saved == nil { scanAgain() } // deleted
                food = saved
                lookupMessage = nil
            }
            .environment(session)
            .apexTaskSheet()
        }
        .onDisappear {
            lookupTask?.cancel()
            lookupTask = nil
        }
        .sheet(isPresented: $showPortion, onDismiss: { (newFood, correcting) = (correcting, nil) }) {
            if let food {
                ScrollView {
                    FoodAmountSheet(
                        food: food,
                        preference: preference(for: food),
                        onClose: { showPortion = false },
                        onEdit: { correcting = $0; showPortion = false }
                    ) { amount, unit in
                        onAdd?(food, amount, unit)
                        if onAdd != nil {
                            showPortion = false
                            dismiss()
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .presentationBackground(APEXColor.canvas)
                .presentationDetents([.large]) // half a page hides the button that adds the food
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
            }
        }
    }

    private func preference(for food: Food) -> FoodPreference? {
        UUID(uuidString: food.id).flatMap { id in
            session.data.foodPreferences.first { $0.foodID == id }
        }
    }

    @MainActor
    private func lookup(_ barcode: String, operation: AccountOperationLease) async {
        isLookingUp = true
        lookupMessage = nil
        defer {
            if session.accountOperationIsCurrent(operation), code == barcode {
                isLookingUp = false
                lookupTask = nil
            }
        }
        do {
            let response = try await session.lookupFood(
                barcode: barcode,
                operation: operation
            )
            guard !Task.isCancelled,
                  session.accountOperationIsCurrent(operation),
                  code == barcode else { return }
            (food, lookupMessage) = BarcodeScannerPhase.result(of: response)
            incomplete = food == nil ? response.food : nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled,
                  session.accountOperationIsCurrent(operation),
                  code == barcode else { return }
            lookupMessage = "The barcode is valid, but nutrition lookup is unavailable right now. Try again when connected."
        }
    }

    @MainActor
    private func cancelLookupAndClearResult() {
        lookupTask?.cancel()
        lookupTask = nil
        newFood = nil
        isLookingUp = false
        scanAgain()
    }

    private func scanAgain() {
        code = nil
        food = nil
        incomplete = nil
        lookupMessage = nil
        showPortion = false
    }

    /// A simulator has no camera, so a UI test names the code that is read.
    private static var testCode: String? {
        #if DEBUG
        APEXRuntimeEnvironment.usesLocalUITestFixture() ? UserDefaults.standard.string(forKey: "fitr-ui-test-barcode") : nil
        #else
        nil
        #endif
    }
}

private struct CameraBarcodeScanner: UIViewControllerRepresentable {
    @Binding var code: String?
    @Binding var permissionDenied: Bool
    let isActive: Bool

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> BarcodeCameraController {
        let controller = BarcodeCameraController()
        controller.delegate = context.coordinator
        controller.setCaptureActive(isActive)
        return controller
    }

    func updateUIViewController(_ uiViewController: BarcodeCameraController, context: Context) {
        context.coordinator.parent = self
        uiViewController.setCaptureActive(isActive)
    }

    static func dismantleUIViewController(
        _ uiViewController: BarcodeCameraController,
        coordinator: Coordinator
    ) {
        uiViewController.setCaptureActive(false)
    }

    final class Coordinator: NSObject, BarcodeCameraControllerDelegate {
        var parent: CameraBarcodeScanner
        init(parent: CameraBarcodeScanner) { self.parent = parent }

        func scannerFound(code: String) {
            guard parent.code == nil else { return }
            parent.code = code
        }

        func scannerPermissionDenied() {
            parent.permissionDenied = true
        }
    }
}

@MainActor
private protocol BarcodeCameraControllerDelegate: AnyObject {
    func scannerFound(code: String)
    func scannerPermissionDenied()
}

private final class BarcodeCameraController: UIViewController, @preconcurrency AVCaptureMetadataOutputObjectsDelegate {
    weak var delegate: BarcodeCameraControllerDelegate?
    private let session = AVCaptureSession()
    private let preview = AVCaptureVideoPreviewLayer()
    private let sessionQueue = DispatchQueue(label: "ch.apexperformance.barcode-camera-session")
    private var captureRequested = false
    private var sessionConfigured = false

    override func viewDidLoad() {
        super.viewDidLoad()
        preview.session = session
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        configurePermission()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setCaptureActive(false)
    }

    func setCaptureActive(_ isActive: Bool) {
        captureRequested = isActive
        guard sessionConfigured else { return }
        let captureSession = session
        sessionQueue.async {
            if isActive {
                if !captureSession.isRunning { captureSession.startRunning() }
            } else if captureSession.isRunning {
                captureSession.stopRunning()
            }
        }
    }

    private func configurePermission() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configureSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    granted ? self?.configureSession() : self?.delegate?.scannerPermissionDenied()
                }
            }
        default:
            /* viewDidLoad runs inside SwiftUI's representable update. Defer the
               binding write so a previously denied camera permission cannot
               mutate SwiftUI state during that update transaction. */
            DispatchQueue.main.async { [weak self] in
                self?.delegate?.scannerPermissionDenied()
            }
        }
    }

    private func configureSession() {
        guard !sessionConfigured else { return }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.ean8, .ean13, .upce]
        sessionConfigured = true
        setCaptureActive(captureRequested)
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue
        else { return }
        delegate?.scannerFound(code: value)
    }
}
