@preconcurrency import CoreLocation
import Foundation
import Observation
import UIKit

struct OrbitLocationSample: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let latitude: Double
    let longitude: Double
    let altitude: Double
    let horizontalAccuracy: Double
    let timestamp: Date

    init(
        id: UUID = UUID(),
        latitude: Double,
        longitude: Double,
        altitude: Double,
        horizontalAccuracy: Double,
        timestamp: Date
    ) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy
        self.timestamp = timestamp
    }

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

struct OrbitPauseInterval: Codable, Hashable, Sendable {
    let startedAt: Date
    var endedAt: Date?

    var json: JSONValue {
        .object([
            "started_at": .number(startedAt.timeIntervalSince1970 * 1_000),
            "ended_at": endedAt.map { .number($0.timeIntervalSince1970 * 1_000) } ?? .null
        ])
    }
}

extension OrbitPauseInterval {
    init?(json: JSONValue) {
        guard let start = json.objectValue?["started_at"]?.numberValue else { return nil }
        self.init(
            startedAt: Date(timeIntervalSince1970: start / 1_000),
            endedAt: json.objectValue?["ended_at"]?.numberValue.map { Date(timeIntervalSince1970: $0 / 1_000) }
        )
    }
}

extension [OrbitPauseInterval] {
    /// A stretch between two fixes with a pause in it belongs to the pause: no distance, no time, no climb.
    func separate(_ previous: Date, _ current: Date) -> Bool {
        contains { $0.startedAt < current && ($0.endedAt ?? .distantFuture) > previous }
    }

    /// A track in the pieces between its pauses. A line is drawn along a piece, never from one to the next.
    func legs<Fix>(_ track: [Fix], at time: (Fix) -> Date?) -> [[Fix]] {
        var legs: [[Fix]] = []
        for fix in track {
            if let previous = legs.last?.last {
                let paused = time(previous).flatMap { before in time(fix).map { separate(before, $0) } } ?? false
                if !paused {
                    legs[legs.count - 1].append(fix)
                    continue
                }
            }
            legs.append([fix])
        }
        return legs
    }

    func seconds(from start: Date, through end: Date) -> TimeInterval {
        reduce(0) { total, pause in
            total + Swift.max(0, Swift.min(pause.endedAt ?? end, end).timeIntervalSince(Swift.max(pause.startedAt, start)))
        }
    }
}

struct OrbitRunCompletion: Sendable {
    let ownerID: UUID
    let startedAt: Date
    let endedAt: Date
    let samples: [OrbitLocationSample]
    let distanceM: Double
    let movingSeconds: TimeInterval
    let pauses: [OrbitPauseInterval]
    let manualLapsM: [Double]
    let routeID: UUID?
    let campaignSessionID: UUID?
    let shoeID: UUID?
}

@MainActor
@Observable
final class OrbitLocationManager: NSObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = OrbitLocationManager()

    enum RunState: Equatable { case idle, countdown(Int), running, paused, finished }

    var authorization: CLAuthorizationStatus = .notDetermined
    var hasReducedAccuracy = false
    var currentLocation: CLLocation?
    var samples: [OrbitLocationSample] = []
    var state: RunState = .idle
    /// The run was cut off with the app and waits for Resume or Finish. Nobody is running.
    private(set) var isInterrupted = false
    var startedAt: Date?
    var elapsedSeconds: TimeInterval = 0
    var movingSeconds: TimeInterval = 0
    var distanceM: Double = 0
    var pauseIntervals: [OrbitPauseInterval] = []
    /// The track so far as it is drawn, in the pieces between the pauses.
    var legs: [[CLLocationCoordinate2D]] { pauseIntervals.legs(samples) { $0.timestamp }.map { $0.map(\.coordinate) } }
    var manualLapsM: [Double] = []
    var weakGPS = false
    var errorMessage: String?
    var draftOwnerID: UUID?
    var draftMission: String?
    var draftRouteID: UUID?
    var draftCampaignSessionID: UUID?
    var draftTargetMinutes: Int?
    var draftShoeID: UUID?

    /// Why no run can be recorded, for the person to read. iOS Settings is the way out of each case.
    var accessProblem: String? {
        switch authorization {
        case .denied, .restricted:
            "Location permission was denied. You can still plan manually or import GPX."
        case .authorizedAlways, .authorizedWhenInUse:
            hasReducedAccuracy
                ? "Turn on Precise Location for FITR MAX in Settings. An approximate location cannot record distance or pace."
                : nil
        default: nil
        }
    }

    func hasRecoverableRun(for ownerID: UUID?) -> Bool {
        guard let ownerID else { return false }
        return draftOwnerID == ownerID
            && startedAt != nil
            && samples.isEmpty == false
            && state == .paused
    }

    private let manager = CLLocationManager()
    private var timer: Timer?
    private var countdownTask: Task<Void, Never>?
    private var locationUpdatesRequested = false
    private var lastAcceptedLocation: CLLocation?
    private var lastTick = Date()
    private var lastPersistedAt = Date.distantPast
    private let draftDirectory: URL

    override private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        draftDirectory = support.appending(path: "APEX", directoryHint: .isDirectory)
        super.init()
        configureLocationManager()
    }

    init(draftDirectory: URL) {
        self.draftDirectory = draftDirectory
        super.init()
        configureLocationManager()
    }

    private func configureLocationManager() {
        try? FileManager.default.createDirectory(at: draftDirectory, withIntermediateDirectories: true)
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .fitness
        manager.distanceFilter = 3
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        // iOS reports the permission to the delegate by itself. Asking for it here held the whole app at launch while the service was busy.
    }

    func restoreDraft(for ownerID: UUID) {
        if let draftOwnerID, draftOwnerID != ownerID {
            releaseForAccountBoundary()
        }
        if hasRecoverableRun(for: ownerID) { return }
        guard state == .idle || state == .finished else { return }
        let scopedURL = draftURL(for: ownerID)
        let sourceURL = FileManager.default.fileExists(atPath: scopedURL.path)
            ? scopedURL
            : legacyDraftURL
        guard let data = try? Data(contentsOf: sourceURL),
              let draft = try? JSONDecoder.apex.decode(OrbitRunDraft.self, from: data),
              draft.ownerID == ownerID,
              Date().timeIntervalSince(draft.savedAt) < 36 * 60 * 60,
              draft.samples.isEmpty == false
        else { return }

        draftOwnerID = draft.ownerID
        draftMission = draft.mission
        draftRouteID = draft.routeID
        draftCampaignSessionID = draft.campaignSessionID
        draftTargetMinutes = draft.targetMinutes
        draftShoeID = draft.shoeID
        startedAt = draft.startedAt
        samples = draft.samples
        elapsedSeconds = draft.elapsedSeconds
        movingSeconds = draft.movingSeconds
        distanceM = draft.distanceM
        pauseIntervals = draft.pauseIntervals
        manualLapsM = draft.manualLapsM
        // The app was closed in the middle of the run: from the last save to Resume nobody was recording.
        if pauseIntervals.contains(where: { $0.endedAt == nil }) == false {
            pauseIntervals.append(.init(startedAt: draft.savedAt, endedAt: nil))
        }
        state = .paused
        isInterrupted = true

        if sourceURL == legacyDraftURL {
            try? data.write(to: scopedURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try? FileManager.default.removeItem(at: legacyDraftURL)
        }
    }

    func prepare(
        ownerID: UUID,
        mission: String,
        routeID: UUID?,
        campaignSessionID: UUID? = nil,
        targetMinutes: Int? = nil,
        shoeID: UUID? = nil
    ) {
        guard draftOwnerID == nil || draftOwnerID == ownerID,
              state == .idle || state == .finished else { return }
        draftOwnerID = ownerID
        draftMission = mission
        draftRouteID = routeID
        draftCampaignSessionID = campaignSessionID
        draftTargetMinutes = targetMinutes
        draftShoeID = shoeID
    }

    func assignShoe(_ id: UUID?) {
        draftShoeID = id
        persistDraft(force: true)
    }

    func requestLocation() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        locationUpdatesRequested = true
        manager.startUpdatingLocation()
    }

    func beginCountdown(for ownerID: UUID) {
        guard draftOwnerID == ownerID, accessProblem == nil,
              state == .idle || state == .finished else { return }
        reset()
        state = .countdown(3)
        countdownTask = Task { [weak self] in
            do {
                for remaining in stride(from: 3, through: 1, by: -1) {
                    try Task.checkCancellation()
                    guard let self,
                          self.draftOwnerID == ownerID,
                          self.state != .idle else { return }
                    self.state = .countdown(remaining)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    try await Task.sleep(for: .seconds(1))
                }
                try Task.checkCancellation()
                guard let self, self.draftOwnerID == ownerID else { return }
                self.startRun(for: ownerID)
            } catch {
                guard let self,
                      self.draftOwnerID == ownerID,
                      case .countdown = self.state else { return }
                self.state = .idle
            }
        }
    }

    private func startRun(for ownerID: UUID) {
        guard draftOwnerID == ownerID,
              case .countdown = state else { return }
        countdownTask = nil
        guard accessProblem == nil else {
            state = .idle
            return
        }
        startedAt = .now
        lastTick = .now
        state = .running
        locationUpdatesRequested = true
        manager.requestAlwaysAuthorization()
        manager.startUpdatingLocation()
        startTimer()
        persistDraft(force: true)
    }

    func pause() {
        guard state == .running else { return }
        tick()
        state = .paused
        lastAcceptedLocation = nil
        pauseIntervals.append(.init(startedAt: .now, endedAt: nil))
        persistDraft(force: true)
    }

    func resume() {
        guard state == .paused else { return }
        closeOpenPause()
        lastTick = .now
        isInterrupted = false
        state = .running
        manager.startUpdatingLocation()
        startTimer()
        persistDraft(force: true)
    }

    private func finish() {
        guard state == .running || state == .paused else { return }
        closeOpenPause()
        state = .finished
        timer?.invalidate()
        timer = nil
        locationUpdatesRequested = false
        manager.stopUpdatingLocation()
        persistDraft(force: true)
    }

    func finish(for ownerID: UUID) -> OrbitRunCompletion? {
        guard draftOwnerID == ownerID,
              let startedAt, distanceM > 0,
              state == .running || state == .paused else { return nil }
        let endedAt = Date()
        finish()
        return OrbitRunCompletion(
            ownerID: ownerID,
            startedAt: startedAt,
            endedAt: endedAt,
            samples: samples,
            distanceM: distanceM,
            movingSeconds: movingSeconds,
            pauses: pauseIntervals,
            manualLapsM: manualLapsM,
            routeID: draftRouteID,
            campaignSessionID: draftCampaignSessionID,
            shoeID: draftShoeID
        )
    }

    func cancel() {
        let ownerID = draftOwnerID
        reset()
        draftOwnerID = nil
        draftMission = nil
        draftRouteID = nil
        draftCampaignSessionID = nil
        draftTargetMinutes = nil
        draftShoeID = nil
        state = .idle
        locationUpdatesRequested = false
        manager.stopUpdatingLocation()
        if let ownerID { clearPersistedDraft(for: ownerID) }
    }

    func reset() {
        countdownTask?.cancel()
        countdownTask = nil
        timer?.invalidate()
        timer = nil
        samples = []
        distanceM = 0
        pauseIntervals = []
        manualLapsM = []
        elapsedSeconds = 0
        movingSeconds = 0
        startedAt = nil
        lastAcceptedLocation = nil
        currentLocation = nil
        weakGPS = false
        errorMessage = nil
        isInterrupted = false
    }

    func clearCompletedRun() {
        let ownerID = draftOwnerID
        reset()
        draftOwnerID = nil
        draftMission = nil
        draftRouteID = nil
        draftCampaignSessionID = nil
        draftTargetMinutes = nil
        draftShoeID = nil
        state = .idle
        if let ownerID { clearPersistedDraft(for: ownerID) }
    }

    /// Stop publishing one person's live GPS state at an authentication
    /// boundary while retaining that person's protected recovery draft.
    func releaseForAccountBoundary() {
        if state == .running || state == .paused { persistDraft(force: true) }
        countdownTask?.cancel()
        countdownTask = nil
        reset()
        draftOwnerID = nil
        draftMission = nil
        draftRouteID = nil
        draftCampaignSessionID = nil
        draftTargetMinutes = nil
        draftShoeID = nil
        state = .idle
        locationUpdatesRequested = false
        manager.stopUpdatingLocation()
    }

    func persistForAppTransition() {
        if state == .running || state == .paused { persistDraft(force: true) }
    }

    func markManualLap() {
        guard state == .running || state == .paused, distanceM > 0 else { return }
        manualLapsM.append(distanceM.rounded())
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        persistDraft(force: true)
    }

    var paceSecondsPerKM: Double? {
        guard distanceM >= 25, movingSeconds > 0 else { return nil }
        return movingSeconds / (distanceM / 1_000)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        hasReducedAccuracy = manager.accuracyAuthorization == .reducedAccuracy
        if locationUpdatesRequested,
           authorization == .authorizedAlways || authorization == .authorizedWhenInUse {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for location in locations {
            guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 40 else {
                weakGPS = true
                continue
            }
            weakGPS = location.horizontalAccuracy > 18
            currentLocation = location
            guard state == .running,
                  location.timestamp >= pauseIntervals.last?.endedAt ?? .distantPast else { continue }
            if let last = lastAcceptedLocation {
                let delta = location.distance(from: last)
                let dt = location.timestamp.timeIntervalSince(last.timestamp)
                let speed = dt > 0 ? delta / dt : 0
                guard delta >= 1.5, speed < 12 else { continue }
                distanceM += delta
            }
            lastAcceptedLocation = location
            samples.append(.init(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                altitude: location.altitude,
                horizontalAccuracy: location.horizontalAccuracy,
                timestamp: location.timestamp
            ))
            persistDraft(force: false)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        weakGPS = true
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.tick()
                self.persistDraft(force: false)
            }
        }
    }

    private func tick() {
        guard let startedAt else { return }
        let now = Date()
        elapsedSeconds = now.timeIntervalSince(startedAt) - pauseIntervals.seconds(from: startedAt, through: now)
        guard state == .running else { return }
        movingSeconds += now.timeIntervalSince(lastTick)
        lastTick = now
    }

    private func persistDraft(force: Bool) {
        guard let ownerID = draftOwnerID,
              let mission = draftMission,
              let startedAt,
              state == .running || state == .paused || state == .finished
        else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastPersistedAt) >= 5 else { return }
        lastPersistedAt = now
        let draft = OrbitRunDraft(
            ownerID: ownerID,
            mission: mission,
            routeID: draftRouteID,
            campaignSessionID: draftCampaignSessionID,
            shoeID: draftShoeID,
            startedAt: startedAt,
            targetMinutes: draftTargetMinutes,
            samples: samples,
            elapsedSeconds: elapsedSeconds,
            movingSeconds: movingSeconds,
            distanceM: distanceM,
            pauseIntervals: pauseIntervals,
            manualLapsM: manualLapsM,
            savedAt: now
        )
        guard let data = try? JSONEncoder.apex.encode(draft) else { return }
        do {
            try data.write(
                to: draftURL(for: ownerID),
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            errorMessage = nil
        } catch {
            errorMessage = "The active run could not be protected for recovery."
        }
    }

    private var legacyDraftURL: URL {
        draftDirectory.appending(path: "active-orbit-run.json")
    }

    private func draftURL(for ownerID: UUID) -> URL {
        draftDirectory.appending(
            path: "active-orbit-run-\(ownerID.uuidString.lowercased()).json"
        )
    }

    func clearPersistedDraft(for ownerID: UUID) {
        try? FileManager.default.removeItem(at: draftURL(for: ownerID))
        if let data = try? Data(contentsOf: legacyDraftURL),
           let draft = try? JSONDecoder.apex.decode(OrbitRunDraft.self, from: data),
           draft.ownerID == ownerID {
            try? FileManager.default.removeItem(at: legacyDraftURL)
        }
    }

    private func closeOpenPause() {
        guard let index = pauseIntervals.lastIndex(where: { $0.endedAt == nil }) else { return }
        pauseIntervals[index].endedAt = .now
    }
}

private struct OrbitRunDraft: Codable, Sendable {
    let ownerID: UUID
    let mission: String
    let routeID: UUID?
    let campaignSessionID: UUID?
    let shoeID: UUID?
    let startedAt: Date
    let targetMinutes: Int?
    let samples: [OrbitLocationSample]
    let elapsedSeconds: Double
    let movingSeconds: Double
    let distanceM: Double
    let pauseIntervals: [OrbitPauseInterval]
    let manualLapsM: [Double]
    let savedAt: Date
}

private extension JSONEncoder {
    static let apex: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

private extension JSONDecoder {
    static let apex: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
