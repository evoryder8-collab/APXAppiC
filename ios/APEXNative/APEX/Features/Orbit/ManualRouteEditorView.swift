import MapKit
import SwiftUI

struct ManualRouteEditorView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var points: [OrbitGeoPoint] = []
    @State private var name = ""
    @State private var mission = "easy"
    @State private var surface = "mixed"
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            MapReader { proxy in
                Map(position: $position) {
                    UserAnnotation()
                    if points.count > 1 {
                        MapPolyline(coordinates: points.map(\.coordinate))
                            .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                        MapPolyline(coordinates: points.map(\.coordinate))
                            .stroke(APEXColor.cyan.gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                    ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                        Annotation(index == 0 ? language.text("START") : "\(index + 1)", coordinate: point.coordinate) {
                            Circle()
                                .fill(index == 0 ? APEXColor.amber : APEXColor.cyan)
                                .frame(width: index == 0 ? 16 : 11, height: index == 0 ? 16 : 11)
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }
                }
                .mapStyle(.standard(elevation: .realistic, emphasis: .muted))
                .mapControls { MapCompass(); MapUserLocationButton(); MapScaleView() }
                .gesture(
                    SpatialTapGesture().onEnded { event in
                        guard let coordinate = proxy.convert(event.location, from: .local) else { return }
                        points.append(.init(lat: coordinate.latitude, lng: coordinate.longitude, elevationM: nil))
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                )
            }
            .overlay(alignment: .top) {
                Text(language.text("Tap the map to place route points"))
                    .font(APEXFont.body(11, weight: .bold, cap: 22))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(minHeight: 38)
                    .background(.black.opacity(0.66), in: Capsule())
                    .padding(12)
            }

            VStack(spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        editButtons
                        Spacer()
                        Text(distanceLabel).font(APEXFont.mono(10))
                    }
                    VStack(alignment: .leading) {
                        HStack { editButtons }
                        Text(distanceLabel).font(APEXFont.mono(10))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                TextField(language.text("Route name"), text: $name)
                    .textFieldStyle(.roundedBorder)
                ViewThatFits(in: .horizontal) {
                    HStack { routePickers }
                    VStack { routePickers }
                }
                Button {
                    guard let operation = session.accountOperationLease() else { return }
                    Task { await save(operation: operation) }
                } label: {
                    if saving { ProgressView().tint(.white) }
                    else {
                        Label(language.text("Save drawn route"), systemImage: "checkmark")
                            .font(APEXFont.body(17, weight: .bold, cap: 28))
                    }
                }
                .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.cyan))
                .disabled(points.count < 2 || saving)
            }
            .padding(16)
            .background(.ultraThinMaterial)
            // The panel does not scroll. Larger text would leave no map to draw on.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(language.text("Draw route"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var editButtons: some View {
        Button(language.text("Undo")) { if points.isEmpty == false { points.removeLast() } }
            .buttonStyle(.bordered)
        Button(language.text("Clear"), role: .destructive) { points.removeAll() }
            .buttonStyle(.bordered)
    }

    @ViewBuilder private var routePickers: some View {
        Picker(language.text("Mission"), selection: $mission) {
            ForEach(ready: ["recovery", "easy", "tempo", "hills", "long_run", "exploration"]) { kind in
                Text(language.text(kind.replacingOccurrences(of: "_", with: " ").capitalized)).tag(kind)
            }
        }
        Picker(language.text("Surface"), selection: $surface) {
            ForEach(ready: ["road", "path", "trail", "mixed"]) { kind in Text(language.text(kind.capitalized)).tag(kind) }
        }
    }

    private var candidate: OrbitRouteCandidate { OrbitGPXService.candidate(points: points) }
    private var distanceLabel: String { language.format("%.2f km", Double(candidate.distanceM) / 1_000) }

    @MainActor
    private func save(operation: AccountOperationLease) async {
        guard session.accountOperationIsCurrent(operation) else { return }
        saving = true
        defer {
            if session.accountOperationIsCurrent(operation) {
                saving = false
            }
        }
        do {
            _ = try await session.saveOrbitRoute(
                candidate,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? language.text("Drawn route") : name,
                mission: mission,
                surface: surface,
                shape: "point_to_point",
                operation: operation
            )
            guard session.accountOperationIsCurrent(operation) else { return }
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            guard session.accountOperationIsCurrent(operation) else { return }
            session.showAlert(for: error)
        }
    }
}
