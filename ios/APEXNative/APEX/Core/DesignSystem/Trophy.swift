import SceneKit
import SwiftUI

/// The object of a big moment.
enum Trophy: Hashable, Sendable {
    case firstWorkout
    case rank(track: String, tier: Int)
    case chapter(Int)
    /// Monday to Sunday, true where the person trained.
    case week([Bool])

    /// The light behind the object and the accent of the page.
    var tint: Color {
        switch self {
        case .firstWorkout: Color(red: 0.25, green: 0.55, blue: 0.95)
        case .rank(_, let tier): RankBadge.tint(min(max(tier, 1), 7))
        case .chapter: SkillMedals.Level.gold.metal.mid
        case .week: APEXColor.teal
        }
    }

    /// False where Metal is missing.
    static let isSolid = MTLCreateSystemDefaultDevice() != nil

    /// The finished object, still, on a clear background, for the share card. Nil when this device cannot draw it.
    /// Draw it into the card: a PNG of it alone loses part of its glow.
    @MainActor func picture(side: CGFloat) async -> UIImage? {
        Self.isSolid ? await photographed(side: side) : nil
    }

    nonisolated private func photographed(side: CGFloat) async -> UIImage? {
        let renderer = SCNRenderer(device: nil), scene = TrophyScene.make(self)
        TrophyScene.fitGlow(of: scene, to: side)
        renderer.scene = scene
        renderer.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
        return renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }
}

/// Turns in once, lands, stands still. A finger can turn it and it swings back. Decoration for VoiceOver.
/// With Reduce Motion it stands finished from the first frame. `onLanded` comes once, also with Reduce Motion.
struct TrophyView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trophy: Trophy
    var isSolid = Trophy.isSolid
    var onLanded: () -> Void = {}

    var body: some View {
        Group {
            if isSolid {
                TrophyStage(trophy: trophy, turnsIn: !reduceMotion, onLanded: onLanded).id(trophy)
            } else {
                GeometryReader { flat(size: $0.size.width * 0.66).frame(maxWidth: .infinity, maxHeight: .infinity) }
                    .onAppear(perform: onLanded)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// The drawings the app has always had.
    @ViewBuilder private func flat(size: CGFloat) -> some View {
        switch trophy {
        case .firstWorkout: APEXMark(size: size)
        case .rank(_, let tier): RankBadge(tier: min(max(tier, 1), 7), size: size)
        case .chapter: MedalDisc(level: .gold, size: size)
        case .week: DrawnTick(isOn: true, tint: trophy.tint, size: size)
        }
    }
}

private struct TrophyStage: UIViewRepresentable {
    let trophy: Trophy
    let turnsIn: Bool
    let onLanded: () -> Void

    func makeCoordinator() -> Hand { Hand() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.alpha = 0
        view.addGestureRecognizer(DirectionalPanGestureRecognizer(target: context.coordinator, action: #selector(Hand.turn)))
        let hand = context.coordinator
        hand.isCalm = !turnsIn
        hand.onLanded = onLanded
        hand.opening = Task { [hand] in
            // Solids, studio and shaders are made ready beside the main thread, so the page's own opening stays smooth.
            let scene = await TrophyScene.ready(trophy)
            guard !Task.isCancelled else { return }
            if view.bounds.width > 0 { TrophyScene.fitGlow(of: scene, to: view.bounds.width * view.contentScaleFactor) }
            _ = await view.prepare([scene])
            guard !Task.isCancelled else { return }
            view.scene = scene
            view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
            UIView.animate(withDuration: 0.2) { view.alpha = 1 }
            hand.node = scene.rootNode.childNode(withName: "hand", recursively: true)
            if turnsIn {
                TrophyScene.turnIn(scene) { [weak hand] in Task { @MainActor in hand?.land() } }
            } else {
                hand.land()
            }
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    static func dismantleUIView(_ view: SCNView, coordinator: Hand) {
        coordinator.opening?.cancel()
        coordinator.onLanded = nil
        view.scene = nil
    }

    @MainActor final class Hand: NSObject {
        var opening: Task<Void, Never>?
        var node: SCNNode?
        var isCalm = false
        var onLanded: (() -> Void)?

        func land() {
            onLanded?()
            onLanded = nil
        }

        @objc func turn(_ pan: UIPanGestureRecognizer) {
            guard let node, let view = pan.view else { return }
            node.removeAllActions()
            switch pan.state {
            case .began:
                // Caught while it swings back, it goes on from where it is.
                pan.setTranslation(CGPoint(x: Double(atanh(node.eulerAngles.y / 0.8)) * view.bounds.width / 2,
                                           y: Double(atanh(node.eulerAngles.x / 0.35)) * view.bounds.height / 2), in: view)
            case .changed:
                // The further it is turned, the harder it pulls back.
                let way = pan.translation(in: view)
                node.eulerAngles = SCNVector3(0.35 * tanh(way.y / view.bounds.height * 2), 0.8 * tanh(way.x / view.bounds.width * 2), 0)
            default:
                let from = node.eulerAngles, damping = isCalm ? 0.98 : 0.42
                node.runAction(.customAction(duration: 1.1) { node, t in
                    let left = Float(TrophyScene.spring(t, over: 1.1, speed: 9, damping: damping))
                    node.eulerAngles = SCNVector3(from.x * left, from.y * left, 0)
                })
            }
        }
    }
}

/// Solids from code in a small studio that they mirror. Nothing here needs the main thread.
enum TrophyScene {
    typealias RGB = SIMD3<Double>

    nonisolated static func ready(_ trophy: Trophy) async -> sending SCNScene { make(trophy) }

    // MARK: - Movement

    /// One full turn, a little past its place and back. `landed` comes when the object has reached its place, before the last sway.
    static func turnIn(_ scene: SCNScene, landed: @escaping @Sendable () -> Void) {
        guard let object = scene.rootNode.childNode(withName: "object", recursively: true),
              let room = scene.rootNode.childNode(withName: "room", recursively: false) else { return }
        turn(object, at: 0)
        shine(room, at: 0)
        object.runAction(.customAction(duration: seconds) { node, t in turn(node, at: t) })
        room.runAction(.customAction(duration: seconds) { node, t in shine(node, at: t) })
        object.runAction(.wait(duration: landing), completionHandler: landed)
    }

    static let seconds = 1.6, landing = 1.0

    /// What is left of a way, from 1 to 0, for something on a spring. Exactly 0 at the end.
    static func spring(_ t: Double, over duration: Double, speed: Double, damping: Double) -> Double {
        let sway = speed * (1 - damping * damping).squareRoot(), end = min(max((duration - t) / (duration * 0.2), 0), 1)
        return exp(-damping * speed * t) * (cos(sway * t) + damping * speed / sway * sin(sway * t)) * end
    }

    static func turn(_ object: SCNNode, at t: Double) {
        let left = Float(spring(t, over: seconds, speed: 5.2, damping: 0.8)), size = 1 - 0.24 * left
        object.eulerAngles.y = rest.y - 2 * .pi * left
        object.scale = SCNVector3(size, size, size)
    }

    /// Camera and object turn together against the lamps, so the light of the window runs over the metal once more and stops.
    static func shine(_ room: SCNNode, at t: Double) {
        let left = 1 - min(max((t - 0.5) / (seconds - 0.5), 0), 1)
        room.eulerAngles.y = Float(1.9 * left * left * (3 - 2 * left))
    }

    /// The angle at which each of them looks its best: thick enough to be a thing, open enough to be read.
    static let rest = SCNVector3(-0.07, 0.31, 0)

    // MARK: - The scene

    static func make(_ trophy: Trophy) -> SCNScene {
        let scene = SCNScene()
        let c = trophy.tint.resolve(in: EnvironmentValues())
        let tint = RGB(Double(c.red), Double(c.green), Double(c.blue))
        scene.lightingEnvironment.contents = studio(tint)
        scene.lightingEnvironment.intensity = 1.0
        scene.background.contents = UIColor.clear

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomIntensity = 0.55
        camera.bloomThreshold = 0.9
        let cameraNode = SCNNode()
        cameraNode.name = "camera"
        cameraNode.camera = camera
        cameraNode.position.z = 5.6
        let room = SCNNode()
        room.name = "room"
        room.addChildNode(cameraNode)
        scene.rootNode.addChildNode(room)

        let object = switch trophy {
        case .firstWorkout: mark()
        case .rank(_, let tier): badge(tint, numeral: RankBadge.numeral(min(max(tier, 1), 7)))
        case .chapter: medal(RGB(1.0, 0.80, 0.40))
        case .week(let days): week(tint, days: days)
        }
        object.name = "object"
        object.eulerAngles = rest
        let hand = SCNNode()
        hand.name = "hand"
        hand.addChildNode(object)
        room.addChildNode(hand)
        fitGlow(of: scene, to: 1080)
        return scene
    }

    /// SceneKit counts the glow in pixels, so without this it would reach further the smaller the picture is.
    static func fitGlow(of scene: SCNScene, to pixels: CGFloat) {
        scene.rootNode.childNode(withName: "camera", recursively: true)?.camera?.bloomBlurRadius = 14 * pixels / 1080
    }

    /// The room the metal mirrors, in real brightness: lamps far brighter than white make the edges sparkle.
    /// x = 256 is what a face looking at the viewer sees, more is further to the left, 768 is behind the object.
    static func studio(_ glow: RGB) -> CGImage? {
        let w = 1024.0, h = 512.0, space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let bits = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        guard let ctx = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: bits) else { return nil }
        func light(_ c: RGB, _ alpha: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [c.x, c.y, c.z, alpha])! }
        func fade(_ colors: [RGB], from: CGPoint, to: CGPoint) {
            ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors.map { light($0) } as CFArray, locations: nil)!,
                                   start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        /// Brightest in its middle and gone at its edge.
        func lamp(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ c: RGB, core: Double = 0.3) {
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.scaleBy(x: rx, y: ry)
            ctx.drawRadialGradient(CGGradient(colorsSpace: space, colors: [light(c), light(c), light(c, 0)] as CFArray, locations: [0, core, 1])!,
                                   startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
            ctx.restoreGState()
        }
        func pane(_ corners: [(Double, Double)], _ colors: [RGB], from: CGPoint, to: CGPoint) {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 6, color: light(colors[0] * 0.6))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.addLines(between: corners.map { CGPoint(x: $0.0, y: $0.1) })
            ctx.clip()
            fade(colors, from: from, to: to)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        let g = glow * glow, warm = RGB(1, 0.985, 0.96), cool = RGB(0.86, 0.93, 1)
        // What is not lit takes the object's own colour, so a shadow on gold is deep amber and never mud.
        fade([g * 0.6, g * 0.14 + RGB(repeating: 0.012), g * 0.05 + RGB(repeating: 0.02), g * 0.5 + cool * 0.10], from: .zero, to: CGPoint(x: 0, y: h))
        lamp(250, 40, 330, 120, g * 0.9)
        lamp(640, 300, 90, 130, warm * 1.5)
        lamp(915, 250, 100, 170, g * 1.6)
        for x in stride(from: 575.0, to: 1000, by: 85) { lamp(x, 270, 14, 170, g * 2 + warm * 0.5, core: 0.4) }
        for x in stride(from: 40.0, to: 1024, by: 128) { lamp(x, 470, 34, 34, warm * 1.1) }
        // The big soft box on the left, which every face passes while it turns in.
        pane([(392, 205), (540, 205), (540, 450), (322, 450), (322, 340)], [warm * 0.75, warm * 2.1], from: CGPoint(x: 350, y: 270), to: CGPoint(x: 460, y: 360))
        // The tall window with its slit. It lies aslant across a face that has come to rest, as on the glass of a watch.
        lamp(150, 285, 130, 170, cool * 0.34 + g * 0.14, core: 0.4)
        pane([(188, 190), (220, 190), (82, 430), (50, 430)], [warm * 2.5, warm * 1.7], from: CGPoint(x: 100, y: 340), to: CGPoint(x: 180, y: 220))
        pane([(230, 190), (237, 190), (99, 430), (92, 430)], [warm * 2, warm * 1.4], from: CGPoint(x: 100, y: 340), to: CGPoint(x: 180, y: 220))
        lamp(560, 360, 12, 110, warm * 6, core: 0.6)
        return ctx.makeImage()
    }

    // MARK: - Materials

    static func color(_ c: RGB, _ alpha: Double = 1) -> UIColor { UIColor(red: c.x, green: c.y, blue: c.z, alpha: alpha) }

    static func metal(_ c: RGB, rough: Double) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color(c)
        m.metalness.contents = 1.0
        m.roughness.contents = rough
        return m
    }

    /// What has to be read: nearly white, with a little light of its own so it never sinks into the glass.
    static func pale(_ c: RGB) -> SCNMaterial {
        let m = metal(c * 0.12 + RGB(repeating: 0.76), rough: 0.24)
        m.emission.contents = color(c * 0.10 + RGB(repeating: 0.30))
        return m
    }

    /// Dark glass, lit from below by a lamp of the object's own colour.
    static func glass(_ c: RGB, lit: Double, from middle: CGPoint = CGPoint(x: 0.5, y: 1.02), reach: CGFloat = 0.8) -> SCNMaterial {
        let m = metal(RGB(0.13, 0.13, 0.20), rough: 0.05)
        m.emission.contents = picture(256) { ctx in
            let stops = (0...8).map { i in color(c * pow(1 - Double(i) / 8, 2.2)).cgColor } as CFArray
            let at = CGPoint(x: 256 * middle.x, y: 256 * middle.y)
            ctx.drawRadialGradient(CGGradient(colorsSpace: nil, colors: stops, locations: (0...8).map { CGFloat($0) / 8 })!,
                                   startCenter: at, startRadius: 0, endCenter: at, endRadius: 256 * reach, options: .drawsAfterEndLocation)
        }
        m.emission.intensity = lit
        return m
    }

    /// The side of the square that holds a whole object, in the units of its shapes.
    static let span: CGFloat = 2.3

    /// One picture lies flat through the whole object, so its colours run on over edges and gaps.
    static func painted(_ m: SCNMaterial, glow: CGFloat, _ picture: UIImage) -> SCNMaterial {
        m.diffuse.contents = picture
        m.emission.contents = picture
        m.emission.intensity = glow
        m.shaderModifiers = [.geometry: "_geometry.texcoords[0]=_geometry.position.xy;"]
        for side in [m.diffuse, m.emission] {
            side.contentsTransform = SCNMatrix4Translate(SCNMatrix4MakeScale(1 / Float(span), -1 / Float(span), 1), 0.5, 0.48, 0)
        }
        return m
    }

    static func picture(_ size: CGFloat, _ draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { draw($0.cgContext) }
    }

    // MARK: - Shapes

    static func solid(_ path: UIBezierPath, depth: CGFloat, chamfer: CGFloat, _ front: SCNMaterial, bevel: SCNMaterial? = nil) -> SCNNode {
        path.flatness = 0.001
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.chamferRadius = chamfer
        let profile = UIBezierPath()
        profile.move(to: CGPoint(x: 0, y: 1))
        profile.addLine(to: CGPoint(x: 1, y: 0))
        shape.chamferProfile = profile
        let side = bevel ?? front
        shape.materials = [front, front, side, side, side]
        return SCNNode(geometry: shape)
    }

    static func circle(_ r: CGFloat) -> UIBezierPath { UIBezierPath(ovalIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)) }

    static func ring(_ outer: UIBezierPath, _ inner: UIBezierPath) -> UIBezierPath {
        outer.append(inner.reversing())
        outer.usesEvenOddFillRule = true
        return outer
    }

    static func polygon(_ points: [(CGFloat, CGFloat)]) -> UIBezierPath {
        let path = UIBezierPath()
        for (i, q) in points.enumerated() { i == 0 ? path.move(to: CGPoint(x: q.0, y: q.1)) : path.addLine(to: CGPoint(x: q.0, y: q.1)) }
        path.close()
        return path
    }

    static func crest(_ k: CGFloat) -> UIBezierPath {
        let path = UIBezierPath(cgPath: Crest().path(in: CGRect(x: 0, y: 0, width: 1, height: 1)).cgPath)
        path.apply(CGAffineTransform(translationX: -0.5, y: -0.5).concatenating(CGAffineTransform(scaleX: 2 * k, y: -2.18 * k)))
        return path
    }

    /// A star cut like a stone: every point has two faces that meet on a ridge.
    static func star(_ r: Float, height: Float, _ m: SCNMaterial) -> SCNNode {
        let rim = (0..<10).map { i -> SIMD3<Float> in
            let a = Float(i) * .pi / 5 + .pi / 2, k = i % 2 == 0 ? r : r * 0.44
            return SIMD3(k * cos(a), k * sin(a), 0)
        }
        let top = SIMD3<Float>(0, 0, height)
        var corners: [SCNVector3] = [], normals: [SCNVector3] = []
        for i in 0..<10 {
            let a = rim[i], b = rim[(i + 1) % 10]
            corners += [a, b, top].map(SCNVector3.init)
            normals += Array(repeating: SCNVector3(simd_normalize(simd_cross(b - a, top - a))), count: 3)
        }
        let shape = SCNGeometry(sources: [.init(vertices: corners), .init(normals: normals)],
                                elements: [.init(indices: (0..<30).map(Int32.init), primitiveType: .triangles)])
        shape.materials = [m]
        return SCNNode(geometry: shape)
    }

    // MARK: - The four objects

    static func medal(_ c: RGB) -> SCNNode {
        let o = SCNNode(), bright = metal(c, rough: 0.14)
        o.addChildNode(solid(circle(0.95), depth: 0.18, chamfer: 0.02, bright))
        // An extruded ring with a round edge takes so many points that SceneKit tears it or crashes.
        let torus = SCNTorus(ringRadius: 0.92, pipeRadius: 0.08)
        (torus.ringSegmentCount, torus.pipeSegmentCount, torus.materials) = (160, 32, [bright])
        let rim = SCNNode(geometry: torus)
        rim.eulerAngles.x = .pi / 2
        rim.scale.y = 1.9
        o.addChildNode(rim)
        let face = solid(circle(0.86), depth: 0.02, chamfer: 0, glass(RGB(1, 0.60, 0.12), lit: 1.7))
        face.position.z = 0.085
        o.addChildNode(face)
        let beads = SCNNode()
        let bead = SCNSphere(radius: 0.019)
        bead.segmentCount = 12
        bead.materials = [bright]
        for i in 0..<64 {
            let n = SCNNode(geometry: bead), a = Float(i) * .pi / 32
            n.position = SCNVector3(0.765 * cos(a), 0.765 * sin(a), 0.10)
            beads.addChildNode(n)
        }
        o.addChildNode(beads.flattenedClone())
        let gold = metal(c, rough: 0.14)
        // A little light of its own keeps the faces that look away amber.
        gold.emission.contents = color(RGB(0.42, 0.17, 0))
        let s = star(0.62, height: 0.24, gold)
        s.position.z = 0.095
        o.addChildNode(s)
        return o
    }

    static func badge(_ c: RGB, numeral: String) -> SCNNode {
        let o = SCNNode(), strength = 1 + c.min(), deep = RGB(pow(c.x, strength), pow(c.y, strength), pow(c.z, strength)), bright = metal(deep * 0.82 + RGB(repeating: 0.12), rough: 0.12)
        o.addChildNode(solid(crest(0.9), depth: 0.12, chamfer: 0, glass(deep, lit: 1.8)))
        o.addChildNode(solid(ring(crest(1.02), crest(0.84)), depth: 0.32, chamfer: 0.085, bright))
        let line = solid(ring(crest(0.755), crest(0.735)), depth: 0.03, chamfer: 0.006, bright)
        line.position.z = 0.07
        o.addChildNode(line)
        let n = solid(letters(numeral), depth: 0.16, chamfer: 0.03, pale(c), bevel: metal(deep * 0.55 + RGB(repeating: 0.18), rough: 0.2))
        n.position = SCNVector3(-0.03, 0.1, 0.13)
        o.addChildNode(n)
        return o
    }

    /// The numeral as one outline, centred, never wider or taller than the crest can hold.
    static func letters(_ text: String) -> UIBezierPath {
        let base = UIFont.systemFont(ofSize: 1, weight: .black)
        let font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: 1) } ?? base
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text.precomposedStringWithCompatibilityMapping, attributes: [.font: font, .kern: 0.03]))
        let outline = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            for i in 0..<CTRunGetGlyphCount(run) {
                var glyph = CGGlyph(), place = CGPoint.zero
                CTRunGetGlyphs(run, CFRange(location: i, length: 1), &glyph)
                CTRunGetPositions(run, CFRange(location: i, length: 1), &place)
                if let letter = CTFontCreatePathForGlyph(font, glyph, nil) { outline.addPath(letter, transform: CGAffineTransform(translationX: place.x, y: place.y)) }
            }
        }
        // The letters of the system's serif overlap themselves, which SceneKit cannot fill.
        let path = UIBezierPath(cgPath: outline.normalized(using: .winding)), box = path.bounds
        let k = min(0.66 / box.height, 0.98 / box.width)
        path.apply(CGAffineTransform(translationX: -box.midX, y: -box.midY).concatenating(CGAffineTransform(scaleX: k, y: k)))
        return path
    }

    static func mark() -> SCNNode {
        let o = SCNNode()
        func paint(_ colors: [Color], from: CGPoint, to: CGPoint) -> SCNMaterial {
            painted(metal(RGB(1, 1, 1), rough: 0.18), glow: 0.4, picture(256) { ctx in
                ctx.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colors.map { UIColor($0).cgColor } as CFArray, locations: nil)!,
                                       start: CGPoint(x: from.x * 256, y: from.y * 256), end: CGPoint(x: to.x * 256, y: to.y * 256),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            })
        }
        func leg(_ points: [(CGFloat, CGFloat)], _ m: SCNMaterial) -> SCNNode {
            solid(polygon(points.map { (($0.0 - 0.5) * span, (0.48 - $0.1) * span) }), depth: 0.36, chamfer: 0.06, m)
        }
        let left = leg([(0.10, 0.88), (0.48, 0.08), (0.59, 0.34), (0.31, 0.88)],
                       paint([APEXColor.violet, APEXColor.cyan], from: CGPoint(x: 0.24, y: 0.2), to: CGPoint(x: 0.62, y: 0.7)))
        let right = leg([(0.49, 0.08), (0.91, 0.88), (0.69, 0.88), (0.41, 0.35)],
                        paint([APEXColor.amber, APEXColor.teal], from: CGPoint(x: 0.72, y: 0.16), to: CGPoint(x: 0.4, y: 0.86)))
        right.position.z = 0.12
        o.addChildNode(left)
        o.addChildNode(right)
        return o
    }

    static func week(_ c: RGB, days: [Bool]) -> SCNNode {
        let o = SCNNode()
        // The light stands in the middle of the ring and shines outwards through the days that are done.
        let lit = painted(metal(c, rough: 0.2), glow: 1, picture(256) { ctx in
            let colors = [RGB(0.72, 1, 0.94), RGB(0.10, 0.93, 0.80), c * 0.62].map { color($0).cgColor } as CFArray
            let middle = CGPoint(x: 128, y: 0.48 * 256)
            ctx.drawRadialGradient(CGGradient(colorsSpace: nil, colors: colors, locations: [0, 0.4, 1])!, startCenter: middle, startRadius: 0.7 / span * 256,
                                   endCenter: middle, endRadius: 256 / span, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        })
        for day in 0..<7 {
            let on = days.indices.contains(day) && days[day]
            let gap = 0.055, step = 2 * Double.pi / 7
            let a0 = .pi / 2 - Double(day) * step - gap, a1 = .pi / 2 - Double(day + 1) * step + gap
            let p = UIBezierPath(arcCenter: .zero, radius: 1, startAngle: a0, endAngle: a1, clockwise: false)
            p.addArc(withCenter: .zero, radius: 0.7, startAngle: a1, endAngle: a0, clockwise: true)
            p.close()
            let rim = metal(on ? c : RGB(0.30, 0.38, 0.50), rough: 0.18)
            let pane = on ? lit : glass(RGB(0.35, 0.5, 0.65), lit: 0.35, from: CGPoint(x: 0.5, y: 0.5), reach: 1.3)
            o.addChildNode(solid(p, depth: on ? 0.30 : 0.18, chamfer: 0.05, pane, bevel: rim))
        }
        o.addChildNode(solid(polygon([(-0.42, 0.03), (-0.28, 0.17), (-0.10, -0.02), (0.29, 0.37), (0.43, 0.23), (-0.10, -0.30)]),
                             depth: 0.26, chamfer: 0.05, pale(c), bevel: metal(c * 0.8 + RGB(repeating: 0.12), rough: 0.2)))
        return o
    }
}
