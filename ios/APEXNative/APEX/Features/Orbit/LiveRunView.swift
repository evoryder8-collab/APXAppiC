import MapKit
import SwiftUI

struct LiveRunView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var location = OrbitLocationManager.shared
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var showFinish = false
    @State private var showCancel = false
    @State private var debriefRun: OrbitRunRecord?
    @State private var selectedShoeID: UUID?
    @State private var language = LanguageState.shared
    let mission: String
    var plannedRoute: OrbitRouteRecord? = nil
    var campaignSessionID: UUID? = nil
    var minimumMinutes: Int? = nil

    private var targetMinutes: Int? {
        if location.draftOwnerID == session.profile?.userID,
           location.state != .idle, location.state != .finished,
           let value = location.draftTargetMinutes { return value }
        if let minimumMinutes { return minimumMinutes }
        return session.data.orbitCampaignSessions.first { $0.id == campaignSessionID }
            .flatMap { $0.adapted["duration_min"]?.numberValue }.map(Int.init)
    }

    private var activeRoute: OrbitRouteRecord? {
        if let plannedRoute { return plannedRoute }
        guard let routeID = location.draftRouteID else { return nil }
        return session.data.orbitRoutes.first { $0.id == routeID }
    }

    private var effectiveMission: String {
        location.draftMission ?? mission
    }

    private var routePoints: [OrbitGeoPoint] {
        activeRoute?.geoPoints ?? []
    }

    var body: some View {
        ZStack {
            Map(position: $position, interactionModes: [.pan, .zoom, .rotate]) {
                UserAnnotation()
                if routePoints.count > 1 {
                    MapPolyline(coordinates: routePoints.map(\.coordinate))
                        .stroke(.white.opacity(0.82), style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: routePoints.map(\.coordinate))
                        .stroke(APEXColor.violet.opacity(0.82), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                OrbitTrackLine(legs: location.legs, style: APEXColor.cyan.gradient, width: 7)
            }
            .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
            .ignoresSafeArea()

            LinearGradient(colors: [.black.opacity(0.54), .clear, .black.opacity(0.76)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack {
                HStack {
                    Button {
                        if location.state == .idle { dismiss() }
                        else { showCancel = true }
                    } label: {
                        Image(systemName: "xmark").frame(width: 45, height: 45).background(.black.opacity(0.5), in: Circle())
                    }
                    .accessibilityLabel(language.text("Close"))
                    Spacer()
                    VStack(spacing: 2) {
                        Text(language.text(effectiveMission).uppercased(with: language.language.locale)).font(APEXFont.mono(11)).tracking(1.4)
                        if let targetMinutes {
                            Text(language.text("PLANNED") + " · " + language.format("%d min", targetMinutes).replacingOccurrences(of: " ", with: "\u{00A0}"))
                                .font(APEXFont.mono(10))
                        }
                        if location.weakGPS { Text(language.text("WEAK GPS")).font(APEXFont.mono(10)).foregroundStyle(APEXColor.amber) }
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    // The map can be any color behind these words.
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Spacer()
                    Button { position = .userLocation(followsHeading: true, fallback: .automatic) } label: {
                        Image(systemName: "location.fill").frame(width: 45, height: 45).background(.black.opacity(0.5), in: Circle())
                    }
                    .accessibilityLabel(language.text("Show my location"))
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1) // the two symbols stay inside their circles
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.top, 8)

                Spacer().layoutPriority(-1)

                if case .countdown(let number) = location.state {
                    Text("\(number)")
                        .font(APEXFont.display(96))
                        .foregroundStyle(.white)
                        .shadow(color: APEXColor.cyan, radius: 25)
                }

                // The run controls keep their place: a tip or a notice too tall for the rest of the screen scrolls.
                if let guidanceMessage {
                    ViewThatFits(in: .vertical) {
                        guidance(guidanceMessage)
                        ScrollView { guidance(guidanceMessage) }
                    }
                }

                VStack(spacing: 20) {
                    if let notice = location.accessProblem ?? location.errorMessage {
                        ViewThatFits(in: .vertical) {
                            noticeText(notice)
                            ScrollView { noticeText(notice) }
                        }
                    }
                    if canRecord {
                        if location.state == .idle {
                            Menu {
                                Button(language.text("No shoe assigned")) {
                                    selectedShoeID = nil
                                    location.assignShoe(nil)
                                }
                                ForEach(session.data.orbitShoes.filter { $0.archived == false }) { shoe in
                                    Button(shoe.name) {
                                        selectedShoeID = shoe.id
                                        location.assignShoe(shoe.id)
                                    }
                                }
                            } label: {
                                Label(selectedShoeName, systemImage: "shoe.2.fill")
                                    .font(APEXFont.body(11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 38)
                                    .background(.white.opacity(0.12), in: Capsule())
                            }
                        }

                        StackingRow(spacing: 0) {
                            liveMetric(formatTime(location.elapsedSeconds), "TIME")
                            liveMetric(formatPace(location.paceSecondsPerKM), "PACE /KM")
                            liveMetric((location.distanceM / 1_000).formatted(.number.precision(.fractionLength(2)).locale(language.language.locale)), "DISTANCE KM")
                        }

                        HStack(spacing: 18) {
                            if location.state == .idle || location.state == .finished {
                                Button {
                                    guard let operation = session.accountOperationLease() else { return }
                                    location.beginCountdown(for: operation.ownerID)
                                } label: {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 29, weight: .bold))
                                        .frame(width: 78, height: 78)
                                }
                                .buttonStyle(OrbitControlStyle(color: APEXColor.cyan))
                                .accessibilityLabel(language.text("Start run"))
                            } else {
                                Button {
                                    location.state == .paused ? location.resume() : location.pause()
                                } label: {
                                    Image(systemName: location.state == .paused ? "play.fill" : "pause.fill")
                                        .font(.system(size: 25, weight: .bold))
                                        .frame(width: 66, height: 66)
                                }
                                .buttonStyle(OrbitControlStyle(color: APEXColor.amber))
                                .accessibilityLabel(language.text(location.state == .paused ? "Resume" : "Pause"))
                                .disabled(isCountingDown)
                                .opacity(isCountingDown ? 0.4 : 1)

                                Button { location.markManualLap() } label: {
                                    Image(systemName: "flag.fill")
                                        .font(.system(size: 19, weight: .bold))
                                        .frame(width: 58, height: 58)
                                }
                                .buttonStyle(OrbitControlStyle(color: APEXColor.violet))
                                .accessibilityLabel(language.text("Mark lap"))
                                .disabled(isCountingDown)
                                .opacity(isCountingDown ? 0.4 : 1)

                                Button { showFinish = true } label: {
                                    Image(systemName: "stop.fill")
                                        .font(.system(size: 23, weight: .bold))
                                        .frame(width: 66, height: 66)
                                }
                                .buttonStyle(OrbitControlStyle(color: APEXColor.danger))
                                .accessibilityLabel(language.text("Finish"))
                            }
                        }
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 22)
                .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
                .padding(14)
                .layoutPriority(1)
            }
        }
        .navigationBarBackButtonHidden(true)
        .onAppear {
            location.requestLocation()
            guard let ownerID = session.profile?.userID else { return }
            location.restoreDraft(for: ownerID)
            selectedShoeID = location.draftShoeID
            location.prepare(
                ownerID: ownerID,
                mission: mission,
                routeID: plannedRoute?.id,
                campaignSessionID: campaignSessionID,
                targetMinutes: targetMinutes,
                shoeID: selectedShoeID
            )
        }
        .confirmationDialog(
            language.text(location.distanceM > 0 ? "Finish this run?" : "No usable GPS track was recorded."),
            isPresented: $showFinish, titleVisibility: .visible
        ) {
            if location.distanceM > 0 {
                Button(language.text("Finish and save")) {
                    guard let operation = session.accountOperationLease(),
                          let completion = location.finish(for: operation.ownerID) else { return }
                    Task {
                        do {
                            let run = try await session.saveOrbitRun(
                                ownerID: completion.ownerID,
                                mission: effectiveMission.lowercased().replacingOccurrences(of: " ", with: "_"),
                                startedAt: completion.startedAt, endedAt: completion.endedAt,
                                samples: completion.samples, distanceM: completion.distanceM,
                                movingSeconds: completion.movingSeconds,
                                pauses: completion.pauses,
                                manualLapsM: completion.manualLapsM,
                                routeID: completion.routeID ?? activeRoute?.id,
                                campaignSessionID: completion.campaignSessionID ?? campaignSessionID,
                                shoeID: completion.shoeID ?? selectedShoeID,
                                operation: operation
                            )
                            guard session.accountOperationIsCurrent(operation) else { return }
                            if let run {
                                location.clearCompletedRun()
                                debriefRun = run
                            }
                        } catch is CancellationError {
                            return
                        } catch {
                            guard session.accountOperationIsCurrent(operation) else { return }
                            session.showAlert(for: error)
                        }
                    }
                }
            } else {
                Button(language.text("Discard run"), role: .destructive) { location.cancel(); dismiss() }
            }
            Button(language.text("Keep running"), role: .cancel) {}
        }
        .confirmationDialog(language.text("Cancel this run?"), isPresented: $showCancel, titleVisibility: .visible) {
            Button(language.text("Discard run"), role: .destructive) { location.cancel(); dismiss() }
            Button(language.text("Keep run"), role: .cancel) {}
        }
        .fullScreenCover(item: $debriefRun) { run in
            NavigationStack {
                RunDebriefView(run: run) {
                    debriefRun = nil
                    dismiss()
                }
            }
        }
    }

    /// Nothing runs yet, so there is nothing to pause or to mark. Finish stays: it is the way out.
    private var isCountingDown: Bool {
        if case .countdown = location.state { true } else { false }
    }

    /// Before the start a refused location leaves only the way to iOS Settings. A run that is under way keeps its controls.
    private var canRecord: Bool {
        location.accessProblem == nil || (location.state != .idle && location.state != .finished)
    }

    private var offRouteDistance: Double? {
        guard routePoints.count > 1,
              let coordinate = location.currentLocation?.coordinate,
              let distance = OrbitRunMetricsEngine.routeDeviationM(point: coordinate, route: routePoints),
              distance >= 45
        else { return nil }
        return distance
    }

    private var guidanceMessage: String? {
        if let offRouteDistance {
            return language.format("Off route by about %d m. Return to the violet line when practical.", Int(offRouteDistance.rounded()))
        }
        guard location.state == .running || location.state == .paused else { return nil }
        if let targetMinutes, location.movingSeconds >= Double(targetMinutes * 60) {
            return "You have completed the useful planned stimulus. There is no need to extend today’s session."
        }
        let normalized = effectiveMission.lowercased()
        if normalized.contains("recovery") {
            return "Keep this genuinely easy. Faster is not better for today’s mission."
        }
        if normalized.contains("tempo") || normalized.contains("threshold") {
            return "Settle into controlled quality. Do not race the opening minutes."
        }
        return "Stay inside the purpose of the run and finish with control."
    }

    private var selectedShoeName: String {
        guard let selectedShoeID,
              let shoe = session.data.orbitShoes.first(where: { $0.id == selectedShoeID })
        else { return language.text("Choose running shoes") }
        return shoe.name
    }

    private func guidance(_ message: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: offRouteDistance == nil ? "sparkles" : "arrow.triangle.turn.up.right.diamond.fill")
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            Text(language.text(message))
                .font(APEXFont.body(12, weight: .bold, cap: 24))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 15)
        .padding(.vertical, 6)
        .frame(minHeight: 46)
        .background(.black.opacity(0.67), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .padding(.horizontal, 18)
    }

    private func noticeText(_ notice: String) -> some View {
        VStack(spacing: 8) {
            Text(language.text(notice))
                .font(APEXFont.body(13, weight: .semibold, cap: 26))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if location.accessProblem != nil {
                // Without the run controls below it, the link would lie beside the floating log out button.
                OrbitLocationSettingsLink().padding(.bottom, canRecord ? 0 : 28)
            }
        }
    }

    /// Three numbers side by side. At the accessibility sizes one is as wide as two of these columns, so each gets a line.
    @ViewBuilder private func liveMetric(_ value: String, _ title: String) -> some View {
        let number = Text(value)
            .font(APEXFont.display(24, cap: .infinity))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        let name = Text(language.text(title)).font(APEXFont.mono(8)).tracking(1).foregroundStyle(.white.opacity(0.68))
        if textSize.isAccessibilitySize {
            HStack(spacing: 8) {
                name.frame(maxWidth: .infinity, alignment: .leading)
                number
            }
        } else {
            VStack(spacing: 5) {
                number
                name
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let value = Int(seconds)
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    private func formatPace(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "–:––" }
        return String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

struct OrbitLocationSettingsLink: View {
    @State private var language = LanguageState.shared

    var body: some View {
        Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
            Text(language.text("Open Settings"))
                .font(APEXFont.body(14, weight: .bold))
                .foregroundStyle(APEXColor.cyan)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
    }
}

private struct OrbitControlStyle: ButtonStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .background(color.gradient, in: Circle())
            .shadow(color: color.opacity(0.5), radius: 16, y: 8)
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
    }
}
