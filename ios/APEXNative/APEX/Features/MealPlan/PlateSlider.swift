import SwiftUI

/// "How simple should cooking be?" The knob follows the finger, and the dinner changes at each of the four stops.
struct PlateSlider: View {
    @Environment(\.plateLight) private var light
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    /// Where the finger holds the knob, from 0 to 3. Nil while nobody does.
    @State private var held: Double?
    let stop: Int
    let choose: (Int) -> Void

    static let knob: CGFloat = 38
    static let names = ["Almost none", "Quick", "Normal", "I like cooking"]
    /// What cooking like this comes to on an ordinary day: the dinner, and the small meals of the plan.
    static let minutes = [20, 25, 40, 60]
    static let than = [
        "2 to 3 h a week less than Normal", "1 to 2 h a week less than Normal", "fresh dinner, lunch most days", "time to enjoy the kitchen",
    ]

    var body: some View {
        VStack(spacing: 4) {
            Text(language.text("How simple should cooking be?"))
                .font(APEXFont.body(16, weight: .semibold, cap: 32))
                .foregroundStyle(PlateColor.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            GeometryReader { room in
                let run = room.size.width - Self.knob - 8, at = held ?? Double(stop)
                ZStack(alignment: .leading) {
                    Capsule().fill(.black.opacity(0.42))
                        .overlay { Capsule().strokeBorder(LinearGradient(colors: [.black.opacity(0.5), .white.opacity(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
                    Capsule()
                        .fill(LinearGradient(colors: [light.deep, light.warm], startPoint: .leading, endPoint: .trailing))
                        .overlay { PlateEdge(shape: Capsule(), top: 0.65) }
                        .shadow(color: light.warm.opacity(0.4), radius: 12)
                        .frame(width: Self.knob + run * at / 3)
                        .padding(4)
                    HStack(spacing: 0) {
                        ForEach(0..<4) { each in
                            Circle().fill(.white.opacity(0.42)).frame(width: 4, height: 4)
                            if each < 3 { Spacer(minLength: 0) }
                        }
                    }
                    .padding(.horizontal, Self.knob / 2 + 2)
                    Circle()
                        .fill(LinearGradient(colors: [.white, Color(red: 0.81, green: 0.835, blue: 0.875)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: .black.opacity(0.5), radius: 5, y: 4)
                        .frame(width: Self.knob, height: Self.knob)
                        .scaleEffect(held == nil ? 1 : 1.12)
                        .offset(x: 4 + run * at / 3)
                }
                .overlay { PlateSliderTouch(at: at, run: run, inset: 4 + Self.knob / 2, move: move) }
            }
            .frame(height: Self.knob + 8)
            .padding(.top, 2)
            names
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: stop)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(language.text("How simple should cooking be?"))
        .accessibilityValue("\(language.text(Self.names[stop])), \(language.text(Self.than[stop]))")
        .accessibilityAdjustableAction { direction in
            if direction == .increment { choose(min(3, stop + 1)) } else if direction == .decrement { choose(max(0, stop - 1)) }
        }
        .accessibilityIdentifier("plate-slider")
    }

    /// Each name under its stop, and only the chosen one where four do not fit beside each other.
    private var names: some View {
        ViewThatFits(in: .horizontal) {
            PlateStopNames(inset: 4 + Self.knob / 2) { ForEach(ready: 0..<4) { name($0) } }
            name(stop)
        }
    }

    private func name(_ each: Int) -> some View {
        Button { choose(each) } label: {
            Text(language.text(Self.names[each]))
                .font(APEXFont.body(14, weight: each == stop ? .semibold : .regular, cap: 32))
                .foregroundStyle(each == stop ? PlateColor.text : PlateColor.soft)
                .lineLimit(1)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func move(_ at: Double, _ isOver: Bool) {
        let next = Int(at.rounded())
        withAnimation(isOver && !reduceMotion ? .easeOut(duration: 0.24) : nil) {
            held = isOver ? nil : at
            if next != stop { choose(next) }
        }
    }
}

/// Puts names under their stops. The outer two end with the slider.
struct PlateStopNames: Layout {
    let inset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(width: max(proposal.width ?? 0, sizes.map(\.width).reduce(CGFloat(subviews.count - 1) * 10, +)), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }, run = bounds.width - 2 * inset
        var lefts = widths.enumerated().map { index, width in
            min(max(0, inset + run * CGFloat(index) / CGFloat(max(1, subviews.count - 1)) - width / 2), bounds.width - width)
        }
        for index in lefts.indices.dropFirst() { lefts[index] = max(lefts[index], lefts[index - 1] + widths[index - 1] + 10) }
        for index in lefts.indices.reversed() {
            let end = index == lefts.count - 1 ? bounds.width : lefts[index + 1] - 10
            lefts[index] = min(lefts[index], end - widths[index])
        }
        for (subview, left) in zip(subviews, lefts) { subview.place(at: CGPoint(x: bounds.minX + left, y: bounds.minY), proposal: .unspecified) }
    }
}

/// Takes a tap and a sideways drag, and leaves every other movement to the page behind it.
struct PlateSliderTouch: UIViewRepresentable {
    let at: Double
    /// The last stop. The first one is 0.
    var last = 3.0
    let run: CGFloat
    let inset: CGFloat
    let move: (_ at: Double, _ isOver: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), drag = DirectionalPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.drag))
        (drag.horizontalBias, drag.decisionThreshold) = (1, 3)
        view.addGestureRecognizer(drag)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap)))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.rail = self }

    @MainActor
    final class Coordinator: NSObject {
        var rail: PlateSliderTouch
        /// How far beside its middle the finger took the knob.
        private var beside: CGFloat = 0

        init(_ rail: PlateSliderTouch) { self.rail = rail }

        @objc func tap(_ touch: UITapGestureRecognizer) { rail.move(place(touch.location(in: touch.view).x), true) }

        @objc func drag(_ touch: DirectionalPanGestureRecognizer) {
            let x = touch.location(in: touch.view).x
            switch touch.state {
            case .began:
                let start = x - touch.translation(in: touch.view).x - (rail.inset + rail.run * rail.at / rail.last)
                beside = abs(start) < 32 ? start : 0
                rail.move(place(x - beside), false)
            case .changed: rail.move(place(x - beside), false)
            case .ended, .cancelled, .failed: rail.move(place(x - beside), true)
            default: break
            }
        }

        private func place(_ x: CGFloat) -> Double { min(rail.last, max(0, (x - rail.inset) / max(1, rail.run) * rail.last)) }
    }
}
