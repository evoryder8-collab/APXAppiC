import SwiftUI

/// What a new account is asked before anything is generated for it.
///
/// Consent plus seven short stages, one per screen, because a single long form is where people
/// give up. Only what changes the plan is asked: nothing here is collected
/// because it would be nice to have.
struct InductionView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var step = 0
    @State private var input = TrainingInduction.firstRunInput(startDate: Date().apexDateKey)
    @State private var termsAccepted = false
    @State private var privacyAccepted = false
    @State private var baselineSex = ""
    @State private var weightText = ""
    @State private var heightText = ""
    @State private var birthdate = ""
    @State private var legalDocument: OnboardingLegalDocument?
    @State private var showDeclineExplanation = false
    @FocusState private var baselineField: BaselineField?
    @State private var pendingHighFrequencyDays: Int?
    @State private var pulsePage = 0
    @State private var showEquipment = false
    @State private var showEstimateDetails = false
    @State private var safetyAcknowledged = false
    @State private var validationPrompt: String?
    @State private var validationTarget = "induction-content"
    @State private var validationRequest = 0
    @AccessibilityFocusState private var validationFocused: Bool
    /* Drives the per-question entrance. Keyed on the step so each question
       assembles itself rather than the whole screen blinking. */
    @State private var shown = false

    @ScaledMetric(relativeTo: .body) private var pulseHeight = 470
    @State private var choosingStartingPoints = false
    @State private var advanceAfterSavingPoints = false
    private let stepCount = 8

    private struct Draft: Codable, Equatable {
        let step: Int, pulse: Int
        let input: TrainingInduction.Input
        let sex: String, weight: String, height: String, day: String, month: String, year: String
        let safety: Bool
    }

    @State private var draftOwner: UUID?
    private var draft: Draft {
        let born = birthdate.split(separator: "-").map(String.init)
        return Draft(step: step, pulse: pulsePage, input: input, sex: baselineSex, weight: weightText,
                     height: heightText, day: born.count == 3 ? born[2] : "", month: born.count == 3 ? born[1] : "",
                     year: born.count == 3 ? born[0] : "", safety: safetyAcknowledged)
    }

    private static func draftURL(_ owner: UUID) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("fitr-induction-v1-" + owner.uuidString + ".json")
    }

    static func clearDraft(_ owner: UUID) { try? FileManager.default.removeItem(at: draftURL(owner)) }

    private func restoreDraft() {
        guard let owner = session.accountOperationLease()?.ownerID else { return }
        draftOwner = owner
        guard !session.isDeveloperSandbox, !APEXRuntimeEnvironment.usesLocalUITestFixture(),
              let bytes = try? Data(contentsOf: Self.draftURL(owner)),
              let saved = try? JSONDecoder().decode(Draft.self, from: bytes),
              saved.input.dataConsent?.isCurrent == true, (0..<stepCount).contains(saved.step) else { return }
        termsAccepted = true
        privacyAccepted = true
        input = saved.input
        input.startDate = Date().apexDateKey
        step = session.inductionRequiresStartingPoints && AvatarStartingPoints.stats(input.avatarStartingPoints) == nil
            ? min(2, saved.step) : saved.step
        pulsePage = min(3, max(0, saved.pulse))
        baselineSex = saved.sex
        weightText = saved.weight
        heightText = saved.height
        birthdate = Self.birthdate(day: saved.day, month: saved.month, year: saved.year)
        safetyAcknowledged = saved.safety
    }

    /// A setup begun on an earlier build kept the day, month and year as they were typed.
    static func birthdate(day: String, month: String, year: String) -> String {
        guard let day = Int(typed: day), let month = Int(typed: month), let year = Int(typed: year) else { return "" }
        let value = String(format: "%04d-%02d-%02d", year, month, day)
        return FBDate.validDate(value) == nil ? "" : value
    }

    private func persistDraft(_ value: Draft) {
        guard let owner = draftOwner, session.accountOperationLease()?.ownerID == owner,
              session.route == .induction, !session.isDeveloperSandbox, !APEXRuntimeEnvironment.usesLocalUITestFixture(),
              termsAccepted, privacyAccepted, value.input.dataConsent?.isCurrent == true else { return }
        let url = Self.draftURL(owner)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
        } catch { session.alertMessage = "Your setup progress could not be saved on this device." }
    }

    var body: some View {
        ZStack {
            AuroraField(animated: !reduceMotion)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                progress
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        InductionIllustration(step: step)
                            .rise(shown, delay: 0)
                        Text(title)
                            .font(APEXFont.display(26))
                            .fixedSize(horizontal: false, vertical: true)
                            .rise(shown, delay: 0.02)
                        if let subtitle {
                            Text(subtitle)
                                .font(APEXFont.body(13))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .rise(shown, delay: 0.08)
                        }
                        content
                            .id("induction-content")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .id(step)
                .onChange(of: validationRequest) { _, _ in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        proxy.scrollTo(validationTarget, anchor: .top)
                    }
                }
                }
                footer
            }
        }
        .onAppear { shown = true; restoreDraft() }
        .onChange(of: termsAccepted && privacyAccepted) { _, accepted in
            if accepted { validationPrompt = nil }
            if !accepted, let owner = draftOwner, session.accountOperationLease()?.ownerID == owner {
                input.dataConsent = nil
                Self.clearDraft(owner)
            }
        }
        .onChange(of: draft) { _, next in persistDraft(next) }
        .onChange(of: step) { _, _ in
            validationPrompt = nil
            validationFocused = false
            /* Off, then on again, so the incoming question runs the same
               staggered entrance the first one did. */
            shown = false
            withAnimation(.smooth(duration: 0.5)) { shown = true }
        }
        .onChange(of: input) { _, _ in
            validationPrompt = nil
            validationFocused = false
        }
        .sheet(isPresented: $choosingStartingPoints) {
            AvatarStartingPointsEditor(initial: input.avatarStartingPoints) { points in
                input.avatarStartingPoints = points
                if advanceAfterSavingPoints { withAnimation(.snappy) { step += 1 } }
            }.modifier(DeveloperSandboxSheetClearance())
        }
        .sheet(item: $legalDocument) { document in
            OnboardingLegalDocumentView(document: document)
        }
        .alert(
            language.text(
                pendingHighFrequencyDays
                    .flatMap(TrainingInduction.highFrequencyAdvisory(for:))?.title
                    ?? ""
            ),
            isPresented: Binding(
                get: { pendingHighFrequencyDays != nil },
                set: { if !$0 { pendingHighFrequencyDays = nil } }
            )
        ) {
            Button(language.text("Continue")) { pendingHighFrequencyDays = nil }
        } message: {
            if let advisory = pendingHighFrequencyDays.flatMap(TrainingInduction.highFrequencyAdvisory(for:)) {
                Text(
                    ([advisory.summary] + advisory.adaptations + advisory.recoveryTips + [advisory.disclaimer])
                        .map(language.text)
                        .joined(separator: "\n\n")
                )
            }
        }
    }

    // MARK: - Chrome

    private var progress: some View {
        HStack(spacing: 5) {
            ForEach(0..<stepCount, id: \.self) { index in
                Capsule()
                    .fill(
                        index <= step
                            ? AnyShapeStyle(LinearGradient(
                                colors: [APEXColor.violet, APEXColor.cyan],
                                startPoint: .leading, endPoint: .trailing))
                            : AnyShapeStyle(Color.white.opacity(0.55))
                    )
                    .frame(height: 4)
                    .animation(.smooth(duration: 0.45), value: step)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let validationPrompt {
                Label(validationPrompt, systemImage: "info.circle")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(APEXColor.amberDeep)
                    .fixedSize(horizontal: false, vertical: true)
                    // 27 points, where "Bewegungsumfang?" still fits beside the symbol.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .accessibilityFocused($validationFocused)
                    .accessibilityIdentifier("induction-required-answer")
            }
            if step == 1, baselineField != nil {
                HStack {
                    Button(language.text("Previous")) { moveBaselineFocus(by: -1) }
                        .disabled(baselineField == .weight)
                        .accessibilityIdentifier("induction-baseline-keyboard-previous")
                    Spacer()
                    Button(language.text(baselineField == .height ? "Done" : "Next")) {
                        moveBaselineFocus(by: 1)
                    }
                    .accessibilityIdentifier("induction-baseline-keyboard-next")
                }
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .frame(minHeight: 44)
            }
            if textSize.isAccessibilitySize {
                VStack(spacing: 8) { nextButton; backButton }
            } else {
                HStack(spacing: 12) { backButton; Spacer(); nextButton.frame(maxWidth: 220) }
            }

            if TrainingInduction.canSkipRemaining(step: step, input: input) {
                Button(language.text("Skip Questionnaire"), action: skip)
                    .font(APEXFont.body(14, weight: .semibold))
                    .frame(minWidth: 88, minHeight: 44)
                    .buttonStyle(.plain)
                    .disabled(session.isBusy)
                    .accessibilityIdentifier("induction-skip")
            }
        }
        .padding(22)
    }

    @ViewBuilder
    private var backButton: some View {
        if step > 0 {
            Button(language.text(.back)) {
                withAnimation(.snappy) { step -= 1 }
            }
            .font(APEXFont.body(15, weight: .semibold))
            .buttonStyle(.plain)
            .disabled(session.isBusy)
        }
    }

    private var nextButton: some View {
        Button {
            guard canContinue else {
                revealRequiredAnswer()
                return
            }
            if step == 0 {
                input.dataConsent = TrainingInduction.DataConsent(
                    termsVersion: TrainingInduction.currentTermsVersion,
                    privacyVersion: TrainingInduction.currentPrivacyVersion,
                    acceptedAt: Date().ISO8601Format()
                )
                withAnimation(.snappy) { step += 1 }
            } else if step == 1, let bodyBaseline {
                input.bodyBaseline = bodyBaseline
                baselineField = nil
                withAnimation(.snappy) { step += 1 }
            } else if step == 2 && session.inductionRequiresStartingPoints && input.avatarStartingPoints == nil {
                advanceAfterSavingPoints = true
                choosingStartingPoints = true
            } else if step == stepCount - 1 {
                guard let operation = session.accountOperationLease() else { return }
                Task { await session.completeInduction(input, operation: operation) }
            } else {
                withAnimation(.snappy) { step += 1 }
            }
        } label: {
            HStack {
                Text(language.text(step == stepCount - 1 ? "Build my plan" : "Continue"))
                Image(systemName: "arrow.right")
            }
        }
        .buttonStyle(APEXPrimaryButtonStyle())
        .disabled(session.isBusy || ((1...2).contains(step) && !canContinue))
        .accessibilityIdentifier("induction-next")
    }

    private func skip() {
        guard let operation = session.accountOperationLease() else { return }
        Task { await session.skipRemainingInduction(input, operation: operation) }
    }

    private var canContinue: Bool {
        switch step {
        case 0: termsAccepted && privacyAccepted
        case 1: bodyBaseline?.isValid == true
        case 2: TrainingInduction.canonicalTrainingGoals.contains(input.goal)
        case 3...6:
            TrainingInduction.canContinueRequiredStep(
                step,
                input: input,
                safetyAcknowledged: safetyAcknowledged
            )
        default: true
        }
    }

    /// Continue guides to the missing answer without inventing one or skipping validation.
    private func revealRequiredAnswer() {
        validationTarget = "induction-content"
        switch step {
        case 0:
            // On the smallest iPhone the second box lies below the fold.
            validationPrompt = language.text("Tick both boxes to continue.")
            validationTarget = termsAccepted ? "induction-privacy-consent" : "induction-terms-consent"
        case 3:
            if OnboardingActivityPattern(rawValue: input.baselineAnswers.activityPattern) == nil {
                validationPrompt = language.text("Most days, I am…")
                validationTarget = "induction-activity-question"
            } else {
                validationPrompt = language.text("When did you last train regularly?")
                validationTarget = "induction-recency-question"
            }
        case 4:
            if let missing = OnboardingBaselineAssessment.movementDomains.firstIndex(where: {
                OnboardingMovementAnswer(rawValue: movementBinding($0).wrappedValue) == nil
            }) {
                pulsePage = missing
                validationPrompt = movementQuestionTitle(OnboardingBaselineAssessment.movementDomains[missing])
            }
        case 5:
            if !["gym", "home", "outdoors"].contains(input.venue) {
                validationPrompt = language.text("Where will you train?")
                validationTarget = "induction-venue-question"
            } else if !(2...7).contains(input.sessionsPerWeek) {
                validationPrompt = language.text("How many training days fit a normal week?")
                validationTarget = "induction-frequency-question"
            } else {
                validationPrompt = language.text("How much time fits most sessions?")
                validationTarget = "induction-time-question"
            }
        case 6:
            validationPrompt = language.text("Select any concerns, or choose None.")
            validationTarget = "induction-safety-answer"
        default: return
        }
        validationRequest += 1
        validationFocused = true
    }

    // MARK: - Questions

    private var title: String {
        switch step {
        case 0: language.text("Your data. Your decision.")
        case 1: language.text("Build your starting point")
        case 2: language.text("What are you training for?")
        case 3: language.text("Your normal week")
        case 4: language.text("Your movement pulse")
        case 5: language.text("Your setup")
        case 6: language.text("Train safely")
        default: language.text("Your starting map")
        }
    }

    private var subtitle: String? {
        switch step {
        case 0: language.text("FITR MAX needs clear permission before it processes body, nutrition or training data.")
        case 1: language.text("These measured facts calculate your starting calories and macros. You can change them later.")
        case 3: language.text("Choose the week you usually live, not your most active one.")
        case 4: language.text("Four quick, observable signals give FITR MAX a broad starting range. There is no penalty for not knowing.")
        case 5: language.text("Pick what you can reliably use on a busy week. You can change it later.")
        case 6: language.text("This decides what gets adapted or paused. Nothing here is shared with anyone.")
        case 7: input.avatarStartingPoints == nil
            ? language.text("Broad early bands, never invented precision. You can sharpen them later from your Avatar.") : nil
        default: nil
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case 0:
            dataConsent
        case 1:
            bodyDetails
        case 2:
            choices(
                [("rebuild", "General fitness"), ("muscle", "Build muscle"),
                 ("fat_loss", "Lose fat"), ("strength", "Get stronger"),
                 ("endurance", "Build endurance")],
                selection: $input.goal
            )
        case 3: normalWeek
        case 4: movementPulse
        case 5: setup
        case 6: health
        default: startingMap
        }
    }

    private func choices(
        _ options: [(String, String)],
        selection: Binding<String>
    ) -> some View {
        VStack(spacing: 9) {
            ForEach(Array(options.enumerated()), id: \.element.0) { position, option in
                selectRow(
                    label: language.text(option.1),
                    selected: selection.wrappedValue == option.0,
                    index: position
                ) {
                    selection.wrappedValue = option.0
                }
                .accessibilityIdentifier("induction-choice-\(option.0)")
            }
        }
    }

    private var dataConsent: some View {
        VStack(spacing: 12) {
            GlassCard(radius: 24, padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    Label(language.text("Swiss-first privacy"), systemImage: "lock.shield.fill")
                        .font(APEXFont.body(17, weight: .bold, cap: 32))
                        .foregroundStyle(APEXColor.violet)
                    Text(language.text("FITR MAX uses the account, body, nutrition and training data you provide to calculate, save and sync your experience. Health data is treated as sensitive data. FITR MAX does not sell it."))
                        .font(APEXFont.body(13, cap: 36))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)

                    consentRow(
                        title: language.text("I accept the Terms of Use"),
                        isAccepted: $termsAccepted,
                        identifier: "induction-terms-consent"
                    )
                    consentRow(
                        title: language.text("I explicitly consent to the processing of my health and fitness data described in the Privacy Policy"),
                        isAccepted: $privacyAccepted,
                        identifier: "induction-privacy-consent"
                    )

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) { legalLinks }
                        VStack(alignment: .leading, spacing: 18) { legalLinks }
                    }
                    .font(APEXFont.body(13, weight: .bold, cap: 27))
                    .foregroundStyle(APEXColor.violet)
                }
            }

            Text(language.text("Without both permissions FITR MAX cannot create a personalised fitness profile. Optional Apple Health and notification access are requested separately later."))
                .font(APEXFont.body(12))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)

            Button(language.text("I don't accept")) { showDeclineExplanation = true }
                .font(APEXFont.body(13, weight: .semibold))
                .frame(minHeight: 44)
                .buttonStyle(.plain)
                .alert(language.text("FITR MAX cannot personalise without permission"), isPresented: $showDeclineExplanation) {
                    Button(language.text("Review consent"), role: .cancel) {}
                    Button(language.text("Sign out"), role: .destructive) {
                        Task { await session.signOut() }
                    }
                } message: {
                    Text(language.text("You can leave setup without sharing these details. A personalised plan, calories and macros require the measurements and goal you choose to provide."))
                }
        }
    }

    @ViewBuilder
    private var legalLinks: some View {
        Button { legalDocument = .terms } label: { WholeWordText(text: language.text("Read Terms")) }
        Button { legalDocument = .privacy } label: { WholeWordText(text: language.text("Read Privacy Policy")) }
    }

    private func consentRow(
        title: String,
        isAccepted: Binding<Bool>,
        identifier: String
    ) -> some View {
        Button {
            isAccepted.wrappedValue.toggle()
        } label: {
            StackingRow(alignment: .top, spacing: 12) {
                Image(systemName: isAccepted.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(isAccepted.wrappedValue ? APEXColor.green : APEXColor.secondaryInk)
                // "Datenschutzerklärung" takes a smaller size instead of breaking.
                ViewThatFits(in: .horizontal) {
                    ForEach([CGFloat.infinity, 36, 25], id: \.self) { cap in
                        WholeWordText(text: title).font(APEXFont.body(14, weight: .semibold, cap: cap))
                    }
                }
                .foregroundStyle(APEXColor.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 17))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .id(identifier)
    }

    private var bodyDetails: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(language.text("Metabolic equation"))
                .font(APEXFont.body(13, weight: .bold, cap: 35))
                .foregroundStyle(APEXColor.secondaryInk)
            TileRow(spacing: 10) {
                baselineSexChoice(value: "female", label: language.text("Female"))
                baselineSexChoice(value: "male", label: language.text("Male"))
            }

            baselineInput(
                label: language.text("Current weight"),
                placeholder: "70.0",
                unit: "kg",
                text: $weightText,
                field: .weight,
                keyboard: .decimalPad
            )
            baselineInput(
                label: language.text("Height"),
                placeholder: "175",
                unit: "cm",
                text: $heightText,
                field: .height,
                keyboard: .decimalPad
            )

            StoredDateRow(title: "Date of birth", kind: .birthdate, stored: birthdate, identifier: "induction-baseline-birthdate") { next in
                birthdate = next
            }
            .font(APEXFont.body(14, weight: .bold))
            .padding(15)
            .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 18))

            if !birthdate.isEmpty, !StoredDateKind.isSupported(birthdate: birthdate) {
                AgeLimitNotice()
            } else if hasStartedBodyEntry && bodyBaseline == nil {
                Label(language.text("Enter a valid weight, height and date of birth."), systemImage: "info.circle")
                    .font(APEXFont.body(12, weight: .semibold))
                    .foregroundStyle(APEXColor.amberDeep)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(language.text("FITR MAX derives age from your birthdate so it stays accurate. These facts initialise nutrition; they never become public profile text."))
                .font(APEXFont.body(12))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func baselineSexChoice(value: String, label: String) -> some View {
        Button {
            baselineSex = value
        } label: {
            HStack {
                Text(label).font(APEXFont.body(15, weight: .bold))
                Spacer()
                Image(systemName: baselineSex == value ? "checkmark.circle.fill" : "circle")
            }
            .foregroundStyle(baselineSex == value ? APEXColor.violet : APEXColor.ink)
            .padding(15)
            .frame(maxWidth: .infinity)
            .background(.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("induction-baseline-sex-\(value)")
    }

    private func baselineInput(
        label: String,
        placeholder: String,
        unit: String,
        text: Binding<String>,
        field: BaselineField,
        keyboard: UIKeyboardType
    ) -> some View {
        StackingRow(spacing: 12) {
            Text(label)
                .font(APEXFont.body(14, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                TextField(placeholder, text: text)
                    .keyboardType(keyboard)
                    .multilineTextAlignment(.trailing)
                    .font(APEXFont.mono(17, weight: .bold))
                    .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 84)
                    .focused($baselineField, equals: field)
                    .accessibilityIdentifier("induction-baseline-\(field.rawValue)")
                Text(unit)
                    .font(APEXFont.mono(13, weight: .bold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize()
            }
        }
        .padding(15)
        .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle()).onTapGesture { baselineField = field }
    }

    private var hasStartedBodyEntry: Bool {
        !baselineSex.isEmpty || !weightText.isEmpty || !heightText.isEmpty || !birthdate.isEmpty
    }

    private func moveBaselineFocus(by offset: Int) {
        guard let current = baselineField,
              let index = BaselineField.allCases.firstIndex(of: current)
        else {
            baselineField = nil
            return
        }
        let destination = index + offset
        guard BaselineField.allCases.indices.contains(destination) else {
            baselineField = nil
            return
        }
        baselineField = BaselineField.allCases[destination]
    }

    private var bodyBaseline: TrainingInduction.BodyBaseline? {
        guard let weight = Double(typed: weightText), let height = Double(typed: heightText) else { return nil }
        let baseline = TrainingInduction.BodyBaseline(
            sex: baselineSex, weightKG: weight, heightCM: height, birthdate: birthdate
        )
        return baseline.isValid ? baseline : nil
    }

    private var normalWeek: some View {
        VStack(alignment: .leading, spacing: 16) {
            onboardingSection("Most days, I am…")
                .id("induction-activity-question")
            choices(
                [("mostly_seated", "Mostly seated, with short walks"),
                 ("mixed_day", "A mix of sitting and moving"),
                 ("on_feet", "On my feet for much of the day"),
                 ("physical_work", "Doing physically demanding work"),
                 ("not_sure", "Not sure")],
                selection: $input.baselineAnswers.activityPattern
            )

            onboardingSection("When did you last train regularly?")
                .id("induction-recency-question")
            choices(
                [("under_three_months", "I train now, or stopped recently"),
                 ("three_to_six_months", "Three to six months ago"),
                 ("six_to_twelve_months", "Six to twelve months ago"),
                 ("over_one_year", "Over a year ago")],
                selection: $input.inactivity
            )
        }
    }

    private var movementPulse: some View {
        VStack(spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: textSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                ForEach(Array(OnboardingBaselineAssessment.movementDomains.enumerated()), id: \.offset) { index, domain in
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy) { pulsePage = index }
                    } label: {
                        Text(movementDomainTitle(domain))
                            .font(APEXFont.body(12, weight: pulsePage == index ? .bold : .semibold))
                            .lineLimit(2)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(pulsePage == index ? APEXColor.violet.opacity(0.16) : Color.white.opacity(0.55))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(movementIdentifier(domain))
                }
            }

            if textSize.isAccessibilitySize {
                // As high as its words: the last answers lay below the edge of a page of a fixed height.
                movementQuestion(OnboardingBaselineAssessment.movementDomains[pulsePage])
            } else {
                TabView(selection: $pulsePage) {
                    ForEach(Array(OnboardingBaselineAssessment.movementDomains.enumerated()), id: \.offset) { index, domain in
                        movementQuestion(domain)
                            .tag(index)
                            .padding(.horizontal, 2)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: pulseHeight)
                .accessibilityHint(language.text("Swipe between the four movement questions."))
            }
        }
    }

    private func movementQuestion(_ domain: OnboardingMovementDomain) -> some View {
        let options = movementOptions(domain)
        let selection = movementBinding(domain)

        return VStack(alignment: .leading, spacing: 10) {
            Text(movementQuestionTitle(domain))
                .font(APEXFont.body(17, weight: .bold, cap: 34))
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 9) {
                ForEach(Array(options.enumerated()), id: \.element.0) { position, option in
                    selectRow(
                        label: language.text(option.1),
                        selected: selection.wrappedValue == option.0,
                        index: position
                    ) {
                        selection.wrappedValue = option.0
                    }
                    .accessibilityIdentifier("induction-movement-\(domain.rawValue)-\(option.0)")
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func movementBinding(_ domain: OnboardingMovementDomain) -> Binding<String> {
        Binding(
            get: {
                switch domain {
                case .cardiorespiratory: input.baselineAnswers.cardiorespiratory
                case .upperStrength: input.baselineAnswers.upperStrength
                case .lowerStrength: input.baselineAnswers.lowerStrength
                case .mobility: input.baselineAnswers.mobility
                }
            },
            set: { value in
                switch domain {
                case .cardiorespiratory: input.baselineAnswers.cardiorespiratory = value
                case .upperStrength: input.baselineAnswers.upperStrength = value
                case .lowerStrength: input.baselineAnswers.lowerStrength = value
                case .mobility: input.baselineAnswers.mobility = value
                }
            }
        )
    }

    private func movementDomainTitle(_ domain: OnboardingMovementDomain) -> String {
        switch domain {
        case .cardiorespiratory: language.text("Stamina")
        case .upperStrength: language.text("Upper body")
        case .lowerStrength: language.text("Lower body")
        case .mobility: language.text("Mobility")
        }
    }

    private func movementIdentifier(_ domain: OnboardingMovementDomain) -> String {
        switch domain {
        case .cardiorespiratory: "induction-movement-cardiorespiratory"
        case .upperStrength: "induction-movement-upper-strength"
        case .lowerStrength: "induction-movement-lower-strength"
        case .mobility: "induction-movement-mobility"
        }
    }

    private func movementQuestionTitle(_ domain: OnboardingMovementDomain) -> String {
        switch domain {
        case .cardiorespiratory: language.text("Which feels most like your stamina today?")
        case .upperStrength: language.text("Which feels most like your upper-body strength today?")
        case .lowerStrength: language.text("Which feels most like your lower-body strength today?")
        case .mobility: language.text("Which feels most like your comfortable range today?")
        }
    }

    private func movementOptions(_ domain: OnboardingMovementDomain) -> [(String, String)] {
        let options: [String]
        switch domain {
        case .cardiorespiratory:
            options = [
                "I need a pause after a few minutes of brisk movement.",
                "I can walk briskly for about 20 minutes without stopping.",
                "I can jog, cycle or row steadily for about 20 minutes.",
                "I train sustained or interval cardio comfortably.",
            ]
        case .upperStrength:
            options = [
                "Pushing or pulling my body weight feels difficult.",
                "I can do wall or raised push-ups with control.",
                "I can do several floor push-ups or comparable rows.",
                "I regularly train challenging presses, pulls or pull-ups.",
            ]
        case .lowerStrength:
            options = [
                "Repeated chair stands or stairs tire my legs quickly.",
                "I can squat to a chair and climb stairs comfortably.",
                "I can do controlled deep squats or lunges.",
                "I regularly train challenging squats, hinges or split squats.",
            ]
        case .mobility:
            options = [
                "Everyday movement feels restricted.",
                "I move comfortably through normal daily ranges.",
                "I comfortably reach deep squat and hip-hinge positions.",
                "I train deep ranges such as full splits or advanced mobility work.",
            ]
        }
        return zip(["foundation", "developing", "capable", "strong"], options)
            .map { ($0.0, $0.1) }
            + [("not_tested", "I haven't tested this")]
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            onboardingSection("Where will you train?")
                .id("induction-venue-question")
            choices(
                [("gym", "A gym"), ("home", "At home"), ("outdoors", "Outdoors")],
                selection: $input.venue
            )

            onboardingSection("How many training days fit a normal week?")
                .id("induction-frequency-question")
            sessions

            onboardingSection("How much time fits most sessions?")
                .id("induction-time-question")
            VStack(spacing: 9) {
                ForEach([(30, "About 30 minutes"), (45, "About 45 minutes"),
                         (60, "About 60 minutes"), (75, "75 minutes or more")], id: \.0) { minutes, label in
                    selectRow(
                        label: language.text(label),
                        selected: input.availableMinutes == minutes
                    ) { input.availableMinutes = minutes }
                    .accessibilityIdentifier("induction-time-\(minutes)")
                }
            }

            DisclosureGroup(isExpanded: $showEquipment) {
                equipment.padding(.top, 8)
            } label: {
                Text(language.text("Choose equipment (optional)"))
                    .font(APEXFont.body(15, weight: .semibold, cap: 40))
            }
            .padding(16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            DisclosureGroup {
                duration.padding(.top, 8)
            } label: {
                Text(language.text("Plan horizon") + " · " + planHorizonLabel)
                    .font(APEXFont.body(15, weight: .semibold, cap: 40))
            }
            .padding(16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var planHorizonLabel: String {
        input.planWeeks == 26
            ? language.text("6 months")
            : language.format("%d weeks", input.planWeeks)
    }

    private var startingMap: some View {
        VStack(alignment: .leading, spacing: 12) {
            if session.profile.map({ ProfileIntegrityPolicy.authorizedProtocol(for: $0) == nil && $0.avatarStartingPoints == nil }) ?? true {
                Button(language.text("Choose starting points")) {
                    advanceAfterSavingPoints = false
                    choosingStartingPoints = true
                }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("induction-starting-points")
                if input.avatarStartingPoints != nil {
                    Text(language.text("Self-selected starting points")).font(.subheadline)
                    if !session.inductionRequiresStartingPoints {
                        Button(language.text("Set up later")) { input.avatarStartingPoints = nil }
                    }
                }
            }
            if let points = input.avatarStartingPoints {
                ForEach(AvatarStartingPoints.domains, id: \.0) { key, title in
                    LabeledContent(language.text(title), value: String(points[key, default: 0]))
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            } else {
                startingMapRow("Stamina", band: startingBands.cardiorespiratory)
                startingMapRow("Upper body strength", band: startingBands.upperStrength)
                startingMapRow("Lower body strength", band: startingBands.lowerStrength)
                startingMapRow("Mobility", band: startingBands.mobility)
                startingMapRow("Overall Fitness", band: .buildingBaseline)
                    .accessibilityIdentifier("induction-starting-overall")
            }

            if input.recentOperation || input.acuteSymptoms {
                Label(
                    language.text("Your plan will stay in clearance mode until a qualified clinician says loaded training is appropriate."),
                    systemImage: "cross.case.fill"
                )
                .font(APEXFont.body(13, weight: .semibold, cap: 34))
                .foregroundStyle(.red)
                .padding(14)
                .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            if input.avatarStartingPoints == nil {
                DisclosureGroup(
                    language.text("How FITR MAX estimated this"),
                    isExpanded: $showEstimateDetails
                ) {
                    Text(language.text("These are broad early bands from your answers, not measured test results. Self-report stays low confidence. Overall Fitness stays at Building your baseline until each of your six training signals has evidence."))
                        .font(APEXFont.body(13))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                .font(APEXFont.body(15, weight: .semibold, cap: 40))
                .padding(16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("induction-starting-map")
    }

    private var startingBands: OnboardingBaselineBands {
        let measuredAt = input.startDate + #"T12:00:00Z"#
        let result = OnboardingBaselineAssessment.evaluate(
            userID: "starting-map",
            measuredAt: measuredAt,
            importedAt: measuredAt,
            answers: input.baselineAnswers
        )
        guard case .accepted(let evaluation) = result else {
            return OnboardingBaselineBands(
                cardiorespiratory: .buildingBaseline,
                upperStrength: .buildingBaseline,
                lowerStrength: .buildingBaseline,
                mobility: .buildingBaseline,
                overallFitness: .buildingBaseline
            )
        }
        return evaluation.bands
    }

    private func startingMapRow(_ title: String, band: OnboardingBaselineBand) -> some View {
        StackingRow(spacing: 12) {
            Text(language.text(title))
                .font(APEXFont.body(15, weight: .semibold, cap: 38))
                .fixedSize(horizontal: false, vertical: true)
            if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
            Text(language.text(bandTitle(band)))
                .font(APEXFont.body(12, weight: .bold, cap: 34))
                .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(APEXColor.violet.opacity(0.12), in: Capsule())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func bandTitle(_ band: OnboardingBaselineBand) -> String {
        switch band {
        case .buildingBaseline: "Building your baseline"
        case .foundation: "Foundation"
        case .developing: "Developing"
        case .capable: "Capable"
        case .strong: "Strong signal"
        }
    }

    private func onboardingSection(_ title: String) -> some View {
        Text(language.text(title))
            .font(APEXFont.body(13, weight: .bold))
            .foregroundStyle(APEXColor.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var equipment: some View {
        VStack(spacing: 9) {
            selectRow(
                label: language.text("No equipment"),
                selected: input.equipment.isEmpty
            ) { input.equipment.removeAll() }
            ForEach(Array(TrainingInduction.equipmentCatalog(offeredWith: input.equipment).enumerated()), id: \.element.id) { position, option in
                selectRow(
                    label: language.text(option.label),
                    selected: input.equipment.contains(option.id),
                    index: position
                ) {
                    if let index = input.equipment.firstIndex(of: option.id) {
                        input.equipment.remove(at: index)
                    } else {
                        input.equipment.append(option.id)
                    }
                }
            }
        }
    }

    private var sessions: some View {
        VStack(spacing: 9) {
            ForEach(Array((2...7).enumerated()), id: \.element) { position, count in
                selectRow(
                    label: language.format("%d days a week", count),
                    selected: input.sessionsPerWeek == count,
                    index: position
                ) {
                    input.sessionsPerWeek = count
                    if TrainingInduction.highFrequencyAdvisory(for: count) != nil {
                        pendingHighFrequencyDays = count
                    }
                }
                .accessibilityIdentifier("induction-sessions-\(count)")
            }
        }
    }

    private var duration: some View {
        VStack(spacing: 9) {
            ForEach(Array(TrainingInduction.supportedPlanWeeks.enumerated()), id: \.element) { position, weeks in
                selectRow(
                    label: weeks == 26 ? language.text("6 months") : language.format("%d weeks", weeks),
                    selected: input.planWeeks == weeks,
                    index: position
                ) {
                    input.planWeeks = weeks
                }
                .accessibilityIdentifier("induction-duration-\(weeks)")
            }
        }
    }

    private var health: some View {
        VStack(spacing: 9) {
            toggleRow(
                label: language.text("I have had an operation in the last six months"),
                isOn: $input.recentOperation,
                onChange: { safetyAcknowledged = true }
            )
            toggleRow(
                label: language.text("I have ongoing lower-back pain"),
                isOn: $input.chronicLowerBackPain,
                onChange: { safetyAcknowledged = true }
            )
            toggleRow(
                label: language.text("Exercise has caused chest pain, faintness or unusual breathlessness"),
                isOn: $input.acuteSymptoms,
                onChange: { safetyAcknowledged = true }
            )
            Text(language.text("Any joints currently sore?"))
                .font(APEXFont.body(13, weight: .semibold))
                .padding(.top, 6)
            Text(language.format(TrainingInduction.soreJointSetupNote, TrainingInduction.cautiousSessionCap))
                .font(APEXFont.body(11, weight: .medium))
                .foregroundStyle(APEXColor.secondaryInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(["knee", "shoulder", "elbow", "hip", "ankle", "wrist"].enumerated()), id: \.element) { position, area in
                selectRow(
                    label: language.text(area.capitalized),
                    selected: input.painAreas.contains(area),
                    index: position + 2
                ) {
                    safetyAcknowledged = true
                    if let index = input.painAreas.firstIndex(of: area) {
                        input.painAreas.remove(at: index)
                    } else {
                        input.painAreas.append(area)
                    }
                }
            }
            selectRow(
                label: language.text("None"),
                selected: safetyAcknowledged && !input.hasHealthConcerns,
                index: 8
            ) {
                safetyAcknowledged = true
                input.clearHealthConcerns()
            }
            .accessibilityIdentifier("induction-health-none")
            .id("induction-safety-answer")
        }
    }

    // MARK: - Rows

    private func selectRow(
        label: String,
        selected: Bool,
        index: Int = 0,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            /* A small haptic on every answer. It is the cheapest thing that
               makes a form feel like a device rather than a web page. */
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            action()
        } label: {
            HStack {
                // A long word takes a smaller size instead of breaking.
                ViewThatFits(in: .horizontal) {
                    ForEach([CGFloat.infinity, 40, 32, 23], id: \.self) { cap in
                        WholeWordText(text: label)
                            .font(APEXFont.body(15, weight: selected ? .bold : .regular, cap: cap))
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(selected ? APEXColor.violet : APEXColor.secondaryInk.opacity(0.4))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? AnyShapeStyle(APEXColor.violet.opacity(0.14))
                                   : AnyShapeStyle(.ultraThinMaterial.opacity(0.95)))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(
                        selected ? APEXColor.violet.opacity(0.55) : .white.opacity(0.85),
                        lineWidth: selected ? 1.5 : 1
                    )
            )
            .shadow(
                color: selected ? APEXColor.violet.opacity(0.22) : .black.opacity(0.05),
                radius: selected ? 16 : 9,
                y: selected ? 7 : 4
            )
            .scaleEffect(selected ? 1.015 : 1)
        }
        .buttonStyle(PressShrink())
        .animation(.spring(response: 0.34, dampingFraction: 0.7), value: selected)
        .rise(shown, delay: 0.14 + Double(index) * 0.035)
        /* Each card drifts on its own phase, so the list breathes instead of
           sitting flat on the glass. */
        .floating(index: index, active: !reduceMotion)
    }

    private func toggleRow(
        label: String,
        isOn: Binding<Bool>,
        onChange: @escaping () -> Void = {}
    ) -> some View {
        Toggle(isOn: isOn) {
            Text(label)
                .font(APEXFont.body(15, cap: 31))
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(APEXColor.violet)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        .onChange(of: isOn.wrappedValue) { _, _ in onChange() }
    }
}

private enum BaselineField: String, Hashable, CaseIterable {
    case weight, height
}

private enum OnboardingLegalDocument: String, Identifiable {
    case terms, privacy
    var id: String { rawValue }
}

private struct OnboardingLegalDocumentView: View {
    let document: OnboardingLegalDocument
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ViewThatFits(in: .horizontal) {
                        Label { name } icon: { symbol }
                            .font(APEXFont.display(27))
                        VStack(alignment: .leading, spacing: 8) { symbol; name }
                            .font(APEXFont.display(27, cap: 30))
                    }
                    .foregroundStyle(APEXColor.ink)

                    Text(language.text("Effective 27 August 2026 · Beta edition"))
                        .font(APEXFont.mono(11))
                        .foregroundStyle(APEXColor.secondaryInk)

                    ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                        GlassCard(radius: 22, padding: 17) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(language.text(section.title))
                                    .font(APEXFont.body(16, weight: .bold, cap: 38))
                                Text(language.text(section.body))
                                    .font(APEXFont.body(13))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if document == .privacy,
                       let url = URL(string: "https://www.edoeb.admin.ch/en/duty-to-provide-information") {
                        Link(destination: url) {
                            Label(language.text("Swiss FDPIC transparency guidance"), systemImage: "arrow.up.right.square")
                                .font(APEXFont.body(13, weight: .bold))
                        }
                    }
                }
                .padding(22)
            }
            .background(AuroraField(animated: false).ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(language.text("Done")) { dismiss() }
                        .font(APEXFont.body(15, weight: .bold))
                }
            }
        }
    }

    private var symbol: Image {
        Image(systemName: document == .terms ? "doc.text.fill" : "lock.shield.fill")
    }

    private var name: some View {
        WholeWordText(text: language.text(document == .terms ? "Terms of Use" : "Privacy Policy"))
    }

    private var sections: [(title: String, body: String)] {
        switch document {
        case .terms:
            [
                ("What FITR MAX is", "FITR MAX is a fitness and nutrition planning tool. It is not medical diagnosis or emergency care, and it does not replace advice from a qualified clinician."),
                ("Safe use", "Use honest inputs, follow exercise setup and stop rules, and stop immediately for sharp, escalating or unusual symptoms. Contact emergency services when symptoms may be urgent."),
                ("Food and nutrition data", "Nutrition values may come from product labels, public food-composition datasets, barcode providers or foods you create. Coverage and methods vary. FITR MAX preserves unavailable and trace values instead of turning them into zero. Check the current package label when exact product values matter."),
                ("Your account", "Keep sign-in details secure. You are responsible for entries and edits made through your account. Beta features may change as reliability and safety improve."),
                ("Availability and law", "FITR MAX aims to preserve and sync your records but cannot promise uninterrupted beta availability. Swiss law applies, without limiting mandatory consumer rights where you live."),
            ]
        case .privacy:
            [
                ("What is collected", "Account identifiers plus the body, nutrition, hydration, activity and training facts you choose to enter. Apple Health is accessed only after its separate system permission."),
                ("Why it is used", "To calculate your targets, generate and adapt plans, show progress, sync your account and protect the service. Data is not sold or used for third-party advertising."),
                ("Who helps operate FITR MAX", "Contracted infrastructure providers may process only the data needed for authentication, storage, sync and purchases. Processing outside Switzerland must use applicable safeguards."),
                ("Your control", "You can correct entries, revoke Apple Health access, export records and request account deletion. Withdrawing consent stops future optional processing but cannot undo processing already required to deliver your request."),
                ("Privacy by default", "Only data needed for the feature is requested. Optional permissions remain off until you choose them, and health or fitness data is never made a public profile by default."),
            ]
        }
    }
}

/// A native vector illustration keeps every question immediately legible,
/// scales cleanly for Dynamic Type, and avoids the synthetic-photo look that
/// does not belong in the product's editorial language.
private struct InductionIllustration: View {
    let step: Int

    private var symbols: (primary: String, secondary: String) {
        switch step {
        case 0: ("lock.shield.fill", "hand.raised.fill")
        case 1: ("figure.stand", "heart.text.square.fill")
        case 2: ("scope", "figure.run")
        case 3: ("clock.arrow.circlepath", "figure.walk")
        case 4: ("waveform.path.ecg", "figure.run")
        case 5: ("dumbbell.fill", "house.fill")
        case 6: ("cross.case.fill", "figure.arms.open")
        default: ("map.fill", "sparkles")
        }
    }

    private var accent: Color {
        switch step {
        case 0, 2, 7: APEXColor.violet
        case 1, 3, 6: APEXColor.cyan
        case 4: APEXColor.green
        default: APEXColor.amberDeep
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(.ultraThinMaterial)

            Circle()
                .fill(accent.opacity(0.16))
                .frame(width: 164, height: 164)
                .offset(x: -88, y: 35)
                .blur(radius: 2)

            Circle()
                .fill(APEXColor.teal.opacity(0.15))
                .frame(width: 136, height: 136)
                .offset(x: 112, y: -43)
                .blur(radius: 3)

            HStack(spacing: 26) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.76))
                        .frame(width: 92, height: 92)
                        .shadow(color: accent.opacity(0.18), radius: 20, y: 9)
                    Image(systemName: symbols.primary)
                        .font(.system(size: 42, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(accent)

                    if step == 8 {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 9, height: 9)
                            .shadow(color: .red.opacity(0.65), radius: 7)
                            .offset(x: 20, y: -4)
                        Circle()
                            .fill(Color.red)
                            .frame(width: 9, height: 9)
                            .shadow(color: .red.opacity(0.65), radius: 7)
                            .offset(x: -11, y: 29)
                    }
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.white.opacity(0.68))
                        .frame(width: 72, height: 72)
                    Image(systemName: symbols.secondary)
                        .font(.system(size: 29, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(APEXColor.violet)
                }
                .rotationEffect(.degrees(-6))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 136, maxHeight: 136)
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Color.white.opacity(0.82), lineWidth: 1)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}
