import SwiftUI

struct ExerciseFactValues: Equatable {
    var reps: Int?
    var signedLoadKG: Double?
    var rir: Int?
    var durationSeconds: Int?
    var distanceMeters: Double?
    var contacts: Int?
    var rounds: Int?
    var workSeconds: Int?
    var recoverySeconds: Int?
    var rirDefaulted: Bool? = nil
    var rirWasEdited = false
}

extension WorkoutSetInput {
    /// The numbers of the set as the fields show and change them.
    var facts: ExerciseFactValues {
        get {
            ExerciseFactValues(
                reps: reps, signedLoadKG: weightKG, rir: rir, durationSeconds: durationSeconds, distanceMeters: distanceMeters,
                contacts: contacts, rounds: rounds, workSeconds: workSeconds, recoverySeconds: recoverySeconds,
                rirDefaulted: rirDefaulted
            )
        }
        set {
            (reps, weightKG, rir) = (newValue.reps, newValue.signedLoadKG, newValue.rir)
            if newValue.rirWasEdited { rirDefaulted = false }
            (durationSeconds, distanceMeters) = (newValue.durationSeconds, newValue.distanceMeters)
            (contacts, rounds) = (newValue.contacts, newValue.rounds)
            (workSeconds, recoverySeconds) = (newValue.workSeconds, newValue.recoverySeconds)
        }
    }
}

/// One fact editor used by manual, guided and tracked sessions. The descriptor
/// decides what exists; the screens only bridge their draft into these values.
struct ExerciseFactFieldsView: View {
    let descriptor: ExerciseLoggingDescriptor
    @Binding var values: ExerciseFactValues
    var guided = false
    /// The plan's own step for the weight. 0 leaves it to the equipment.
    var weightStepKG = 0.0
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showingLoadTip = false
    @State private var language = LanguageState.shared
    @FocusState private var rirFocused: Bool

    /// Two numbers beside each other, a walk or a run one a line. In the player the short RIR stands beside them too.
    private var rows: [[ExerciseLoggingField]] {
        let numbers = editableFields.filter { $0 != .rir }
        let width = isLong ? 1 : 2
        var rows = stride(from: 0, to: numbers.count, by: width).map { Array(numbers[$0..<min($0 + width, numbers.count)]) }
        if guided, editableFields.contains(.rir), !rows.isEmpty { rows[rows.count - 1].append(.rir) }
        return rows
    }

    /// A walk or a run, whose first number is minutes and kilometres.
    private var isLong: Bool { descriptor.kind == .cardio }

    var body: some View {
        if !descriptor.isSupported {
            Text(language.text("Grouped rounds will arrive with supersets. This sequence cannot be logged as an ordinary set."))
                .font(APEXFont.body(11, weight: .semibold))
                .foregroundStyle(.orange)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if descriptor.kind == .carry {
                    Picker(language.text("Carry target"), selection: carryDose) {
                        Text(language.text("Distance")).tag(CarryDose.distance)
                        Text(language.text("Time")).tag(CarryDose.time)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("exercise-fact-carry-dose")
                }
                // Keep the focused field mounted while the keyboard changes the scroll viewport.
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rows, id: \.self) { row in
                        // A time is two boxes with a unit each, so larger text needs the whole line for it.
                        StackingRow(
                            alignment: .bottom, spacing: 8,
                            from: row.contains { [.duration, .work, .recovery].contains($0) } ? .xLarge : .accessibility1
                        ) {
                            ForEach(row, id: \.self) { field in
                                fieldEditor(field)
                                    .frame(maxWidth: field == .rir && !textSize.isAccessibilitySize ? 58 : .infinity)
                            }
                        }
                    }
                }
                .overlay(alignment: .top) { fieldPopup }
                if !guided && descriptor.fields.contains(.rir) {
                    rirPicker
                }
                if descriptor.fields.contains(.completion) {
                    Text(language.text("Saving records this movement as completed. Time is optional."))
                        .font(APEXFont.body(10, weight: .semibold))
                        .foregroundStyle(.green)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            // The numbers are filled in, so a tapped one is selected whole: what is typed replaces it.
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                guard let field = note.object as? UITextField, field.keyboardType != .default else { return }
                DispatchQueue.main.async {
                    field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
                }
            }
        }
    }

    @ViewBuilder private var fieldPopup: some View {
        if (guided && rirFocused) || showingLoadTip {
            Group {
                if guided && rirFocused {
                    rirPicker.padding(6)
                } else {
                    Label(language.text(descriptor.loadTip.message), systemImage: "info.circle.fill")
                        .font(APEXFont.body(13, weight: .semibold, cap: guided ? .infinity : 30))
                        .foregroundStyle(APEXColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(language.text(descriptor.loadTip.message))
                        .accessibilityIdentifier("exercise-load-tip")
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.7)))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .frame(height: 0, alignment: .bottom)
            .offset(y: -6)
            .allowsHitTesting(guided && rirFocused)
        }
    }

    @ViewBuilder
    private func fieldEditor(_ field: ExerciseLoggingField) -> some View {
        switch field {
        case .reps:
            integerField("REPS", identifier: "exercise-fact-reps", value: $values.reps)
        case .signedLoad:
            NumericFactField(
                label: language.text(descriptor.loadIsPerDumbbell ? "KG / DUMBBELL" : descriptor.loadMayBeNegative ? "LOAD KG (+/−)" : "KG")
                    .replacingOccurrences(of: "+/", with: "+/\u{2060}"),
                spoken: language.text("Weight used"),
                value: $values.signedLoadKG,
                identifier: "exercise-fact-signed-load",
                allowsNegative: descriptor.loadMayBeNegative,
                empty: "—",
                guided: guided,
                step: { LastTime.weight($0, up: $1, planned: weightStepKG, descriptor: descriptor) },
                focusChanged: { focused in
                    guard focused, let owner = session.profile?.userID else {
                        showingLoadTip = false
                        return
                    }
                    showingLoadTip = descriptor.loadTip.firstUse(owner: owner)
                }
            )
        case .rir:
            VStack(alignment: .leading, spacing: 3) {
                Text(language.text("RIR"))
                    .font(APEXFont.mono(8, weight: .bold))
                    .foregroundStyle(APEXColor.secondaryInk)
                rirField
                // As high as the plus and minus beside it, which this number does not have.
                if !textSize.isAccessibilitySize { Color.clear.frame(height: 44) }
            }
        case .duration:
            timeField("TIME", identifier: "exercise-fact-duration", value: $values.durationSeconds)
        case .distance:
            NumericFactField(
                label: language.text("DISTANCE M"),
                value: $values.distanceMeters,
                identifier: "exercise-fact-distance",
                guided: guided,
                step: { LastTime.distance($0, up: $1, long: isLong) }
            )
        case .contacts:
            integerField("CONTACTS", identifier: "exercise-fact-contacts", value: $values.contacts)
        case .rounds:
            integerField("ROUNDS", identifier: "exercise-fact-rounds", value: $values.rounds)
        case .work:
            timeField("WORK", identifier: "exercise-fact-work", value: $values.workSeconds)
        case .recovery:
            timeField("RECOVERY", identifier: "exercise-fact-recovery", value: $values.recoverySeconds)
        case .completion:
            EmptyView()
        }
    }

    private var rirField: some View {
        TextField("—", text: rirText)
            .accessibilityLabel(language.text("Reps in reserve"))
            .accessibilityIdentifier("exercise-fact-rir")
            .keyboardType(.numberPad)
            .focused($rirFocused)
            .font(APEXFont.mono(13, weight: .bold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 7)
            .frame(minHeight: guided ? 36 : 44)
            .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle()).onTapGesture { rirFocused = true }
    }

    private var rirText: Binding<String> {
        Binding(
            get: { values.rir.map(String.init) ?? "" },
            set: { typed in
                var text = typed
                // A stored 0 gives way to what is typed beside it.
                if values.rir == 0, text.count > 1, let zero = text.firstIndex(of: "0") { text.remove(at: zero) }
                if text.isEmpty {
                    setRIR(nil)
                } else if let rir = Int(typed: text), (0...Int(Int32.max)).contains(rir) {
                    setRIR(rir)
                }
            }
        )
    }

    private func setRIR(_ rir: Int?) {
        var updated = values
        updated.rir = rir
        updated.rirWasEdited = true
        values = updated
    }

    /// The load field may hold the keyboard while a RIR is chosen, and it keeps its focus to itself.
    private func closeKeyboard() {
        rirFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var rirQuestion: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(language.text("How many more clean reps? 0 = none.").replacingOccurrences(of: "0 = ", with: "0\u{00A0}=\u{00A0}"))
            if values.rirDefaulted == true {
                Text(language.text("RIR set by your training preference."))
            }
        }
        .font(APEXFont.body(11, weight: .semibold, cap: guided ? .infinity : 31))
        .foregroundStyle(APEXColor.secondaryInk)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var rirPicker: some View {
        // Beside the field the largest text broke "Wiederholungen" in the middle.
        let above = !guided && textSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 0) {
            if above { rirQuestion }
            HStack(spacing: 4) {
                if !above { rirQuestion }
                Spacer(minLength: 0)
                if !guided { rirField.frame(width: textSize.isAccessibilitySize ? 92 : 58) }
                Button {
                    closeKeyboard()
                    setRIR(nil)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(values.rir == nil)
                .opacity(values.rir == nil ? 0.4 : 1)
                .accessibilityLabel(language.text("Clear RIR"))
                .accessibilityIdentifier("exercise-fact-rir-clear")
            }
            ViewThatFits(in: .horizontal) {
                rirOptions(0...5)
                VStack(spacing: 4) {
                    rirOptions(0...2)
                    rirOptions(3...5)
                }
            }
        }
    }

    private func rirOptions(_ range: ClosedRange<Int>) -> some View {
        HStack(spacing: 0) {
            ForEach(range, id: \.self) { option in
                let selected = values.rir == option
                Button {
                    closeKeyboard()
                    setRIR(option)
                } label: {
                    Text(option == 5 ? "5+" : String(option))
                        .font(APEXFont.mono(13, weight: .bold))
                        .fixedSize()
                        .foregroundStyle(selected ? Color.white : APEXColor.ink)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if selected {
                                Capsule().fill(APEXColor.violet.gradient)
                                    .shadow(color: APEXColor.violet.opacity(0.22), radius: 3, y: 2)
                            }
                        }
                        .padding(.horizontal, 3)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("exercise-fact-rir-option-\(option)")
            }
        }
        .background(APEXColor.ink.opacity(0.06), in: Capsule())
    }

    private enum CarryDose: String, Hashable {
        case distance
        case time
    }

    private var carryDose: Binding<CarryDose> {
        Binding(
            get: {
                values.durationSeconds != nil && values.distanceMeters == nil ? .time : .distance
            },
            set: { selection in
                switch selection {
                case .distance:
                    values.durationSeconds = nil
                case .time:
                    values.distanceMeters = nil
                }
            }
        )
    }

    private var editableFields: [ExerciseLoggingField] {
        descriptor.fields.filter { field in
            guard field != .completion else { return false }
            guard descriptor.kind == .carry else { return true }
            switch field {
            case .duration: return carryDose.wrappedValue == .time
            case .distance: return carryDose.wrappedValue == .distance
            default: return true
            }
        }
    }

    private func integerField(
        _ label: String,
        identifier: String,
        value: Binding<Int?>
    ) -> some View {
        NumericFactField(
            label: language.text(label),
            value: Binding(
                get: { value.wrappedValue.map(Double.init) },
                set: { next in
                    value.wrappedValue = next.map { max(0, Int($0.rounded())) }
                }
            ),
            identifier: identifier,
            integer: true,
            guided: guided,
            step: { max(1, ($0 ?? 0) + ($1 ? 1 : -1)) }
        )
    }

    private func timeField(_ label: String, identifier: String, value: Binding<Int?>) -> some View {
        TimeFactField(label: language.text(label), value: value, identifier: identifier, long: isLong, guided: guided)
    }
}

enum NumericFactDraft {
    enum Resolution: Equatable {
        case clear
        case value(Double)
        case incomplete
    }

    static func resolve(
        _ text: String,
        integer: Bool,
        allowsNegative: Bool
    ) -> Resolution {
        if text.isEmpty { return .clear }
        guard let parsed = Double(typed: text), allowsNegative || parsed >= 0,
              !integer || Int(exactly: parsed.rounded()) != nil else {
            return .incomplete
        }
        return .value(integer ? parsed.rounded() : parsed)
    }

    static func display(_ number: Double?) -> String {
        guard let number, number.isFinite else { return "" }
        return Int(exactly: number).map { String($0) } ?? String(number)
    }
}

/// The box a number is typed into: a card of the running set keeps its height, a form grows with the text.
private struct FactBox: ViewModifier {
    let guided: Bool

    func body(content: Content) -> some View {
        content
            .font(APEXFont.mono(guided ? 13 : 19, weight: .bold, cap: guided ? 26 : .infinity))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 7)
            .frame(minHeight: guided ? 36 : 44, maxHeight: guided ? 36 : nil)
            .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Minus and plus under a number, wide enough for a thumb that is not aiming. Held down, they keep going.
private struct FactSteps: View {
    let label: String
    let identifier: String
    let change: (Bool) -> Void

    var body: some View {
        HStack(spacing: 4) {
            button(up: false)
            button(up: true)
        }
    }

    private func button(up: Bool) -> some View {
        Button { change(up) } label: {
            Group { if up { Image(systemName: "plus") } else { MinusSymbol() } }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(APEXColor.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(APEXColor.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(LanguageState.shared.stepLabel(label, up: up))
        .accessibilityIdentifier("\(identifier)-\(up ? "plus" : "minus")")
    }
}

/// A time in minutes and seconds, each with its unit. Half an hour is "30" in the first box, a plank "45" in the second.
private struct TimeFactField: View {
    let label: String
    @Binding var value: Int?
    let identifier: String
    let long: Bool
    let guided: Bool

    private enum Part { case minutes, seconds }

    @State private var minutes = ""
    @State private var seconds = ""
    @State private var pendingCommit: Task<Void, Never>?
    @State private var edited = false
    @FocusState private var focused: Part?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(APEXFont.mono(8, weight: .bold))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            StackingRow(spacing: 4) {
                box(.minutes, $minutes, unit: "min", spoken: "Minutes")
                box(.seconds, $seconds, unit: "sec", spoken: "Seconds")
            }
            FactSteps(label: label, identifier: identifier) { up in
                let next = EffortTime.stepped(commit(), up: up, long: long)
                value = next
                show(next)
            }
        }
        .onAppear { show(value) }
        .onChange(of: value) { _, next in if !edited { show(next) } }
        // Between the boxes too: "90" typed as seconds then reads as 1 min and 30 s.
        .onChange(of: focused) { _, _ in show(commit()) }
        .onDisappear { commit() }
    }

    private func box(_ part: Part, _ text: Binding<String>, unit: String, spoken: String) -> some View {
        HStack(spacing: 3) {
            // An empty part is a grey 0, so a number typed into it never becomes "030".
            TextField("0", text: Binding(get: { text.wrappedValue }, set: { next in
                guard next != text.wrappedValue else { return }
                text.wrappedValue = next
                edited = true
                pendingCommit?.cancel()
                pendingCommit = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled, edited else { return }
                    store()
                }
            }))
                .multilineTextAlignment(.trailing)
                .keyboardType(.numberPad)
                .focused($focused, equals: part)
                .accessibilityLabel("\(label), \(LanguageState.shared.text(spoken))")
                .accessibilityIdentifier("\(identifier)-\(part == .minutes ? "minutes" : "seconds")")
            Text(LanguageState.shared.text(unit))
                .font(APEXFont.body(guided ? 11 : 13, weight: .semibold, cap: guided ? 14 : .infinity))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
        }
        .modifier(FactBox(guided: guided))
        .contentShape(Rectangle()).onTapGesture { focused = part }
    }

    /// What was typed so far, stored now instead of a moment later.
    @discardableResult private func commit() -> Int? {
        pendingCommit?.cancel()
        guard edited else { return value }
        edited = false
        return store()
    }

    @discardableResult private func store() -> Int? {
        let next: Int? = switch EffortTime.typed(minutes: minutes, seconds: seconds) {
        case .clear: nil
        case let .value(total): Int(total)
        case .incomplete: value
        }
        if next != value { value = next }
        return next
    }

    private func show(_ value: Int?) {
        let total = max(0, value ?? 0)
        minutes = total >= 60 ? String(total / 60) : ""
        seconds = total % 60 > 0 ? String(total % 60) : ""
    }
}

private struct NumericFactField: View {
    let label: String
    var spoken: String?
    @Binding var value: Double?
    let identifier: String
    var integer = false
    var allowsNegative = false
    var empty = "0"
    /// The card of the running set keeps its fixed height; in a form the field grows with the text.
    var guided = false
    /// The number one press of minus (false) or plus (true) leads to.
    let step: (Double?, Bool) -> Double
    var focusChanged: ((Bool) -> Void)? = nil

    @State private var text = ""
    @State private var pendingCommit: Task<Void, Never>?
    @State private var edited = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(APEXFont.mono(8, weight: .bold))
                .foregroundStyle(APEXColor.secondaryInk)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            TextField(empty, text: Binding(get: { text }, set: { next in
                guard next != text else { return }
                text = next
                edited = true
                queueCommit(next)
            }))
                .accessibilityLabel(spoken ?? label)
                .accessibilityIdentifier(identifier)
                .keyboardType(allowsNegative ? .numbersAndPunctuation : .decimalPad)
                // Word suggestions above a number only hide what stands below it.
                .autocorrectionDisabled()
                .focused($focused)
                .modifier(FactBox(guided: guided))
                .contentShape(Rectangle()).onTapGesture { focused = true }
            FactSteps(label: spoken ?? label, identifier: identifier) { up in
                pendingCommit?.cancel()
                var from = value
                // A number still being typed counts, although it was not stored yet.
                if edited, case let .value(typed) = NumericFactDraft.resolve(text, integer: integer, allowsNegative: true) { from = typed }
                edited = false
                let next = step(from, up)
                value = next
                text = shown(next)
            }
        }
        .onAppear { text = shown(value) }
        .onChange(of: value) { _, next in
            if !focused { text = shown(next) }
        }
        .onChange(of: focused) { _, next in
            focusChanged?(next)
            if next {
                // A stored 0 steps aside for the caret: typed before or after it, "10" became "010" or "100".
                if value == 0 { text = "" }
            } else if edited {
                pendingCommit?.cancel()
                commit(text)
                edited = false
                // Text that is no number was not stored, so it must not look as if it was.
                text = shown(value)
            } else {
                text = shown(value)
            }
        }
        .onDisappear {
            pendingCommit?.cancel()
            if edited { commit(text) }
        }
    }

    private func shown(_ number: Double?) -> String {
        LanguageState.shared.decimal(NumericFactDraft.display(number))
    }

    private func queueCommit(_ draft: String) {
        pendingCommit?.cancel()
        pendingCommit = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            commit(draft)
        }
    }

    private func commit(_ draft: String) {
        switch NumericFactDraft.resolve(
            draft,
            integer: integer,
            allowsNegative: allowsNegative
        ) {
        case .clear:
            if value != nil { value = nil }
        case let .value(parsed):
            if value != parsed { value = parsed }
        case .incomplete:
            break
        }
    }

}
