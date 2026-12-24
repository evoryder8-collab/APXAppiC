import PhotosUI
import SwiftUI

/// Two photos chosen to compare, oldest first so BEFORE really is before.
private struct ProgressComparisonPair: Identifiable {
    let before: ProgressPhoto
    let after: ProgressPhoto
    var id: [UUID] { [before.id, after.id] }
}

struct VisualProgressView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var selectedItem: PhotosPickerItem?
    @State private var selectedImage: UIImage?
    @State private var includeStats = true
    @State private var showCamera = false
    @State private var pose = "front"
    @State private var note = ""
    @State private var capturedWeightKG: Double?
    @State private var capturedFraming = ProgressPhotoEngine.FramingMode.full
    /// When an imported photo was taken. Nil for a photo taken just now.
    @State private var capturedDate: Date?
    @State private var isSaving = false
    @State private var saveTask: Task<Void, Never>?
    @State private var saveOperationID: UUID?
    @State private var saveError: String?
    @State private var comparisonSelection: [UUID] = []
    /* The capture flow, in the order the web runs it: brief, frame, save. */
    @State private var showBriefing = false
    @State private var captureIntent: ProgressCaptureIntent?
    @State private var captureOperation: AccountOperationLease?
    @State private var captureRequestID: UUID?
    /// The pair on the comparison screen. It holds its own two photos, so the
    /// screen cannot open with nothing to show, or be emptied by the timeline
    /// reloading underneath it.
    @State private var comparing: ProgressComparisonPair?
    /// The checkpoint opened large from the timeline.
    @State private var opened: ProgressPhoto?
    @State private var preparationTask: Task<Void, Never>?
    @State private var preparationID: UUID?
    /// Older photos loaded as the timeline is scrolled, beyond the first page.
    @State private var earlierPhotos: [ProgressPhoto] = []
    @State private var reachedFirstPhoto = false

    /// Every photo loaded so far, newest first.
    private var photos: [ProgressPhoto] {
        ProgressPhotoEngine.timeline(session.data.progressPhotos, earlier: earlierPhotos)
    }

    /// Replaces the server's answer for older photos, for layout checks.
    var loadEarlier: (([ProgressPhoto]) async throws -> (photos: [ProgressPhoto], reachedEnd: Bool))?
    /// Replaces the signing of a thumbnail's link, for layout checks.
    var signThumbnail: ((ProgressPhoto) async throws -> URL)?

    /// Opens straight on the review of a photo already in hand, or with
    /// photos already ticked for comparison.
    init(
        reviewing image: UIImage? = nil,
        ticked: [UUID] = [],
        loadEarlier: (([ProgressPhoto]) async throws -> (photos: [ProgressPhoto], reachedEnd: Bool))? = nil,
        signThumbnail: ((ProgressPhoto) async throws -> URL)? = nil
    ) {
        _selectedImage = State(initialValue: image)
        _comparisonSelection = State(initialValue: ticked)
        self.loadEarlier = loadEarlier
        self.signThumbnail = signThumbnail
    }

    /// The two ticked photos, once both are on the timeline.
    private var comparisonPair: ProgressComparisonPair? {
        let chosen = comparisonSelection.compactMap { id in
            photos.first { $0.id == id }
        }
        guard chosen.count == 2 else { return nil }
        let ordered = chosen.sorted { $0.localDate < $1.localDate }
        return ProgressComparisonPair(before: ordered[0], after: ordered[1])
    }

    /// SwiftUI writes `nil` through the presentation binding for system and
    /// interactive dismissals. Revoke the account-bound request in that same
    /// turn, before an in-flight camera delegate can publish its image.
    private var capturePresentation: Binding<ProgressCaptureIntent?> {
        Binding(
            get: { captureIntent },
            set: { intent in
                captureIntent = intent
                if intent == nil {
                    revokeCapturePresentation()
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(language.text("Private Visual Progress"), systemImage: "camera.fill")
                        .font(APEXFont.display(31))
                    Text(language.text("Your photos remain private. Compare your physique and the performance signals behind it."))
                        .font(APEXFont.body(14, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let selectedImage {
                    ProgressImageCard(image: selectedImage, title: "New capture", figures: includeStats ? figures(through: (capturedDate ?? .now).apexDateKey) : [])
                    GlassCard(radius: 29, padding: 19) {
                        VStack(alignment: .leading, spacing: 14) {
                            Picker("Pose", selection: $pose) {
                                ForEach(["front", "side", "back"], id: \.self) { pose in
                                    Text(ProgressPhotoEngine.poseName(pose, language: language)).tag(pose)
                                }
                            }
                            .pickerStyle(.segmented)
                            TextField(language.text("Optional note"), text: $note, axis: .vertical)
                                .textFieldStyle(.roundedBorder)
                            StackingRow(spacing: 10, from: .xxxLarge) {
                                Button(language.text("Retake")) { self.selectedImage = nil }
                                    .buttonStyle(.bordered)
                                    .layoutFrame("retake")
                                Button {
                                    guard let operation = session.accountOperationLease() else { return }
                                    let requestID = UUID()
                                    saveTask?.cancel()
                                    saveOperationID = requestID
                                    isSaving = true
                                    saveTask = Task {
                                        await save(selectedImage, operation: operation, requestID: requestID)
                                    }
                                } label: {
                                    if isSaving { ProgressView().tint(.white) }
                                    else { Label(language.text("Save private checkpoint"), systemImage: "lock.fill") }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(APEXColor.violet)
                                .disabled(isSaving)
                                .layoutFrame("save")
                            }
                            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                        }
                    }
                } else {
                    GlassCard(radius: 34, padding: 24) {
                        VStack(spacing: 18) {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 55, weight: .light))
                                .foregroundStyle(APEXColor.violet)
                            Text(language.text("Create a new checkpoint"))
                                .font(APEXFont.display(23))
                            Text(language.text("Use the same pose, distance and lighting for the clearest comparison."))
                                .font(APEXFont.body(13, weight: .medium))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .multilineTextAlignment(.center)
                            StackingRow(from: .xxxLarge) {
                                Button {
                                    guard let operation = session.accountOperationLease() else { return }
                                    captureRequestID = UUID()
                                    captureOperation = operation
                                    showBriefing = true
                                } label: {
                                    Label(language.text("Take progress photo"), systemImage: "camera.fill")
                                }
                                .accessibilityIdentifier("progress-take-photo")
                                .buttonStyle(.borderedProminent)
                                .tint(APEXColor.violet)
                                PhotosPicker(selection: $selectedItem, matching: .images) { [title = language.text("Library")] in
                                    Label(title, systemImage: "photo")
                                }
                                .buttonStyle(.bordered)
                            }
                            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }

                GlassCard(radius: 29, padding: 18) {
                    Toggle(isOn: $includeStats) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text("Totals on photos"))
                                .font(APEXFont.display(18))
                            Text(language.text("Weight lifted, distance, sets, reps, water and strength gained up to each photo"))
                                .font(APEXFont.body(11, weight: .medium, cap: 31))
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                    }
                    .tint(APEXColor.violet)
                }

                if let pair = comparisonPair {
                    VStack(alignment: .leading, spacing: 12) {
                        StackingRow {
                            Text(language.text("Before and after"))
                                .font(APEXFont.display(25))
                            if !textSize.isAccessibilitySize { Spacer() }
                            Button(language.text("Compare")) { comparing = pair }
                                .font(APEXFont.body(12, weight: .bold))
                                .foregroundStyle(APEXColor.violet)
                                .accessibilityIdentifier("progress-compare")
                                .layoutFrame("compare")
                            Button(language.text("Clear")) { comparisonSelection = [] }
                                .font(APEXFont.body(12, weight: .bold))
                        }
                        HStack(spacing: 10) {
                            ForEach([pair.before, pair.after]) { photo in
                                RemoteProgressImageCard(
                                    photo: photo,
                                    title: photo.id == pair.before.id ? "Before" : "After",
                                    compact: true
                                )
                            }
                        }
                        .layoutFrame("pairCards")
                        /* On the photos, unless the text is so large the totals would be taller than them. */
                        .overlay(alignment: .bottom) {
                            if includeStats, !textSize.isAccessibilitySize {
                                ProgressJourneyStrip(figures: between(pair), compact: true)
                                    .padding(8)
                            }
                        }
                        if includeStats, textSize.isAccessibilitySize {
                            ProgressJourneyStrip(figures: between(pair), compact: true)
                        }
                    }
                }

                if photos.isEmpty {
                    GlassCard(radius: 29, padding: 20) {
                        VStack(spacing: 9) {
                            Text(language.text("No synced checkpoints yet"))
                                .font(APEXFont.display(20, cap: 38))
                            Text(language.text("Your existing web progress photos will appear here as soon as their private signed previews are loaded."))
                                .font(APEXFont.body(12, weight: .medium))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    /* Lazy, so the end of the list is only reached by
                       scrolling to it, and that is what asks for older photos. */
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Text(language.text("Timeline"))
                            .font(APEXFont.display(25))
                        Text(language.text("Tap a photo to open it. Tick two to compare."))
                            .font(APEXFont.body(12, weight: .medium))
                            .foregroundStyle(APEXColor.secondaryInk)
                        ForEach(photos) { photo in
                            ProgressTimelineRow(
                                photo: photo,
                                selected: comparisonSelection.contains(photo.id),
                                sign: signThumbnail,
                                open: { opened = photo },
                                toggle: { toggleComparison(photo.id) }
                            )
                            .layoutFrame("timelineRow \(photo.id)")
                        }
                        if !reachedFirstPhoto, photos.count >= ProgressPhotoEngine.pageSize {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .task(id: photos.count) { await loadEarlierPhotos() }
                        }
                    }
                }
            }
            .padding(18)
            .padding(.bottom, 28)
.dockClearance()
        }
        .navigationTitle(language.text("Visual Progress"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedItem) { _, item in
            preparationTask?.cancel()
            guard let item,
                  let operation = session.accountOperationLease() else {
                preparationTask = nil
                preparationID = nil
                return
            }
            let requestID = UUID()
            preparationID = requestID
            preparationTask = Task {
                await prepareSelectedImage(
                    item,
                    operation: operation,
                    requestID: requestID
                )
            }
        }
        .onChange(of: ProgressPhotoEngine.firstPageReach(session.data.progressPhotos)) { _, _ in
            reloadEarlierPhotos()
        }
        .onChange(of: session.data.progressPhotos.map(\.id)) { before, _ in
            /* A photo that has left the first page and is not among the
               older ones may still be on the server. An old photo imported
               here is added to the first page in memory, and the refresh
               that follows keeps only the newest. The older pages were
               loaded without it, so they load again. */
            let shown = Set(photos.map(\.id))
            if before.contains(where: { !shown.contains($0) }) { reloadEarlierPhotos() }
        }
        .onChange(of: session.profile?.userID) { _, _ in
            preparationTask?.cancel()
            preparationTask = nil
            preparationID = nil
            saveTask?.cancel()
            saveTask = nil
            saveOperationID = nil
            isSaving = false
            selectedItem = nil
            selectedImage = nil
            note = ""
            capturedWeightKG = nil
            earlierPhotos = []
            reachedFirstPhoto = false
            saveError = nil
            showBriefing = false
            captureIntent = nil
            captureOperation = nil
            captureRequestID = nil
            comparing = nil
            opened = nil
            comparisonSelection = []
            showCamera = false
        }
        /* A card, not a screen: the briefing is four rules and two choices. */
        .apexPopover(isPresented: $showBriefing) {
            ProgressCaptureBriefing(
                initial: ProgressCaptureIntent(pose: pose, weightUnit: .current(session.data.settings)),
                onCancel: {
                    showBriefing = false
                    captureOperation = nil
                    captureRequestID = nil
                },
                onConfirm: { intent in
                    guard let operation = captureOperation,
                          captureRequestID != nil,
                          session.accountOperationIsCurrent(operation) else {
                        showBriefing = false
                        captureOperation = nil
                        captureRequestID = nil
                        return
                    }
                    showBriefing = false
                    pose = intent.pose
                    note = intent.note
                    captureIntent = intent
                }
            )
        }
        .fullScreenCover(item: capturePresentation, onDismiss: revokeCapturePresentation) { intent in
            if let operation = captureOperation,
               let requestID = captureRequestID,
               session.accountOperationIsCurrent(operation) {
                ProgressCameraView(
                    intent: intent,
                    photos: photos,
                    operation: operation,
                    onClose: {
                        guard captureRequestID == requestID else { return }
                        captureIntent = nil
                        captureOperation = nil
                        captureRequestID = nil
                    },
                    onCaptured: { image, resolved, takenAt in
                        guard captureRequestID == requestID,
                              captureOperation == operation,
                              session.accountOperationIsCurrent(operation) else {
                            if captureRequestID == requestID {
                                captureIntent = nil
                                captureOperation = nil
                                captureRequestID = nil
                            }
                            return
                        }
                        selectedImage = image
                        pose = resolved.pose
                        note = resolved.note
                        capturedWeightKG = resolved.weightKG(forPhotoTakenAt: takenAt)
                        capturedFraming = resolved.framing
                        capturedDate = takenAt
                        captureIntent = nil
                        captureOperation = nil
                        captureRequestID = nil
                    }
                )
            }
        }
        .fullScreenCover(item: $opened) { photo in
            ProgressPhotoViewer(
                photo: photo,
                figures: includeStats ? figures(through: photo.localDate) : [],
                selected: comparisonSelection.contains(photo.id),
                toggle: { toggleComparison(photo.id) },
                onClose: { opened = nil }
            )
            .environment(session)
        }
        .fullScreenCover(item: $comparing) { pair in
            ProgressComparisonView(
                before: pair.before, after: pair.after,
                includeStats: includeStats,
                onClose: { comparing = nil }
            )
            .environment(session)
        }
        .sheet(isPresented: $showCamera) {
            ProgressCameraPicker(image: $selectedImage)
                .ignoresSafeArea()
        }
        .alert("Could not save checkpoint", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button(language.text("OK"), role: .cancel) {}
        } message: {
            Text(language.text(saveError ?? "Please try again."))
        }
    }

    private func revokeCapturePresentation() {
        captureIntent = nil
        captureOperation = nil
        captureRequestID = nil
    }

    /* The first page ends somewhere else now, so the older pages no longer
       join onto it. They load again from where it ends. A tick on a photo
       that leaves with them goes too: only a photo on the timeline can be
       compared. */
    private func reloadEarlierPhotos() {
        earlierPhotos = []
        reachedFirstPhoto = false
        comparisonSelection.removeAll { id in
            !session.data.progressPhotos.contains { $0.id == id }
        }
    }

    /// Read when shown, for the one photo or pair on screen, never for every row of the timeline.
    private func figures(through day: String) -> [ProgressPhotoEngine.Journey.Figure] {
        guard let ownerID = session.accountOperationLease()?.ownerID else { return [] }
        return ProgressPhotoEngine.journey(ownerID: ownerID, through: day, data: session.data)
            .figures(session.progressUnits, language: language)
    }

    private func between(_ pair: ProgressComparisonPair) -> [ProgressPhotoEngine.Journey.Figure] {
        guard let ownerID = session.accountOperationLease()?.ownerID,
              let journey = ProgressPhotoEngine.between(ownerID: ownerID, pair.before, pair.after, data: session.data)
        else { return [] }
        return journey.figures(session.progressUnits, language: language,
                               days: ProgressPhotoEngine.daysBetween(pair.before, pair.after))
    }

    private func toggleComparison(_ id: UUID) {
        if comparisonSelection.contains(id) {
            comparisonSelection.removeAll { $0 == id }
        } else if comparisonSelection.count < 2 {
            comparisonSelection.append(id)
        } else {
            comparisonSelection = [comparisonSelection[1], id]
        }
    }

    @MainActor
    private func loadEarlierPhotos() async {
        guard let operation = session.accountOperationLease() else { return }
        do {
            while !Task.isCancelled {
                let reach = ProgressPhotoEngine.firstPageReach(session.data.progressPhotos)
                let asked = earlierPhotos
                let page: (photos: [ProgressPhoto], reachedEnd: Bool)
                if let loadEarlier {
                    page = try await loadEarlier(asked)
                } else {
                    page = try await session.earlierProgressPhotos(after: asked, operation: operation)
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                /* A page is what comes after the photos loaded when it was
                   asked for. If those have changed since, it would leave a
                   hole where it no longer joins on, so it is asked again. */
                guard asked == earlierPhotos,
                      reach == ProgressPhotoEngine.firstPageReach(session.data.progressPhotos) else { continue }
                earlierPhotos = ProgressPhotoEngine.timeline(earlierPhotos, earlier: page.photos)
                reachedFirstPhoto = page.reachedEnd
                return
            }
        } catch {
            /* Asked again the next time the end of the list scrolls into view. */
        }
    }

    @MainActor
    private func prepareSelectedImage(
        _ item: PhotosPickerItem,
        operation: AccountOperationLease,
        requestID: UUID
    ) async {
        defer {
            if preparationID == requestID {
                preparationTask = nil
            }
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  preparationID == requestID,
                  session.accountOperationIsCurrent(operation),
                  let image = UIImage(data: data) else { return }
            selectedImage = image
            capturedWeightKG = nil
            capturedFraming = .full
            capturedDate = ProgressPhotoEngine.takenAt(imageData: data)
        } catch is CancellationError {
            return
        } catch {
            /* A PhotosPicker read failure leaves the capture empty, matching the
               prior behavior. Most importantly, an old owner's failure does not
               publish an alert or any prepared state into the new account. */
            guard preparationID == requestID,
                  session.accountOperationIsCurrent(operation) else { return }
        }
    }

    @MainActor
    private func save(
        _ image: UIImage,
        operation: AccountOperationLease,
        requestID: UUID
    ) async {
        defer {
            if saveOperationID == requestID {
                isSaving = false
                saveTask = nil
            }
        }
        do {
            let normalized = image.apexNormalized(maxDimension: 2_400)
            let thumbnail = normalized.apexNormalized(maxDimension: 600)
            guard let originalData = normalized.jpegData(compressionQuality: 0.88),
                  let thumbnailData = thumbnail.jpegData(compressionQuality: 0.76)
            else { throw VisualProgressError.encodingFailed }
            try await session.saveProgressPhoto(
                original: originalData,
                thumbnail: thumbnailData,
                width: Int(normalized.size.width),
                height: Int(normalized.size.height),
                pose: pose,
                framing: capturedFraming,
                note: note,
                weightKG: capturedWeightKG,
                date: capturedDate ?? .now,
                operation: operation
            )
            guard saveOperationID == requestID,
                  session.accountOperationIsCurrent(operation) else { return }
            selectedImage = nil
            note = ""
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch is CancellationError {
            return
        } catch {
            guard saveOperationID == requestID,
                  session.accountOperationIsCurrent(operation) else { return }
            saveError = AuthFailureCopy.key(for: error)
        }
    }
}

extension AppSession {
    /// The person's own units: their weight setting, their water setting, and miles when their phone measures in miles.
    var progressUnits: ProgressPhotoEngine.Journey.Units {
        .init(weight: .current(data.settings), miles: Locale.current.measurementSystem != .metric,
              gallons: hydrationPreferences?.displayUnit == "gallons")
    }
}

/// What it took to get to a photo, on the photo: thin dark glass low on it, the work leading and the rest quiet beside it.
struct ProgressJourneyStrip: View {
    let figures: [ProgressPhotoEngine.Journey.Figure]
    var compact = false
    @ScaledMetric(relativeTo: .body) private var dot: CGFloat = 3
    @ScaledMetric(relativeTo: .body) private var spacing: CGFloat = 15
    /// How far above the line's baseline a dot's middle sits: the middle of the small letters.
    @ScaledMetric(relativeTo: .body) private var raise: CGFloat = 3.5

    var body: some View {
        if let lead = figures.first(where: { $0.kind != .days }) ?? figures.first {
            let rest = figures.filter { $0 != lead }
            let quiet = (lead.detail.map { [quietText($0)] } ?? []) + rest.flatMap { figure in
                [quietText(figure.caption, value: figure.value)] + (figure.detail.map { [quietText($0)] } ?? [])
            }
            VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                // The caption moves under the number when both do not fit; a number too wide for the line is set
                // a step smaller rather than broken or cut.
                DottedFlow(spacing: 7, dot: 0, raise: 0, lineSpacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        ForEach(compact ? [24, 18, 14] : [32, 24, 18], id: \.self) { size in
                            leadValue(lead.value, size: CGFloat(size))
                        }
                    }
                    .layoutFrame("lead")
                    Color.clear
                    Text(lead.caption)
                        .font(APEXFont.body(compact ? 11 : 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                if !quiet.isEmpty {
                    DottedFlow(spacing: spacing, dot: dot, raise: compact ? raise * 0.85 : raise,
                               lineSpacing: compact ? 2 : 3) {
                        ForEach(quiet.indices, id: \.self) { index in
                            if index > 0 {
                                Circle().fill(.white.opacity(0.35)).layoutFrame("dot \(index)")
                            }
                            Text(quiet[index]).layoutFrame("quiet \(index)")
                        }
                    }
                }
            }
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 9 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: compact ? 18 : 24, style: .continuous))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: compact ? 18 : 24, style: .continuous))
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([lead] + rest).map(\.spoken).joined(separator: ". "))
            .layoutFrame(compact ? "betweenStrip" : "journeyStrip")
        }
    }

    private func leadValue(_ value: String, size: CGFloat) -> some View {
        Text(value)
            .font(APEXFont.display(size, weight: .heavy))
            .foregroundStyle(LinearGradient(colors: [.white, Color(red: 0.82, green: 0.78, blue: 1)],
                                            startPoint: .top, endPoint: .bottom))
            .shadow(color: APEXColor.violet.opacity(0.8), radius: 12)
    }

    /// One quiet figure, its number held to its caption, or a detail on its own.
    private func quietText(_ words: String, value: String? = nil) -> AttributedString {
        var caption = AttributedString(words)
        caption.font = APEXFont.body(compact ? 10 : 12, weight: .medium)
        caption.foregroundColor = .white.opacity(0.62)
        guard let value else { return caption }
        var number = AttributedString(value + "\u{00A0}")
        number.font = APEXFont.display(compact ? 13 : 15, weight: .bold)
        number.foregroundColor = .white
        return number + caption
    }
}

/// Lays figures out like words: a figure moves to the next line whole, a dot sits only between two figures on one
/// line, and a figure wider than the line has a line of its own. Its subviews alternate figure, dot, figure.
private struct DottedFlow: Layout {
    let spacing: CGFloat
    let dot: CGFloat
    let raise: CGFloat
    let lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: bounds.width, subviews).frames
        for index in subviews.indices {
            let frame = frames[index] ?? .zero
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  proposal: ProposedViewSize(frame.size))
        }
    }

    /// Each shown subview's frame; a dot with no frame ends a line and is not drawn.
    private func arrange(width: CGFloat, _ subviews: Subviews) -> (frames: [Int: CGRect], size: CGSize) {
        var frames: [Int: CGRect] = [:]
        var line: [(index: Int, x: CGFloat, size: CGSize, baseline: CGFloat)] = []
        var top: CGFloat = 0
        var widest: CGFloat = 0
        func endLine() {
            guard !line.isEmpty else { return }
            let ascent = line.map(\.baseline).max() ?? 0
            let descent = line.map { $0.size.height - $0.baseline }.max() ?? 0
            for (position, item) in line.enumerated() {
                frames[item.index] = CGRect(origin: CGPoint(x: item.x, y: top + ascent - item.baseline), size: item.size)
                if position > 0 {
                    frames[item.index - 1] = CGRect(x: item.x - spacing / 2 - dot / 2, y: top + ascent - raise - dot / 2,
                                                    width: dot, height: dot)
                }
            }
            widest = max(widest, line.last.map { $0.x + $0.size.width } ?? 0)
            top += ascent + descent + lineSpacing
            line = []
        }
        for index in stride(from: 0, to: subviews.count, by: 2) {
            let ideal = subviews[index].sizeThatFits(.unspecified)
            let fits = ideal.width <= width
            let proposal = fits ? ProposedViewSize(ideal) : ProposedViewSize(width: width, height: nil)
            let size = fits ? ideal : subviews[index].sizeThatFits(proposal)
            let baseline = subviews[index].dimensions(in: proposal)[.firstTextBaseline]
            var x = line.last.map { $0.x + $0.size.width + spacing } ?? 0
            if !line.isEmpty, x + size.width > width {
                endLine()
                x = 0
            }
            line.append((index, x, size, baseline))
            if !fits { endLine() }
        }
        endLine()
        return (frames, CGSize(width: widest, height: max(0, top - lineSpacing)))
    }
}

private struct ProgressImageCard: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let image: UIImage
    let title: String
    let figures: [ProgressPhotoEngine.Journey.Figure]

    var body: some View {
        VStack(spacing: 12) {
            card
            // Under the photo where the text is so large that the totals would be taller than it.
            if textSize.isAccessibilitySize { ProgressJourneyStrip(figures: figures) }
        }
    }

    private var card: some View {
        ZStack(alignment: .bottomLeading) {
            /* Over a layer the width of the page, so a square or landscape
               photo is cropped by the card rather than widening the page. */
            Color.clear
                .overlay {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.68)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(language.text(title).uppercased(with: language.language.locale))
                    .font(APEXFont.mono(11))
                    .tracking(1.5)
                    .foregroundStyle(.white)
                if !textSize.isAccessibilitySize { ProgressJourneyStrip(figures: figures) }
            }
            .padding(12)
        }
        .frame(height: 470)
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .layoutFrame("reviewCard")
    }
}

private struct ProgressTimelineRow: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let photo: ProgressPhoto
    let selected: Bool
    let sign: ((ProgressPhoto) async throws -> URL)?
    let open: () -> Void
    let toggle: () -> Void
    /// The thumbnail's signed link, and when it was signed.
    @State private var thumbnail: (url: URL, signedAt: Date)?

    var body: some View {
        GlassCard(radius: 23, padding: 12) {
            HStack(spacing: 6) {
                Button(action: open) {
                    StackingRow(spacing: 13) {
                        AsyncImage(url: thumbnail?.url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                ZStack {
                                    APEXColor.violet.opacity(0.1)
                                    Image(systemName: "lock.fill").foregroundStyle(APEXColor.violet)
                                }
                            }
                        }
                        .frame(width: 62, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(language.dateKey(photo.localDate))
                                .font(APEXFont.display(17))
                            Text("\(ProgressPhotoEngine.poseName(photo.pose, language: language)) · \(photo.note.isEmpty ? language.text("Private checkpoint") : photo.note)")
                                .font(APEXFont.body(12, weight: .medium))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                        }
                        if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("progress-open-\(photo.id.uuidString)")

                Button(action: toggle) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(selected ? APEXColor.violet : APEXColor.secondaryInk.opacity(0.4))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.format("Compare %@", language.dateKey(photo.localDate)))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("progress-select-\(photo.id.uuidString)")
                .layoutFrame("select \(photo.id)")
            }
        }
        .task(id: photo.thumbnailPath) {
            guard let operation = session.accountOperationLease() else {
                thumbnail = nil
                return
            }
            /* This runs each time the row scrolls into view. */
            if let thumbnail, ProgressPhotoEngine.keepsSignedLink(signedAt: thumbnail.signedAt) { return }
            do {
                let url: URL
                if let sign {
                    url = try await sign(photo)
                } else {
                    url = try await session.signedProgressURL(
                        for: photo,
                        thumbnail: true,
                        operation: operation
                    )
                }
                guard session.accountOperationIsCurrent(operation) else { return }
                thumbnail = (url, .now)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                thumbnail = nil
            }
        }
    }
}

/// One checkpoint opened large: its date and pose, what it took to get there, and the choice to compare it.
struct ProgressPhotoViewer: View {
    @State private var language = LanguageState.shared
    let photo: ProgressPhoto
    let figures: [ProgressPhotoEngine.Journey.Figure]
    let selected: Bool
    let toggle: () -> Void
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Spacer()
                    Button(language.text("Close"), action: onClose)
                        .font(APEXFont.body(14, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                        .background(.white.opacity(0.12), in: Capsule())
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("progress-photo-close")
                }
                RemoteProgressImageCard(photo: photo, title: photo.pose.uppercased(), figures: figures, compact: false,
                                        fitsPhoto: true)
                if !photo.note.isEmpty {
                    Text(photo.note)
                        .font(APEXFont.body(14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: toggle) {
                    Label(language.text(selected ? "Remove from comparison" : "Add to comparison"),
                          systemImage: selected ? "checkmark.circle.fill" : "circle")
                        .font(APEXFont.body(14, weight: .bold, cap: 38))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(
                            selected ? AnyShapeStyle(APEXColor.violet.gradient) : AnyShapeStyle(.white.opacity(0.1)),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("progress-photo-compare")
            }
            .padding(18)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress-photo-viewer")
    }
}

private struct RemoteProgressImageCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let photo: ProgressPhoto
    let title: String
    var figures: [ProgressPhotoEngine.Journey.Figure] = []
    let compact: Bool
    /// Drawn in the photo's own shape, never wider than a portrait card, rather than at the list's fixed height.
    var fitsPhoto = false
    @State private var imageURL: URL?

    /// The totals sit under the photo where the text is so large that they would be taller than it.
    private var figuresBelow: Bool { textSize.isAccessibilitySize && !figures.isEmpty }

    var body: some View {
        VStack(spacing: 12) {
            sized
                .clipShape(RoundedRectangle(cornerRadius: compact ? 24 : 34, style: .continuous))
                .layoutFrame("photoCard")
            if figuresBelow { ProgressJourneyStrip(figures: figures) }
        }
        .task(id: photo.storagePath) {
            guard let operation = session.accountOperationLease() else {
                imageURL = nil
                return
            }
            do {
                let url = try await session.signedProgressURL(
                    for: photo,
                    thumbnail: false,
                    operation: operation
                )
                guard session.accountOperationIsCurrent(operation) else { return }
                imageURL = url
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                imageURL = nil
            }
        }
    }

    @ViewBuilder private var sized: some View {
        if fitsPhoto {
            card.frame(maxWidth: .infinity)
                .aspectRatio(min(0.8, ProgressPhotoEngine.comparisonAspectRatio(photo, photo)), contentMode: .fit)
        } else {
            card.frame(maxWidth: .infinity).frame(height: compact ? 330 : 470)
        }
    }

    private var card: some View {
        ZStack(alignment: compact ? .topLeading : .bottomLeading) {
            Color.clear.overlay {
                AsyncImage(url: imageURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if phase.error != nil {
                        ContentUnavailableView("Preview unavailable", systemImage: "photo.badge.exclamationmark")
                    } else {
                        ZStack {
                            APEXColor.violet.opacity(0.1)
                            ProgressView()
                        }
                    }
                }
            }
            .clipped()

            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: compact ? .top : .bottom)

            VStack(alignment: .leading, spacing: compact ? 4 : 10) {
                VStack(alignment: .leading, spacing: compact ? 4 : 7) {
                    Text(language.text(title).uppercased(with: language.language.locale))
                        .font(APEXFont.mono(compact ? 8 : 11))
                        .tracking(1.2)
                    Text(language.dateKey(photo.localDate))
                        .font(APEXFont.mono(compact ? 7 : 9))
                        .opacity(0.82)
                }
                .foregroundStyle(.white)
                .accessibilityElement(children: .combine)
                if !figures.isEmpty, !figuresBelow { ProgressJourneyStrip(figures: figures) }
            }
            .padding(compact ? 10 : 12)
        }
    }
}

enum VisualProgressError: LocalizedError {
    case encodingFailed

    var errorDescription: String? {
        "FITR MAX could not prepare this photo without losing quality."
    }
}

private extension UIImage {
    func apexNormalized(maxDimension: CGFloat) -> UIImage {
        let largest = max(size.width, size.height)
        let scale = min(1, maxDimension / max(largest, 1))
        let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: target))
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

private struct ProgressCameraPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    @Binding var image: UIImage?

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: ProgressCameraPicker
        init(parent: ProgressCameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.image = info[.originalImage] as? UIImage
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
