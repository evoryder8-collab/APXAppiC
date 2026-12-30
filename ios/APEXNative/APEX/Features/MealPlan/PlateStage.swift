import SwiftUI

/// The plate with the dinner on it. Every photo shows the same plate in the same place, so the photo of the next dinner comes in
/// over the last one through one wide soft edge: the plate stands still and only the food changes.
struct PlateStage: UIViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The photo of the dish. Nil clears the plate, for a dish without one.
    let photo: String?
    /// The stop of the slider. The edge travels the way it moved.
    let stop: Int
    let size: CGFloat
    /// Photos the next move of a finger could ask for.
    let near: [String]

    func makeUIView(context: Context) -> PlateStageView { PlateStageView() }

    func updateUIView(_ view: PlateStageView, context: Context) {
        (view.isCalm, view.pixels) = (reduceMotion, Int(size * context.environment.displayScale))
        view.show(photo, stop: stop)
        view.warm(near)
    }

    static func dismantleUIView(_ view: PlateStageView, coordinator: ()) { view.stopWork() }
}

/// Core Animation moves the edge, so it keeps its pace while the main actor weighs the next dish.
final class PlateStageView: UIView {
    var isCalm = false
    var pixels = 1000

    /// The photo on the plate and those next to it. No other photo stays in memory.
    private(set) var ready: [String: CGImage] = [:]
    /// The photos, the newest on top, and the shadow under them. They come and go together.
    private let table = CALayer()
    private var photos: [CALayer] = []
    private var wanted: String?
    private var stop = 0
    private var work: Task<Void, Never>?
    private var warming: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        table.opacity = 0
        table.shadowColor = UIColor.black.cgColor
        table.shadowOpacity = 0.55
        table.shadowRadius = 22
        table.shadowOffset = CGSize(width: 8, height: 16)
        layer.addSublayer(table)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard table.frame != bounds else { return }
        still {
            table.frame = bounds
            table.shadowPath = UIBezierPath(ovalIn: bounds.insetBy(dx: bounds.width * 0.03, dy: bounds.height * 0.03)).cgPath
            for photo in photos { (photo.frame, photo.mask) = (bounds, nil) }
        }
    }

    func show(_ name: String?, stop: Int) {
        guard name != wanted else { return }
        let isBack = stop < self.stop
        (wanted, self.stop) = (name, stop)
        work?.cancel()
        guard let name else { return change(to: nil, isBack: isBack) }
        if let photo = ready[name] { return change(to: photo, isBack: isBack) }
        work = Task { [weak self, pixels] in
            let photo = await PlatePhotos.shared.photo(name, pixels: pixels)
            guard !Task.isCancelled, let self else { return }
            ready[name] = photo
            change(to: photo, isBack: isBack)
        }
    }

    /// Reads the photos next to this one once the hand has come to rest, and lets go of all others.
    func warm(_ names: [String]) {
        warming?.cancel()
        ready = ready.filter { $0.key == wanted || names.contains($0.key) }
        warming = Task(priority: .utility) { [weak self, pixels] in
            try? await Task.sleep(for: .milliseconds(250))
            for name in names where !Task.isCancelled && self?.ready[name] == nil {
                let photo = await PlatePhotos.shared.photo(name, pixels: pixels)
                if !Task.isCancelled { self?.ready[name] = photo }
            }
        }
    }

    func stopWork() {
        work?.cancel()
        warming?.cancel()
    }

    // MARK: - One dinner for another

    private func change(to photo: CGImage?, isBack: Bool) {
        let isEmpty = photo == nil, soft = CAMediaTimingFunction(name: .default), seen = table.presentation()?.opacity ?? table.opacity
        if isEmpty != (table.opacity == 0) {
            still { table.opacity = isEmpty ? 0 : 1 }
            run("opacity", on: table, from: seen, for: isEmpty ? 0.26 : 0.4, soft) { [weak self] in
                if let self, table.opacity == 0 { keep([]) }
            }
        }
        guard let photo else { return }
        let next = CALayer()
        still {
            (next.contents, next.frame) = (photo, table.bounds)
            table.addSublayer(next)
        }
        photos.append(next)
        guard photos.count > 1 else { return }
        // Nothing queues: a newer photo starts at once over whatever is still on its way.
        let end: @MainActor () -> Void = { [weak self] in
            if let self, let index = photos.firstIndex(of: next) { keep(Array(photos[index...])) }
        }
        if isCalm { run("opacity", on: next, from: 0, for: 0.26, soft, then: end) } else {
            let edge = edge(isBack: isBack), way = edge.frame.width
            still { next.mask = edge }
            // Almost even: a stronger curve spends most of its time beyond the rim, and the food flashes instead of gliding.
            run("transform.translation.x", on: edge, from: isBack ? way : -way, for: 0.45, .init(controlPoints: 0.3, 0.3, 0.7, 1), then: end)
        }
    }

    /// Covers the whole plate, and beside it runs out over 40 % of the plate's width.
    private func edge(isBack: Bool) -> CAGradientLayer {
        let size = table.bounds.size, soft = size.width * 0.4, edge = CAGradientLayer()
        edge.frame = CGRect(x: isBack ? -soft : 0, y: 0, width: size.width + soft, height: size.height)
        (edge.startPoint, edge.endPoint) = (CGPoint(x: isBack ? 1 : 0, y: 0.5), CGPoint(x: isBack ? 0 : 1, y: 0.5))
        // An even slope would show a line where it begins and where it ends.
        edge.colors = [1, 0.84, 0.5, 0.16, 0].map { UIColor(white: 0, alpha: $0).cgColor }
        edge.locations = [0, 0.25, 0.5, 0.75, 1].map { NSNumber(value: (1 + 0.4 * $0) / 1.4) }
        return edge
    }

    private func keep(_ rest: [CALayer]) {
        still {
            for photo in photos where !rest.contains(photo) { photo.removeFromSuperlayer() }
            rest.first?.mask = nil
        }
        photos = rest
    }

    private func run(
        _ key: String, on layer: CALayer, from: Any, for seconds: Double, _ curve: CAMediaTimingFunction, then end: @escaping @MainActor () -> Void
    ) {
        let move = CABasicAnimation(keyPath: key)
        (move.fromValue, move.duration, move.timingFunction) = (from, seconds, curve)
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated(end) }
        layer.add(move, forKey: key)
        CATransaction.commit()
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
