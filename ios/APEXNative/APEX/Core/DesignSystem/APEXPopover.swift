import SwiftUI

enum APEXPopoverGeometry {
    static let minimumGutter: CGFloat = 16
    static let maximumCardWidth: CGFloat = 372

    static func sanitizedLength(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0 }
        return max(0, value)
    }

    static func containerSize(_ size: CGSize) -> CGSize {
        CGSize(
            width: sanitizedLength(size.width),
            height: sanitizedLength(size.height)
        )
    }

    static func cardWidth(containerWidth: CGFloat, safeAreaInsets: EdgeInsets) -> CGFloat {
        let containerWidth = sanitizedLength(containerWidth)
        let leadingInset = sanitizedLength(safeAreaInsets.leading)
        let trailingInset = sanitizedLength(safeAreaInsets.trailing)
        let safeWidth = max(
            0,
            containerWidth - leadingInset - trailingInset
        )
        return max(0, min(maximumCardWidth, safeWidth - minimumGutter * 2))
    }

    static func maximumHeight(containerHeight: CGFloat, fraction: CGFloat) -> CGFloat {
        let boundedFraction = min(1, sanitizedLength(fraction))
        return sanitizedLength(containerHeight) * boundedFraction
    }

    static func cardHeight(contentHeight: CGFloat, maximumHeight: CGFloat) -> CGFloat {
        min(sanitizedLength(contentHeight), sanitizedLength(maximumHeight))
    }
}

private struct APEXPopoverContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The cards on screen. They lie in the page, so UIKit does not count them as something presented.
@MainActor
enum APEXPopoverCount {
    static var open = 0
}

/*
 * A real popup, not a sheet pretending to be one.
 *
 * A bottom sheet at half height is still a sheet: it is anchored to the bottom
 * edge, it takes a fixed slice of the screen whether the content needs it or
 * not, and content longer than that slice has to be scrolled. What the web does
 * instead is a small card floating over a dimmed page, sized to whatever it
 * holds, showing the whole thing at once.
 *
 * UIKit and SwiftUI can do exactly that; a sheet was simply the wrong tool.
 * This centres a card, sizes it to its content, caps it at a share of the
 * screen so a long list can still scroll rather than run off, and dims what is
 * behind without hiding it.
 */
struct APEXPopover<PopoverContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    var maxHeightFraction: CGFloat = 0.78
    @ViewBuilder var popover: () -> PopoverContent
    @State private var contentHeight: CGFloat = 0

    func body(content: Content) -> some View {
        // The modal trait alone leaves the page behind the card within reach of VoiceOver on iOS 27.
        content.accessibilityHidden(isPresented).transformEnvironment(\.liesUnderPopover) { $0 = $0 || isPresented }.overlay {
            if isPresented {
                GeometryReader { proxy in
                    let containerSize = APEXPopoverGeometry.containerSize(proxy.size)
                    let cardWidth = APEXPopoverGeometry.cardWidth(
                        containerWidth: containerSize.width,
                        safeAreaInsets: proxy.safeAreaInsets
                    )
                    let maximumHeight = APEXPopoverGeometry.maximumHeight(
                        containerHeight: containerSize.height,
                        fraction: maxHeightFraction
                    )
                    ZStack {
                        /* Dim, and dismiss on a tap outside. */
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { dismiss() }
                            .transition(.opacity)

                        card(maxHeight: maximumHeight)
                            .frame(width: cardWidth)
                            .transition(.scale(scale: 0.94).combined(with: .opacity))
                    }
                    .frame(width: containerSize.width, height: containerSize.height)
                }
                .zIndex(100)
                .onAppear { APEXPopoverCount.open += 1 }
                .onDisappear { APEXPopoverCount.open -= 1 }
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: isPresented)
    }

    private func card(maxHeight: CGFloat) -> some View {
        /* Keep one stateful content subtree. ViewThatFits builds both branches,
           which re-created form state when keyboard metrics changed. Measuring
           this scroll content lets its viewport hug short cards and cap long
           cards without a second instance of the popup. */
        ScrollView {
            popover()
                .padding(15)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: APEXPopoverContentHeightKey.self,
                            value: proxy.size.height
                        )
                    }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(
            height: APEXPopoverGeometry.cardHeight(
                contentHeight: contentHeight,
                maximumHeight: maxHeight
            )
        )
        .onPreferenceChange(APEXPopoverContentHeightKey.self) { nextHeight in
            contentHeight = APEXPopoverGeometry.sanitizedLength(nextHeight)
        }
        .background(APEXColor.canvas, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(.white.opacity(0.7), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.22), radius: 40, y: 18)
        /* Keep the modal trait on the entire popup. Without an explicit
           accessibility container SwiftUI can attach it to the first child
           panel, which traps VoiceOver/XCTest focus away from later controls. */
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func dismiss() {
        isPresented = false
    }
}

extension View {
    /// Floats a card over this view, sized to what it holds.
    func apexPopover<Content: View>(
        isPresented: Binding<Bool>,
        maxHeightFraction: CGFloat = 0.78,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(APEXPopover(isPresented: isPresented, maxHeightFraction: maxHeightFraction, popover: content))
    }

    /// The same, keyed off an optional item.
    func apexPopover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        maxHeightFraction: CGFloat = 0.78,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        modifier(
            APEXPopover(
                isPresented: Binding(
                    get: { item.wrappedValue != nil },
                    set: { if !$0 { item.wrappedValue = nil } }
                ),
                maxHeightFraction: maxHeightFraction,
                popover: { if let value = item.wrappedValue { content(value) } }
            )
        )
    }
}

/// A popup's own header: a title, an optional subtitle and a close control.
struct APEXPopoverHeader: View {
    let title: String
    var subtitle: String?
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(APEXFont.display(20, cap: 33))
                    .foregroundStyle(APEXColor.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(APEXFont.body(12, weight: .semibold, cap: 32))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
            }
            Spacer(minLength: 6)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.8), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }
}
