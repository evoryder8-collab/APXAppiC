import SwiftUI

/// What the camera will be asked to reproduce, chosen before it opens.
struct ProgressCaptureIntent: Hashable, Sendable, Identifiable {
    let id = UUID()
    var pose: String = "front"
    var framing: ProgressPhotoEngine.FramingMode = .full
    /// What was typed, in the unit the account has chosen. A photo is saved in kilograms.
    var typedWeight: String = ""
    var weightUnit: WeightUnit = .kilograms
    var note: String = ""

    var resolvedWeightKG: Double? {
        Double(typed: typedWeight).map(weightUnit.kilograms(fromValue:))
            .flatMap { MorningCheckLogic.weightLimitsKG.contains($0) ? $0 : nil }
    }

    /// The weight to save with a photo taken at this moment, or now when it
    /// has none. The weight typed in the briefing is today's, so a photo from
    /// another day is saved without one.
    func weightKG(forPhotoTakenAt takenAt: Date?, now: Date = .now) -> Double? {
        if let takenAt, takenAt.apexDateKey != now.apexDateKey { return nil }
        return resolvedWeightKG
    }
}

/*
 * The briefing shown before the camera opens.
 *
 * It is a card, not a screen: four short rules, the two choices that decide
 * how the shot is framed, and the optional context worth capturing while the
 * moment is in front of you. Camera access begins only after confirming, so
 * the permission prompt arrives with a reason already on screen.
 */
struct ProgressCaptureBriefing: View {
    @State private var language = LanguageState.shared
    @State private var intent: ProgressCaptureIntent
    var onCancel: () -> Void
    var onConfirm: (ProgressCaptureIntent) -> Void

    init(
        initial: ProgressCaptureIntent = ProgressCaptureIntent(),
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (ProgressCaptureIntent) -> Void
    ) {
        _intent = State(initialValue: initial)
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    private let steps = [
        "Same room and similar light",
        "Camera around waist height",
        "Neutral stance, no forced flex",
        "Feet on the guide line",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 3) {
                Text(language.text("BEFORE THE CAMERA OPENS").uppercased())
                    .font(APEXFont.mono(9))
                    .tracking(1.5)
                    .foregroundStyle(APEXColor.violet)
                Text(language.text("Build a repeatable image"))
                    .font(APEXFont.display(21))
                    .foregroundStyle(APEXColor.ink)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(APEXFont.mono(11, weight: .bold))
                            .foregroundStyle(APEXColor.violet)
                            .frame(width: 26, height: 26)
                            .background(APEXColor.violet.opacity(0.13), in: Circle())
                        Text(language.text(step))
                            .font(APEXFont.body(12, weight: .semibold))
                            .foregroundStyle(APEXColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }

            chips(
                options: [("FRONT", "front"), ("SIDE", "side"), ("BACK", "back")],
                selected: intent.pose
            ) { intent.pose = $0 }

            chips(
                options: [
                    ("FULL BODY", ProgressPhotoEngine.FramingMode.full.rawValue),
                    ("TORSO ONLY", ProgressPhotoEngine.FramingMode.torso.rawValue),
                    ("FREE", ProgressPhotoEngine.FramingMode.free.rawValue),
                ],
                selected: intent.framing.rawValue
            ) { raw in
                if let mode = ProgressPhotoEngine.FramingMode(rawValue: raw) { intent.framing = mode }
            }

            TextField(language.text(intent.weightUnit == .pounds ? "Weight (lb)" : "Weight (kg)"), text: $intent.typedWeight)
                .keyboardType(.decimalPad)
                .font(APEXFont.mono(14, cap: 32))
                .padding(11)
                .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
                .tapFocusesField()

            if !intent.typedWeight.isEmpty, intent.resolvedWeightKG == nil {
                Text(language.text(MorningCheckLogic.weightRefusal(intent.weightUnit)))
                    .font(APEXFont.body(12, weight: .semibold))
                    .foregroundStyle(APEXColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TextField(language.text("Short note (optional)"), text: $intent.note)
                .font(APEXFont.body(13, cap: 29))
                .padding(11)
                .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
                .tapFocusesField()

            Text(language.text("Camera access begins only after you confirm below. Nothing is uploaded until you review and save."))
                .font(APEXFont.body(9))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)

            StackingRow(spacing: 9) {
                Button(language.text("Cancel"), action: onCancel)
                    .font(APEXFont.body(13, weight: .bold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 15))
                Button { onConfirm(intent) } label: {
                    Text(language.text("Got it, open camera"))
                        .font(APEXFont.body(13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(APEXColor.violet.gradient, in: RoundedRectangle(cornerRadius: 15))
                }
                .accessibilityIdentifier("progress-briefing-confirm")
            }
            .buttonStyle(.plain)
        }
    }

    private func chips(
        options: [(String, String)],
        selected: String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        TileRow(spacing: 6) {
            ForEach(options, id: \.1) { label, value in
                Button { onSelect(value) } label: {
                    WholeWordText(text: language.text(label))
                        .font(APEXFont.mono(9, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(selected == value ? .white : APEXColor.secondaryInk)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(
                            selected == value ? AnyShapeStyle(APEXColor.violet.gradient) : AnyShapeStyle(.white.opacity(0.8)),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}
