import SceneKit
import SwiftUI
import XCTest
@testable import APEX

@MainActor
final class TrophyTests: XCTestCase {
    private let all: [Trophy] = [.firstWorkout, .chapter(1), .week([true, false, true, false, true, false, false])]
        + (1...7).map { .rank(track: "push_up", tier: $0) }

    func testTheWeekBeginsWithMondayAtTheTopAndRunsClockwise() throws {
        for day in 0..<7 {
            let ring = TrophyScene.week(.init(0, 1, 1), days: (0..<7).map { $0 == day })
            let tiles = ring.childNodes.compactMap { $0.geometry as? SCNShape }.filter { shape in
                let box = shape.path?.bounds ?? .zero
                return hypot(box.midX, box.midY) > 0.5
            }
            XCTAssertEqual(tiles.count, 7)
            // A day that is done stands out further than the others.
            let done = try XCTUnwrap(tiles.max { $0.extrusionDepth < $1.extrusionDepth }?.path).bounds
            let clockwise = atan2(done.midX, done.midY), turn = clockwise < 0 ? clockwise + 2 * .pi : clockwise
            XCTAssertEqual(Int(turn / (2 * .pi / 7)), day)
        }
    }

    func testEveryRankCarriesItsOwnNumeral() {
        for (tier, written) in zip(1...7, ["I", "II", "III", "IV", "V", "VI", "VII"]) {
            let numeral = RankBadge.numeral(tier)
            XCTAssertEqual(numeral.precomposedStringWithCompatibilityMapping, written)
            // SceneKit leaves out a letter whose outline overlaps itself, and the solid gets narrower.
            let outline = TrophyScene.letters(numeral), solid = SCNNode(geometry: SCNShape(path: outline, extrusionDepth: 0.1)).boundingBox
            XCTAssertEqual(CGFloat(solid.max.x - solid.min.x), outline.bounds.width, accuracy: 0.01, written)
        }
    }

    func testThePictureIsSharpAndItsLightEndsInsideIt() async throws {
        for trophy in all {
            let picture = await trophy.picture(side: 1080)
            let image = try XCTUnwrap(picture?.cgImage)
            XCTAssertEqual([image.width, image.height], [1080, 1080])
            var pixels = [UInt8](repeating: 0, count: 1080 * 1080 * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: 1080, height: 1080, bitsPerComponent: 8, bytesPerRow: 1080 * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1080, height: 1080))
            func brightest(_ x: Int, _ y: Int) -> UInt8 { pixels[((y * 1080 + x) * 4)..<((y * 1080 + x) * 4 + 4)].max() ?? 0 }
            XCTAssertEqual((0..<1080).map { max(brightest($0, 0), brightest($0, 1079), brightest(0, $0), brightest(1079, $0)) }.max(), 0, "\(trophy)")
            XCTAssertGreaterThan((0..<1080).filter { brightest($0, 540) > 60 }.count, 200, "\(trophy)")
        }
    }

    /// Above this SceneKit first tears an extruded shape and then crashes.
    func testEveryShapeStaysFarBelowWhatSceneKitCanHold() {
        for trophy in all {
            let renderer = SCNRenderer(device: nil), scene = TrophyScene.make(trophy)
            renderer.scene = scene
            _ = renderer.snapshot(atTime: 0, with: CGSize(width: 64, height: 64), antialiasingMode: .none)
            var most = 0
            scene.rootNode.enumerateHierarchy { node, _ in most = max(most, node.geometry?.sources(for: .vertex).first?.vectorCount ?? 0) }
            XCTAssertGreaterThan(most, 0, "\(trophy)")
            XCTAssertLessThan(most, 32_767 / 2, "\(trophy)")
        }
    }

    func testItLandsOnce() async throws {
        for (name, isSolid, isCalm) in [("turning", true, false), ("Reduce Motion", true, true), ("without Metal", false, false)] {
            let landings = try await landings(isSolid: isSolid, isCalm: isCalm, open: 3)
            XCTAssertEqual(landings, 1, name)
        }
    }

    func testClosedBeforeItLandsItSaysNothing() async throws {
        for (isCalm, seconds) in [(false, 0.4), (true, 0.05)] {
            let landings = try await landings(isSolid: true, isCalm: isCalm, open: seconds)
            XCTAssertEqual(landings, 0, isCalm ? "Reduce Motion, still being made ready" : "turning")
        }
    }

    private func landings(isSolid: Bool, isCalm: Bool, open seconds: Double) async throws -> Int {
        var landings = 0
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: TrophyView(trophy: .firstWorkout, isSolid: isSolid) { landings += 1 }
            .transformEnvironment(\._accessibilityReduceMotion) { $0 = isCalm })
        window.isHidden = false
        try await Task.sleep(for: .seconds(seconds))
        window.rootViewController = nil
        window.isHidden = true
        try await Task.sleep(for: .seconds(2))
        return landings
    }
}
