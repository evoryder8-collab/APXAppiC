import SwiftUI
import UIKit

/*
 * The private comparison, matching the web's PhotoComparison.
 *
 * Two photos side by side, zoomed and panned together or apart, exported as
 * a single card. Synced is the default because moving both at once is what
 * makes a difference in the body visible rather than a difference in framing.
 */
struct ProgressComparisonView: View {
    @Environment(AppSession.self) private var session
    /// At the accessibility text sizes the labels leave the small panels and the header and export card stack.
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    /// Not private, so a layout check can open the screen already zoomed
    /// and panned.
    @State var views = ProgressPhotoEngine.ComparisonViews(
        left: .init(scale: 1, x: 0, y: 0),
        right: .init(scale: 1, x: 0, y: 0)
    )
    @State private var synced = true
    /// The side last touched, which is the one the zoom buttons act on.
    @State private var active = ProgressPhotoEngine.Side.left
    @State private var drags = ProgressPhotoEngine.ComparisonDrags()
    @State private var exported: URL?
    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?

    let before: ProgressPhoto
    let after: ProgressPhoto
    var includeStats = true
    var onClose: () -> Void
    /// Replaces the signed download of each photo, for layout checks.
    var loadImage: ((ProgressPhoto) async throws -> UIImage)?

    /* The screen loads its own photos. Passing them in was how it ended up
       showing two black panels with an export button that had nothing to
       export. */
    @State private var beforeImage: UIImage?
    @State private var afterImage: UIImage?
    @State private var loadFailed = false

    private var daysApart: Int { ProgressPhotoEngine.daysBetween(before, after) }

    /// One answer for the screen and the exported card.
    private var fit: (before: Double, after: Double) { ProgressPhotoEngine.comparisonFit(before, after) }

    /// What happened between the two photos: one span for the header's count, the totals and the exported card.
    private var between: ProgressPhotoEngine.Journey {
        session.accountOperationLease().flatMap {
            ProgressPhotoEngine.between(ownerID: $0.ownerID, before, after, data: session.data)
        } ?? .init()
    }

    private var exportMode: ProgressComparison.ExportMode {
        ProgressComparison.resolveExportMode(session.data.settings?.addons["comparison_export_mode"])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let journey = between
                header(workouts: journey.workouts)
                pair
                if textSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        photoLabel(language.text("BEFORE"), before, alignment: .leading)
                        photoLabel(language.text("AFTER"), after, alignment: .leading)
                    }
                }
                /* Under the panels rather than on them: they are small here, and dragged to inspect the body. */
                if includeStats {
                    ProgressJourneyStrip(figures: journey.figures(session.progressUnits, language: language), compact: true)
                }
                controls
                exportCard
            }
            .padding(18)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(item: $exported) { url in
            ShareSheet(items: [url])
        }
        .task(id: before.id) {
            guard let operation = session.accountOperationLease() else { return }
            do {
                let image = try await load(before, operation: operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                beforeImage = image
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                loadFailed = true
            }
        }
        .task(id: after.id) {
            guard let operation = session.accountOperationLease() else { return }
            do {
                let image = try await load(after, operation: operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                afterImage = image
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                loadFailed = true
            }
        }
        .onChange(of: session.profile?.userID) { _, _ in
            exportTask?.cancel()
            exportTask = nil
            beforeImage = nil
            afterImage = nil
            exported = nil
            loadFailed = false
            isExporting = false
            onClose()
        }
    }

    private func load(
        _ photo: ProgressPhoto,
        operation: AccountOperationLease
    ) async throws -> UIImage {
        guard session.accountOperationIsCurrent(operation) else { throw CancellationError() }
        if let loadImage { return try await loadImage(photo) }
        let url = try await session.signedProgressURL(
            for: photo,
            thumbnail: false,
            operation: operation
        )
        let (data, _) = try await URLSession.shared.data(from: url)
        guard session.accountOperationIsCurrent(operation) else { throw CancellationError() }
        guard let image = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    private func header(workouts: Int) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(language.text("PRIVATE COMPARISON").uppercased())
                    .font(APEXFont.mono(9))
                    .tracking(1.6)
                    .foregroundStyle(Color(red: 0.77, green: 0.71, blue: 0.99))
                Text(holdingFigures(language.count(daysApart, one: "1 day apart", many: "%d days apart")))
                    .font(APEXFont.display(24))
                    .foregroundStyle(.white)
                Text(holdingFigures(language.count(workouts, one: "1 completed workout between", many: "%d completed workouts between")))
                    .font(APEXFont.body(11))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            Button(language.text("Close"), action: onClose)
                .font(APEXFont.body(14, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                .frame(minHeight: 42)
                .background(.white.opacity(0.12), in: Capsule())
                .buttonStyle(.plain)
                .layoutFrame("close")
        }
    }

    private var pair: some View {
        GeometryReader { proxy in
            HStack(spacing: 2) {
                let pane = CGSize(width: (proxy.size.width - 2) / 2, height: proxy.size.height)
                panel(
                    image: beforeImage, photo: before, fit: fit.before,
                    label: language.text("BEFORE"), side: .left, pane: pane
                )
                panel(
                    image: afterImage, photo: after, fit: fit.after,
                    label: language.text("AFTER"), side: .right, pane: pane
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .aspectRatio(
            /* The narrower of the two, so neither photo is cropped to fit. */
            ProgressPhotoEngine.comparisonAspectRatio(before, after) * 2,
            contentMode: .fit
        )
    }

    private func panel(
        image: UIImage?,
        photo: ProgressPhoto,
        fit: Double,
        label: String,
        side: ProgressPhotoEngine.Side,
        pane: CGSize
    ) -> some View {
        let view = side == .left ? views.left : views.right
        let offset = ProgressPhotoEngine.panOffset(view, in: pane)
        return ZStack(alignment: .top) {
            Color.white.opacity(0.04)
            if let image {
                /* Over a layer the size of the panel, so a photo wider than
                   its panel is cropped by it rather than widening it and
                   carrying the label out of sight. */
                Color.clear.overlay {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(view.scale * fit)
                        .offset(x: offset.width, y: offset.height)
                }
            } else if loadFailed {
                VStack(spacing: 6) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 26, weight: .light))
                    Text(language.text("Preview unavailable"))
                        .font(APEXFont.body(10, weight: .semibold, cap: 26))
                }
                .foregroundStyle(.white.opacity(0.4))
            } else {
                ProgressView().tint(.white.opacity(0.6))
            }
            if !textSize.isAccessibilitySize {
                HStack {
                    if side == .right { Spacer() }
                    photoLabel(label, photo, alignment: side == .left ? .leading : .trailing)
                    if side == .left { Spacer() }
                }
                .padding(10)
            }
        }
        .frame(width: pane.width)
        .layoutFrame(side == .left ? "beforePanel" : "afterPanel")
        .contentShape(Rectangle())
        .gesture(
            DragGesture()
                .onChanged { value in
                    active = side
                    views = drags.moved(
                        side, from: value.startLocation, by: value.translation,
                        pane: pane, views: views, synced: synced
                    )
                }
                .onEnded { _ in drags.ended(side) }
        )
        .onTapGesture { active = side }
        .clipped()
    }

    private func photoLabel(_ label: String, _ photo: ProgressPhoto, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label)
                .font(APEXFont.mono(10, weight: .bold))
                .tracking(1.2)
            Text(momentText(photo))
                .font(APEXFont.mono(8))
                .opacity(0.75)
        }
        .foregroundStyle(.white)
        .shadow(radius: 6)
        .layoutFrame(photo.id == before.id ? "beforeLabel" : "afterLabel")
    }

    /// A count stays on one line with the word after it however large the text: never "74" above "days apart".
    private func holdingFigures(_ text: String) -> String {
        text.replacingOccurrences(of: #"(\d) "#, with: "$1\u{00A0}", options: .regularExpression)
    }

    private func momentText(_ photo: ProgressPhoto) -> String {
        let pose = ProgressPhotoEngine.poseName(photo.pose, language: language)
        return "\(ProgressPhotoEngine.moment(photo, language: language.language)) · \(pose)"
    }

    private var controls: some View {
        VStack(spacing: 10) {
            // "SYNCED" is 14 letters in German and Spanish: when the toggle
            // cannot sit beside the zoom buttons it takes its own row, and at
            // the largest text its two choices take a row each.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    zoomButtons
                    Spacer()
                    syncToggle()
                }
                VStack(spacing: 10) {
                    zoomButtons
                    syncToggle()
                }
                .frame(maxWidth: .infinity)
                VStack(spacing: 10) {
                    zoomButtons
                    syncToggle(stacked: true)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(12)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Text(language.text("Drag to inspect. Synced moves both photos together; Unlocked edits the side you touch."))
                .font(APEXFont.body(10))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
    }

    private var zoomButtons: some View {
        HStack(spacing: 12) {
            Button { zoom(-0.25) } label: { zoomGlyph("minus") }
                .accessibilityLabel(language.text("Zoom out"))
            Text("\(Int((active == .left ? views.left : views.right).scale * 100))%")
                .font(APEXFont.mono(13, weight: .bold))
                .foregroundStyle(.white)
                .fixedSize()
                .frame(minWidth: 62)
            Button { zoom(0.25) } label: { zoomGlyph("plus") }
                .accessibilityLabel(language.text("Zoom in"))
        }
    }

    private func zoomGlyph(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 46, height: 40)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func syncToggle(stacked: Bool = false) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 3))
        return layout {
            ForEach([true, false], id: \.self) { value in
                Button { synced = value } label: {
                    Text(language.text(value ? "SYNCED" : "UNLOCKED"))
                        .font(APEXFont.mono(9, weight: .bold))
                        .foregroundStyle(synced == value ? .white : .white.opacity(0.55))
                        // A one-word label never breaks mid-word; the capsule takes the width the word needs.
                        // Stacked, at the largest text on a narrow phone, the word may wrap rather than be cut off.
                        .lineLimit(stacked ? nil : 1)
                        .fixedSize(horizontal: !stacked, vertical: true)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: stacked ? .infinity : nil, minHeight: 34)
                        .background(
                            synced == value ? AnyShapeStyle(APEXColor.violet.gradient) : AnyShapeStyle(.clear),
                            in: Capsule()
                        )
                }
            }
        }
        .padding(3)
        .background(.white.opacity(0.08), in: Capsule())
    }

    private var exportCard: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(language.text("SHAREABLE PROGRESS CARD").uppercased())
                    .font(APEXFont.mono(9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(.white)
                Text(language.text("Your current zoom and positioning are preserved in the high-resolution PNG."))
                    .font(APEXFont.body(10))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: export) {
                Text(language.text(isExporting ? "Exporting…" : "Export PNG"))
                    .font(APEXFont.body(13, weight: .bold, cap: 39))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 6)
                    .frame(minHeight: 48)
                    .background(
                        LinearGradient(
                            colors: [APEXColor.violet, APEXColor.cyan],
                            startPoint: .leading, endPoint: .trailing
                        ),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .disabled(isExporting)
            .accessibilityIdentifier("comparison-export")
        }
        .padding(15)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.white.opacity(0.1))
        )
    }

    private func zoom(_ delta: Double) {
        views = ProgressPhotoEngine.zoom(views, side: active, by: delta, synced: synced)
    }

    private func export() {
        /* Silence was the bug: the button did nothing when the photos had not
           loaded, with no way to tell that from a failed export. */
        guard let beforeImage, let afterImage else {
            loadFailed = true
            return
        }
        guard let operation = session.accountOperationLease(),
              before.userID == operation.ownerID,
              after.userID == operation.ownerID else { return }
        isExporting = true
        let bothTorso = ProgressPhotoEngine.framingMode(before) == .torso
            && ProgressPhotoEngine.framingMode(after) == .torso
        let input = ProgressPosterRenderer.Input(
            before: beforeImage,
            after: afterImage,
            beforeMoment: ProgressPhotoEngine.moment(before, language: language.language),
            afterMoment: ProgressPhotoEngine.moment(after, language: language.language),
            beforePose: ProgressPhotoEngine.poseName(before.pose, language: language).uppercased(with: language.language.locale),
            afterPose: ProgressPhotoEngine.poseName(after.pose, language: language).uppercased(with: language.language.locale),
            words: .init(language),
            views: views,
            fit: fit,
            content: ProgressComparison.posterContent(exportMode, includeStats: includeStats),
            /* Torso pairs get a shorter photo block, so the card does not
               stretch two chest-height frames into a full-body shape. */
            torsoLayout: bothTorso,
            athleteName: session.profile.flatMap {
                $0.userID == operation.ownerID ? $0.shownName : nil
            } ?? "",
            figures: between.figures(session.progressUnits, language: language, days: daysApart),
            beforeWeightKG: before.weightKG,
            afterWeightKG: after.weightKG,
            weightUnit: session.progressUnits.weight
        )
        exportTask?.cancel()
        exportTask = Task { @MainActor in
            guard Task.isCancelled == false,
                  session.accountOperationIsCurrent(operation) else { return }
            let url = ProgressPosterRenderer.write(ProgressPosterRenderer.render(input))
            guard Task.isCancelled == false,
                  session.accountOperationIsCurrent(operation) else {
                if let url { try? FileManager.default.removeItem(at: url) }
                return
            }
            exported = url
            isExporting = false
            exportTask = nil
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
