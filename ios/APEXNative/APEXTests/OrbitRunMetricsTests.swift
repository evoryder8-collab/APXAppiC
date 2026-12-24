import CoreLocation
import XCTest
@testable import APEX

final class OrbitRunMetricsTests: XCTestCase {
    /// What a run saved from build 476 on carries.
    private let excluded: [String: JSONValue] = ["pauses_excluded": .bool(true)]

    @MainActor
    func testSelectedCampaignDurationSurvivesPreparationAndClearsAtAccountBoundary() {
        let manager = OrbitLocationManager.shared
        manager.releaseForAccountBoundary()
        let owner = UUID()
        let campaign = UUID()
        manager.prepare(ownerID: owner, mission: "easy", routeID: nil, campaignSessionID: campaign, targetMinutes: 40)
        XCTAssertEqual(manager.draftTargetMinutes, 40)
        manager.prepare(ownerID: owner, mission: "easy", routeID: nil, campaignSessionID: campaign, targetMinutes: 26)
        XCTAssertEqual(manager.draftTargetMinutes, 26)
        manager.releaseForAccountBoundary()
        XCTAssertNil(manager.draftTargetMinutes)
    }
    func testRunMetricsGenerateHonestSplitsAndWebCompatibleKeys() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = (0...11).map { index in
            OrbitLocationSample(
                latitude: 47.0,
                longitude: 8.0 + Double(index) * 0.00132,
                altitude: 430 + Double(index) * 0.2,
                horizontalAccuracy: 5,
                timestamp: start.addingTimeInterval(Double(index) * 60)
            )
        }

        let metrics = OrbitRunMetricsEngine.calculate(
            samples: samples,
            elapsedSeconds: 660,
            movingSeconds: 660,
            weightKG: 70
        )

        XCTAssertGreaterThan(metrics.distanceM, 1_050)
        XCTAssertLessThan(metrics.distanceM, 1_150)
        XCTAssertEqual(metrics.splits.count, 1)
        XCTAssertEqual(metrics.gpsConfidence, "high")
        XCTAssertNotNil(metrics.json["avg_pace_sec_km"])
        XCTAssertNotNil(metrics.json["moving_s"])
        XCTAssertNil(metrics.json["moving_seconds"])
    }

    func testImpossibleJumpIsRejectedInsteadOfInflatingDistance() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = [
            sample(lat: 47, lng: 8, at: start),
            sample(lat: 47, lng: 8.001, at: start.addingTimeInterval(60)),
            sample(lat: 48, lng: 9, at: start.addingTimeInterval(61))
        ]

        let metrics = OrbitRunMetricsEngine.calculate(
            samples: samples,
            elapsedSeconds: 61,
            movingSeconds: 60,
            weightKG: nil
        )

        XCTAssertEqual(metrics.rejectedSampleCount, 1)
        XCTAssertLessThan(metrics.distanceM, 100)
    }

    func testDeviationUsesNearestRouteSegment() {
        let route = [
            OrbitGeoPoint(lat: 47, lng: 8, elevationM: nil),
            OrbitGeoPoint(lat: 47, lng: 8.01, elevationM: nil)
        ]
        let point = CLLocationCoordinate2D(latitude: 47.0001, longitude: 8.005)
        let deviation = OrbitRunMetricsEngine.routeDeviationM(point: point, route: route)

        XCTAssertNotNil(deviation)
        XCTAssertLessThan(deviation ?? 1_000, 15)
    }

    /// 5:30 per kilometre, one fix every 3 s, a five minute pause after 2.5 km.
    private func pausedFiveKilometres(movedM: Double, climbedM: Double) -> (samples: [OrbitLocationSample], pause: OrbitPauseInterval) {
        let degreesPerM = 0.01 / CLLocation(latitude: 47, longitude: 8).distance(from: CLLocation(latitude: 47, longitude: 8.01))
        var samples: [OrbitLocationSample] = []
        var time = Date(timeIntervalSince1970: 1_800_000_000)
        var metres = 0.0
        var elevation = 400.0
        func record() {
            samples.append(.init(latitude: 47, longitude: 8 + metres * degreesPerM, altitude: elevation, horizontalAccuracy: 5, timestamp: time))
        }
        func run(to target: Double) {
            while metres < target { time += 3; metres += 3_000.0 / 330; record() }
        }
        record()
        run(to: 2_500)
        let pause = OrbitPauseInterval(startedAt: time + 0.5, endedAt: time + 300.5)
        time += 301
        metres += movedM
        elevation += climbedM
        record()
        run(to: 5_020 + movedM)
        return (samples, pause)
    }

    func testPauseAddsNoDistanceTimeSplitOrClimbHoweverFarThePersonMovedInIt() {
        for (movedM, climbedM) in [(0.0, 0.0), (100, 0), (4_000, 60)] {
            let run = pausedFiveKilometres(movedM: movedM, climbedM: climbedM)
            let wall = run.samples.last!.timestamp.timeIntervalSince(run.samples[0].timestamp)
            let metrics = OrbitRunMetricsEngine.calculate(
                samples: run.samples, elapsedSeconds: wall - 300, movingSeconds: 0, pauses: [run.pause], weightKG: 70
            )
            XCTAssertEqual(metrics.splits.map(\.paceSecondsPerKM), [330, 330, 330, 330, 330], "moved \(movedM) m")
            XCTAssertEqual(metrics.splits.map(\.elevationDeltaM), [0, 0, 0, 0, 0])
            XCTAssertEqual(metrics.distanceM, 5_020, accuracy: 10)
            XCTAssertEqual(metrics.movingSeconds, 5_020 * 0.33, accuracy: 5)
            XCTAssertEqual(metrics.elapsedSeconds, 5_020 * 0.33, accuracy: 5)
            XCTAssertEqual(metrics.averagePaceSecondsPerKM, 330)
            XCTAssertEqual(metrics.bestPaceSecondsPerKM, 330)
            XCTAssertEqual(metrics.elevationGainM, 0)
            XCTAssertEqual(metrics.rejectedSampleCount, 0)
        }
    }

    func testSegmentsAndCardiacDriftLeaveThePauseOutOfANewRunAndKeepTheNumbersOfAnOldOne() throws {
        let run = pausedFiveKilometres(movedM: 100, climbedM: 0)
        let segment = OrbitSegment(
            id: UUID(), userID: UUID(), routeID: UUID(), name: "Bridge", startDistanceM: 2_000, endDistanceM: 3_000,
            createdAt: "", updatedAt: ""
        )
        let recorded = record(run.samples, pauses: [run.pause], metrics: excluded)
        let effort = try XCTUnwrap(OrbitAnalysisEngine.segmentEffort(run: recorded, segment: segment))
        XCTAssertEqual(effort.paceSecondsPerKM, 330)
        XCTAssertEqual(effort.durationSeconds, 330, accuracy: 3)
        let old = record(run.samples, pauses: [run.pause], metrics: [:])
        XCTAssertEqual(try XCTUnwrap(OrbitAnalysisEngine.segmentEffort(run: old, segment: segment)).durationSeconds, 598, accuracy: 6)

        let steady = (0..<400).map { index in
            sample(lat: 47, lng: 8 + Double(index) * 0.0004, at: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 10 + (index < 100 ? 0 : 900)))
        }
        let rest = OrbitPauseInterval(startedAt: steady[99].timestamp + 1, endedAt: steady[100].timestamp - 1)
        XCTAssertEqual(OrbitAnalysisEngine.analyze(run: record(steady, pauses: [rest], metrics: excluded)).cardiacDriftPercent, 0)
        XCTAssertNotEqual(OrbitAnalysisEngine.analyze(run: record(steady, pauses: [rest], metrics: [:])).cardiacDriftPercent, 0)
    }

    @MainActor
    func testLiveClockAndDistanceStandStillWhilePaused() async throws {
        let owner = UUID()
        let manager = OrbitLocationManager(draftDirectory: FileManager.default.temporaryDirectory.appending(path: "orbit-pause-\(owner.uuidString)"))
        defer { manager.cancel() }
        func fix(_ metres: Double) {
            manager.locationManager(CLLocationManager(), didUpdateLocations: [CLLocation(
                coordinate: .init(latitude: 47 + metres / 111_194.93, longitude: 8), altitude: 400,
                horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: .now
            )])
        }
        manager.prepare(ownerID: owner, mission: "easy", routeID: nil)
        manager.startedAt = .now - 90
        manager.pauseIntervals = [.init(startedAt: .now - 60, endedAt: .now - 30)]
        manager.state = .paused
        manager.resume()
        fix(0)
        try await Task.sleep(for: .seconds(1.2))
        fix(5)
        let run = manager.distanceM
        XCTAssertGreaterThan(run, 4)
        // The clock ticks once a second, and a busy Mac can be late with the first tick.
        for _ in 0..<200 where manager.elapsedSeconds == 0 { try await Task.sleep(for: .seconds(0.05)) }
        XCTAssertEqual(manager.elapsedSeconds, Date.now.timeIntervalSince(try XCTUnwrap(manager.startedAt)) - 30, accuracy: 1)

        manager.pause()
        let clock = manager.elapsedSeconds
        fix(105)
        try await Task.sleep(for: .seconds(1.6))
        XCTAssertEqual(manager.elapsedSeconds, clock, accuracy: 0.05)
        manager.resume()
        fix(106)
        XCTAssertEqual(manager.distanceM, run, "100 m walked in the pause are not part of the run")
        try await Task.sleep(for: .seconds(0.6))
        fix(111)
        XCTAssertEqual(manager.distanceM, run + 5, accuracy: 1)
    }

    /// The app was killed in a run. Until the person taps Resume nobody was running.
    @MainActor
    func testTimeBetweenAKilledAppAndResumeIsAPause() throws {
        let owner = UUID()
        let directory = FileManager.default.temporaryDirectory.appending(path: "orbit-killed-\(owner.uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let killed = OrbitLocationManager(draftDirectory: directory)
        killed.prepare(ownerID: owner, mission: "easy", routeID: nil)
        killed.startedAt = .now - 600
        killed.samples = [sample(lat: 47, lng: 8, at: .now - 595)]
        killed.state = .running
        killed.persistForAppTransition()

        let restored = OrbitLocationManager(draftDirectory: directory)
        restored.restoreDraft(for: owner)
        XCTAssertEqual(restored.state, .paused)
        XCTAssertEqual(restored.pauseIntervals.count, 1)
        XCTAssertNil(try XCTUnwrap(restored.pauseIntervals.first).endedAt)
        restored.resume()
        XCTAssertNotNil(try XCTUnwrap(restored.pauseIntervals.first).endedAt)
        restored.cancel()
    }

    func testRecentSegmentTimeIsTheNewestRunInWhateverOrderTheRunsArrive() throws {
        let route = UUID()
        let segment = OrbitSegment(
            id: UUID(), userID: UUID(), routeID: route, name: "Bridge", startDistanceM: 0, endDistanceM: 1_000,
            createdAt: "", updatedAt: ""
        )
        // Newest first is the order the server sends.
        let runs = [("2027-01-20T07:00:00Z", 5.0), ("2027-01-12T07:00:00Z", 4), ("2027-01-02T07:00:00Z", 6)].map { startedAt, step in
            record((0..<40).map { index in
                sample(lat: 47 + Double(index) * 0.00027, lng: 8, at: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * step * 2))
            }, pauses: [], metrics: excluded, routeID: route, startedAt: startedAt)
        }
        for order in [runs, runs.reversed()] {
            let summary = try XCTUnwrap(OrbitAnalysisEngine.segmentSummary(segment: segment, runs: order))
            XCTAssertEqual(summary.recent.runID, runs[0].id)
            XCTAssertEqual(summary.best.runID, runs[1].id)
        }
    }

    /// No location, no run: the person reads why and nothing starts or is saved.
    @MainActor
    func testNoRunStartsOrIsSavedWithoutAUsableLocation() throws {
        let owner = UUID()
        let manager = OrbitLocationManager(draftDirectory: FileManager.default.temporaryDirectory.appending(path: "orbit-access-\(owner.uuidString)"))
        defer { manager.cancel() }
        manager.prepare(ownerID: owner, mission: "easy", routeID: nil)
        let cases: [(CLAuthorizationStatus, Bool, Bool)] = [
            (.denied, false, false), (.restricted, false, false), (.authorizedWhenInUse, true, false), (.authorizedAlways, true, false),
            (.notDetermined, false, true), (.authorizedWhenInUse, false, true), (.authorizedAlways, false, true),
        ]
        for (status, reduced, starts) in cases {
            manager.authorization = status
            manager.hasReducedAccuracy = reduced
            XCTAssertEqual(manager.accessProblem == nil, starts, "\(status.rawValue) \(reduced)")
            manager.beginCountdown(for: owner)
            XCTAssertEqual(manager.state, starts ? .countdown(3) : .idle, "\(status.rawValue) \(reduced)")
            manager.releaseForAccountBoundary()
            manager.prepare(ownerID: owner, mission: "easy", routeID: nil)
        }

        // Refused in the middle of a run: the person is told, and what was recorded can still be saved.
        manager.authorization = .authorizedWhenInUse
        manager.startedAt = .now - 60
        manager.state = .running
        XCTAssertNil(manager.finish(for: owner), "nothing was recorded, so there is no run")
        XCTAssertEqual(manager.state, .running)
        manager.distanceM = 180
        manager.authorization = .denied
        XCTAssertNotNil(manager.accessProblem)
        XCTAssertNotNil(manager.finish(for: owner))
    }

    /// The person moved 4 km in the pause. A straight line across it was never run.
    @MainActor
    func testTheLineOfARunStopsAtAPauseAndEveryNumberStays() throws {
        let run = pausedFiveKilometres(movedM: 4_000, climbedM: 0)
        let first = try XCTUnwrap(run.samples.firstIndex { $0.timestamp > run.pause.startedAt })
        let manager = OrbitLocationManager(draftDirectory: FileManager.default.temporaryDirectory.appending(path: "orbit-legs-\(UUID().uuidString)"))
        manager.samples = run.samples
        XCTAssertEqual(manager.legs.map(\.count), [run.samples.count])
        manager.pauseIntervals = [run.pause]
        XCTAssertEqual(manager.legs.map(\.count), [first, run.samples.count - first])

        let recorded = record(run.samples, pauses: [run.pause], metrics: excluded)
        let old = record(run.samples, pauses: [run.pause], metrics: [:])
        XCTAssertEqual(OrbitAnalysisEngine.legs(recorded).map(\.count), [first, run.samples.count - first])
        XCTAssertEqual(OrbitAnalysisEngine.legs(old).count, 1, "its distance counts the pause, so its line does too")

        let points = OrbitPosterRenderer.trimmedPoints(run: recorded, trimM: 300)
        let whole = OrbitPosterRenderer.trimmedPoints(run: old, trimM: 300)
        XCTAssertEqual(points.map(\.distanceM), whole.map(\.distanceM))
        XCTAssertEqual(points.map(\.x), whole.map(\.x))
        XCTAssertEqual(Set(points.map(\.leg)), [0, 1])
        XCTAssertEqual(Set(whole.map(\.leg)), [0])
        func poster(_ run: OrbitRunRecord) throws -> Data {
            try Data(contentsOf: OrbitPosterRenderer.render(
                run: run, profileName: "Runner", style: "minimal", privacyTrimM: 300, includeHeartRate: false, note: ""
            ))
        }
        XCTAssertNotEqual(try poster(recorded), try poster(old), "the poster leaves the pause open")
    }

    @MainActor
    func testThePosterHidesStartAndFinishAndCarriesHeartRateOnlyWhenAsked() throws {
        func run(heartRate: JSONValue, detourM: Double) -> OrbitRunRecord {
            let samples = (0..<200).map { (index: Int) -> OrbitLocationSample in
                let detour: Double = index == 3 || index == 196 ? detourM / 75_800 : 0
                let seconds = 1_800_000_000 + Double(index) * 4
                return sample(lat: 47 + Double(index) * 0.0001, lng: 8 + detour, at: Date(timeIntervalSince1970: seconds))
            }
            return record(samples, pauses: [], metrics: ["distance_m": .number(2_212), "moving_s": .number(796), "heart_rate_avg": heartRate])
        }
        let measured = run(heartRate: .number(148), detourM: 0)
        let points = OrbitPosterRenderer.trimmedPoints(run: measured, trimM: 300)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(points.first).distanceM, 300)
        XCTAssertLessThanOrEqual(try XCTUnwrap(points.last).distanceM, 2_213 - 300)

        func poster(_ run: OrbitRunRecord, heartRate: Bool) throws -> Data {
            try Data(contentsOf: OrbitPosterRenderer.render(
                run: run, profileName: "Runner", style: "minimal", privacyTrimM: 300, includeHeartRate: heartRate, note: ""
            ))
        }
        let quiet = try poster(measured, heartRate: false)
        XCTAssertNotEqual(try poster(measured, heartRate: true), quiet)
        XCTAssertEqual(try poster(run(heartRate: .null, detourM: 0), heartRate: false), quiet, "as if heart rate was never measured")
        XCTAssertEqual(try poster(run(heartRate: .null, detourM: 3), heartRate: false), quiet, "a detour near the start and finish stays hidden")
    }

    private func record(
        _ samples: [OrbitLocationSample], pauses: [OrbitPauseInterval], metrics: [String: JSONValue],
        routeID: UUID? = nil, startedAt: String = ""
    ) -> OrbitRunRecord {
        OrbitRunRecord(
            id: UUID(), userID: UUID(), clientIdempotencyKey: "", localDate: "2027-01-15", startedAt: startedAt, endedAt: "",
            mission: "easy", routeID: routeID, campaignSessionID: nil, shoeID: nil,
            samples: samples.map { .object([
                "lat": .number($0.latitude), "lng": .number($0.longitude), "elevation_m": .number($0.altitude),
                "recorded_at": .number($0.timestamp.timeIntervalSince1970 * 1_000), "heart_rate_bpm": .number(150)
            ]) },
            pauses: pauses.map(\.json), manualLapsM: [], metrics: metrics,
            checkIn: [:], nutritionAdjustmentAppliedAt: nil, status: "completed", createdAt: "", updatedAt: ""
        )
    }

    private func sample(lat: Double, lng: Double, at date: Date) -> OrbitLocationSample {
        OrbitLocationSample(
            latitude: lat,
            longitude: lng,
            altitude: 420,
            horizontalAccuracy: 5,
            timestamp: date
        )
    }
}
