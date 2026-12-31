import SwiftUI

/// The two colours of a kitchen, which light everything around its plate.
struct PlateLight: Equatable, Sendable {
    let warm: Color
    let deep: Color
    /// For words: the warm colour, light enough to read on the dark.
    let tint: Color

    init(_ kitchen: Cookbook.Kitchen?) {
        let colours = (kitchen?.light ?? []).compactMap(Self.parts)
        let (warm, deep) = colours.count == 2 ? (colours[0], colours[1]) : (SIMD3(0.31, 0.82, 1), SIMD3(0.31, 0.49, 1))
        (self.warm, self.deep) = (Self.colour(warm), Self.colour(deep))
        tint = Self.colour(warm * 0.72 + SIMD3(repeating: 0.28))
    }

    /// Buttons, numbers and whatever is chosen.
    var glow: LinearGradient { LinearGradient(colors: [warm, deep], startPoint: .topLeading, endPoint: .bottomTrailing) }

    private static func parts(_ hex: String) -> SIMD3<Double>? {
        UInt32(hex.dropFirst(), radix: 16).map { SIMD3(Double($0 >> 16 & 255), Double($0 >> 8 & 255), Double($0 & 255)) / 255 }
    }

    private static func colour(_ parts: SIMD3<Double>) -> Color { Color(red: parts.x, green: parts.y, blue: parts.z) }
}

extension EnvironmentValues {
    @Entry var plateLight = PlateLight(nil)
}

/// The plan is a dark room at any time of day, so these do not follow the scheme.
enum PlateColor {
    static let night = Color(red: 0.039, green: 0.047, blue: 0.067)
    static let text = Color(red: 0.957, green: 0.965, blue: 0.98)
    static let words = Color(red: 0.875, green: 0.894, blue: 0.925)
    static let soft = Color(red: 0.706, green: 0.737, blue: 0.788)
    static let line = Color.white.opacity(0.14)
    /// On the light of a kitchen.
    static let onLight = Color(red: 0.051, green: 0.059, blue: 0.075)
    static let good = Color(red: 0.22, green: 0.83, blue: 0.604)
    /// The freezer.
    static let ice = Color(red: 0.62, green: 0.87, blue: 1)
}

/// The dark room with the light of the kitchen in it, more of it the more is cooked.
struct PlateBackdrop: View {
    let light: PlateLight
    var stop = 1

    var body: some View {
        ZStack {
            PlateColor.night
            LinearGradient(stops: [
                .init(color: light.warm.opacity(0.62), location: 0), .init(color: light.deep.opacity(0.36), location: 0.34), .init(color: light.deep.opacity(0), location: 0.7),
            ], startPoint: UnitPoint(x: 0.2, y: 0), endPoint: UnitPoint(x: 0.8, y: 1))
            .opacity(0.42 + Double(stop) * 0.12)
        }
        .animation(.easeInOut(duration: 0.8), value: light)
        .animation(.easeInOut(duration: 0.8), value: stop)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A sheet of dark glass with a thin edge that catches the light at the top. The guide also opens from light pages, where it is frosted white.
struct PlateGlass: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat = 26

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), isDark = scheme == .dark
        content
            .background {
                shape.fill(isDark ? AnyShapeStyle(LinearGradient(colors: [.white.opacity(0.11), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                                  : AnyShapeStyle(.ultraThinMaterial))
                    .shadow(color: .black.opacity(isDark ? 0.36 : 0.06), radius: 20, y: isDark ? 14 : 9)
                if !isDark { shape.fill(.white.opacity(0.45)) }
            }
            .overlay {
                if isDark { PlateEdge(shape: shape, top: 0.36) } else { shape.strokeBorder(.white.opacity(0.82)) }
            }
    }
}

struct PlateEdge<Edge: InsettableShape>: View {
    let shape: Edge
    var top = 0.42

    var body: some View {
        shape.strokeBorder(LinearGradient(colors: [.white.opacity(top), .white.opacity(0.14)], startPoint: .top, endPoint: .center), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

/// The one button that leads on carries the light of the kitchen. Every other one is glass.
struct PlateButton: ButtonStyle {
    @Environment(\.plateLight) private var light
    @Environment(\.isEnabled) private var isEnabled
    var isMain = true
    var isWide = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(APEXFont.body(16, weight: .semibold, cap: 30))
            .multilineTextAlignment(.center)
            .foregroundStyle(isMain ? PlateColor.onLight : PlateColor.text)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: isWide ? 52 : 46)
            .background {
                let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
                if isMain {
                    shape.fill(light.glow).shadow(color: light.deep.opacity(0.36), radius: 13, y: 7)
                } else {
                    shape.fill(.white.opacity(0.1))
                }
                PlateEdge(shape: shape, top: isMain ? 0.7 : 0.42)
            }
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .opacity(isEnabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Words that lead somewhere, without a button around them.
struct PlateLink: ButtonStyle {
    @Environment(\.plateLight) private var light

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(APEXFont.body(15, weight: .semibold, cap: 32))
            .multilineTextAlignment(.center)
            .foregroundStyle(light.tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// One of a few answers.
struct PlateChip: ButtonStyle {
    @Environment(\.plateLight) private var light
    let isChosen: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(APEXFont.body(15.5, weight: isChosen ? .semibold : .medium, cap: 32))
            .multilineTextAlignment(.center)
            .foregroundStyle(isChosen ? PlateColor.onLight : PlateColor.text)
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background {
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                shape.fill(isChosen ? AnyShapeStyle(light.glow) : AnyShapeStyle(.white.opacity(0.08)))
                    .shadow(color: light.deep.opacity(isChosen ? 0.36 : 0), radius: 13, y: 7)
                PlateEdge(shape: shape, top: isChosen ? 0.7 : 0.3)
            }
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
