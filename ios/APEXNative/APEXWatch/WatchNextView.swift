import SwiftUI

/// What the Next page has to say.
enum WatchNextFace: Equatable {
    case step(NextStepDay.Moment, day: String)
    case logged(WatchNextReceipt)
    /// Everything is answered here, and the phone has not said yet what comes next.
    case waiting(WatchMealAnswer)
}

/// The yes just given, for as long as it can be taken back with one tap.
struct WatchNextReceipt: Equatable {
    enum Saved: Equatable {
        case meal(WatchMealMutation)
        case supplements([UUID], day: String)
        case water(UUID)
    }

    let moment: NextStepDay.Moment
    let saved: Saved
}

/// The iPhone's Next card on the wrist: one thing, in the phone's words, answered with one tap.
struct WatchNextPage: View {
    let face: WatchNextFace
    @Binding var receipt: WatchNextReceipt?
    /// Adds a glass and reports it once it is saved.
    let drink: @MainActor (Int, @MainActor (UUID) -> Void) async -> Void

    @EnvironmentObject private var hydration: WatchHydrationStore
    @EnvironmentObject private var meals: WatchMealStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.isLuminanceReduced) private var isDimmed
    /// The page's own sizes follow the text size of the Watch.
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 6) {
            switch face {
            case .step(let moment, let day):
                words(moment)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                action(moment, day: day)
            case .logged(let receipt):
                result(receipt.moment.title, isWaiting: isWaiting(receipt))
                Button { undo(receipt) } label: {
                    Text("Undo", tableName: "WatchMeals")
                        .font(.system(size: 14 * scale, weight: .semibold, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(WatchGlassButtonStyle(tint: .white, cornerRadius: 20))
            case .waiting(let answer):
                result(answer.title, isWaiting: true)
            }
        }
        .padding(.horizontal, 6)
        // Lower than the system puts it, for the room, and still clear of the round corners of the larger screens.
        .padding(.bottom, -10)
        .background { WatchLight(tint: tint, strength: isStep ? 0.34 : 0.5) }
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: face)
        .task(id: receipt) {
            guard receipt != nil else { return }
            failure = nil
            // VoiceOver needs time to read the result and to reach Undo.
            do { try await Task.sleep(for: .seconds(voiceOver ? 20 : 6)) } catch { return }
            receipt = nil
        }
        .onChange(of: face) { failure = nil }
    }

    // MARK: The step

    private func words(_ moment: NextStepDay.Moment) -> some View {
        ViewThatFits(in: .vertical) {
            ForEach(moment.kind == .water ? [30, 25] : [23, 20, 17, 15, 14], id: \.self) { words(moment, size: $0) }
            // Longer than the page: it turns with the Digital Crown and thins out above the button.
            ScrollView { words(moment, size: 15).padding(.bottom, 14) }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
        }
        .accessibilityElement(children: .combine)
    }

    private func words(_ moment: NextStepDay.Moment, size: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            // Part of the text, so a second line has the full width.
            (Text(Image(systemName: moment.kind.icon)) + Text(verbatim: " " + moment.eyebrow))
                .font(.system(size: 12 * scale, weight: .semibold, design: .rounded))
                .foregroundStyle(moment.kind.tint)
                .accessibilityLabel(Text(verbatim: moment.eyebrow))
            Text(verbatim: moment.title)
                .font(.system(size: size * scale, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            if let detail = moment.detail {
                Text(verbatim: detail)
                    .font(.system(size: 13 * scale, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            if let failure {
                Text(verbatim: failure)
                    .font(.system(size: 12 * scale, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchTint.gold)
            }
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func action(_ moment: NextStepDay.Moment, day: String) -> some View {
        if let yes = moment.yes {
            Button {
                Task { await answer(moment, day: day) }
            } label: {
                button(Text(verbatim: yes))
            }
            .buttonStyle(WatchGlassButtonStyle(tint: moment.kind.tint, cornerRadius: 24, isLit: moment.isDue))
            .disabled(hydration.isSaving)
        } else if moment.kind == .meal, let block = meals.state.snapshot?.blocks.first(where: { $0.id == moment.block }) {
            NavigationLink {
                WatchMealBlockView(block: block, day: day).environmentObject(meals)
            } label: {
                button(Text("Add", tableName: "WatchMeals"))
            }
            .buttonStyle(WatchGlassButtonStyle(tint: moment.kind.tint, cornerRadius: 24, isLit: moment.isDue))
        } else if moment.kind == .workout {
            Label { Text("On your iPhone", tableName: "WatchMeals") } icon: { Image(systemName: "iphone") }
                .font(.system(size: 14 * scale, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
                .oneLine()
                .frame(maxWidth: .infinity, minHeight: 32)
        }
    }

    private func button(_ title: Text) -> some View {
        title
            .font(.system(size: 17 * scale, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .oneLine()
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
    }

    // MARK: The answer

    private func result(_ title: String, isWaiting: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(tint)
                .shadow(color: tint.opacity(isDimmed ? 0 : 0.7), radius: 12)
                .accessibilityHidden(true)
            Text("Logged", tableName: "WatchMeals")
                .font(.system(size: 21 * scale, weight: .bold, design: .rounded))
            Text(verbatim: title)
                .font(.system(size: 13 * scale, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if isWaiting {
                Label { Text("Waiting for iPhone", tableName: "WatchMeals") } icon: { Image(systemName: "iphone") }
                    .font(.system(size: 12 * scale, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                    .oneLine()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func isWaiting(_ receipt: WatchNextReceipt) -> Bool {
        guard case .meal(let mutation) = receipt.saved else { return false }
        return meals.state.pending.contains { $0.id == mutation.id }
    }

    private func answer(_ moment: NextStepDay.Moment, day: String) async {
        func logged(_ saved: WatchNextReceipt.Saved) {
            receipt = WatchNextReceipt(moment: moment, saved: saved)
            AccessibilityNotification.Announcement(String(localized: "Logged", table: "WatchMeals")).post()
        }
        switch moment.kind {
        case .meal:
            if let mutation = meals.answer(moment, day: day) { logged(.meal(mutation)) }
        case .supplements:
            guard let ownerID = hydration.supplements.snapshot?.ownerID else { return }
            let taken = hydration.setSupplements(moment.supplementIDs ?? [], taken: true, day: day, ownerID: ownerID, haptic: .success)
            if !taken.isEmpty { logged(.supplements(taken, day: day)) }
        case .water:
            guard let glass = moment.amountML else { return }
            var isSaved = false
            await drink(glass) { id in
                isSaved = true
                logged(.water(id))
            }
            if !isSaved { failure = hydration.message }
        case .workout, .done, .nothing: break
        }
    }

    private func undo(_ receipt: WatchNextReceipt) {
        self.receipt = nil
        switch receipt.saved {
        case .meal(let mutation): meals.takeBack(mutation)
        case .supplements(let ids, let day):
            guard let ownerID = hydration.supplements.snapshot?.ownerID else { return }
            hydration.setSupplements(ids, taken: false, day: day, ownerID: ownerID)
        case .water(let id):
            Task {
                if let entry = hydration.entries.first(where: { $0.id == id }) { await hydration.delete(entry) }
            }
        }
    }

    // MARK: Light

    private var tint: Color {
        switch face {
        case .step(let moment, _): moment.kind.tint
        case .logged(let receipt): receipt.moment.kind.tint
        case .waiting: WatchTint.leaf
        }
    }

    private var isStep: Bool { if case .step = face { true } else { false } }
}

/// Light from below that thins out to nothing, stronger once something is logged. Off with the wrist down.
struct WatchLight: View {
    let tint: Color
    let strength: Double
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        GeometryReader { screen in
            RadialGradient(
                stops: (0...12).map { step in
                    let distance = Double(step) / 12
                    return Gradient.Stop(color: tint.opacity(strength * pow(1 - distance, 2.4)), location: distance)
                },
                center: UnitPoint(x: 0.5, y: 1.08), startRadius: 0, endRadius: screen.size.height * 1.05
            )
        }
        .opacity(isDimmed ? 0 : 1)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private extension View {
    /// With the largest text a short line gives up some size before it breaks.
    func oneLine() -> some View { lineLimit(1).minimumScaleFactor(0.6) }
}

private extension NextStepDay.Kind {
    var icon: String {
        switch self {
        case .meal: "fork.knife"
        case .supplements: "pills.fill"
        case .workout: "figure.strengthtraining.traditional"
        case .water: "drop.fill"
        case .done, .nothing: "checkmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .meal: WatchTint.leaf
        case .supplements: WatchTint.gold
        case .workout: WatchTint.ember
        case .water: WatchTint.aqua
        case .done, .nothing: WatchTint.leaf
        }
    }
}

#if DEBUG
extension WatchNextFace {
    /// Launch with APEX_WATCH_PREVIEW_NEXT=meal, german, supplements, water, workout, unknown, early, done, logged or
    /// waiting to see the Next page without a phone.
    static let preview: WatchNextFace? = {
        func moment(
            _ kind: NextStepDay.Kind, _ eyebrow: String, _ title: String, _ detail: String?, yes: String? = nil, isDue: Bool = true
        ) -> NextStepDay.Moment {
            var moment = NextStepDay.Moment(
                from: .now, kind: kind, isDue: isDue, eyebrow: eyebrow, title: title, detail: detail, yes: yes, offer: Data()
            )
            moment.block = "lunch"
            moment.amountML = 250
            return moment
        }
        let meal = moment(.meal, "Your usual breakfast", "Skyr natural, Rolled oats, and Blueberries", "376 kcal", yes: "Yes, log it")
        let german = moment(
            .meal, "Als Nächstes um 12:30 · Dein übliches Mittagessen",
            "Hähnchenbrustfilet, Basmatireis, Brokkoliröschen, Olivenöl und Magerquark mit Himbeeren", "812 kcal", yes: "Ja, erfassen",
            isDue: false
        )
        let answer = WatchMealAnswer(offer: Data(), title: meal.title, detail: meal.detail)
        let step: NextStepDay.Moment
        switch ProcessInfo.processInfo.environment["APEX_WATCH_PREVIEW_NEXT"] {
        case "meal": step = meal
        case "german": step = german
        case "supplements": step = moment(.supplements, "Supplements · With breakfast", "Creatine, Magnesium, and Vitamin D3", "3 supplements", yes: "Taken")
        case "water": step = moment(.water, "Time for some water", "0.75 of 2.60 L", "Spread evenly over the day, it would be 1.21 L by now.", yes: "+ 250 ml")
        case "workout": step = moment(.workout, "Today’s workout", "Upper Body Strength", "~42 min · 6 exercises\nBench press, Row, Overhead press")
        case "unknown": step = moment(.meal, "Next meal", "Lunch", "Log it once and next time it takes one tap.")
        case "early": step = moment(.meal, "Next at 12:30 · Your usual lunch", "Chicken breast and Basmati rice", "440 kcal", yes: "Yes, log it", isDue: false)
        case "done": step = moment(.done, "Routine complete", "Everything essential is logged", nil)
        case "logged": return .logged(WatchNextReceipt(moment: meal, saved: .water(UUID())))
        case "waiting": return .waiting(answer)
        default: return nil
        }
        return .step(step, day: "")
    }()
}
#endif
