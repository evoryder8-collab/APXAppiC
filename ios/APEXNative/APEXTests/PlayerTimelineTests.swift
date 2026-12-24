/*
 * The guided player's timeline. The rules here all guard the same thing:
 * never manufacture work that did not happen.
 */
import XCTest
import AVFoundation
import Vision
import SwiftUI
@testable import APEX

final class PlayerTimelineTests: XCTestCase {
    @MainActor
    func testPostureCircuitExampleLoopsIndependentlyOfManualRounds() async throws {
        var row = exercise("Posture and Wrist Circuit", sets: 2, repMin: 1, repMax: 1, repUnit: "rounds")
        let circuit = try XCTUnwrap(ExerciseCatalog.postureCircuit)
        for id: String? in [nil, "bird_dog", "joint_circles"] {
            row.movementID = id
            let artwork = try XCTUnwrap(GuidedArtwork.movement(row))
            XCTAssertEqual(artwork.stem, "posture_wrist_circuit")
            XCTAssertNotNil(GuidedArtwork.image(artwork.stem))
            XCTAssertFalse(PlayerTimeline.usesAutomaticCadence(for: row))
            XCTAssertFalse(PlayerTimeline.usesSides(row))
            XCTAssertEqual(PlayerTimeline.repTarget(row), 1)
            XCTAssertEqual(artwork.demonstrationSeconds(for: row), circuit.duration)
        }
        row.perSide = true
        XCTAssertTrue(PlayerTimeline.usesSides(row))
        var birdDog = exercise("Bird-Dog")
        birdDog.movementID = "bird_dog"
        XCTAssertTrue(PlayerTimeline.usesSides(birdDog))
        XCTAssertEqual(circuit.steps.map(\.name), ["Bird-Dog", "Wall Slide", "Band Pull-Apart", "Side Plank", "Wrist Extensor Isometric"])
        // The preview before a shared workout plays the whole reel.
        for (second, index) in [(0.0, 0), (4.99, 0), (5, 1), (10, 2), (15, 3), (20, 4), (24.99, 4), (25, 0), (55, 1)] {
            XCTAssertEqual(circuit.position(at: second).index, index)
        }
        // June's report: in the workout every movement was gone after five seconds, whatever the athlete did.
        for step in circuit.steps.indices {
            let opening = Double(step) * circuit.secondsPerExample
            for second in [0, 4.5, 4.6, 5, 24.9, 60, 239, .infinity, .nan, -1] as [Double] {
                let position = circuit.position(at: second, step: step)
                XCTAssertEqual(position.index, step, "at \(second)")
                XCTAssertGreaterThanOrEqual(position.seconds, opening)
                XCTAssertLessThan(position.seconds, opening + circuit.loopSeconds)
            }
        }
        XCTAssertLessThan(circuit.loopSeconds, circuit.secondsPerExample)
        let url = try XCTUnwrap(circuit.url)
        let duration = try await AVURLAsset(url: url).load(.duration)
        XCTAssertEqual(duration.seconds, circuit.duration, accuracy: 0.01)
    }

    private func exercise(
        _ name: String,
        sets: Int = 3,
        repMin: Int = 8,
        repMax: Int = 12,
        repUnit: String = "reps",
        perSide: Bool = false,
        rest: Int = 90,
        increment: Double = 2.5,
        optional: Bool = false,
        notes: String = ""
    ) -> Exercise {
        Exercise(
            id: UUID(), userID: UUID(), programDayID: UUID(), name: name,
            sets: sets, repMin: repMin, repMax: repMax, repUnit: repUnit,
            perSide: perSide, restSeconds: rest, tempoUp: 1, tempoDown: 2,
            tempoPause: 0.5, tempoNote: "", notes: notes, incrementKG: increment,
            isLite: false, optional: optional, sortOrder: 0
        )
    }

    func testTwoDumbbellEntryDoesNotStartFromOneDumbbellHistory() {
        var two = exercise("Single-Leg Romanian Deadlift · Two Dumbbells", perSide: true)
        two.movementID = "single_leg_romanian_deadlift"
        let oneDumbbellSet = WorkoutLog(
            id: UUID(), userID: two.userID, sessionID: UUID(), exerciseID: nil,
            exerciseName: "Single-Leg Romanian Deadlift · One Dumbbell", setNumber: 1, weightKG: 20, reps: 10, rir: nil,
            movementID: "single_leg_romanian_deadlift", skipped: false, overrideFlag: false, createdAt: "2026-12-10T07:00:00Z"
        )
        XCTAssertEqual(
            WorkoutPlayerView.suggestedWeight(for: two, in: [oneDumbbellSet]), 0,
            "the one-dumbbell history must not seed the two-dumbbell variant"
        )
    }

    func testLungesSwapLegsEveryRepWhileSplitSquatsKeepOneLegAtATime() {
        // Two dumbbells in the hands or a bar in the front rack go with the body, so the legs can swap without putting anything down.
        for name in ["Reverse Lunge", "Forward Lunge", "Walking Lunge", "Reverse Lunge (backpack)", "Supported Reverse Lunge",
                     "Front Rack Lunge"] {
            XCTAssertTrue(PlayerTimeline.canAlternateSides(exercise(name, perSide: true)), name)
        }
        // A fixed stance, a landmine or one kettlebell racked on one side keeps the leg until the side is done.
        for name in ["Bulgarian Split Squat", "Split Squat", "Step-Up", "Landmine Reverse Lunge", "Landmine Lateral Lunge",
                     "Kettlebell Reverse Lunge to Press", "Flying Lunge", "Single-Arm Dumbbell Row"] {
            XCTAssertFalse(PlayerTimeline.canAlternateSides(exercise(name, perSide: true)), name)
        }
        XCTAssertFalse(
            PlayerTimeline.canAlternateSides(exercise("Low Lunge", repMin: 30, repMax: 30, repUnit: "seconds", perSide: true)),
            "a held lunge has no reps to swap on"
        )
        XCTAssertFalse(
            PlayerTimeline.canAlternateSides(exercise("Kettlebell Lunge with Rotation")),
            "a lunge the plan does not count per side stays one plain set"
        )

        // 12 a side at 3.9 s a rep: one leg at a time is 12 reps, alternating is all 24 lunges in one run.
        let lunge = exercise("Reverse Lunge", repMin: 12, repMax: 12, perSide: true)
        XCTAssertEqual(PlayerTimeline.countedRep(after: 1_000, for: lunge), 12)
        XCTAssertEqual(PlayerTimeline.countedRep(after: 1_000, for: lunge, alternating: true), 24)
        XCTAssertEqual(PlayerTimeline.countedRep(after: 3.9 * 12 + 0.2, for: lunge, alternating: true), 13)
        XCTAssertEqual(PlayerTimeline.countedSetSeconds(lunge) ?? 0, 12 * 3.9 + 0.3, accuracy: 0.001)
        XCTAssertEqual(PlayerTimeline.countedSetSeconds(lunge, alternating: true) ?? 0, 24 * 3.9 + 0.3, accuracy: 0.001)

        // Left 1, right 1, left 2 ... and the set records what both legs have done.
        let legs = (0...4).map { PlayerTimeline.alternatingLeg(stride: $0) }
        XCTAssertEqual(legs.map(\.side), [.left, .left, .right, .left, .right])
        XCTAssertEqual(legs.map(\.rep), [0, 1, 1, 2, 2])
        XCTAssertEqual(legs.map(\.done), [0, 0, 1, 1, 2])
        let last = PlayerTimeline.alternatingLeg(stride: 24)
        XCTAssertEqual(last.side, .right)
        XCTAssertEqual(last.rep, 12)
        XCTAssertEqual(last.done, 12)
    }

    private func plan(_ exercises: [Exercise], warmup: String = "Prime", warmupDuration: Int = 120) -> PlannedDay {
        PlannedDay(
            programDay: nil,
            exercises: exercises.map { PlannedExercise(exercise: $0, plannedSets: $0.sets, swapped: false) },
            warmup: warmup,
            warmupDuration: warmupDuration
        )
    }

    @MainActor
    func testPackagedGuidedArtworkResolvesAndDecodesOffline() throws {
        var pushUp = exercise("Push-ups")
        guard case let .pair(id, cadence)? = GuidedArtwork.movement(pushUp) else {
            return XCTFail("Legacy push-ups must resolve to two bundled endpoint photographs.")
        }
        XCTAssertEqual(id, "push_up")
        XCTAssertEqual(cadence?.first, .eccentric)
        var bike = exercise("Custom activity label")
        bike.movementID = "air_bike"
        guard case let .reference(bikeID)? = GuidedArtwork.movement(bike),
              case let .reference(breakID)? = GuidedArtwork.waterBreak else {
            return XCTFail("The full movement reference and water break must be bundled.")
        }
        for stem in [id + "-1", id + "-2", bikeID, breakID] {
            let image = try XCTUnwrap(GuidedArtwork.image(stem), stem)
            let pixels = try XCTUnwrap(image.cgImage, stem)
            XCTAssertGreaterThan(pixels.height, 0)
            XCTAssertGreaterThan(pixels.width, 0)
        }
        func thumbnail(_ content: some View) throws -> [UInt8] {
            let playerImage = content
                .frame(width: 200, height: 160)
                .background(.white)
            let rendered = try XCTUnwrap(ImageRenderer(content: playerImage).cgImage)
            // A blank pastel panel passes an image-existence or accessibility check.
            // The photographed athlete and bottle contribute dark pixels in both panels.
            var samples = [UInt8](repeating: 255, count: 64 * 64)
            try samples.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(
                    data: bytes.baseAddress, width: 64, height: 64, bitsPerComponent: 8,
                    bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                ))
                context.draw(rendered, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            }
            XCTAssertGreaterThan(samples.filter { $0 < 110 }.count, 20, "The player must render the bundled photograph.")
            return samples
        }
        let pushUpArtwork = GuidedArtwork.pair(id, cadence)
        var hipThrust = exercise("B-Stance or Single-Leg Hip Thrust", perSide: true)
        hipThrust.tempoPause = 0
        for name in ["B-Stance or Single-Leg Hip Thrust", "Single-Leg or B-Stance Hip Thrust"] {
            hipThrust.name = name
            for movementID in [nil, "b_stance_hip_thrust", "single_leg_hip_thrust_bodyweight"] {
                hipThrust.movementID = movementID
                let artwork = try XCTUnwrap(GuidedArtwork.movement(hipThrust), name)
                XCTAssertEqual(artwork.stem, movementID ?? "b_stance_hip_thrust")
                XCTAssertEqual(artwork.motionFrames()?.count, 8)
            }
        }
        hipThrust.movementID = "b_stance_hip_thrust"
        let hipArtwork = try XCTUnwrap(GuidedArtwork.movement(hipThrust))
        func hipPose(_ time: Double) throws -> [UInt8] {
            try thumbnail(GuidedArtworkView(artwork: hipArtwork, exercise: hipThrust, elapsed: time, side: .left))
        }
        let bottom = try hipPose(0)
        let top = try hipPose(1)
        XCTAssertNotEqual(bottom, top)
        XCTAssertNotEqual(top, try hipPose(2))
        XCTAssertEqual(bottom, try hipPose(3))
        let raised = try thumbnail(GuidedArtworkView(artwork: pushUpArtwork, exercise: pushUp, elapsed: 0))
        let lowered = try thumbnail(GuidedArtworkView(artwork: pushUpArtwork, exercise: pushUp, elapsed: 1))
        XCTAssertGreaterThan(zip(raised, lowered).filter { abs(Int($0) - Int($1)) > 25 }.count, 50)
        let burpee = exercise("Burpee", repUnit: "seconds")
        let intervalArt = try XCTUnwrap(GuidedArtwork.movement(burpee))
        let halfCycle = try XCTUnwrap(intervalArt.loopSeconds) / 2
        let start = try thumbnail(GuidedArtworkView(artwork: intervalArt, exercise: burpee))
        let middle = GuidedArtworkView(artwork: intervalArt, exercise: burpee, elapsed: halfCycle)
        XCTAssertNotEqual(start, try thumbnail(middle))
        let running = GuidedArtworkView(artwork: intervalArt, exercise: burpee, elapsed: halfCycle, advancing: true)
        XCTAssertEqual(try thumbnail(middle), try thumbnail(running))
        _ = try thumbnail(GuidedArtworkView(artwork: .reference(breakID)))
        let preview = try thumbnail(GuidedPreviewPhoto(exercise: pushUp))
        for half in [0..<32, 32..<64] {
            XCTAssertGreaterThan(preview.enumerated().filter { half.contains($0.offset % 64) && $0.element < 110 }.count, 10,
                                 "The overview must show both photographed endpoints before starting the player.")
        }
        pushUp.movementID = "unknown-custom-id"
        XCTAssertNil(GuidedArtwork.movement(pushUp), "An unresolved stored ID cannot fall back to a different movement.")
        XCTAssertNil(GuidedArtwork.movement(exercise("Any 10-min HIIT video")))
        XCTAssertNil(GuidedArtwork.movement(exercise("abs")))
        XCTAssertNil(GuidedArtwork.movement(exercise("Suitcase Hold or March")))
        XCTAssertEqual(ExerciseCatalog.artworkMovementID(for: exercise("Weighted backpack push-up")), "weighted_push_up")
    }

    @MainActor
    func testAGeneratedExerciseShowsAPictureOnlyWhenItIsTheSameMovement() throws {
        let same = [
            "Band Hip Hinge": "band_good_morning", "Chest-Supported Row": "chest_supported_row", "Controlled Chair Squat": "sit_to_stand",
            "Easy Walk": "walk", "Farmer Carry": "farmers_carry", "Lat Pulldown": "lat_pulldown", "March in Place": "marching_in_place",
            "Pain-Free Joint Circles": "joint_circles", "Supported Sit-to-Stand": "sit_to_stand", "Wall Shoulder Slide": "wall_slide",
            "Weighted Vest March": "marching_in_place", "Weighted Vest Push-Up": "weighted_push_up", "Weighted Vest Squat": "bodyweight_squat",
        ]
        for (name, id) in same {
            XCTAssertEqual(ExerciseCatalog.artworkMovementID(for: exercise(name)), id, name)
            XCTAssertNotNil(GuidedArtwork.movement(exercise(name)), name)
        }
        let other = [
            "Assisted Pull-Up": "band_assisted_pull_up", "Backpack Front Squat": "goblet_squat", "Gentle Mobility Flow": "mobility_flow",
            "Hip Thrust": "hip_thrust_barbell", "Incline Pike Press": "pike_push_up", "Prone Lat Sweep": "band_lat_pulldown",
            "Supported Calf Raise": "standing_calf_raise", "Supported Reverse Lunge": "reverse_lunge",
            "Supported Split Squat": "split_squat", "Towel Isometric Row": "towel_door_row",
        ]
        for (name, id) in other {
            var row = exercise(name)
            XCTAssertNil(GuidedArtwork.movement(row), name)
            row.movementID = id
            XCTAssertNil(GuidedArtwork.movement(row), name)
        }
    }

    @MainActor
    func testEveryLibraryExerciseResolvesToItsOwnDecodablePlayerArtwork() throws {
        let items = ExerciseCatalog.all
        XCTAssertEqual(items.count, 550, "Update the art inventory when changing the exercise library.")
        for item in items {
            try autoreleasepool {
                var prescribed = exercise(item.name)
                prescribed.movementID = item.movementID
                let artwork = try XCTUnwrap(GuidedArtwork.movement(prescribed), item.movementID)
                let stems: [String]
                switch artwork {
                case .reference(let id):
                    XCTAssertEqual(id, item.movementID)
                    stems = [id]
                case .pair(let id, let cadence):
                    XCTAssertEqual(id, item.movementID)
                    XCTAssertNotNil(cadence, id)
                    stems = [id + "-1", id + "-2"]
                }
                for stem in stems {
                    let pixels = try XCTUnwrap(GuidedArtwork.image(stem)?.cgImage, stem)
                    XCTAssertGreaterThan(pixels.width, 0, stem)
                    XCTAssertGreaterThan(pixels.height, 0, stem)
                }
            }
        }
    }

    func testGuidedPhotosFollowOrderedPrescriptionAndPauseAtItsEndpoint() throws {
        var squat = exercise("Barbell Back Squat")
        squat.tempoDown = 3
        squat.tempoPause = 1
        squat.tempoUp = 1
        let downFirst = GuidedPoseCadence(first: .eccentric, pause: .eccentric)
        func cue(_ elapsed: Double, _ reduceMotion: Bool = false) throws -> GuidedPoseCadence.Cue {
            try XCTUnwrap(downFirst.cue(for: squat, elapsed: elapsed, reduceMotion: reduceMotion))
        }
        XCTAssertEqual(try cue(0).concentricOpacity, 1)
        XCTAssertEqual(try cue(0.21).concentricOpacity, 0.5, accuracy: 0.0001)
        XCTAssertEqual(try cue(0.21, true).concentricOpacity, 0)
        XCTAssertEqual(try cue(2.9).label, "Eccentric phase")
        XCTAssertEqual(try cue(3.5).label, "Hold")
        XCTAssertEqual(try cue(3.5).concentricOpacity, 0)
        XCTAssertEqual(try cue(4.6).label, "Concentric phase")
        XCTAssertEqual(try cue(4.6).concentricOpacity, 1)
        XCTAssertEqual(try cue(5.2).label, "Hold")
        XCTAssertEqual(try cue(5.6).label, "Eccentric phase")
        XCTAssertEqual(try cue(10 * PlayerTimeline.repDuration(squat) + 0.25).label, "Hold")

        let upFirst = GuidedPoseCadence(first: .concentric, pause: .concentric)
        XCTAssertEqual(upFirst.cue(for: squat, elapsed: 0, reduceMotion: false)?.concentricOpacity, 0)
        XCTAssertEqual(upFirst.cue(for: squat, elapsed: 1.5, reduceMotion: false)?.concentricOpacity, 1)
        XCTAssertEqual(upFirst.cue(for: squat, elapsed: 2.5, reduceMotion: false)?.concentricOpacity, 0)
        let mid = GuidedPoseCadence(first: .concentric, pause: .mid)
        XCTAssertNil(mid.cue(for: squat, elapsed: 1.5, reduceMotion: false))
        squat.repUnit = "seconds"
        XCTAssertNil(downFirst.cue(for: squat, elapsed: 1.5, reduceMotion: false))
    }

    func testMotionUsesTheWholeRepAndFreezesAtTheHoldAndFinish() throws {
        var squat = exercise("Bulgarian Split Squat")
        squat.tempoDown = 3
        squat.tempoPause = 1
        squat.tempoUp = 1
        let down = GuidedPoseCadence(first: .eccentric, pause: .eccentric)
        func frame(_ seconds: Double) throws -> Int {
            try XCTUnwrap(down.cue(for: squat, elapsed: seconds, reduceMotion: false, hasMotion: true)).frame
        }
        XCTAssertEqual(try (0...7).map { try frame(Double($0) * 3 / 7) }, Array(0...7))
        XCTAssertEqual(try frame(3.99), 7)
        XCTAssertEqual(try frame(4.5), 4)
        XCTAssertEqual(try frame(5.2), 0)
        XCTAssertEqual(try frame(PlayerTimeline.repDuration(squat) + 1), try frame(1))
        XCTAssertEqual(try frame(10 * PlayerTimeline.repDuration(squat) + 1), 0)

        let curl = GuidedPoseCadence(first: .concentric, pause: .mid)
        let hold = curl.cue(for: squat, elapsed: 0.9, reduceMotion: false, hasMotion: true)
        XCTAssertEqual(hold?.frame, 4)
        XCTAssertEqual(hold?.label, "Hold")
        XCTAssertEqual(curl.cue(for: squat, elapsed: 2, reduceMotion: false, hasMotion: true)?.frame, 7)
        XCTAssertNil(curl.cue(for: squat, elapsed: 0.9, reduceMotion: true, hasMotion: true))

        let cycle = GuidedPoseCadence(first: .eccentric, pause: .eccentric, cycle: true)
        let ticks = [0.0, 0.75, 1.5, 2.25, 3, 3.99, 4, 4.25, 4.5, 4.75, 5, 5.3]
        XCTAssertEqual(ticks.compactMap {
            cycle.cue(for: squat, elapsed: $0, reduceMotion: false, hasMotion: true)?.frame
        }, [0, 1, 2, 3, 4, 4, 4, 5, 6, 7, 0, 0])
    }

    func testAlternatingPressUsesTheRowForTheActiveSide() {
        var press = exercise("Alternating Dumbbell Bench Press")
        press.tempoUp = 1
        press.tempoDown = 3
        press.tempoPause = 0
        let cadence = GuidedPoseCadence(first: .concentric, pause: .concentric, firstSide: .left)
        let times = [0.0, 1, 2, 3, 4, 4.4]
        XCTAssertEqual(times.compactMap {
            cadence.cue(for: press, elapsed: $0, reduceMotion: false, hasMotion: true, side: .left)?.frame
        }, [0, 3, 2, 1, 0, 0])
        XCTAssertEqual(times.compactMap {
            cadence.cue(for: press, elapsed: $0, reduceMotion: false, hasMotion: true, side: .right)?.frame
        }, [4, 7, 6, 5, 4, 4])
        XCTAssertEqual(cadence.rowOffset(side: nil, elapsed: 20, duration: 4.4, target: 1), 0)
        XCTAssertEqual(cadence.rowOffset(side: nil, elapsed: 20, duration: 4.4, target: 2), 4)
        let lift = GuidedPoseCadence(first: .concentric, pause: .concentric, cycle: true, turn: 6)
        press.tempoPause = 1
        XCTAssertEqual(lift.cue(for: press, elapsed: 1.5, reduceMotion: false, hasMotion: true)?.frame, 6)
    }

    @MainActor
    func testTimedMotionFollowsTheActiveClockIndependentlyOfThePrescription() throws {
        var burpee = exercise("Burpee", repMin: 30, repMax: 30, repUnit: "seconds")
        burpee.movementID = "burpee"
        let artwork = try XCTUnwrap(GuidedArtwork.movement(burpee))
        let seconds = try XCTUnwrap(artwork.loopSeconds)
        XCTAssertEqual(PlayerTimeline.timedSeconds(burpee), 30)
        XCTAssertFalse(PlayerTimeline.usesAutomaticCadence(for: burpee))
        XCTAssertEqual(artwork.demonstrationFrame(for: burpee, elapsed: seconds, reduceMotion: false), 0)
        XCTAssertEqual(artwork.demonstrationFrame(for: burpee, elapsed: seconds * 20.55, reduceMotion: false), 4)
        XCTAssertEqual(artwork.demonstrationFrame(for: burpee, elapsed: seconds * 0.55, reduceMotion: true), 0)
        XCTAssertNil(artwork.demonstrationFrame(for: burpee, elapsed: .infinity, reduceMotion: false))
        let plank = try XCTUnwrap(GuidedArtwork.movement(exercise("Plank", repUnit: "seconds")))
        XCTAssertNil(plank.demonstrationFrame(for: exercise("Plank", repUnit: "seconds"), elapsed: 2, reduceMotion: false))
        XCTAssertNil(plank.motionFrames())
        var pushUps = exercise("Push-ups", repMin: 30, repMax: 30, repUnit: "seconds")
        pushUps.movementID = "push_up"
        let pushUpArt = try XCTUnwrap(GuidedArtwork.movement(pushUps))
        XCTAssertEqual(pushUpArt.demonstrationFrame(for: pushUps, elapsed: 1, reduceMotion: false), 4)
        XCTAssertEqual(PlayerTimeline.timedSeconds(pushUps), 30)
        let input = GuidedWorkout.setInput(for: pushUps, setNumber: 1, measuredWork: 30, signedLoadKG: 0, skipped: false)
        XCTAssertNil(input.reps, "Elapsed seconds cannot establish how many push-ups were completed.")
    }

    /// Redoing set 1 leads on to set 2, which was already done: only Done, or its own circle, may replace that result.
    func testASetReopenedOnTheWayForwardKeepsItsResultUnlessItIsDoneAgain() {
        let bench = exercise("Bench Press"), other = exercise("Barbell Row")
        func set(_ number: Int, _ reps: Int, skipped: Bool = false, of row: Exercise? = nil) -> WorkoutSetInput {
            GuidedWorkout.setInput(for: row ?? bench, setNumber: number, measuredWork: reps, signedLoadKG: 40, skipped: skipped)
        }
        var typed = set(2, 11)
        typed.rir = 1
        let recorded = [typed, set(2, 9, of: other), set(1, 13)]
        func result(_ ended: WorkoutSetInput, pressedDone: Bool, in recorded: [WorkoutSetInput]) -> WorkoutSetInput? {
            GuidedWorkout.recording(ended, pressedDone: pressedDone, in: recorded).last
        }
        XCTAssertEqual(result(set(2, 0, skipped: true), pressedDone: true, in: recorded), typed, "Skip keeps what was typed")
        XCTAssertEqual(result(set(2, 12), pressedDone: false, in: recorded), typed, "so does a count that ran out by itself")
        XCTAssertEqual(result(set(2, 12), pressedDone: true, in: recorded)?.reps, 12, "Done records the new set")
        XCTAssertEqual(result(set(2, 0), pressedDone: true, in: recorded), typed, "Done with nothing counted is no new result")
        XCTAssertEqual(GuidedWorkout.recording(set(2, 0, skipped: true), pressedDone: true, in: recorded).count, 3)

        // Its circle removed the result, a skip or an empty row is none: the set is skipped as asked.
        for none in [[set(1, 13)], [set(2, 0, skipped: true)], [set(2, 0)]] {
            XCTAssertEqual(result(set(2, 0, skipped: true), pressedDone: true, in: none)?.skipped, true)
        }
        XCTAssertEqual(result(set(2, 12), pressedDone: false, in: [set(2, 0, skipped: true)])?.reps, 12)

        // One side at a time: ending either side without finishing it keeps the earlier result too.
        var execution = GuidedSetExecution(perSide: true)
        XCTAssertEqual(execution.finish(work: 0, skipped: true), .record(work: 0, skipped: true))
    }

    func testUnpacedRepsRespectTheirSheetLayoutWithoutInventingTravelTempo() throws {
        for (id, expected) in [("kettlebell_swing", [0, 4, 7, 3]), ("box_jump", [0, 2, 4, 6])] {
            var movement = exercise(id)
            movement.movementID = id
            movement.tempoDown = 0
            movement.tempoUp = 0
            let artwork = try XCTUnwrap(GuidedArtwork.movement(movement))
            let seconds = try XCTUnwrap(artwork.demonstrationSeconds(for: movement))
            let poses = [0.0, 0.27, 0.5, 0.77].map { artwork.demonstrationFrame(for: movement, elapsed: $0 * seconds, reduceMotion: false) }
            XCTAssertEqual(poses.compactMap { $0 }, expected)
            XCTAssertEqual(artwork.demonstrationFrame(for: movement, elapsed: seconds / 2, reduceMotion: true), 0)
            movement.tempoDown = 2
            movement.tempoUp = 1
            XCTAssertNil(artwork.demonstrationSeconds(for: movement))
        }
    }

    @MainActor
    func testBundledMotionSheetsMatchTheMovementAndDecodeAllPoses() throws {
        let files = try XCTUnwrap(Bundle.main.urls(forResourcesWithExtension: "webp", subdirectory: GuidedArtwork.directory))
        let suffix = "-motion.webp"
        let sheets = files.filter { $0.lastPathComponent.hasSuffix(suffix) }
        let ids = Set(sheets.map { String($0.lastPathComponent.dropLast(suffix.count)) })
        var expected = Set<String>()
        for item in ExerciseCatalog.all {
            try autoreleasepool {
                let id = item.movementID
                var movement = exercise(item.name, repUnit: item.unit)
                movement.movementID = id
                let artwork = try XCTUnwrap(GuidedArtwork.movement(movement), id)
                XCTAssertEqual(artwork.stem, id)
                if item.unit == "reps" {
                    XCTAssertNotNil(artwork.poseCadence, id)
                    XCTAssertNil(artwork.loopSeconds, id)
                } else if let seconds = artwork.loopSeconds {
                    for index in 0..<8 {
                        let time = seconds * (2 + (Double(index) + 0.5) / 8)
                        XCTAssertEqual(artwork.demonstrationFrame(for: movement, elapsed: time, reduceMotion: false), index, id)
                    }
                } else {
                    return
                }
                expected.insert(id)
                let frames = try XCTUnwrap(artwork.motionFrames(), id)
                XCTAssertEqual(frames.count, 8, id)
                XCTAssertTrue(frames.allSatisfy { $0.size == frames[0].size }, id)
            }
        }
        XCTAssertEqual(ids, expected)
    }

    func testTimelineOrdersWarmupSetsRestsAndLog() {
        let blocks = PlayerTimeline.build(plan([exercise("Back squat", sets: 2)]))
        guard case .warmup(let text, let duration) = blocks.first else {
            return XCTFail("a warm-up should open the session")
        }
        XCTAssertEqual(text, "Prime")
        XCTAssertEqual(duration, 120)
        // warmup, set 1, rest, set 2, log, done
        XCTAssertEqual(blocks.count, 6)
        XCTAssertTrue(blocks[1].isSet)
        if case .rest(_, let afterSet, _, let nextLabel, let captureLoad, _) = blocks[2] {
            XCTAssertEqual(afterSet, 1)
            XCTAssertEqual(nextLabel, "Back squat, set 2")
            XCTAssertTrue(captureLoad, "a progressible lift captures its load in the break")
        } else {
            XCTFail("a rest should follow every set but the last")
        }
        XCTAssertEqual(blocks.last, .done)
    }

    func testDecisionCheckpointRemainsSingleWhenLegacyDataCarriesMultipleSets() {
        let positions = PlayerTimeline.workSequence([
            exercise("Pain check", sets: 3, repUnit: "check")
        ])

        XCTAssertEqual(positions.count, 1)
    }

    func testCompletionFindsMissingJuneSplitSquatSetWithoutInventingWork() throws {
        let exercises = [
            exercise("Hip Thrust", sets: 4),
            exercise("Bulgarian Split Squat", sets: 3, perSide: true),
            exercise("DB Romanian Deadlift", sets: 3),
            exercise("Band Abduction", sets: 2),
        ]
        let recorded = PlayerTimeline.workSequence(exercises).compactMap { position -> WorkoutSetInput? in
            guard !(position.exerciseIndex == 1 && position.setNumber == 3) else { return nil }
            let exercise = exercises[position.exerciseIndex]
            return WorkoutSetInput(
                exerciseID: exercise.id, exerciseName: exercise.name,
                setNumber: position.setNumber, weightKG: 10, reps: 10, rir: 2,
                movementID: exercise.movementID, skipped: false
            )
        }
        XCTAssertEqual(recorded.count, 11)
        let review = PlayerTimeline.completionReviewInputs(exercises: exercises, recorded: recorded)
        XCTAssertEqual(review.count, 1)
        let missing = try XCTUnwrap(review.first)
        XCTAssertEqual(missing.exerciseID, exercises[1].id)
        XCTAssertEqual(missing.setNumber, 3)
        XCTAssertNil(missing.reps)
        XCTAssertNil(missing.weightKG)
        XCTAssertFalse(missing.skipped)
        let repaired = recorded + [ExerciseLogging.resolvingAsSkipped(missing)]
        XCTAssertTrue(PlayerTimeline.completionReviewInputs(exercises: exercises, recorded: repaired).isEmpty)
        XCTAssertEqual(Array(repaired.prefix(11)), recorded, "Repair must retain every actual set unchanged.")

        var unresolved = recorded
        unresolved[0].reps = nil
        XCTAssertEqual(PlayerTimeline.completionReviewInputs(exercises: exercises, recorded: unresolved).count, 2)

        let check = exercise("Pain check", sets: 3, repUnit: "check")
        let explicitCheck = WorkoutSetInput(
            exerciseID: check.id, exerciseName: check.name, setNumber: 1,
            weightKG: nil, reps: nil, rir: nil, skipped: true
        )
        XCTAssertTrue(PlayerTimeline.completionReviewInputs(exercises: [check], recorded: [explicitCheck]).isEmpty)
    }

    @MainActor
    func testRetryingCompletedWorkoutKeepsOneReceiptWithLatestEditedFacts() async throws {
        let session = AppSession(developerSandboxRole: .coach)
        let owner = try XCTUnwrap(session.profile?.userID)
        session.data = APEXDebugFixture.dashboard(userID: owner)
        let exercise = try XCTUnwrap(session.data.exercises.first)
        let day = try XCTUnwrap(session.data.programDays.first { $0.id == exercise.programDayID })
        let operation = try XCTUnwrap(session.accountOperationLease())
        let inputs = [WorkoutSetInput(
            exerciseID: exercise.id, exerciseName: exercise.name, setNumber: 1,
            weightKG: nil, reps: 8, rir: 2, movementID: exercise.movementID, skipped: false
        )]
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try await session.completeWorkout(
            day: day, setInputs: inputs, lite: false, startedAt: start,
            completionDate: "2026-11-02", operation: operation
        )
        let receiptID = try XCTUnwrap(first)
        let originalLogs = session.data.workoutLogs.filter { $0.sessionID == receiptID }
        XCTAssertEqual(originalLogs.count, 1)
        var corrected = inputs
        corrected[0].reps = 10
        corrected[0].weightKG = 5
        let retry = try await session.completeWorkout(
            day: day, setInputs: corrected, lite: false, startedAt: start,
            qualityScore: 0.5,
            completionDate: "2026-11-02", operation: operation
        )
        XCTAssertEqual(retry, receiptID)
        XCTAssertEqual(session.data.workoutSessions.filter { $0.id == receiptID }.count, 1)
        XCTAssertEqual(session.data.workoutLogs.filter { $0.sessionID == receiptID }.map(\.id), originalLogs.map(\.id))
        XCTAssertEqual(session.data.workoutLogs.filter { $0.sessionID == receiptID }.first?.reps, 10)
        XCTAssertEqual(session.data.workoutLogs.filter { $0.sessionID == receiptID }.first?.weightKG, 5)
        XCTAssertEqual(session.data.workoutSessions.first { $0.id == receiptID }?.qualityScore, 0.5)
    }

    func testAWorkoutKeepsTheScreenOnWhileItRunsWithOrWithoutARoom() throws {
        XCTAssertTrue(WorkoutPlayerView.keepsScreenOn(finished: false, paused: false))
        XCTAssertFalse(WorkoutPlayerView.keepsScreenOn(finished: false, paused: true), "A paused workout lets the phone sleep.")
        XCTAssertFalse(WorkoutPlayerView.keepsScreenOn(finished: true, paused: false), "So does a finished one left unsaved.")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("APEX/Features/Training/TrainingProgramView.swift"), encoding: .utf8)
        XCTAssertFalse(
            source.contains("if room != nil { UIApplication.shared.isIdleTimerDisabled = true }"),
            "A locked phone pauses the set, so the screen stays on with or without a room."
        )
        XCTAssertEqual(
            source.components(separatedBy: "isIdleTimerDisabled = false").count - 1, 1,
            "Only leaving the workout releases the screen; carrying on alone after a room does not."
        )
    }

    func testAnAlternatingLungeKeepsMovingThroughBothLegs() throws {
        var lunge = exercise("Reverse Lunge", repMin: 12, repMax: 12, perSide: true)
        lunge.tempoUp = 1
        lunge.tempoDown = 2
        lunge.tempoPause = 0
        let cadence = GuidedPoseCadence(first: .eccentric, pause: .eccentric)
        let rep = PlayerTimeline.repDuration(lunge)
        let reps = try XCTUnwrap(PlayerTimeline.repTarget(lunge))
        func frame(_ elapsed: Double, strides: Int? = nil) -> Int? {
            cadence.cue(for: lunge, elapsed: elapsed, reduceMotion: false, hasMotion: true, strides: strides)?.frame
        }
        // Stride 13 of 24 is the other leg's seventh rep, part of the way down.
        let later = Double(reps) * rep + rep * 0.4
        let moving = try XCTUnwrap(frame(rep * 0.4))
        XCTAssertEqual(frame(later, strides: reps * 2), moving, "The picture must not stop after one leg's worth of strides.")
        XCTAssertNotEqual(frame(later), moving, "Without the stride count the set is over after one leg's reps.")
    }

    func testLinkedExercisesRunAsRoundsWithRecoveryAfterThePair() throws {
        let groupID = UUID(uuidString: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee")!
        func grouped(_ source: Exercise, position: Int) throws -> Exercise {
            let encoded = try JSONEncoder().encode(source)
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            )
            object["work_group_id"] = groupID.uuidString.lowercased()
            object["work_group_position"] = position
            return try JSONDecoder().decode(
                Exercise.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }

        let press = try grouped(exercise("Machine Chest Press", sets: 2, rest: 90), position: 1)
        let row = try grouped(exercise("Seated Cable Row", sets: 2, rest: 75), position: 2)
        let blocks = PlayerTimeline.build(plan([press, row], warmup: "", warmupDuration: 0))
        let order = blocks.compactMap { block -> String? in
            if case .set(let exerciseIndex, let setNumber, _, _, _, _, _, _) = block {
                return "\(exerciseIndex)-\(setNumber)"
            }
            return nil
        }
        XCTAssertEqual(order, ["0-1", "1-1", "0-2", "1-2"])

        let rests = blocks.compactMap { block -> (Int, Int, Int, String)? in
            if case .rest(let exerciseIndex, let afterSet, let duration, let nextLabel, _, _) = block {
                return (exerciseIndex, afterSet, duration, nextLabel)
            }
            return nil
        }
        XCTAssertTrue(rests.contains { $0.0 == 0 && $0.1 == 1 && $0.2 == 15 && $0.3 == "A2 · Seated Cable Row, round 1" })
        XCTAssertTrue(rests.contains { $0.0 == 1 && $0.1 == 1 && $0.2 == 90 && $0.3 == "A1 · Machine Chest Press, round 2" })
    }

    func testLinkedWorkIsCanonicalizedToPerformedRoundOrderBeforePersistence() throws {
        let groupID = UUID(uuidString: "bbbbbbbb-cccc-4ddd-8eee-ffffffffffff")!
        func grouped(_ source: Exercise, position: Int) throws -> Exercise {
            let encoded = try JSONEncoder().encode(source)
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            )
            object["work_group_id"] = groupID.uuidString.lowercased()
            object["work_group_position"] = position
            return try JSONDecoder().decode(
                Exercise.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }

        let push = try grouped(exercise("Bench Press", sets: 2), position: 1)
        let pull = try grouped(exercise("Seated Row", sets: 2), position: 2)
        let exerciseMajor = [
            WorkoutSetInput(exerciseID: push.id, exerciseName: push.name, setNumber: 1, weightKG: 60, reps: 8, rir: 2, skipped: false),
            WorkoutSetInput(exerciseID: push.id, exerciseName: push.name, setNumber: 2, weightKG: 60, reps: 7, rir: 1, skipped: false),
            WorkoutSetInput(exerciseID: pull.id, exerciseName: pull.name, setNumber: 1, weightKG: 50, reps: 10, rir: 2, skipped: false),
            WorkoutSetInput(exerciseID: pull.id, exerciseName: pull.name, setNumber: 2, weightKG: 50, reps: 9, rir: 1, skipped: false),
        ]

        let ordered = PlayerTimeline.persistenceOrder(exerciseMajor, exercises: [push, pull])

        XCTAssertEqual(
            ordered.map { "\($0.exerciseID!.uuidString):\($0.setNumber)" },
            [push, pull, push, pull].enumerated().map {
                "\($0.element.id.uuidString):\($0.offset / 2 + 1)"
            }
        )
    }

    /// Every per-side movement gets a switch, and it lasts as long as that
    /// movement makes it last. Resetting a rear foot on a bench is not the same
    /// job as stepping off and swapping feet, so the two are not the same pause.
    func testEveryPerSideMovementGetsASwitchScaledToTheMovement() {
        func switchSeconds(_ blocks: [PlayerTimeline.Block]) -> Int? {
            for block in blocks {
                if case .sideSwitch(_, _, let duration) = block { return duration }
            }
            return nil
        }

        let split = PlayerTimeline.build(plan([exercise("Bulgarian split squat", sets: 1, perSide: true)]))
        let raise = PlayerTimeline.build(plan([exercise("Single-leg calf raise", sets: 1, perSide: true)]))

        guard let splitSwitch = switchSeconds(split), let raiseSwitch = switchSeconds(raise) else {
            return XCTFail("per-side work needs a moment to change sides")
        }
        XCTAssertGreaterThan(
            splitSwitch, raiseSwitch,
            "resetting a rear foot takes longer than swapping which foot is on the step"
        )
        XCTAssertEqual(raise.filter(\.isSet).count, 2, "per-side work is still two sets")
        XCTAssertEqual(split.filter(\.isSet).count, 2)
    }

    func testTimedAndMaxSetsCarryTheRightShape() {
        let hold = PlayerTimeline.build(plan([exercise("Plank", sets: 1, repMin: 40, repMax: 60, repUnit: "seconds")]))
        if case .set(_, _, _, _, _, let target, _, let timed) = hold[1] {
            /* A hold still carries the midpoint, exactly as the web does;
               `timed` being present is what makes the player run a clock
               instead of counting repetitions. */
            XCTAssertEqual(target, 50)
            XCTAssertEqual(timed, 50, "the clock is what a hold is actually run by")
        } else { XCTFail("expected a set") }

        let amrap = PlayerTimeline.build(plan([exercise("Pull-up", sets: 1, repUnit: "max")]))
        if case .set(_, _, _, _, _, let target, _, let timed) = amrap[1] {
            XCTAssertNil(target, "a max set counts up rather than to a target")
            XCTAssertNil(timed)
        } else { XCTFail("expected a set") }
    }

    /// A throttled or backgrounded app must never invent repetitions.
    func testABackgroundedSetNeverAccruesTime() {
        let persisted = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-120))
        let set = PlayerTimeline.Block.set(
            exerciseIndex: 0, setNumber: 1, totalSets: 3, side: nil,
            resultKey: "0-1", targetReps: 10, repDuration: 3.5, timed: nil
        )
        let restored = PlayerTimeline.reconcileElapsed(
            block: set, elapsed: 12, paused: false, persistedAt: persisted
        )
        XCTAssertEqual(restored.elapsed, 12, "an active set gains nothing from time away")
        XCTAssertTrue(restored.paused, "and waits for an explicit resume")

        let rest = PlayerTimeline.Block.rest(
            exerciseIndex: 0, afterSet: 1, duration: 90,
            nextLabel: "next", captureLoad: false, reviewExercise: false
        )
        let counted = PlayerTimeline.reconcileElapsed(
            block: rest, elapsed: 12, paused: false, persistedAt: persisted
        )
        XCTAssertGreaterThan(counted.elapsed, 100, "a rest keeps counting in the background")
        XCTAssertFalse(counted.paused)
    }

    func testPrescribedCountdownsKeepZeroAndCustomRestAndWarmupDuration() {
        let zero = PlayerTimeline.BreakPlan(
            kind: .ordinary,
            duration: 0,
            nextLabel: "next"
        )
        let custom = PlayerTimeline.BreakPlan(
            kind: .ordinary,
            duration: 37,
            nextLabel: "next"
        )

        XCTAssertEqual(PlayerTimeline.restCountdownSeconds(zero, fallback: 90), 0)
        XCTAssertEqual(PlayerTimeline.restCountdownSeconds(custom, fallback: 90), 37)
        XCTAssertEqual(PlayerTimeline.restCountdownSeconds(nil, fallback: 52), 52)
        XCTAssertEqual(PlayerTimeline.warmupCountdownSeconds(text: "Prime", duration: 75), 75)
        XCTAssertNil(PlayerTimeline.warmupCountdownSeconds(text: "", duration: 75))
        XCTAssertNil(PlayerTimeline.warmupCountdownSeconds(text: "Prime", duration: 0))
    }

    func testStrengthExerciseChangeUsesThreeMinutesInTheTimeline() {
        let press = exercise("Diamond Pushups", sets: 2, rest: 60)
        var next = exercise("My heavy press", sets: 1)
        next.movementID = "barbell_bench_press"
        let workout = plan([press, next], warmup: "", warmupDuration: 0)
        let rests = PlayerTimeline.build(workout).compactMap { block -> Int? in
            if case .rest(_, _, let duration, _, _, _) = block { return duration }
            return nil
        }

        XCTAssertEqual(rests, [60, 180])
        XCTAssertEqual(PlayerTimeline.estimatedMinutes(workout), 6)
    }

    func testStrengthChangesInLegacyPlansWithoutMovementIDs() {
        for (start, end) in [
            ("Weighted or Feet-Elevated Push-Up", "Dumbbell Overhead Press"),
            ("Strict Bodyweight Push-Up", "Diamond Push-Up"),
            ("Band-Assisted Chin-Up", "One-Arm Supported Dumbbell Row"),
            ("Weighted backpack push-up", "Bodyweight Squat"),
            ("Reverse Lunge", "B-Stance or Single-Leg Hip Thrust"),
        ] {
            let pair = [exercise(start, sets: 1, rest: 90), exercise(end, sets: 1)]
            let sequence = PlayerTimeline.workSequence(pair)
            XCTAssertEqual(PlayerTimeline.breakPlan(after: sequence[0], before: sequence[1], exercises: pair).duration, 180, start)
        }
    }

    func testStrengthExerciseChangesPreserveZeroAndLongerRests() throws {
        let press = try XCTUnwrap(MovementTiming.movement(named: "Diamond Pushups"))
        let bench = try XCTUnwrap(MovementTiming.movement(named: "Barbell Bench Press"))

        XCTAssertEqual(MovementTiming.transitionSeconds(finished: press, next: bench, authoredRest: 0), 75)
        XCTAssertEqual(MovementTiming.transitionSeconds(finished: press, next: bench, authoredRest: 240), 240)
    }

    func testStoredMovementIDTakesPriorityWhenComparingSeparateRows() {
        var first = exercise("Diamond Pushups", sets: 1, rest: 95)
        first.movementID = "barbell_bench_press"
        let second = exercise("Barbell Bench Press", sets: 1)
        let exercises = [first, second]
        let sequence = PlayerTimeline.workSequence(exercises)

        XCTAssertEqual(PlayerTimeline.breakPlan(after: sequence[0], before: sequence[1], exercises: exercises).duration, 95)
    }

    func testZeroRecoveryKeepsOnlyTheNextMovementsRealSetupTime() throws {
        let bridge = try XCTUnwrap(MovementTiming.movement(named: "Glute Bridge"))

        XCTAssertEqual(
            MovementTiming.transitionSeconds(
                finished: nil,
                next: bridge,
                authoredRest: 0
            ),
            15,
            "zero recovery may retain setup time, but must not become a default 60-second rest"
        )
        XCTAssertEqual(
            MovementTiming.transitionSeconds(
                finished: nil,
                next: bridge,
                authoredRest: 37
            ),
            37,
            "a custom rest remains exact when it already covers setup"
        )
        XCTAssertEqual(
            MovementTiming.transitionSeconds(
                finished: MovementTiming.movement(named: "Barbell Back Squat"),
                next: try XCTUnwrap(MovementTiming.movement(named: "Low Lunge")),
                authoredRest: 37
            ),
            90,
            "positive rest after a high-fatigue movement retains its safety floor"
        )
    }

    func testPassiveCountdownUsesWallClockButInterruptedSetPauses() {
        let persisted = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_000))
        let now = Date(timeIntervalSince1970: 1_025)
        let rest = PlayerTimeline.Block.rest(
            exerciseIndex: 0,
            afterSet: 1,
            duration: 90,
            nextLabel: "next",
            captureLoad: false,
            reviewExercise: false
        )
        let passive = PlayerTimeline.reconcileCountdown(
            block: rest,
            remaining: 60,
            paused: false,
            persistedAt: persisted,
            now: now
        )
        XCTAssertEqual(passive.remaining, 35)
        XCTAssertFalse(passive.paused)
        XCTAssertEqual(
            PlayerTimeline.reconcileCountdown(
                block: rest,
                remaining: 10,
                paused: false,
                persistedAt: persisted,
                now: now
            ).remaining,
            0,
            "an elapsed passive timer restores as completed rather than wrapping or defaulting"
        )
        XCTAssertEqual(
            PlayerTimeline.reconcileCountdown(
                block: rest,
                remaining: 60,
                paused: true,
                persistedAt: persisted,
                now: now
            ).remaining,
            60,
            "a rest the user paused must remain paused across interruption"
        )

        let set = PlayerTimeline.Block.set(
            exerciseIndex: 0,
            setNumber: 1,
            totalSets: 3,
            side: nil,
            resultKey: "0-1",
            targetReps: 10,
            repDuration: 3.5,
            timed: nil
        )
        let active = PlayerTimeline.reconcileCountdown(
            block: set,
            remaining: 60,
            paused: false,
            persistedAt: persisted,
            now: now
        )
        XCTAssertEqual(active.remaining, 60)
        XCTAssertTrue(active.paused)
    }

    func testInterruptedDraftIsAccountScopedRestorableAndClearedOnCompletion() throws {
        let suite = "PlayerTimelineTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let userID = UUID()
        let dayID = UUID()
        let exerciseID = UUID()
        let draft = PlayerTimeline.SessionDraft(
            userID: userID,
            dayID: dayID,
            date: "2026-08-25",
            lite: false,
            exerciseIDs: [exerciseID],
            phase: "rest",
            currentIndex: 0,
            currentSet: 1,
            actualReps: 8,
            currentWeight: 60,
            timerRemaining: 45,
            timerTotal: 90,
            paused: false,
            setInputs: [
                WorkoutSetInput(
                    exerciseID: exerciseID,
                    exerciseName: "Back squat",
                    setNumber: 1,
                    weightKG: 60,
                    reps: 8,
                    rir: 2,
                    skipped: false
                )
            ],
            startedAt: Date(timeIntervalSince1970: 1_000),
            repElapsed: 28,
            announcedRep: 8,
            persistedAt: "1970-01-01T00:16:40Z"
        )

        var legacyJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any]
        )
        legacyJSON.removeValue(forKey: "setExecution")
        let legacyDraft = try JSONDecoder().decode(
            PlayerTimeline.SessionDraft.self,
            from: JSONSerialization.data(withJSONObject: legacyJSON)
        )
        XCTAssertNil(legacyDraft.setExecution, "pre-side-sequencing drafts remain readable")

        var completedDraft = legacyDraft
        completedDraft.phase = "complete"
        XCTAssertNil(completedDraft.performedFinish, "An old draft has no trustworthy exact finish time.")
        completedDraft.performedFinish = "1970-01-01T00:17:40Z"
        completedDraft.persistedAt = "1970-01-02T12:00:00Z"
        PlayerTimeline.DraftStore.save(completedDraft, defaults: defaults)
        XCTAssertEqual(PlayerTimeline.DraftStore.load(
            userID: userID, dayID: dayID, date: draft.date, lite: false,
            exerciseIDs: [exerciseID], defaults: defaults
        ), completedDraft, "A completed but unsaved old draft must retain its actual facts.")

        var sideDraft = draft
        var sideExecution = GuidedSetExecution(perSide: true)
        XCTAssertEqual(sideExecution.finish(work: 8, skipped: false), .switchSide)
        sideDraft.phase = "sideSwitch"
        sideDraft.setExecution = sideExecution
        XCTAssertEqual(
            try JSONDecoder().decode(PlayerTimeline.SessionDraft.self, from: JSONEncoder().encode(sideDraft)),
            sideDraft,
            "the completed left side survives an interrupted side-change countdown"
        )

        PlayerTimeline.DraftStore.save(draft, defaults: defaults)
        XCTAssertEqual(
            PlayerTimeline.DraftStore.load(
                userID: userID,
                dayID: dayID,
                date: draft.date,
                lite: false,
                exerciseIDs: [exerciseID],
                defaults: defaults
            ),
            draft
        )
        XCTAssertNil(PlayerTimeline.DraftStore.load(
            userID: UUID(),
            dayID: dayID,
            date: draft.date,
            lite: false,
            exerciseIDs: [exerciseID],
            defaults: defaults
        ))

        PlayerTimeline.DraftStore.clear(
            userID: userID,
            dayID: dayID,
            date: draft.date,
            lite: false,
            defaults: defaults
        )
        XCTAssertNil(PlayerTimeline.DraftStore.load(
            userID: userID,
            dayID: dayID,
            date: draft.date,
            lite: false,
            exerciseIDs: [exerciseID],
            defaults: defaults
        ))
    }

    func testATrackedDraftBelongsToOneAccountDayDateAndVersionAndTheSetsItWasTypedFor() throws {
        let suite = "PlayerTimelineTests.tracked.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = UUID(), dayID = UUID(), date = "2026-12-23"
        let bench = exercise("Bench Press", sets: 3)
        let check = exercise("Session done", sets: 1, repMin: 1, repMax: 1, repUnit: "check")
        var inputs = TrackedWorkout.setInputs(for: [bench, check])
        inputs[0].reps = 12
        inputs[0].weightKG = 22.5
        inputs[1].skipped = true
        inputs[3] = TrackedWorkout.applying(.completed, to: inputs[3])
        let draft = PlayerTimeline.TrackedDraft(
            userID: owner, dayID: dayID, date: date, lite: false, setInputs: inputs,
            checkDecisions: [TrackedWorkout.setKey(for: inputs[3]): .completed],
            startedAt: Date(timeIntervalSince1970: 1_000)
        )
        func load(
            _ exercises: [Exercise]? = nil, user: UUID? = nil, on day: String? = nil, lite: Bool = false
        ) -> PlayerTimeline.TrackedDraft? {
            PlayerTimeline.DraftStore.loadTracked(
                userID: user ?? owner, dayID: dayID, date: day ?? date, lite: lite,
                exercises: exercises ?? [bench, check], defaults: defaults
            )
        }
        PlayerTimeline.DraftStore.save(draft, defaults: defaults)
        XCTAssertEqual(load(), draft, "The same sets, decisions and start time come back.")
        XCTAssertNil(load(user: UUID()), "Another account sees an empty form.")
        XCTAssertNil(load(on: "2026-12-24"))
        XCTAssertNil(load(lite: true))
        XCTAssertNil(PlayerTimeline.DraftStore.load(
            userID: owner, dayID: dayID, date: date, lite: false, exerciseIDs: [bench.id, check.id], defaults: defaults
        ), "The guided player and Continue on the home page never see it.")

        // The day was edited in between: a set more, another movement, another unit, another order.
        var changed = bench
        changed.sets = 4
        XCTAssertNil(load([changed, check]))
        changed = bench
        changed.name = "Incline Bench Press"
        XCTAssertNil(load([changed, check]))
        changed = bench
        changed.repUnit = "seconds"
        XCTAssertNil(load([changed, check]))
        XCTAssertNil(load([check, bench]))

        PlayerTimeline.DraftStore.clearTracked(userID: owner, dayID: dayID, date: date, lite: false, defaults: defaults)
        XCTAssertNil(load())
    }

    func testSideSwitchTimerUsesWallTimeButDoesNotCompleteTheRightSide() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-02T12:01:00Z"))
        var execution = GuidedSetExecution(perSide: true)
        XCTAssertEqual(execution.finish(work: 10, skipped: false), .switchSide)
        let block = PlayerTimeline.Block.sideSwitch(exerciseIndex: 0, setNumber: 1, duration: 27)
        let resumed = PlayerTimeline.reconcileCountdown(
            block: block, remaining: 20, paused: false,
            persistedAt: "2026-11-02T12:00:00Z",
            now: now
        )
        XCTAssertEqual(resumed.remaining, 0)
        XCTAssertEqual(execution.side, .left, "time away cannot manufacture the other side's repetitions")
        let paused = PlayerTimeline.reconcileCountdown(
            block: block, remaining: 20, paused: true,
            persistedAt: "2026-11-02T12:00:00Z",
            now: now
        )
        XCTAssertEqual(paused.remaining, 20)
        XCTAssertTrue(paused.paused)
    }

    func testPrefillsPreferTheClosestRealEntry() {
        XCTAssertEqual(
            PlayerTimeline.prefillWeight(setWeights: [60, 62.5, nil], setNumber: 3, exerciseWeight: 50, recommendedWeight: 2.5),
            62.5,
            "the closest captured load wins over a stale recommendation"
        )
        XCTAssertEqual(
            PlayerTimeline.prefillWeight(setWeights: [nil, nil], setNumber: 2, exerciseWeight: 50, recommendedWeight: 2.5),
            50
        )
        XCTAssertNil(
            PlayerTimeline.prefillWeight(setWeights: [nil], setNumber: 1, exerciseWeight: nil, recommendedWeight: nil)
        )
        XCTAssertEqual(
            PlayerTimeline.prefillReps(setReps: [10, 9], setNumber: 2, countedReps: 4, targetReps: 12),
            9,
            "a correction entered in the break beats the counted number"
        )
        XCTAssertEqual(
            PlayerTimeline.prefillReps(setReps: [nil], setNumber: 1, countedReps: 7, targetReps: 12),
            7
        )
        XCTAssertEqual(
            PlayerTimeline.prefillReps(setReps: [], setNumber: 1, countedReps: nil, targetReps: 12),
            12
        )
    }

    /// A set is only as strong as the weaker side.
    func testPerSideCountsTakeTheWeakerSide() {
        let counted = ["0-1-left": 8, "0-1-right": 6]
        XCTAssertEqual(PlayerTimeline.countedReps(counted, exerciseIndex: 0, setNumber: 1, perSide: true), 6)
        XCTAssertEqual(
            PlayerTimeline.countedReps(["0-1-left": 8], exerciseIndex: 0, setNumber: 1, perSide: true),
            8,
            "one side recorded is better than nothing"
        )
        XCTAssertNil(PlayerTimeline.countedReps([:], exerciseIndex: 0, setNumber: 1, perSide: true))
    }

    func testCompletionQualityMatchesWebForSkippedOptionalAndAdjustedSets() {
        func inputs(_ exercises: [Exercise]) -> [WorkoutSetInput] {
            PlayerTimeline.workSequence(exercises).map { position in
                let exercise = exercises[position.exerciseIndex]
                return WorkoutSetInput(
                    exerciseID: exercise.id, exerciseName: exercise.name,
                    setNumber: position.setNumber, weightKG: nil, reps: 10, rir: nil,
                    skipped: false
                )
            }
        }
        let june = [
            exercise("Hip Thrust", sets: 4),
            exercise("Bulgarian Split Squat", sets: 3, perSide: true),
            exercise("DB Romanian Deadlift", sets: 3),
            exercise("Band Abduction", sets: 2),
        ]
        var recorded = inputs(june)
        XCTAssertEqual(PlayerTimeline.completionQuality(exercises: june, recorded: recorded), 1)
        recorded[11].skipped = true
        XCTAssertEqual(PlayerTimeline.completionQuality(exercises: june, recorded: recorded), 11.0 / 12, accuracy: 0.000001)
        XCTAssertEqual(PlayerTimeline.completionQuality(exercises: june, recorded: []), 0)

        // The caller supplies the selected lite/deload prescription, not the
        // unadjusted programme. Optional sets do not increase its denominator.
        let adjusted = [exercise("Hip Thrust", sets: 2), exercise("Extra mobility", sets: 2, optional: true)]
        var adjustedInputs = Array(inputs(adjusted).prefix(2))
        XCTAssertEqual(PlayerTimeline.completionQuality(exercises: adjusted, recorded: adjustedInputs), 1)
        adjustedInputs[1].skipped = true
        XCTAssertEqual(PlayerTimeline.completionQuality(exercises: adjusted, recorded: adjustedInputs), 0.5)

        let check = [exercise("Pain check", sets: 3, repUnit: "check")]
        XCTAssertEqual(PlayerTimeline.completionQuality(exercises: check, recorded: inputs(check)), 1,
                       "A decision checkpoint is one planned result even when legacy sets exceed one.")
    }

    func testEstimateAndPlannedSetCount() {
        let day = plan([exercise("Back squat", sets: 3), exercise("Mobility", sets: 2, optional: true)])
        XCTAssertGreaterThan(PlayerTimeline.estimatedMinutes(day), 1)
        XCTAssertEqual(
            PlayerTimeline.plannedSetCount(day), 3,
            "optional work is offered, not planned, so it is not counted"
        )
    }

    @MainActor
    func testRoomLeadInHoldsVideoPlaybackAndAdvancesOnceLeadInEnds() async throws {
        let circuit = try XCTUnwrap(ExerciseCatalog.postureCircuit)
        let exercise = Exercise(
            id: UUID(), userID: UUID(), programDayID: UUID(),
            name: "Posture and Wrist Circuit", sets: 2, repMin: 1, repMax: 1, repUnit: "rounds",
            perSide: false, restSeconds: 45, tempoUp: 1, tempoDown: 1, tempoPause: 0,
            tempoNote: "", notes: "", incrementKG: 0, isLite: false, optional: false, sortOrder: 0
        )
        let artwork = try XCTUnwrap(GuidedArtwork.movement(exercise))
        XCTAssertEqual(artwork.stem, circuit.stem)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 240)

        // During room lead-in (`inLeadIn: true`, `advancing: false`, `elapsed: 0`):
        // mounts the video paused at frame 0 (no size jump) AND keeps step 1 visible for VoiceOver.
        let leadInView = GuidedArtworkView(artwork: artwork, exercise: exercise, elapsed: 0, advancing: false, inLeadIn: true)
        let host = UIHostingController(rootView: leadInView)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        func findSurface(_ view: UIView) -> GuidedVideo.Surface? {
            if let s = view as? GuidedVideo.Surface { return s }
            for child in view.subviews { if let s = findSurface(child) { return s } }
            return nil
        }
        let surface = try XCTUnwrap(findSurface(host.view), "room lead-in must keep the video surface mounted at frame 0")
        XCTAssertEqual(surface.player.rate, 0, "held video must not advance during lead-in")
        XCTAssertTrue(leadInView.accessibilityValueText(reduceMotion: false).hasPrefix("1/5 ·"),
                      "room lead-in must expose step 1 caption to VoiceOver at elapsed 0")
        XCTAssertEqual(leadInView.accessibilityValueText(reduceMotion: true), leadInView.accessibilityValueText(reduceMotion: false))

        // Finding #10c: flying lunge also keeps its video surface mounted at frame 0 during room lead-in (no size jump).
        var lunge = Exercise(
            id: UUID(), userID: UUID(), programDayID: UUID(),
            name: "Flying Lunge", sets: 3, repMin: 10, repMax: 10, repUnit: "reps",
            perSide: false, restSeconds: 45, tempoUp: 1, tempoDown: 2, tempoPause: 0,
            tempoNote: "", notes: "", incrementKG: 0, isLite: false, optional: false, sortOrder: 1
        )
        lunge.movementID = "flying_lunge"
        let lungeArtwork = try XCTUnwrap(GuidedArtwork.movement(lunge))
        let lungeWindow = UIWindow(windowScene: scene)
        lungeWindow.frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        let lungeHost = UIHostingController(
            rootView: GuidedArtworkView(artwork: lungeArtwork, exercise: lunge, elapsed: 0, advancing: false, inLeadIn: true)
        )
        lungeWindow.rootViewController = lungeHost
        lungeWindow.makeKeyAndVisible()
        lungeHost.view.setNeedsLayout()
        lungeHost.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let lungeSurface = try XCTUnwrap(findSurface(lungeHost.view), "flying lunge lead-in must keep its video surface mounted")
        XCTAssertEqual(lungeSurface.player.rate, 0, "flying lunge video must stay paused at frame 0 during lead-in")
        lungeWindow.isHidden = true

        // Once lead-in ends (`advancing: true`, `inLeadIn: false`), video advances playback time cleanly.
        host.rootView = GuidedArtworkView(artwork: artwork, exercise: exercise, elapsed: 0, advancing: true, inLeadIn: false)
        var advanced = false
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(100))
            if surface.player.currentTime().seconds > 0.2 { advanced = true; break }
        }
        XCTAssertTrue(advanced, "running posture circuit video must actually advance playback time")
    }

    @MainActor
    func testGuidedPreviewAndBreakPhotosKeepTheirFramesAtAccessibilitySizes() throws {
        let circuit = exercise("Posture and Wrist Circuit", repUnit: "rounds")
        let pushUp = exercise("Push-ups")
        let movement = try XCTUnwrap(GuidedArtwork.movement(pushUp))
        let water = try XCTUnwrap(GuidedArtwork.waterBreak)
        func check(_ photo: some View, _ name: String) throws {
            func pixels(_ size: DynamicTypeSize) throws -> Data {
                let rendered = ImageRenderer(content: photo.environment(\.dynamicTypeSize, size))
                return try XCTUnwrap(rendered.uiImage?.pngData())
            }
            let normal = try pixels(.large)
            for size in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5] {
                XCTAssertEqual(try pixels(size), normal, "\(name) must fill its own frame at \(size)")
            }
        }
        try check(GuidedPreviewPhoto(exercise: circuit, height: 190).frame(width: 338), "Lobby")
        try check(GuidedPreviewPhoto(exercise: circuit, height: 150).frame(width: 334), "Day sheet")
        try check(GuidedArtworkView(artwork: movement, exercise: pushUp, advancing: true)
            .frame(width: 338, height: 190), "Lobby motion")
        try check(GuidedArtworkView(artwork: water).frame(width: 170, height: 124), "Water break")
    }

    @MainActor
    func testCircuitThumbnailDoesNotAnnounceAnInvisibleStep() throws {
        let circuit = exercise("Posture and Wrist Circuit", repUnit: "rounds")
        let artwork = try XCTUnwrap(GuidedArtwork.movement(circuit))
        let thumbnail = GuidedArtworkView(artwork: artwork, exercise: circuit)
        XCTAssertEqual(thumbnail.accessibilityValueText(reduceMotion: false), "")
        XCTAssertEqual(thumbnail.accessibilityValueText(reduceMotion: true), "")
        let paused = GuidedArtworkView(artwork: artwork, exercise: circuit, elapsed: 6)
        XCTAssertTrue(paused.accessibilityValueText(reduceMotion: false).hasPrefix("2/5 ·"))
        XCTAssertEqual(paused.accessibilityValueText(reduceMotion: true), paused.accessibilityValueText(reduceMotion: false))
    }

    @MainActor
    func testTheCircuitNamesTheAthletesMovementAndItsAmountInEveryLanguage() throws {
        let row = exercise("Posture and Wrist Circuit", repUnit: "rounds")
        let artwork = try XCTUnwrap(GuidedArtwork.movement(row))
        let circuit = try XCTUnwrap(ExerciseCatalog.postureCircuit)
        let language = LanguageState.shared
        let previous = language.language
        defer { language.language = previous }
        for current in AppLanguage.allCases {
            language.language = current
            for step in circuit.steps.indices {
                // Named from the first moment, while the coach is still talking and long after.
                for (elapsed, running) in [(0.0, false), (90, true), (90, false)] {
                    let view = GuidedArtworkView(artwork: artwork, exercise: row, elapsed: elapsed, advancing: running, circuitStep: step)
                    XCTAssertEqual(view.accessibilityValueText(reduceMotion: false),
                                   "\(step + 1)/5 · \(language.text(circuit.steps[step].name))")
                }
                XCTAssertEqual(circuit.dose(at: step, language: language).contains(language.text("per side")), circuit.steps[step].perSide)
            }
        }
        language.language = .english
        XCTAssertEqual(circuit.steps.indices.map { "\(circuit.steps[$0].amount) \(circuit.dose(at: $0, language: language))" },
                       ["6 reps · per side", "10 reps", "15 reps", "20–30 seconds · per side", "20 seconds · per side"])
        language.language = .romanian
        XCTAssertEqual(circuit.dose(at: 3, language: language), "de secunde · pe fiecare parte")
    }

    @MainActor
    func testReducedMotionStillShowsAndAnnouncesTheCurrentCircuitStep() throws {
        let exercise = exercise("Posture and Wrist Circuit", repUnit: "rounds")
        let artwork = try XCTUnwrap(GuidedArtwork.movement(exercise))
        let circuit = try XCTUnwrap(ExerciseCatalog.postureCircuit)
        var gate = GuidedCadenceGate()
        let token = try XCTUnwrap(gate.begin(voiceEnabled: true))
        func sample(_ second: Double, running: Bool, step: Int? = nil, index: Int?) throws {
            let view = GuidedArtworkView(artwork: artwork, exercise: exercise, elapsed: second, advancing: running, circuitStep: step)
            let expected = index.map { "\($0 + 1)/5 · \(LanguageState.shared.text(circuit.steps[$0].name))" } ?? ""
            XCTAssertEqual(view.accessibilityValueText(reduceMotion: true), expected)
            let rendered = ImageRenderer(content: view.content(reduceMotion: true)
                .frame(width: 320, height: 174).background(.white))
            rendered.scale = 3
            let picture = try XCTUnwrap(rendered.cgImage)
            let request = VNRecognizeTextRequest()
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(cgImage: picture).perform([request])
            let words = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            if let index {
                XCTAssertTrue(words.contains(LanguageState.shared.text(circuit.steps[index].name)), "At \(second) s the still read \(words)")
            } else {
                XCTAssertTrue(words.isEmpty, "During the spoken intro the still read \(words)")
            }
        }
        try sample(0, running: gate.allowsTick(paused: false, foreground: true), index: nil)
        XCTAssertTrue(gate.finish(token))
        for (second, index) in [(0.0, 0), (circuit.secondsPerExample - 0.01, 0), (circuit.secondsPerExample, 1), (14.0, 2)] {
            try sample(second, running: gate.allowsTick(paused: false, foreground: true), index: index)
        }
        // In the workout the movement stands there from the start and stays.
        for (second, running) in [(0.0, false), (14.0, true)] { try sample(second, running: running, step: 3, index: 3) }
    }

    @MainActor
    func testActiveSetStillsStayCappedAtAX5() throws {
        for row in [exercise("Posture and Wrist Circuit", repUnit: "rounds"), exercise("Flying Lunge")] {
            let artwork = try XCTUnwrap(GuidedArtwork.movement(row))
            let still = GuidedArtworkView(artwork: artwork, exercise: row, mediaMaxHeight: 108)
            let host = UIHostingController(rootView: still.environment(\.dynamicTypeSize, .accessibility5))
            let height = host.sizeThatFits(in: CGSize(width: 334, height: 600)).height
            XCTAssertLessThanOrEqual(height, 108, "\(row.name) still at AX5")
        }
    }

    @MainActor
    func testPostureCircuitStep5CaptionRendersWithoutTruncationAcrossLanguagesAtAX5() async throws {
        let circuit = try XCTUnwrap(ExerciseCatalog.postureCircuit)
        let exercise = Exercise(
            id: UUID(), userID: UUID(), programDayID: UUID(),
            name: "Posture and Wrist Circuit", sets: 2, repMin: 1, repMax: 1, repUnit: "rounds",
            perSide: false, restSeconds: 45, tempoUp: 1, tempoDown: 1, tempoPause: 0,
            tempoNote: "", notes: "", incrementKG: 0, isLite: false, optional: false, sortOrder: 0
        )
        let artwork = try XCTUnwrap(GuidedArtwork.movement(exercise))
        let previous = LanguageState.shared.language
        defer { LanguageState.shared.language = previous }
        let ax5 = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)

        for lang in AppLanguage.allCases {
            LanguageState.shared.language = lang
            let expected = "5/\(circuit.steps.count) · \(LanguageState.shared.text(circuit.steps[4].name))"
            var viewHeight: CGFloat = 0
            var fullTextHeight: CGFloat = 0
            ax5.performAsCurrent {
                let host = UIHostingController(
                    rootView: GuidedArtworkView(artwork: artwork, exercise: exercise, elapsed: 30,
                                                advancing: true, mediaMaxHeight: 108, circuitStep: 4)
                        .environment(\.dynamicTypeSize, .accessibility5)
                )
                host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
                viewHeight = host.sizeThatFits(in: CGSize(width: 334, height: 1000)).height

                let textHost = UIHostingController(
                    rootView: Text(expected)
                        .font(APEXFont.body(17, weight: .bold, cap: 40))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.dynamicTypeSize, .accessibility5)
                )
                textHost.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
                fullTextHeight = textHost.sizeThatFits(in: CGSize(width: 334, height: 1000)).height
            }
            // Media is capped at 108 pt + 4 pt VStack spacing + full unwrapped caption height.
            XCTAssertEqual(
                viewHeight, 108 + 4 + fullTextHeight, accuracy: 2,
                "Step 5 caption in \(lang.rawValue) (\(expected)) must expand to full height (\(fullTextHeight)) instead of truncating"
            )
        }
    }
}
