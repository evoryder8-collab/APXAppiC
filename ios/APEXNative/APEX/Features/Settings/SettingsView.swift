import SwiftUI

enum ProfileIdentityPresentation {
    static func showsPersona(displayName: String, personaName: String) -> Bool {
        normalized(displayName) != normalized(personaName)
    }

    private static func normalized(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
    }
}

struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showsWaterAccessHelp = false
    @State private var isRequestingWaterAccess = false
    @State private var reminders = NudgeCenter.shared
    @State private var reminderPermissionRead = false
    /// The person switched reminders on and iOS said no. Nothing is stored for that.
    @State private var remindersRefused = false
    @State private var isAskingForReminders = false
    @State private var previewRole: DeveloperSandboxRole?
    @Environment(AppSession.self) private var session
    @State private var health = HealthKitManager.shared
    @State private var language = LanguageState.shared
    @State private var showAccessRecovery = false
    @State private var showLogout = false
    @State private var showFoodDataAcknowledgements = false
    @State private var showMealPlanSources = false
    @State private var showGuide = false
    @State private var pendingNewbieMode = false
    @State private var confirmRestorePlan = false
    @State private var timeZoneDraft = ""
    @State private var measuredBMRDraft = ""
    @State private var measuredBMRStatus = ""
    @State private var measuredBMRStatusIsError = false
    @State private var nameDraft = ""
    @State private var nameIsRefused = false
    @FocusState private var nameFocused: Bool

    private var settings: UserSettings? { session.data.settings }
    private var profile: Profile? { session.profile }

    var body: some View {
        ScrollView {
            // Not lazy: with guessed card heights the page jumped away from the row under the finger.
            VStack(spacing: 18) {
                APEXTopBar(profile: profile)
                pageHeader
                identityCard
                guideCard
                if session.isDeveloperSandbox {
                    membershipCard
                }
                    if session.canOpenDeveloperSandbox { developerModeCard }
                simpleModeCard
                daylineCard
                recoveryCard
                bodyProfileCard
                workoutLoggingCard
                playerCard
                if session.coachClientPolicy.canRebuildFitnessPlan {
                    addOnCard
                }
                    if session.isDeveloperSandbox {
                        DeveloperSandboxNotice()
                    } else {
                        membershipCard
                        healthCard
                    }
                if session.coachClientPolicy.coachPlanReadOnly, session.coachContext.currentPlan != nil {
                    Button(language.text("Previous coach plan")) { session.openPortalDestination(.coachPlan) }
                }
                legalCard
                    if !session.isDeveloperSandbox { accountCard }
                versionLine
            }
            .padding(18)
            .padding(.bottom, 30)
.dockClearance()
        }
        .navigationTitle(language.text(.settings))
        .navigationBarTitleDisplayMode(.inline)
        .task { await health.refreshWaterWriteState() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !session.isDeveloperSandbox else { return }
            // Permission changes are local; do not wait for a network refresh.
            Task { await readReminderPermission() }
            Task {
                await health.refreshWaterWriteState()
                if health.waterWriteState == .authorized { showsWaterAccessHelp = false }
            }
        }
        .sheet(isPresented: $showsWaterAccessHelp) { HealthWaterAccessHelpView() }
        .task { await readReminderPermission() }
        .task(id: profile?.userID) {
            timeZoneDraft = addonString("time_zone", default: TimeZone.current.identifier)
            measuredBMRDraft = profile
                .flatMap { RestingEnergyPolicy.resolved(profile: $0, settings: settings) }
                .map { String(Int($0.rounded())) } ?? ""
            measuredBMRStatus = ""
            measuredBMRStatusIsError = false
            showStoredName()
        }
        .onChange(of: profile?.displayName) { if !nameFocused { showStoredName() } }
        .confirmationDialog(language.text(.logoutWarning), isPresented: $showLogout, titleVisibility: .visible) {
            Button(language.text(.yesLogout), role: .destructive) { Task { await session.signOut() } }
            Button(language.text(.cancel), role: .cancel) {}
        }
        .sheet(isPresented: $showFoodDataAcknowledgements, content: FoodDataAcknowledgementsView.init)
        .fullScreenCover(item: $previewRole) { role in
            DeveloperSandboxView(role: role, owner: session) { previewRole = nil }
        }
    }

    private var developerModeCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("Developer Mode")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(language.text("UI Mode")).font(APEXFont.display(22))
                Text(language.text("Explore with disposable sample data. Your account, purchases and Apple Health stay unchanged."))
                    .font(.footnote).foregroundStyle(.secondary)
                Menu {
                    Button(language.text("My account")) { previewRole = nil }
                    ForEach(DeveloperSandboxRole.allCases) { role in
                        Button(language.text(role.titleKey)) { previewRole = role }
                            .accessibilityIdentifier("developer-mode-\(role.rawValue)")
                    }
                } label: {
                    Label(language.text("My account") + " — " + (profile?.shownName ?? ""), systemImage: "chevron.up.chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 10)
                }
                .accessibilityIdentifier("developer-mode-selector")
            }
        }
    }

    /// What this account is entitled to, in plain words, with a truthful route
    /// to re-check server-owned access in the beta build.
    private var membershipCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("Membership"))
                    .font(APEXFont.body(17, weight: .bold, cap: 44))
                Text(membershipStatus)
                    .font(APEXFont.body(13))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                if session.interfaceAccess == .locked || session.interfaceAccess == .updateRequired {
                    Button(language.shortText("Review access")) { showAccessRecovery = true }
                        .font(APEXFont.body(14, weight: .bold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $showAccessRecovery) {
            AccessRecoveryView { showAccessRecovery = false }
        }
    }

    private var membershipStatus: String {
        if session.developerSandboxRole == .trial {
            return language.text("Trial preview. No subscription or payment is created.")
        }
        return switch session.interfaceAccess {
        case .founding:
            language.text("Founding account. Full access, permanently, with nothing to pay.")
        case .beta:
            language.text("Early access is active.")
        case .subscribed(let tier):
            language.format("Subscribed to %@.", language.text(tier == .premium ? "Premium" : "Coach"))
        case .testFlight:
            language.text("TestFlight access is active through 31 December 2027.")
        case .sponsored:
            language.text("Access provided by your coach.")
        case .updateRequired:
            language.text("Update FITR MAX to continue.")
        case .locked:
            language.text("Access is not available for this account.")
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(language.text(.settings)).font(APEXFont.display(38))
            Text(language.text("Profile, targets and preferences"))
                .font(APEXFont.body(15, weight: .medium))
                .foregroundStyle(APEXColor.secondaryInk)
            Capsule().fill(APEXColor.violet.gradient).frame(width: 64, height: 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var identityCard: some View {
        let displayName = profile?.displayName ?? "FITR MAX"
        let personaName = profile?.persona.displayName ?? "FITR MAX"
        let metrics = targetMetrics
        return GlassCard(radius: 31, padding: 21) {
            VStack(alignment: .leading, spacing: 17) {
                StackingRow(alignment: .top, spacing: 14) {
                    ProfileAvatarPicker().id(profile?.userID)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(language.text("ACTIVE IDENTITY"))
                            .font(APEXFont.mono(10)).tracking(2)
                            .foregroundStyle(APEXColor.secondaryInk)
                        Text(profile?.shownName ?? "FITR MAX")
                            .font(APEXFont.display(26))
                            .lineLimit(1)
                            .allowsTightening(true)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("settings-active-identity-name")
                        if !session.isDeveloperSandbox, let profile,
                           ProfileIntegrityPolicy.authorizedProtocol(for: profile) != nil,
                           ProfileIdentityPresentation.showsPersona(
                            displayName: displayName,
                            personaName: personaName
                        ) {
                            Text(personaName.uppercased(with: language.language.locale))
                                .font(APEXFont.mono(9))
                                .tracking(1.1)
                                .foregroundStyle(APEXColor.violet)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .overlay(Capsule().stroke(APEXColor.violet.opacity(0.3)))
                                .padding(.top, 2)
                                .accessibilityIdentifier("settings-active-identity-persona")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(language.text(profile?.profileNote ?? "Your private performance system."))
                    .font(APEXFont.body(14, weight: .medium, cap: 38))
                    .foregroundStyle(APEXColor.secondaryInk).lineSpacing(4)
                nameField
                ViewThatFits(in: .horizontal) {
                    metricRow(metrics)
                    VStack(spacing: 12) { metricRow(metrics.prefix(2)); metricRow(metrics.suffix(2)) }
                    VStack(spacing: 12) { ForEach(metrics, id: \.title) { identityMetric($0.title, $0.value) } }
                }
            }
        }
    }

    /// Today's targets as Nutrition shows them.
    private var targetMetrics: [(title: String, value: String?)] {
        let targets = session.data.nutritionTargets(on: session.data.accountDay()).flatMap { $0.isPublishable ? $0 : nil }
        return [
            ("KCAL", targets.map { language.format("%d", $0.targetCalories) }),
            ("PROTEIN", targets.map { language.format("%d g", $0.proteinG) }),
            ("FAT", targets.map { language.format("%d g", $0.fatG) }),
            ("CARBS", targets.map { language.format("%d g", $0.carbsG) }),
        ]
    }

    private func metricRow(_ metrics: some RandomAccessCollection<(title: String, value: String?)>) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(metrics), id: \.title) { identityMetric($0.title, $0.value) }
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(language.text("Name")).font(APEXFont.display(16))
            TextField(profile?.shownName ?? "", text: $nameDraft)
                .textContentType(.name)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($nameFocused)
                .font(APEXFont.body(15, weight: .semibold))
                .padding(13)
                .background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .contentShape(Rectangle()).onTapGesture { nameFocused = true }
                .accessibilityLabel(language.text("Name"))
                .accessibilityIdentifier("settings-name")
                .onChange(of: nameFocused) { _, editing in if !editing { saveName() } }
                .onDisappear(perform: saveName)
            if nameIsRefused {
                Label(language.text("Use 1 to 40 characters for your name."), systemImage: "exclamationmark.triangle.fill")
                    .font(APEXFont.body(11, weight: .semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func showStoredName() {
        nameDraft = profile.map { $0.hasDefaultName ? "" : $0.displayName } ?? ""
        nameIsRefused = false
    }

    private func saveName() {
        guard let profile else { return }
        let typed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed == profile.displayName || (typed.isEmpty && profile.hasDefaultName) { return showStoredName() }
        let name = Profile.acceptedName(typed)
        nameIsRefused = name == nil
        guard let name else { return }
        mutateProfile { $0.displayName = name }
    }

    private var simpleModeCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 17) {
                sectionTitle("Simple Mode", subtitle: "Choose exactly what stays visible on your distraction-free home screen.")
                settingGroup(title: "Interface mode", subtitle: "Clean hides optional guidance. Detailed keeps the extra context visible.", tint: APEXColor.violet) {
                    choiceRow(options: [("Clean", "clean"), ("Detailed", "detailed")], selected: addonString("interface_mode", default: "clean")) {
                        setAddon("interface_mode", .string($0))
                    }
                }
                settingGroup(title: "Weight unit", subtitle: "For your body weight. Loads in workouts stay in kilograms.", tint: APEXColor.cyan) {
                    choiceRow(options: [("Kilograms (kg)", "kg"), ("Pounds (lb)", "lb")], selected: addonString("weight_unit", default: "kg")) {
                        setAddon("weight_unit", .string($0))
                    }
                }
                VStack(spacing: 0) {
                    simpleToggle("Show the Next card", key: "simple_show_next_card", default: true)
                    if addonBool("simple_show_next_card", default: true) {
                        Divider(); simpleToggle("Offer water in the Next card", key: "simple_next_card_water", default: true)
                    }
                    if session.mealPlan?.plan?.batches?.isEmpty == false {
                        Divider(); simpleToggle("Show my boxes", key: "simple_show_boxes", default: true)
                    }
                    // ADHD mode hides these three, so their switches would do nothing.
                    if !addonBool("adhd_mode", default: false) {
                        if session.coachClientPolicy.canUseOrbit {
                            Divider(); simpleToggle("Show FITR MAX Orbit shortcut", key: "simple_show_orbit", default: true)
                        }
                        Divider(); simpleToggle("Show Body Index shortcut", key: "simple_show_body_index", default: true)
                        Divider(); simpleToggle("Show guided workout card", key: "simple_show_guided_plan", default: true)
                    }
                }
                settingGroup(title: "ADHD mode", subtitle: "Only the Next card, nutrition, the four quick tiles and your workout stay visible. Everything else is hidden from Simple Mode.", tint: APEXColor.violet) {
                    Toggle(language.text("ADHD mode"), isOn: addonBinding("adhd_mode", default: false))
                        .labelsHidden().tint(APEXColor.teal)
                        .accessibilityIdentifier("settings-adhd-mode")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    private var daylineCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 17) {
                sectionTitle("Meal Dayline", subtitle: "Control the clock, spacing and Food Memory shared with the web app.")
                settingGroup(title: "Meal dayline timezone", subtitle: "Controls the live clock, meal positions and pre-workout timing analysis.", tint: APEXColor.green) {
                    VStack(spacing: 10) {
                        TextField("Europe/Zurich", text: $timeZoneDraft)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .font(APEXFont.mono(13, cap: 24)).padding(13)
                            .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .tapFocusesField()
                        StackingRow(from: .xxxLarge) {
                            Button(language.text("Use device timezone")) {
                                timeZoneDraft = TimeZone.current.identifier
                                setAddon("time_zone", .string(timeZoneDraft))
                            }.buttonStyle(.bordered)
                            Button(language.text("Set timezone")) {
                                let valid = TimeZone(identifier: timeZoneDraft) != nil ? timeZoneDraft : TimeZone.current.identifier
                                timeZoneDraft = valid
                                setAddon("time_zone", .string(valid))
                            }.buttonStyle(.borderedProminent).tint(APEXColor.teal)
                        }
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    }
                }
                settingGroup(title: "Dayline spacing", subtitle: "Choose the vertical space between hours.", tint: APEXColor.cyan) {
                    choiceRow(options: [("Compact", "compact"), ("Medium", "medium"), ("Long", "long")], selected: addonString("meal_dayline_density", default: "medium")) {
                        setAddon("meal_dayline_density", .string($0))
                    }
                }
                settingGroup(
                    title: "Camera & comparison",
                    subtitle: "Choose what appears on exported progress comparisons.",
                    tint: APEXColor.violet
                ) {
                    VStack(alignment: .leading, spacing: 13) {
                        settingToggle(
                            "Allow front camera for food scanning",
                            subtitle: "Off keeps every new scan on the rear camera. Turn this on only when you need a camera switch.",
                            value: addonBool("allow_front_camera_scanning", default: false)
                        ) { setAddon("allow_front_camera_scanning", .bool($0)) }

                        if let guide = URL(string: "https://evoryder8-collab.github.io/APXAppiC/report-guide.html") {
                            Link(destination: guide) {
                                Label(language.text("Avatar report FAQ"), systemImage: "questionmark.circle")
                                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                            }
                        }
                        if session.coachClientPolicy.canViewVisualProgress {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(language.text("Comparison export stats"))
                                    .font(APEXFont.body(12, weight: .bold, cap: 33))
                                    .foregroundStyle(APEXColor.ink)
                                choiceRow(
                                    options: [("Minimal", "minimal"), ("Detailed", "detailed")],
                                    selected: addonString("comparison_export_mode", default: "detailed")
                                ) {
                                    setAddon("comparison_export_mode", .string($0))
                                }
                                Text(addonString("comparison_export_mode", default: "detailed") == "minimal"
                                     ? language.text("Minimal exports show only FITR MAX, Before/After, and each photo's date and time.")
                                     : language.text("Detailed exports add the days between the photos and what you did in that time: weight lifted, strength gained, distance, sets, reps and water."))
                                    .font(APEXFont.body(9))
                                    .foregroundStyle(APEXColor.secondaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                /* Detected from the device, never asked. The override is here
                   for what detection cannot see: someone who moved and kept
                   their old App Store country, or who shops across a border. */
                settingGroup(
                    title: "Food region",
                    subtitle: language.format(
                        "Detected: %@. Sets units, energy display and which products rank first.",
                        language.text(FoodRegion.detected().title)
                    ),
                    tint: APEXColor.violet
                ) {
                    choiceRow(
                        options: FoodRegion.allCases.map { (language.text($0.title), $0.rawValue) },
                        selected: FoodRegion.resolved(settings).rawValue
                    ) {
                        setAddon("food_region", .string($0))
                    }
                }
                settingGroup(title: "Meal-specific food memory", subtitle: "Daily prioritizes recent foods. Weekly prioritizes the same weekday.", tint: APEXColor.amber) {
                    choiceRow(options: [("Daily", "daily"), ("Weekly", "weekly")], selected: addonString("meal_memory_mode", default: "daily")) {
                        setAddon("meal_memory_mode", .string($0))
                    }
                }
                settingGroup(title: "Meal movement step", subtitle: "The meal-finished time snaps to this step and syncs to your account.", tint: APEXColor.cyan) {
                    choiceRow(
                        options: [("5 min", "5"), ("15 min", "15"), ("30 min", "30"), ("1 hour", "60")],
                        selected: String(Int(settings?.addons["meal_timeline_snap_minutes"]?.numberValue ?? 30))
                    ) { setAddon("meal_timeline_snap_minutes", .number(Double($0) ?? 30)) }
                }
                settingToggle("Adapt late post-workout meals to dinner", subtitle: "After 19:00, use your complete dinner foods instead of a snack-only list.", value: addonBool("adaptive_post_workout_dinner", default: true)) {
                    setAddon("adaptive_post_workout_dinner", .bool($0))
                }
                settingGroup(title: "Meal blocks", subtitle: "Choose the meals that define daily completion and their usual times.", tint: APEXColor.amber) {
                    // All rows alike: "Mittagessen" has no room beside its buttons, "Snack" has.
                    ViewThatFits(in: .horizontal) {
                        mealBlockRows(AnyLayout(HStackLayout(spacing: 10)))
                        mealBlockRows(AnyLayout(VStackLayout(alignment: .leading, spacing: 10)))
                    }
                }
            }
        }
    }

    private func mealBlockRows(_ layout: AnyLayout) -> some View {
        VStack(spacing: 9) {
            ForEach(mealBlocks, id: \.id) { block in
                layout {
                    HStack(spacing: 10) {
                        Button { updateMealBlock(block.id, enabled: !block.enabled) } label: {
                            Image(systemName: block.enabled ? "checkmark.square.fill" : "square")
                                .foregroundStyle(block.enabled ? APEXColor.amber : APEXColor.secondaryInk)
                        }.buttonStyle(.plain)
                        .accessibilityLabel(language.text(block.label))
                        .accessibilityAddTraits(block.enabled ? .isSelected : [])
                        WholeWordText(text: language.text(block.label)).font(APEXFont.body(13, weight: .bold, cap: 29))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 10) {
                        Button { moveMealBlock(block.id, minutes: -15) } label: { MinusSymbol() }.buttonStyle(.bordered)
                            .accessibilityLabel(language.stepLabel(block.label, up: false))
                        Text(block.time).font(APEXFont.mono(12, cap: 28)).fixedSize().frame(minWidth: 52)
                        Button { moveMealBlock(block.id, minutes: 15) } label: { Image(systemName: "plus") }.buttonStyle(.bordered)
                            .accessibilityLabel(language.stepLabel(block.label, up: true))
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2) // the time keeps one line between its buttons
                }
                .padding(11)
                .background(.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
        }
    }

    private var workoutLoggingCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Reps in reserve", subtitle: nil)
                Toggle(isOn: Binding(
                    get: { session.defaultRIRZeroEnabled },
                    set: { enabled in mutateSettings { $0.defaultRIRZeroEnabled = enabled } }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("I usually train to failure"))
                            .font(APEXFont.body(14, weight: .bold, cap: 29))
                        Text(language.text("Use 0 when I leave reps in reserve blank."))
                            .font(APEXFont.body(11, weight: .medium))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(APEXColor.teal)
                .accessibilityIdentifier("settings-default-rir-zero")
            }
        }
    }

    private var recoveryCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 17) {
                sectionTitle("Recovery data source", subtitle: "Apple Health sleep, HRV and resting heart rate import automatically. Earlier history keeps its source and is never reinterpreted.")
                choiceRow(options: [("Apple", "apple"), ("Other", "other")], selected: addonString("recovery_data_source", default: "apple")) {
                    setAddon("recovery_data_source", .string($0))
                }
                Text(language.text("Apple Health context is imported automatically. Choose Other to enter a 0 to 100 recovery score from any watch or app that does not publish one to HealthKit."))
                    .font(APEXFont.body(10, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)
                /* Switching this on shows a generated beginner block instead
                   of the established programme. Nothing is deleted, but it
                   looks exactly like loss, so it asks first. */
                if session.coachClientPolicy.canRebuildFitnessPlan {
                    settingToggle("I’m a newbie", subtitle: "Turn on the short induction in Transition and Main Phase.", value: addonBool("newbie_mode", default: false)) { enabled in
                        if enabled {
                            pendingNewbieMode = true
                        } else if !canRestoreOriginalProgramme {
                            // Without an original there is only the generated week to lose, so it stays.
                            setAddon("newbie_mode", .bool(false))
                        } else {
                            confirmRestorePlan = true
                        }
                    }
                    .disabled(session.isBusy)

                    if canRestoreOriginalProgramme {
                        Button {
                            confirmRestorePlan = true
                        } label: {
                            Text(language.text("Restore my original programme"))
                                .font(APEXFont.body(14, weight: .bold, cap: 38))
                                .foregroundStyle(APEXColor.green)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(APEXColor.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 15))
                        }
                        .buttonStyle(.plain)
                        .disabled(session.isBusy)
                    }
                }
            }
        }
        .alert(language.text("Turn on starter mode?"), isPresented: $pendingNewbieMode) {
            Button(language.text("Cancel"), role: .cancel) {}
            Button(language.text("Continue")) { setAddon("newbie_mode", .bool(true)) }
        } message: {
            Text(language.text("Starter mode shows a generated beginner block instead of your current programme. Your programme is kept and returns when you switch this off."))
        }
        .alert(language.text("Restore your original programme?"), isPresented: $confirmRestorePlan) {
            Button(language.text("Cancel"), role: .cancel) {}
            Button(language.text("Restore")) {
                guard let operation = session.accountOperationLease() else { return }
                Task { await session.restoreOriginalProgramme(operation: operation) }
            }
            .disabled(session.isBusy)
        } message: {
            Text(language.text("This clears the generated starter plan and brings your own programme back into every calendar."))
        }
    }

    private var canRestoreOriginalProgramme: Bool {
        TrainingInduction.canRestoreOriginalProgramme(in: session.data)
    }

    private var bodyProfileCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 17) {
                sectionTitle("Body profile", subtitle: language.format("Age %d, computed from your birthdate. Never hardcoded.", profile?.age ?? 0))
                // The one bodyweight every target reads. Changing it here is today's weigh-in too.
                let bodyweight = session.data.weighedProfile()?.weightKG ?? 0
                let unit = WeightUnit.current(session.data.settings)
                profileStepper("Weight", value: unit.shownValue(fromKilograms: bodyweight), unit: unit.suffix, step: unit == .pounds ? 1 : 0.5) { delta in
                    stepBodyweight(by: unit.kilograms(fromValue: delta))
                }
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    Text(language.text("Body fat"))
                        .font(APEXFont.display(17))
                    Text(language.text("A self-estimate stays visible but does not replace the standard energy formula."))
                        .font(APEXFont.body(11, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                    if let bodyFatPercent = profile?.bodyFatPercent {
                        profileStepper("Body fat", value: bodyFatPercent, unit: "%", step: 0.5) { delta in
                            mutateProfile {
                                let current = $0.bodyFatPercent ?? 20
                                $0.bodyFatPercent = min(70, max(2, current + delta))
                                $0.bodyFatSource = .selfEstimate
                                $0.bodyFatMeasuredAt = nil
                            }
                        }
                        Button(language.text("Remove"), role: .destructive) {
                            mutateProfile {
                                $0.bodyFatPercent = nil
                                $0.bodyFatSource = nil
                                $0.bodyFatMeasuredAt = nil
                            }
                        }
                        .frame(minHeight: 44)
                    } else {
                        Button(language.text("Add")) {
                            mutateProfile {
                                $0.bodyFatPercent = 20
                                $0.bodyFatSource = .selfEstimate
                                $0.bodyFatMeasuredAt = nil
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(APEXColor.violet)
                        .frame(minHeight: 44)
                    }
                }
                Divider()
                profileStepper("Height", value: profile?.heightCM ?? 0, unit: "cm", step: 1) { delta in
                    mutateProfile { $0.heightCM = min(240, max(100, $0.heightCM + delta)) }
                }
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    Text(language.text("Measured BMR (optional)")).font(APEXFont.display(17))
                    Text(language.text("Use resting energy measured by indirect calorimetry. DEXA body-fat data already informs the estimate. Clear it to return to the calculated formula."))
                        .font(APEXFont.body(11, weight: .medium, cap: 28)).foregroundStyle(APEXColor.secondaryInk)
                    StackingRow(from: .xxxLarge) {
                        HStack {
                            TextField("1559", text: $measuredBMRDraft)
                                .keyboardType(.numberPad).font(APEXFont.mono(16)).multilineTextAlignment(.trailing)
                                .padding(13).background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                                .tapFocusesField()
                            Text("kcal").font(APEXFont.mono(11)).fixedSize()
                        }
                        StackingRow {
                            Button(language.text("Save")) {
                                saveMeasuredBMR()
                            }.buttonStyle(.borderedProminent).tint(APEXColor.violet)
                            if hasStoredRestingEnergy {
                                Button(language.text("Clear"), role: .destructive) {
                                    clearMeasuredBMR()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    if measuredBMRStatus.isEmpty == false {
                        Label(
                            language.text(measuredBMRStatus),
                            systemImage: measuredBMRStatusIsError
                                ? "exclamationmark.triangle.fill"
                                : "checkmark.circle.fill"
                        )
                            .font(APEXFont.body(11, weight: .semibold))
                            .foregroundStyle(measuredBMRStatusIsError ? Color.red : APEXColor.green)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                StoredDateRow(title: "Birthdate", kind: .birthdate, stored: profile?.birthdate ?? "", identifier: "settings-birthdate") { next in
                    mutateProfile { $0.birthdate = next }
                }
                .font(APEXFont.display(16))
                StoredDateRow(title: "Default training time", kind: .clockTime, stored: profile?.trainingTime ?? "19:00", identifier: "settings-training-time") { next in
                    mutateProfile { $0.trainingTime = next }
                }
                .font(APEXFont.display(16))
            }
        }
    }

    private var playerCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 3) {
                sectionTitle("Player", subtitle: nil)
                settingsToggle("Voice announcements", icon: "waveform", value: settings?.voiceOn ?? true) { next in
                    mutateSettings { $0.voiceOn = next }
                }
                Divider()
                settingsToggle("Cadence ticks", icon: "metronome", value: settings?.ticksOn ?? true) { next in
                    mutateSettings { $0.ticksOn = next }
                }
                Divider()
                settingsToggle("Meal and supplement reminders", icon: "bell", value: reminderDelivery == .on, onChange: setMealReminders)
                reminderStatus
            }
        }
    }

    private var reminderDelivery: MealReminders.Delivery {
        let wanted = settings?.notificationsOn ?? false
        if session.isDeveloperSandbox { return wanted ? .on : .off }
        if remindersRefused { return .refused }
        // Until iOS has answered, what was agreed counts, or the switch would jump as the page opens.
        return MealReminders.delivery(
            wanted: wanted, agreedHere: reminders.mealRemindersAgreed, allowed: reminders.authorised || !reminderPermissionRead
        )
    }

    @ViewBuilder
    private var reminderStatus: some View {
        let delivery = reminderDelivery
        HStack(alignment: .top, spacing: 8) {
            // A busy iPhone can take its time to answer, and the switch only moves once it has.
            if isAskingForReminders { ProgressView().controlSize(.small) }
            if delivery == .refused {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            }
            Text(language.text(delivery.explanation))
                .font(APEXFont.body(11, weight: .medium, cap: 24))
                .foregroundStyle(APEXColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("meal-reminders-status")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if delivery == .refused, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            Link(destination: url) {
                Label(language.text("Open Settings"), systemImage: "gear").frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .tint(APEXColor.violet)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.top, 8)
            .accessibilityIdentifier("meal-reminders-open-settings")
        }
    }

    private func setMealReminders(_ on: Bool) {
        guard let operation = session.accountOperationLease() else { return }
        isAskingForReminders = true
        Task {
            defer { isAskingForReminders = false }
            do {
                remindersRefused = try await session.setMealReminders(on, operation: operation) == false
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func readReminderPermission() async {
        guard !session.isDeveloperSandbox, let operation = session.accountOperationLease() else { return }
        await reminders.readPermission(ownerID: operation.ownerID)
        guard session.accountOperationIsCurrent(operation) else { return }
        reminderPermissionRead = true
        // The person switched it on, was sent to the phone's settings and comes back with the permission.
        if remindersRefused, reminders.authorised { setMealReminders(true) }
    }

    private var addOnCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 0) {
                sectionTitle("Main Phase add-on protocols", subtitle: "Off by default. They appear inside Main Phase sessions when on.").padding(.bottom, 8)
                settingsToggle("Endurance Phase 1", icon: "1.circle", value: addonBool("endurance1", default: false)) { setAddon("endurance1", .bool($0)) }
                Divider(); settingsToggle("Endurance Phase 2", icon: "2.circle", value: addonBool("endurance2", default: false)) { setAddon("endurance2", .bool($0)) }
                Divider(); settingsToggle("Endurance Phase 3", icon: "3.circle", value: addonBool("endurance3", default: false)) { setAddon("endurance3", .bool($0)) }
            }
        }
    }

    private var healthCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 13) {
                    Image(systemName: "heart.text.square.fill").font(.system(size: 31)).foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(language.text("Apple Health import")).font(APEXFont.display(22))
                        Text(language.text("Nutrition, water, weight, VO₂ max, resting heart rate and workouts feed the engine."))
                            .font(APEXFont.body(11, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                    }
                }
                Text(language.text("Anything logged manually in FITR MAX wins over imported values. Imports only add signal and never create decay."))
                    .font(APEXFont.body(11, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                Button {
                    guard let operation = session.accountOperationLease() else { return }
                    Task { _ = await session.connectHealth(operation: operation) }
                } label: {
                    if health.isSyncing { ProgressView().tint(.white) }
                    else {
                        Label(
                            language.text(
                                session.healthImportIsEnabledForCurrentAccount
                                    ? "Sync now" : "Connect Apple Health"
                            ),
                            systemImage: "heart.fill"
                        )
                    }
                }
                .buttonStyle(APEXPrimaryButtonStyle(color: .red))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                if let snapshot = health.lastSnapshot {
                    TileRow(spacing: 12) {
                        healthMetric("WATER", snapshot.dietaryWaterL, language.language.locale.litre)
                        healthMetric("STEPS", snapshot.steps, "")
                        healthMetric("ACTIVE", snapshot.activeEnergyKcal, "kcal")
                    }
                }
                if let state = health.waterWriteState { waterSharingStatus(state) }
                if let message = health.message,
                   message != HealthWaterWriteError.denied.localizedDescription {
                    Text(language.text(message)).font(APEXFont.body(11, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                }
            }
        }
    }

    @ViewBuilder
    private func waterSharingStatus(_ state: HealthWaterWriteState) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: state == .authorized ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(state == .authorized ? APEXColor.teal : .orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(language.text("Apple Health water sharing"))
                    .font(APEXFont.body(12, weight: .bold, cap: 30))
                Text(language.text(state.explanation))
                    .font(APEXFont.body(11, weight: .medium, cap: 24))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        if state.action != .none {
            Button {
                let operation = session.accountOperationLease()
                isRequestingWaterAccess = true
                Task {
                    defer { isRequestingWaterAccess = false }
                    await health.refreshWaterWriteState()
                    if health.waterWriteState?.action == .openHealth {
                        showsWaterAccessHelp = true
                        return
                    }
                    guard health.waterWriteState?.action == .requestPermission, let operation else { return }
                    await session.reconnectHealthWaterAccess(operation: operation)
                    guard session.accountOperationIsCurrent(operation) else { return }
                    showsWaterAccessHelp = health.waterWriteState == .denied
                }
            } label: {
                Label(language.text(state.actionTitle), systemImage: "drop.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(APEXColor.teal)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .disabled(isRequestingWaterAccess || health.isSyncing)
        }
    }

    private var accountCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text(language.text("Account")).font(APEXFont.display(22))
                Text(profile?.shownName ?? "FITR MAX").font(APEXFont.body(15, weight: .bold))
                Text(language.text("Manage sign-in and your personal records."))
                    .font(APEXFont.body(12, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                Button(role: .destructive) { showLogout = true } label: {
                    Label(language.text("Log out"), systemImage: "rectangle.portrait.and.arrow.right").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).tint(APEXColor.danger).dynamicTypeSize(...DynamicTypeSize.accessibility2)
                DeleteAccountButton()
            }
        }
    }

    private var guideCard: some View {
        let hasNew = profile.map { !Guide.of(language.language).new(for: $0.userID, defaults: session.defaults).isEmpty } ?? false
        return Button { showGuide = true } label: {
            GlassCard(radius: 31, padding: 20) {
                StackingRow(spacing: 12) {
                    Image(systemName: "lightbulb.fill")
                        .foregroundStyle(APEXColor.violet)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(language.text("How FITR MAX works"))
                                .font(APEXFont.display(20, cap: 34))
                            if hasNew { Circle().fill(APEXColor.violet).frame(width: 8, height: 8) }
                        }
                        Text(language.text("What the app does for you, and why. One short page each."))
                            .font(APEXFont.body(12, weight: .medium, cap: 29))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(APEXColor.secondaryInk)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(hasNew ? language.text("New") : "")
        .accessibilityIdentifier("settings-guide")
        .sheet(isPresented: $showGuide) { GuideView() }
    }

    private var legalCard: some View {
        GlassCard(radius: 31, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle(
                    "Legal & data",
                    subtitle: "Licensing, attribution and provenance stay here instead of cluttering individual nutrient rows."
                )
                sourceRow("Food data acknowledgements", "See where FITR MAX food data comes from and how it is adapted.") {
                    showFoodDataAcknowledgements = true
                }
                .accessibilityIdentifier("settings-food-data-acknowledgements")
                sourceRow("Where the numbers come from", "The foods of the meal plan") { showMealPlanSources = true }
                    .accessibilityIdentifier("settings-meal-plan-sources")
                    .sheet(isPresented: $showMealPlanSources) { MealPlanSourcesView() }
            }
        }
    }

    private func sourceRow(_ title: String, _ detail: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            StackingRow(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(APEXColor.violet)
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text(title))
                        .font(APEXFont.body(14, weight: .bold, cap: 32))
                    Text(language.text(detail))
                        .font(APEXFont.body(11))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
                Image(systemName: "chevron.right")
                    .foregroundStyle(APEXColor.secondaryInk)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Written as TestFlight writes it, so a tester can say which build they have.
    private var versionLine: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return Text(verbatim: "\(AppBrand.name) \(version) (\(build))")
            .font(APEXFont.body(12, weight: .medium))
            .foregroundStyle(APEXColor.secondaryInk)
            .accessibilityIdentifier("settings-version")
    }

    private func sectionTitle(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(language.text(title)).font(APEXFont.display(24, cap: 37))
            if let subtitle {
                Text(language.text(subtitle)).font(APEXFont.body(12, weight: .medium, cap: 29))
                    .foregroundStyle(APEXColor.secondaryInk).lineSpacing(3)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingGroup<Content: View>(title: String, subtitle: String?, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(language.text(title)).font(APEXFont.display(17, cap: 29))
            if let subtitle {
                Text(language.text(subtitle)).font(APEXFont.body(11, weight: .medium, cap: 28))
                    .foregroundStyle(APEXColor.secondaryInk).lineSpacing(3)
            }
            content()
        }
        .padding(15)
        .background(tint.opacity(0.045), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(tint.opacity(0.15)))
    }

    private func choiceRow(options: [(String, String)], selected: String, onSelect: @escaping (String) -> Void) -> some View {
        StackingRow(spacing: 3, from: options.count > 2 ? .xxxLarge : .accessibility1) {
            ForEach(options, id: \.1) { option in
                Button { onSelect(option.1) } label: {
                    Text(language.text(option.0)).font(APEXFont.body(11, weight: .bold))
                        .foregroundStyle(selected == option.1 ? APEXColor.violet : APEXColor.secondaryInk)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 45)
                        .background(selected == option.1 ? .white : .clear, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .shadow(color: selected == option.1 ? .black.opacity(0.07) : .clear, radius: 7, y: 3)
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected == option.1 ? .isSelected : [])
            }
        }
        .padding(3).background(APEXColor.ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func simpleToggle(_ title: String, key: String, default value: Bool) -> some View {
        settingToggle(title, subtitle: nil, value: addonBool(key, default: value)) { setAddon(key, .bool($0)) }
    }

    private func settingToggle(_ title: String, subtitle: String?, value: Bool, onChange: @escaping @MainActor @Sendable (Bool) -> Void) -> some View {
        StackingRow(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(language.text(title)).font(APEXFont.body(14, weight: .bold, cap: 33))
                if let subtitle {
                    Text(language.text(subtitle)).font(APEXFont.body(10, weight: .medium))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
            }
            if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
            Toggle(language.text(title), isOn: Binding(get: { value }, set: onChange)).labelsHidden().tint(APEXColor.teal)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
    }

    private func settingsToggle(_ title: String, icon: String, value: Bool, onChange: @escaping @MainActor @Sendable (Bool) -> Void) -> some View {
        StackingRow {
            HStack {
                Image(systemName: icon).foregroundStyle(APEXColor.violet).frame(width: 34)
                Text(language.text(title)).font(APEXFont.body(14, weight: .semibold, cap: 35))
            }
            if !textSize.isAccessibilitySize { Spacer() }
            Toggle(language.text(title), isOn: Binding(get: { value }, set: onChange)).labelsHidden().tint(APEXColor.violet)
        }.frame(minHeight: 56)
    }

    private func identityMetric(_ title: String, _ value: String?) -> some View {
        VStack(spacing: 5) {
            Text(language.text(title)).font(APEXFont.mono(8)).foregroundStyle(APEXColor.secondaryInk)
            Text(value ?? "—").font(APEXFont.mono(13))
        }
        .fixedSize()
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-target-\(title.lowercased())")
    }

    private func profileStepper(_ title: String, value: Double, unit: String, step: Double, adjust: @escaping (Double) -> Void) -> some View {
        StackingRow(from: .xxxLarge) {
            Text(language.text(title)).font(APEXFont.display(17)).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button { adjust(-step) } label: { MinusSymbol() }.buttonStyle(.borderedProminent).tint(APEXColor.violet)
                    .accessibilityLabel(language.stepLabel(title, up: false))
                Text("\(value.formatted(.number.precision(.fractionLength(value.rounded() == value ? 0 : 1)).locale(language.language.locale))) \(language.text(unit))")
                    .font(APEXFont.mono(16, cap: 32)).fixedSize().frame(minWidth: 82)
                    .accessibilityIdentifier("settings-value-\(title)")
                Button { adjust(step) } label: { Image(systemName: "plus") }.buttonStyle(.borderedProminent).tint(APEXColor.violet)
                    .accessibilityLabel(language.stepLabel(title, up: true))
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2) // the value keeps one line between its buttons
        }
    }

    private func addonBool(_ key: String, default fallback: Bool) -> Bool { settings?.addons[key]?.boolValue ?? fallback }
    private func addonString(_ key: String, default fallback: String) -> String { settings?.addons[key]?.stringValue ?? fallback }
    private func addonBinding(_ key: String, default fallback: Bool) -> Binding<Bool> {
        Binding(get: { addonBool(key, default: fallback) }, set: { setAddon(key, .bool($0)) })
    }
    private func setAddon(_ key: String, _ value: JSONValue) {
        mutateSettings { $0.addons[key] = value }
    }

    private var hasStoredRestingEnergy: Bool {
        guard let profile else { return false }
        return RestingEnergyPolicy.resolved(profile: profile, settings: settings) != nil
    }

    private func saveMeasuredBMR() {
        guard let value = Double(typed: measuredBMRDraft),
              RestingEnergyPolicy.validRange.contains(value) else {
            measuredBMRStatus = "Enter a resting-energy value from 800 to 4000 kcal/day."
            measuredBMRStatusIsError = true
            return
        }
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.updateSettings({ settings in
                    settings.addons["custom_bmr"] = .number(value.rounded())
                    settings.addons["custom_bmr_source"] = .string(
                        RestingEnergyProvenance.indirectCalorimetry.rawValue
                    )
                }, operation: operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                measuredBMRDraft = String(Int(value.rounded()))
                measuredBMRStatus = "Saved as indirect calorimetry"
                measuredBMRStatusIsError = false
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func clearMeasuredBMR() {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.updateSettings({ settings in
                    settings.addons["custom_bmr"] = .null
                    settings.addons["custom_bmr_source"] = .null
                }, operation: operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                measuredBMRDraft = ""
                measuredBMRStatus = "Returned to calculated resting energy"
                measuredBMRStatusIsError = false
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }
    private func mutateProfile(_ transform: @escaping (inout Profile) -> Void) {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.updateProfile(transform, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func stepBodyweight(by delta: Double) {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.stepBodyweight(by: delta, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func mutateSettings(_ transform: @escaping (inout UserSettings) -> Void) {
        guard let operation = session.accountOperationLease() else { return }
        Task {
            do {
                try await session.updateSettings(transform, operation: operation)
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private var mealBlocks: [NativeMealBlock] {
        let defaults = NativeMealBlock.defaults
        guard let values = settings?.addons["meal_blocks"]?.objectValue?["blocks"]?.arrayValue else { return defaults }
        let supplied = values.compactMap(NativeMealBlock.init(json:))
        return defaults.map { fallback in supplied.first(where: { $0.id == fallback.id }) ?? fallback }
    }
    private func updateMealBlock(_ id: String, enabled: Bool) {
        var blocks = mealBlocks
        guard let index = blocks.firstIndex(where: { $0.id == id }) else { return }
        if !enabled, blocks.filter(\.enabled).count == 1 { return }
        blocks[index].enabled = enabled; saveMealBlocks(blocks)
    }
    private func moveMealBlock(_ id: String, minutes delta: Int) {
        var blocks = mealBlocks
        guard let index = blocks.firstIndex(where: { $0.id == id }) else { return }
        let pieces = blocks[index].time.split(separator: ":").compactMap { Int($0) }
        let current = (pieces.first ?? 0) * 60 + (pieces.dropFirst().first ?? 0)
        let next = (current + delta + 1440) % 1440
        blocks[index].time = String(format: "%02d:%02d", next / 60, next % 60)
        saveMealBlocks(blocks)
    }
    private func saveMealBlocks(_ blocks: [NativeMealBlock]) {
        var root = settings?.addons["meal_blocks"]?.objectValue ?? [:]
        root["blocks"] = .array(blocks.map(\.json))
        if root["custom_blocks"] == nil { root["custom_blocks"] = .array([]) }
        if root["preset_assignments"] == nil { root["preset_assignments"] = .object([:]) }
        setAddon("meal_blocks", .object(root))
    }
    private func healthMetric(_ title: String, _ value: Double?, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(language.text(title)).font(APEXFont.mono(8)).foregroundStyle(APEXColor.secondaryInk)
            Text(value.map { language.format("%d %@", Int($0.rounded()), language.text(unit)) } ?? "—").font(APEXFont.display(15))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct NativeMealBlock: Hashable {
    let id: String
    let label: String
    var time: String
    var enabled: Bool

    static let defaults: [NativeMealBlock] = [
        .init(id: "breakfast", label: "Breakfast", time: "07:00", enabled: true),
        .init(id: "lunch", label: "Lunch", time: "13:00", enabled: true),
        .init(id: "dinner", label: "Dinner", time: "19:00", enabled: true),
        .init(id: "snack", label: "Snack", time: "16:00", enabled: true),
        .init(id: "post_workout", label: "Post-workout", time: "21:00", enabled: true),
    ]

    init(id: String, label: String, time: String, enabled: Bool) {
        self.id = id; self.label = label; self.time = time; self.enabled = enabled
    }
    init?(json: JSONValue) {
        guard let object = json.objectValue, let id = object["id"]?.stringValue, let time = object["time"]?.stringValue else { return nil }
        self.id = id
        self.label = NativeMealBlock.defaults.first(where: { $0.id == id })?.label ?? id
        self.time = time
        self.enabled = object["enabled"]?.boolValue ?? true
    }
    var json: JSONValue {
        .object(["id": .string(id), "kind": .string(id), "time": .string(time), "enabled": .bool(enabled)])
    }
}

struct DeleteAccountButton: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var confirming = false
    @State private var deleting = false
    @State private var owner: AccountOperationLease?
    var body: some View {
        Button(language.text("Delete account"), role: .destructive) {
            owner = session.accountOperationLease()
            confirming = owner != nil
        }
        .disabled(deleting)
        .confirmationDialog(language.text("Permanently delete your account, photos and logged history?"),
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(language.text("Permanently delete my account"), role: .destructive) {
                guard let owner, session.accountOperationIsCurrent(owner) else { return }
                deleting = true
                Task {
                    defer { deleting = false }
                    do { try await session.deleteMyAccount(operation: owner) }
                    catch { if session.accountOperationIsCurrent(owner) { session.showAlert(for: error) } }
                }
            }
            Button(language.text("Cancel"), role: .cancel) {}
        }
    }
}
