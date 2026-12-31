import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/*
 * How a sheet should feel.
 *
 * Most of what the app opens is something a person glances at and dismisses:
 * the workout they are about to start, today's supplements, the calendar they
 * are copying a day from. Those have no business taking the whole screen and
 * hiding the context they were opened from. They come up part height, with the
 * screen behind still live and still touchable, and can be pulled to full only
 * if the person wants that.
 *
 * The exceptions earn it: building a meal, the water interface and a live
 * workout are the task, not a glance at it, and stay as they are.
 */
extension View {
    /// A glanceable sheet: part height, dismissible, context still visible.
    func apexTransientSheet(_ smallest: PresentationDetent = .medium) -> some View {
        self
            .modifier(DeveloperSandboxSheetClearance())
            .presentationDetents([smallest, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(30)
            .presentationBackgroundInteraction(.enabled(upThrough: smallest))
    }

    /// A sheet that is the task itself and wants the whole screen.
    func apexTaskSheet() -> some View {
        self
            .modifier(DeveloperSandboxSheetClearance())
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(30)
    }
}

/*
 * A finger that rests a tenth of a second before it scrolls has pressed the button under it. On a page iOS takes that press back when the scroll
 * begins. In a sheet, since iOS 18, the pan of the sheet begins in the same moment, the press is forgotten, and the button opens when the finger
 * lifts (reported to Apple as FB18927179). iOS looks at the press again as soon as any other recognizer gives up, so this one does, right after a
 * pan has begun. A tap recognizer does it too, but it runs out by itself after a second. This one goes by the pan and never by a clock.
 * It stands on the window, so it holds for every sheet, and it recognizes nothing itself.
 */
struct ScrollPressesNothing: UIViewRepresentable {
    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) {}

    final class Anchor: UIView {
        private let recognizer = GivesUpAfterAPan()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if #available(iOS 18, *) { window?.addGestureRecognizer(recognizer) }
        }
    }

    private final class GivesUpAfterAPan: UIGestureRecognizer {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesEnded = false
        }

        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

        // Not at `.began`: then the other pan may still be to come in the same event, and nothing is settled yet.
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            if touches.contains(where: { $0.gestureRecognizers?.contains { $0 is UIPanGestureRecognizer && $0.state == .changed } == true }) { state = .failed }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { if touches.count == numberOfTouches { state = .failed } }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    }
}
