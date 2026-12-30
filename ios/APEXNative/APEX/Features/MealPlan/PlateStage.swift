import SwiftUI

/// The plate and the dinner on it. At rest the untouched photo lies there. Only while dinners change do its foods move: the old
/// ones slide off, the new ones arrive one by one. The last dinner asked for wins, and nothing ever queues.
struct PlateStage: UIViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The photo of the dish. Nil clears the plate, for a dish without one.
    let photo: String?
    /// Photos the next move of a finger could ask for.
    let near: [String]

    func makeUIView(context: Context) -> PlateStageView { PlateStageView() }

    func updateUIView(_ view: PlateStageView, context: Context) {
        view.isCalm = reduceMotion
        view.show(photo)
        view.warm(near)
    }

    static func dismantleUIView(_ view: PlateStageView, coordinator: ()) { view.stop() }
}

/// Core Animation moves the foods, so they keep their pace while the main actor weighs the next dish.
final class PlateStageView: UIView {
    var isCalm = false

    private let plate = CALayer()
    private var photo: CALayer?
    private var foods: [CALayer] = []
    private var wanted: String?
    private var work: Task<Void, Never>?
    private var warming: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        plate.opacity = 0
        plate.shadowColor = UIColor.black.cgColor
        plate.shadowOpacity = 0.55
        plate.shadowRadius = 22
        plate.shadowOffset = CGSize(width: 8, height: 16)
        layer.addSublayer(plate)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        still {
            plate.frame = bounds
            plate.shadowPath = UIBezierPath(ovalIn: bounds.insetBy(dx: bounds.width * 0.03, dy: bounds.height * 0.03)).cgPath
            photo?.frame = bounds
            for food in foods { place(food) }
        }
    }

    func show(_ name: String?) {
        guard name != wanted else { return }
        wanted = name
        work?.cancel()
        guard let name else { return change(to: nil) }
        work = Task { [weak self] in
            if self?.plate.contents == nil, let empty = await Task.detached(operation: { PlatePhotos.emptyPlate() }).value { self?.plate.contents = empty }
            let dinner = await PlatePhotos.shared.dinner(name)
            guard !Task.isCancelled, let self, wanted == name else { return }
            change(to: dinner)
        }
    }

    /// Reads the photos next to this one once the hand has come to rest.
    func warm(_ names: [String]) {
        warming?.cancel()
        warming = Task(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(250))
            for name in names where !Task.isCancelled { _ = await PlatePhotos.shared.dinner(name) }
        }
    }

    func stop() {
        work?.cancel()
        warming?.cancel()
    }

    // MARK: - One dinner for another

    private static let arrive = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
    private static let leave = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.75, 0.2)

    private func change(to dinner: PlatePhotos.Dinner?) {
        let isFirst = photo == nil
        clear()
        still { plate.opacity = dinner == nil ? 0 : 1 }
        if isFirst || dinner == nil { fade(plate, from: dinner == nil ? 1 : 0, to: dinner == nil ? 0 : 1, 0.4) }
        guard let dinner else { return }

        let whole = CALayer(), start = isFirst || isCalm ? 0 : 0.2
        still {
            whole.contents = dinner.photo
            whole.frame = bounds
            foods = isCalm ? [] : dinner.foods.map { food in
                let part = CALayer()
                part.contents = food.image
                part.setValue(NSValue(cgRect: food.box), forKey: "box")
                place(part)
                layer.addSublayer(part)
                return part
            }
            layer.addSublayer(whole)
        }
        photo = whole
        for (index, food) in foods.enumerated() {
            let begin = start + Double(index) * 0.05, way = CABasicAnimation(keyPath: "transform")
            way.fromValue = outside(food)
            run([way], on: food, for: 0.68, after: begin, Self.arrive)
            fade(food, from: 0, to: 1, 0.03, after: begin)
        }
        if foods.isEmpty { fade(whole, from: 0, to: 1, 0.26) } else {
            fade(whole, from: 0, to: 1, 0.24, after: start + 0.52 + Double(foods.count) * 0.05, .init(name: .easeOut))
        }
    }

    /// Takes the dinner off the plate from wherever its foods are at this moment.
    private func clear() {
        let old = photo, parts = foods
        (photo, foods) = (nil, [])
        guard let old else { return }
        let seen = old.presentation()?.opacity ?? 1
        old.removeAllAnimations()
        still { old.opacity = 0 }
        leave(old) { fade(old, from: seen, to: 0, parts.isEmpty ? 0.26 : 0.11, after: parts.isEmpty ? 0 : 0.04, .init(name: .linear)) }
        for (index, food) in parts.enumerated() {
            let now = food.presentation(), begin = 0.02 + Double(index) * 0.022
            let from = seen > 0.5 ? CATransform3DIdentity : now?.transform ?? CATransform3DIdentity, shown = seen > 0.5 ? 1 : now?.opacity ?? 1
            food.removeAllAnimations()
            still { (food.opacity, food.transform) = (0, outside(food)) }
            let way = CABasicAnimation(keyPath: "transform"), light = CAKeyframeAnimation(keyPath: "opacity")
            way.fromValue = from
            (light.values, light.keyTimes) = ([shown, shown, 0], [0, 0.83, 1])
            leave(food) {
                run([way], on: food, for: 0.4, after: begin, Self.leave)
                run([light], on: food, for: 0.4, after: begin, .init(name: .linear))
            }
        }
    }

    private func leave(_ layer: CALayer, _ animations: () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        animations()
        CATransaction.commit()
    }

    /// Off the plate, away from its middle.
    private func outside(_ food: CALayer) -> CATransform3D {
        guard let box = (food.value(forKey: "box") as? NSValue)?.cgRectValue else { return CATransform3DIdentity }
        let x = box.midX - 0.5, y = box.midY - 0.5, far = max(0.001, hypot(x, y)), reach = bounds.width * 0.74
        let away = CATransform3DMakeTranslation(x / far * reach, y / far * reach, 0)
        return CATransform3DScale(CATransform3DRotate(away, x / far * 16 * .pi / 180, 0, 0, 1), 1.07, 1.07, 1)
    }

    private func place(_ food: CALayer) {
        guard let box = (food.value(forKey: "box") as? NSValue)?.cgRectValue else { return }
        food.bounds = CGRect(x: 0, y: 0, width: box.width * bounds.width, height: box.height * bounds.height)
        food.position = CGPoint(x: box.midX * bounds.width, y: box.midY * bounds.height)
    }

    private func fade(
        _ layer: CALayer, from: Float, to: Float, _ seconds: Double, after: Double = 0, _ curve: CAMediaTimingFunction = .init(name: .default)
    ) {
        let light = CABasicAnimation(keyPath: "opacity")
        (light.fromValue, light.toValue) = (from, to)
        run([light], on: layer, for: seconds, after: after, curve)
    }

    private func run(_ animations: [CAPropertyAnimation], on layer: CALayer, for seconds: Double, after: Double, _ curve: CAMediaTimingFunction) {
        for each in animations {
            each.duration = seconds
            each.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + after
            each.timingFunction = curve
            each.fillMode = .backwards
            layer.add(each, forKey: each.keyPath)
        }
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
