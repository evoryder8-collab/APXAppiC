import Charts
import SwiftUI

struct AvatarView: View {
    let onCalibrateBaseline: () -> Void

    @State private var choosingStartingPoints = false
    @State private var engineExpanded = false
    @State private var showEvolutionInfo = false
    @Environment(AppSession.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var trendDays = 30
    @State private var jointArms = 3.0
    @State private var jointCore = 3.0
    @State private var jointLegs = 3.0
    @State private var jointSaved = false
    @State private var recoveryTarget: RecoveryPlanner.Target?

    private var snapshots: [RPGSnapshot] {
        session.data.snapshots.sorted { $0.date < $1.date }
    }

    private var snapshot: RPGSnapshot? { snapshots.last }

    private var comparison: (snapshot: RPGSnapshot, days: Int)? {
        AvatarIndex.comparison(in: snapshots, window: trendDays)
    }

    private var stats: [AvatarStat] {
        let current = snapshot
        let previous = comparison?.snapshot
        return [
            .init(key: "overall", name: "Overall Fitness Level", value: current?.overall ?? 1, previous: previous?.overall, color: APEXColor.green, icon: "sparkles"),
            .init(key: "health", name: "Health", value: current?.health ?? 1, previous: previous?.health, color: APEXColor.amber, icon: "heart.fill"),
            .init(key: "joint", name: "Joint Health Balance", value: current?.joint ?? 1, previous: previous?.joint, color: APEXColor.cyan, icon: "figure.flexibility"),
            .init(key: "flexibility", name: "Body Flexibility", value: current?.flexibility ?? 1, previous: previous?.flexibility, color: APEXColor.teal, icon: "figure.cooldown"),
            .init(key: "endurance", name: "Endurance & VO₂ max", value: current?.endurance ?? 1, previous: previous?.endurance, color: APEXColor.violet, icon: "lungs.fill"),
            .init(key: "upper", name: "Upper Body Strength", value: current?.strengthUpper ?? 1, previous: previous?.strengthUpper, color: APEXColor.amberDeep, icon: "figure.strengthtraining.traditional"),
            .init(key: "core", name: "Core Strength", value: current?.shownCore ?? 1, previous: previous?.shownCore, color: APEXColor.amberDeep, icon: "figure.core.training"),
            .init(key: "lower", name: "Lower Body Strength", value: current?.strengthLower ?? 1, previous: previous?.strengthLower, color: APEXColor.amberDeep, icon: "figure.stairs"),
        ]
    }

    private var bodySignals: [AvatarStat] { Array(stats.dropFirst()) }
    private var extremes: (leader: Int, limiter: Int)? { AvatarIndex.leaderAndLimiter(bodySignals.map(\.value)) }
    private var strongest: AvatarStat? { extremes.map { bodySignals[$0.leader] } }
    private var weakest: AvatarStat? { extremes.map { bodySignals[$0.limiter] } }

    var body: some View {
        let profile = session.accountOperationLease().map {
            TrainingProfile90.summarize(ownerID: $0.ownerID, data: session.data, through: Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))
        }
        ScrollView {
            VStack(spacing: 20) {
                APEXTopBar(profile: session.profile) { session.openPortalDestination(.settings) }
                pageHeader
                /* Ordered by how often it is looked at, not by when it was
                   built. Who you are, then the index, then the shape of the
                   index, then the numbers behind it. The long prose blocks sit
                   below the things people open this page for. */
                AvatarHero(profile: session.profile)
                if session.coachClientPolicy.canViewVisualProgress {
                    visualProgressLink
                }
                if snapshot != nil {
                    bodyIndexCard
                }
                // The goal closest to done sits high on the page: an almost-earned medal is what brings people back.
                if let ownerID = session.accountOperationLease()?.ownerID {
                    SkillMedalsCard(standings: session.medalStandings(for: ownerID), history: session.questHistory(for: ownerID))
                        .id("quests-\(ownerID)")
                    ExerciseRanksCard(summary: session.exerciseRanks(for: ownerID))
                        .id("ranks-\(ownerID)")
                }
                if snapshot != nil {
                    radarCard
                }
                if let profile = session.profile, ProfileIntegrityPolicy.authorizedProtocol(for: profile) == nil {
                    if profile.avatarStartingPoints == nil {
                        Button(language.text("Choose starting points")) { choosingStartingPoints = true }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("avatar.starting-points")
                    } else {
                        Text(language.text("Self-selected starting points")).font(.subheadline)
                    }
                }
                calibrationControl
                if snapshot != nil {
                    statsCard
                    needsCard
                } else {
                    baselineProgressCard
                }
                if let profile {
                    TrainingProfileCard(profile: profile, unit: .current(session.data.settings))
                }
                if let ownerID = session.accountOperationLease()?.ownerID {
                    StrengthHistoryCard(families: StrengthProgress.rankedFamilies(StrengthProgress.exerciseHistory(
                        ownerID: ownerID, sessions: session.data.workoutSessions, logs: session.data.workoutLogs,
                        exercises: session.data.exercises
                    )), unit: .current(session.data.settings))
                    .id(ownerID)
                }
                jointCheckCard
                if snapshot != nil { assessmentCard }
                engineCard
                healthEvidenceCard
                metabolicRhythmCard
                evolutionCard
            }
            .padding(18)
            .padding(.bottom, 34)
.dockClearance()
        }
        .navigationTitle(PersonName.given(session.profile?.displayName) ?? language.text("Avatar"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            loadJointCheck()
        }
        .sheet(isPresented: $choosingStartingPoints) {
            if let operation = session.accountOperationLease() {
                AvatarStartingPointsEditor(initial: nil) { points in
                    try await session.saveAvatarStartingPoints(points, operation: operation)
                }.id(operation.ownerID).modifier(DeveloperSandboxSheetClearance())
            }
        }
        .sheet(item: $recoveryTarget) { target in
            RecoveryPlannerView(target: target)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(language.text("Avatar")).font(APEXFont.display(38))
                Spacer()
                if let account = session.accountOperationLease(), session.accountOperationIsCurrent(account) {
                    AvatarReportExportControl(account: account)
                        .id(account.ownerID)
                }
            }
            Text(language.text("Your body, as a living stat sheet"))
                .font(APEXFont.body(15, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
            Capsule().fill(APEXColor.green.gradient).frame(width: 64, height: 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var calibrationControl: some View {
        HStack {
            Spacer()
            Button {
                onCalibrateBaseline()
            } label: {
                Label(language.text("Edit"), systemImage: "slider.horizontal.3")
                    .font(APEXFont.body(13, weight: .bold))
                    .padding(.horizontal, 15)
                    .padding(.vertical, 6)
                    .frame(minHeight: 44)
                    .background(APEXColor.green.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(APEXColor.green)
            .accessibilityLabel(language.text("Calibrate my baseline"))
            .accessibilityHint(language.text("Opens a resumable baseline questionnaire."))
            .accessibilityIdentifier("avatar.calibrate-baseline")
        }
    }

    private var visualProgressLink: some View {
        let symbol = Image(systemName: "camera.fill")
            .font(.system(size: 25, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 64, height: 64)
            .background(APEXColor.violet.gradient, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        let words = VStack(alignment: .leading, spacing: 4) {
            WholeWordText(text: language.text("Private Visual Progress")).font(APEXFont.display(20))
            WholeWordText(text: language.text("Before, after and the stats behind the change"))
                .font(APEXFont.body(12, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                .multilineTextAlignment(.leading)
        }
        let chevron = Image(systemName: "chevron.right")
        return NavigationLink(value: PortalDestination.visualProgress) {
            // The words take the whole width where one of them would break beside the symbol.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 15) { symbol; words; Spacer(); chevron }
                VStack(alignment: .leading, spacing: 12) {
                    HStack { symbol; Spacer(); chevron }
                    words
                }
            }
            .foregroundStyle(APEXColor.ink).padding(17)
            .background(.ultraThinMaterial.opacity(0.92), in: RoundedRectangle(cornerRadius: 29, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 29, style: .continuous).stroke(.white.opacity(0.9)))
        }
        .buttonStyle(.plain)
    }

    private var baselineProgressCard: some View {
        GlassCard(radius: 32, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("Building your baseline")).font(APEXFont.display(24))
                ForEach(bodySignals) { stat in
                    StackingRow {
                        Text(language.text(stat.name))
                        if !textSize.isAccessibilitySize { Spacer() }
                        if let value = session.avatarDomainScores[stat.key] {
                            Text(value.formatted(.number.precision(.fractionLength(0))))
                                .monospacedDigit()
                        } else {
                            Text("—").accessibilityLabel(language.text("Building your baseline"))
                        }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var bodyIndexCard: some View {
        let overall = snapshot?.overall ?? 1
        let best = AvatarIndex.personalBest(snapshots.map(\.overall)) ?? overall
        let nextUnlock = AvatarIndex.nextUnlock(after: overall)
        let delta = comparison.map { overall - $0.snapshot.overall }
        return VStack(alignment: .leading, spacing: 18) {
            StackingRow(from: .xxxLarge) {
                Text(language.text("FITR MAX BODY INDEX")).font(APEXFont.mono(10)).tracking(2.6)
                if textSize < .xxxLarge { Spacer() }
                Text(language.text("TRAINING ESTIMATE")).font(APEXFont.mono(9)).tracking(1.1)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                    .padding(.horizontal, 12).padding(.vertical, 8).overlay(Capsule().stroke(APEXColor.green.opacity(0.55)))
            }
            // The score moves above its words where one of them would break; only "Hochleistungssystem" needs the smaller size.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 18) { indexScore(overall); indexWords(overall) }
                VStack(alignment: .leading, spacing: 8) { indexScore(overall); indexWords(overall) }
                VStack(alignment: .leading, spacing: 8) { indexScore(overall); indexWords(overall, cap: 28) }
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(language.text("PROGRESS TO NEXT UNLOCK")).font(APEXFont.mono(9)).tracking(1.5)
                    Spacer(); Text("\(nextUnlock)").font(APEXFont.mono(10))
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.11))
                        Capsule().fill(LinearGradient(colors: [APEXColor.teal, APEXColor.cyan], startPoint: .leading, endPoint: .trailing))
                            .frame(width: proxy.size.width * min(1, max(0.025, AvatarIndex.stepProgress(overall))))
                    }
                }.frame(height: 8)
            }
            Divider().overlay(.white.opacity(0.14))
            TileRow(spacing: 8) {
                darkMetric(changeTitle(comparison?.days ?? trendDays), delta.map(signed) ?? "—", delta.map { abs($0) < 0.05 ? .white : $0 > 0 ? APEXColor.green : APEXColor.amber } ?? .white)
                darkMetric("PERSONAL BEST", "\(Int(best.rounded()))", APEXColor.amber)
                darkMetric("NEXT UNLOCK", "\(nextUnlock)", APEXColor.green)
            }
        }
        .foregroundStyle(.white).padding(22)
        .background(
            LinearGradient(colors: [Color(red: 0.015, green: 0.085, blue: 0.075), Color(red: 0.015, green: 0.035, blue: 0.055)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 34, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(APEXColor.green.opacity(0.3)))
        .shadow(color: APEXColor.teal.opacity(0.18), radius: 28, y: 14)
    }

    private var radarCard: some View {
        GlassCard(radius: 34, padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                Text(language.text("Your performance body")).font(APEXFont.display(25, cap: 39))
                Text(language.text("Seven visible signals. No hidden mystery score."))
                    .font(APEXFont.body(12, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                AvatarRadarChart(stats: bodySignals).frame(height: 330).padding(.vertical, 4)
            }
        }
    }

    /* Closed by default. It is a page of prose about rules that fired, which
       is worth reading occasionally and worth nobody scrolling past every day. */
    private var engineCard: some View {
        GlassCard(radius: 32, padding: engineExpanded ? 20 : 15) {
            VStack(alignment: .leading, spacing: engineExpanded ? 15 : 0) {
                Button {
                    withAnimation(.snappy(duration: 0.26)) { engineExpanded.toggle() }
                } label: {
                    HStack {
                        Text(language.text("The engine"))
                            .font(APEXFont.display(engineExpanded ? 26 : 19))
                            .foregroundStyle(APEXColor.ink)
                        Spacer(minLength: 8)
                        if !engineExpanded, !engineFacts.isEmpty {
                            Text("\(engineFacts.count)")
                                .font(APEXFont.mono(10, weight: .bold))
                                .foregroundStyle(APEXColor.green)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(APEXColor.green.opacity(0.12), in: Capsule())
                        }
                        Image(systemName: engineExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if engineExpanded {
                    Text(language.text("NUTRITION × TRAINING × RECOVERY"))
                        .font(APEXFont.mono(8)).tracking(1).foregroundStyle(APEXColor.green)
                        .padding(.horizontal, 11).padding(.vertical, 8)
                        .overlay(Capsule().stroke(APEXColor.green.opacity(0.3)))
                    if engineFacts.isEmpty {
                        evidenceRow("Complete meals, training or daily logs to start the evidence feed.", date: nil, color: APEXColor.secondaryInk)
                    } else {
                        ForEach(engineFacts) { fact in evidenceRow(fact.text, date: fact.date, color: fact.color) }
                    }
                }
            }
        }
    }

    private var metabolicRhythmCard: some View {
        let rhythm = MetabolicRhythm(data: session.data, days: trendDays)
        return VStack(alignment: .leading, spacing: 17) {
            periodHeader(dark: true) {
                VStack(alignment: .leading, spacing: 5) {
                    WholeWordText(text: language.text("EATING PATTERN")).font(APEXFont.mono(9)).tracking(2)
                    /* "Metabolic rhythm" under "avatar input signal" told
                       nobody what this measures. It measures how regularly you
                       eat, so it says that. */
                    WholeWordText(text: language.text("How regularly you eat")).font(APEXFont.display(26))
                }
            }
            Text(language.text("Based on how many days you logged meals and how close to the same times. It is about the pattern of your eating, not what was in the food."))
                .font(APEXFont.body(12, weight: .medium)).foregroundStyle(.white.opacity(0.66)).lineSpacing(4)
            if let score = rhythm.score {
                let ring: CGFloat = textSize.isAccessibilitySize ? 220 : 142
                StackingRow(spacing: 18) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.1), lineWidth: 15)
                        Circle().trim(from: 0, to: score / 100).stroke(APEXColor.green.gradient, style: StrokeStyle(lineWidth: 15, lineCap: .round)).rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text("\(Int(score.rounded()))").font(APEXFont.mono(34, weight: .bold, cap: 80))
                            Text(language.text("OUT OF 100")).font(APEXFont.mono(7, cap: 16)).tracking(1)
                        }
                    }.frame(width: ring, height: ring)
                    VStack(alignment: .leading, spacing: 9) {
                        darkDataRow("Recorded meals", "\(rhythm.mealCount)")
                        darkDataRow("Days with meal evidence", "\(rhythm.daysWithMeals)")
                        darkDataRow("Typical timing variation", rhythm.timingVariation.map { language.format("%d min", Int($0.rounded())) } ?? "—")
                    }
                }
                Text(language.text("Logging on more days raises it. Eating at wildly different times lowers it. Change your timezone in Settings if the hours look wrong."))
                    .font(APEXFont.body(10, weight: .medium)).foregroundStyle(.white.opacity(0.55))
            } else {
                Label(language.text("Log the same meal on two different days to compare timing."), systemImage: "waveform.path.ecg")
                    .font(APEXFont.body(13, weight: .semibold, cap: 35)).foregroundStyle(.white.opacity(0.72)).padding(.vertical, 22)
            }
        }
        .foregroundStyle(.white).padding(22)
        .background(LinearGradient(colors: [Color(red: 0.015, green: 0.08, blue: 0.075), Color(red: 0.025, green: 0.03, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
    }

    private var healthEvidenceCard: some View {
        let metrics = recentHealthMetrics
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("SOURCE-AWARE AVATAR SIGNAL")).font(APEXFont.mono(9, cap: 20)).tracking(1.7).foregroundStyle(APEXColor.cyan)
                    Text(language.text("Cardio & recovery evidence")).font(APEXFont.display(26, cap: 38)).foregroundStyle(.white)
                }
                Spacer(); Image(systemName: "heart.text.square.fill").font(.system(size: 27)).foregroundStyle(APEXColor.cyan)
            }
            if metrics.isEmpty {
                Text(language.text("No supported Health data is available yet. Connect Apple Health in Settings to add VO₂ max and resting-heart-rate evidence. FITR MAX will not invent missing recovery values."))
                    .font(APEXFont.body(13, weight: .medium, cap: 36)).foregroundStyle(.white.opacity(0.62)).lineSpacing(4)
                Button(language.text("Open Settings")) { session.openPortalDestination(.settings) }
                    .buttonStyle(.borderedProminent).tint(APEXColor.violet)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            } else {
                Chart(metrics) { item in
                    if let resting = item.restingHeartRate {
                        LineMark(x: .value("Date", language.dateKey(item.date)), y: .value("Resting heart rate", resting)).foregroundStyle(APEXColor.cyan).interpolationMethod(.catmullRom)
                        PointMark(x: .value("Date", language.dateKey(item.date)), y: .value("Resting heart rate", resting)).foregroundStyle(APEXColor.cyan)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine().foregroundStyle(.white.opacity(0.18))
                        AxisValueLabel().foregroundStyle(.white.opacity(0.62))
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(height: 150)
                let pills = Group {
                    if let latest = metrics.last?.restingHeartRate { darkPill(language.format("Resting HR %.0f bpm", latest), APEXColor.cyan) }
                    if let latest = metrics.last?.vo2Max { darkPill(language.format("VO₂ max %.1f", latest), APEXColor.violet) }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { pills }
                    VStack(alignment: .leading, spacing: 8) { pills }
                }
                Text(language.text("Values retain their original Health source. Missing days do not count as decline."))
                    .font(APEXFont.body(10, weight: .medium)).foregroundStyle(.white.opacity(0.42))
            }
        }
        .padding(22)
        .background(LinearGradient(colors: [Color(red: 0.025, green: 0.035, blue: 0.12), Color(red: 0.06, green: 0.04, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
    }

    private var needsCard: some View {
        GlassCard(radius: 32, padding: 20) {
            VStack(alignment: .leading, spacing: 15) {
                Text(language.text("What your body needs")).font(APEXFont.display(27))
                ForEach(Array(bodySignals.sorted(by: { $0.value < $1.value }).prefix(2))) { stat in
                    VStack(alignment: .leading, spacing: 9) {
                        StackingRow {
                            Text(language.text(stat.name).uppercased(with: language.language.locale)).font(APEXFont.mono(9)).tracking(1.2).foregroundStyle(APEXColor.green)
                            if !textSize.isAccessibilitySize { Spacer() }
                            Button(language.text("Plan it")) { navigate(for: stat) }.buttonStyle(.borderedProminent).tint(APEXColor.green)
                                .dynamicTypeSize(...DynamicTypeSize.accessibility4)
                        }
                        // "Gelenkgesundheit" and "Wiederholungsbereichs" take a smaller size instead of breaking.
                        ViewThatFits(in: .horizontal) {
                            ForEach([CGFloat(40), 31], id: \.self) { cap in
                                WholeWordText(text: needHeadline(for: stat)).font(APEXFont.display(20, cap: cap))
                            }
                        }
                        ViewThatFits(in: .horizontal) {
                            ForEach([CGFloat.infinity, 36, 25], id: \.self) { cap in
                                WholeWordText(text: language.text(needExplanation(for: stat)))
                                    .font(APEXFont.body(13, weight: .medium, cap: cap))
                            }
                        }
                        .foregroundStyle(APEXColor.secondaryInk).lineSpacing(3)
                        if stat.key == "health", let line = healthWeekLine {
                            // Health's amber measured 1.85:1 on this pale card; ink keeps the line readable.
                            Text(line).font(APEXFont.body(13, weight: .semibold)).foregroundStyle(APEXColor.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("avatar.health-week")
                        }
                    }
                    .padding(16).background(stat.color.opacity(0.055), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(stat.color.opacity(0.16)))
                }
            }
        }
    }

    private var statsCard: some View {
        GlassCard(radius: 32, padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                periodHeader(dark: false) { WholeWordText(text: language.text("Stats")).font(APEXFont.display(27)) }
                Text(language.text("Legacy game scores. Not medical measurements."))
                    .font(APEXFont.body(11, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(stats) { stat in AvatarStatRow(stat: stat) }
                let parts = stats.filter { ["upper", "core", "lower"].contains($0.key) }
                if parts.count == 3 {
                    VStack(alignment: .leading, spacing: 8) {
                        // One line where the three fit, one per line on a narrow phone.
                        ViewThatFits(in: .horizontal) {
                            HStack { ForEach(parts) { strengthPart($0) } }
                            VStack(alignment: .leading, spacing: 4) { ForEach(parts) { strengthPart($0) } }
                        }
                        Text(language.text("These are separate signals so progress and imbalances remain immediately understandable."))
                            .font(APEXFont.body(10, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                    }
                }
            }
        }
    }

    private func strengthPart(_ stat: AvatarStat) -> some View {
        HStack(spacing: 6) {
            Text(language.text(stat.name)).font(APEXFont.mono(9))
            Spacer(minLength: 4)
            Text("\(Int(stat.value.rounded()))").font(APEXFont.mono(10)).monospacedDigit()
        }
    }

    private var assessmentCard: some View {
        GlassCard(radius: 32, padding: 20) {
            VStack(alignment: .leading, spacing: 15) {
                Text(language.text("FITR MAX ASSESSMENT")).font(APEXFont.mono(10)).tracking(2).foregroundStyle(APEXColor.secondaryInk)
                // "Hochleistungsphase" takes a smaller size instead of breaking.
                ViewThatFits(in: .horizontal) {
                    ForEach([CGFloat(40), 30], id: \.self) { cap in
                        WholeWordText(text: language.text(assessmentHeadline)).font(APEXFont.display(25, cap: cap))
                    }
                }
                Text(assessment).font(APEXFont.body(14, weight: .medium, cap: 35)).foregroundStyle(APEXColor.secondaryInk).lineSpacing(4)
                assessmentBlock("WHAT IS WORKING", lines: workingLines, tint: APEXColor.green)
                assessmentBlock("HIGHEST-RETURN IMPROVEMENTS", lines: improvementLines, tint: APEXColor.amber)
                Text(language.text("Performance guidance generated from your FITR MAX logs and trends. It is not a medical diagnosis."))
                    .font(APEXFont.body(10, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
            }
        }
    }

    private var jointCheckCard: some View {
        VStack(alignment: .leading, spacing: 17) {
            StackingRow(from: .xxxLarge) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("WEEKLY LOAD-TOLERANCE CHECK")).font(APEXFont.mono(9)).tracking(1.7).foregroundStyle(APEXColor.cyan)
                    Text(language.text("How are your joints this week?")).font(APEXFont.display(25)).foregroundStyle(.white)
                }
                if textSize < .xxxLarge { Spacer() }
                Text(language.text(jointSaved ? "Saved" : "Due now")).font(APEXFont.mono(8)).foregroundStyle(APEXColor.ink)
                    .padding(.horizontal, 11).padding(.vertical, 8).background(APEXColor.amber, in: Capsule())
            }
            Text(language.text("Rate fatigue or discomfort, not normal muscle soreness. This is training guidance, not a diagnosis."))
                .font(APEXFont.body(12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
            jointSlider("Arms", subtitle: "shoulders · elbows · wrists", value: $jointArms)
            jointSlider("Core", subtitle: "lower/middle back · hips", value: $jointCore)
            jointSlider("Legs", subtitle: "knees · ankles · feet", value: $jointLegs)
            Button { saveJointCheck() } label: {
                Text(language.text("Save weekly check-in")).font(APEXFont.body(17, weight: .bold, cap: 39))
            }
            .buttonStyle(APEXPrimaryButtonStyle(color: APEXColor.teal))
        }
        .padding(22).background(Color(red: 0.015, green: 0.035, blue: 0.08), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
    }

    @ViewBuilder private var evolutionCard: some View {
        if snapshots.count > 1 {
            GlassCard(radius: 32, padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    /* Retitled. It charts the overall index over time, and the
                       old heading never said so, which made a real feature read
                       as decoration. */
                    HStack(spacing: 8) {
                        Text(language.text("Your index over time")).font(APEXFont.display(25))
                        Button { showEvolutionInfo.toggle() } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 16))
                                .foregroundStyle(APEXColor.secondaryInk)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(language.text("What this chart shows"))
                    }
                    if showEvolutionInfo {
                        Text(language.text("Daily estimates based on what you log. The line shows your overall index over time. Missing logs can affect the estimate."))
                            .font(APEXFont.body(12))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Chart(Array(snapshots.suffix(trendDays))) { point in
                        if let date = ISO8601DateFormatter.apexDateOnly.date(from: point.date) {
                            LineMark(x: .value("Date", date), y: .value("Overall", point.overall)).foregroundStyle(APEXColor.violet.gradient).interpolationMethod(.catmullRom)
                            AreaMark(x: .value("Date", date), y: .value("Overall", point.overall)).foregroundStyle(APEXColor.violet.opacity(0.1).gradient)
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                            AxisGridLine()
                            AxisValueLabel(
                                format: Date.FormatStyle(
                                    locale: language.language.locale,
                                    calendar: ISO8601DateFormatter.apexDateOnly.calendar,
                                    timeZone: ISO8601DateFormatter.apexDateOnly.timeZone
                                ).day().month(.abbreviated),
                                collisionResolution: .greedy(minimumSpacing: 12)
                            )
                            .font(.caption2)
                            .foregroundStyle(APEXColor.secondaryInk)
                        }
                    }
                    .chartYAxis(.hidden)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(height: 155)
                }
            }
        }
    }

    /* The real receipts: rules that actually fired inside FitnessBrainEngine,
       with the same labels the web app shows. Falls back to plain activity
       summaries only when no rule has fired yet. */
    private var engineFacts: [AvatarEvidence] {
        let synergy = session.brainSynergies
            .sorted { $0.date > $1.date }
            .prefix(8)
            .enumerated()
            .map { index, event in
                AvatarEvidence(
                    id: "synergy-\(event.date)-\(event.kind.rawValue)-\(index)",
                    text: language.text(event.label),
                    date: event.date,
                    color: synergyColor(event.kind))
            }
        if !synergy.isEmpty { return Array(synergy) }
        return activitySummaryFacts
    }

    private func synergyColor(_ kind: FBSynergyKind) -> Color {
        switch kind {
        case .skippedSession, .manualHealthCalibration, .proteinStrength, .deficitStrength, .mealRhythm: return APEXColor.amber
        case .hydrationEndurance, .importFeed: return APEXColor.cyan
        case .mobilityAfterLegs, .deloadHonored: return APEXColor.teal
        case .recoverySignal: return APEXColor.green
        case .vo2Anchor: return APEXColor.violet
        }
    }

    private var activitySummaryFacts: [AvatarEvidence] {
        let today = session.data.accountDay()
        let recentDates = Set((0..<min(trendDays, 14)).map { APEXDateMath.adding(days: -$0, to: today) })
        var facts: [AvatarEvidence] = []
        for date in recentDates.sorted(by: >) {
            let meals = session.data.loggedMeals.filter { $0.localDate == date }
            let planned = session.data.mealLogs.filter { $0.date == date }
            let workout = session.data.workoutSessions.first { $0.date == date && $0.completed }
            let daily = session.data.dailyLogs.first { $0.date == date }
            if let workout {
                let setCount = session.data.workoutLogs.filter { $0.sessionID == workout.id && !$0.skipped }.count
                facts.append(.init(id: "workout-\(workout.id)", text: language.count(setCount, one: "Training completed with 1 recorded set.", many: "Training completed with %d recorded sets."), date: date, color: APEXColor.teal))
            }
            if !meals.isEmpty {
                let kcal = meals.reduce(0) { $0 + $1.totalKcal }
                facts.append(.init(id: "meal-\(date)", text: meals.count == 1
                                       ? language.format("1 structured meal recorded · %.0f kcal.", kcal)
                                       : language.format("%d structured meals recorded · %.0f kcal.", meals.count, kcal), date: date, color: APEXColor.amber))
            } else if planned.isEmpty, daily != nil {
                facts.append(.init(id: "missing-\(date)", text: language.text("The day closed with no configured meal recorded. This can still be corrected from the calendar."), date: date, color: APEXColor.amber))
            }
            if let water = daily?.waterL, water > 0 {
                facts.append(.init(id: "water-\(date)", text: language.format("Hydration recorded at %.1f L.", water), date: date, color: APEXColor.cyan))
            }
            if facts.count >= 7 { break }
        }
        return Array(facts.prefix(7))
    }

    private var recentHealthMetrics: [HealthMetric] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -trendDays, to: .now) ?? .distantPast
        return session.data.healthMetrics.filter {
            guard let date = ISO8601DateFormatter.apexDateOnly.date(from: $0.date) else { return false }
            return date >= cutoff && ($0.restingHeartRate != nil || $0.vo2Max != nil)
        }.sorted { $0.date < $1.date }
    }

    private var assessmentHeadline: String {
        let overall = snapshot?.overall ?? 1
        if overall < 45 { return "Foundation phase. Make the basics repeatable" }
        if overall < 65 { return "Building phase. Turn good days into a system" }
        if overall < 80 { return "Performance phase. Refine the limiting signal" }
        return "High-performance phase. Protect consistency and durability"
    }

    private var assessment: String {
        guard let weakest, let strongest else { return language.text("Complete your first logs to give the Avatar reliable signals.") }
        let delta = stats.first?.delta
        var text = language.format("%@ currently leads at %d. %@ is the clearest limiter at %d.", language.text(strongest.name), Int(strongest.value.rounded()), language.text(weakest.name), Int(weakest.value.rounded()))
        if let delta { text += " " + language.format("Your Overall score changed %@ points across the selected comparison window.", signed(delta)) }
        text += " " + language.text("FITR MAX will protect the strongest signal while directing the smallest useful dose toward the limiter.")
        return text
    }

    private var workingLines: [String] {
        var lines: [String] = []
        if let strongest { lines.append(language.format("%@ is your strongest current signal at %d.", language.text(strongest.name), Int(strongest.value.rounded()))) }
        let completed = session.accountOperationLease().map { account in
            StrengthProgress.finishedWorkouts(of: account.ownerID, in: session.data.workoutSessions)
                .filter { isWithinDays($0.date, days: 14) }.count
        } ?? 0
        if completed > 0 { lines.append(language.count(completed, one: "1 planned session completed in the last 14 days.", many: "%d planned sessions completed in the last 14 days.")) }
        if let upper = snapshot?.strengthUpper, let lower = snapshot?.strengthLower {
            let leading = upper >= lower ? "Upper-body strength" : "Lower-body strength"
            lines.append(language.format("%@ has retained the stronger base at %d.", language.text(leading), Int(max(upper, lower).rounded())))
        }
        return lines
    }

    private var improvementLines: [String] {
        var lines: [String] = []
        if let weakest { lines.append(language.format("Give %@ two focused exposures this week, separated by enough recovery.", language.text(weakest.name))) }
        if let upper = snapshot?.strengthUpper, let lower = snapshot?.strengthLower, abs(upper - lower) >= 8 {
            let lagging = upper < lower ? "upper-body" : "lower-body"
            lines.append(language.format("Close the strength gap by protecting both weekly %@ exposures.", language.text(lagging)))
        }
        let loggedDays = Set(session.data.loggedMeals.filter { isWithinDays($0.localDate, days: 7) }.map(\.localDate)).count
        lines.append(language.format("Log at least five of the next seven days. You currently have meal evidence on %d.", loggedDays))
        return lines
    }

    private func bodyIndexTitle(_ score: Double) -> String {
        if score < 45 { return "Foundation under construction" }
        if score < 65 { return "Repeatable performance base" }
        if score < 80 { return "Performance system online" }
        return "High-performance system"
    }

    private func needHeadline(for stat: AvatarStat) -> String {
        language.format("%@ is your current opportunity (%d)", language.text(stat.name), Int(stat.value.rounded()))
    }

    private func needExplanation(for stat: AvatarStat) -> String {
        switch stat.key {
        case "health": return "Hydration, calories near target, protein and sleep feed this signal. So does your week. Aim for three active days, 150 active minutes and two strength days in the last seven days. Health grows faster when sleep and meals back up the training."
        case "joint": return "Use the weekly load-tolerance check and keep demanding sessions pain-free. FITR MAX uses the trend for load guidance, not diagnosis."
        case "flexibility": return "Two short mobility exposures this week are a higher-return choice than one exhausting stretch session."
        case "endurance": return "Add one controlled aerobic session that preserves the surrounding strength and recovery work."
        case "upper": return "Keep two clean upper-body exposures and progress only after the top of the rep range is repeatable."
        case "core": return "Add two short trunk exposures this week, such as planks, carries or hanging knee raises, and keep the spine neutral under load. Braced work such as push-ups and squats counts in part."
        default: return "Protect both weekly lower-body exposures while keeping fatigue controlled and technique honest."
        }
    }

    /// The one habit that would lift Health most this week, from the engine's reading of the last seven days.
    private var healthWeekLine: String? {
        guard let week = session.healthWeek else { return nil }
        func kept(_ key: String, _ figure: Int) -> String {
            language.format(key, figure).replacingOccurrences(of: "\(figure) ", with: "\(figure)\u{00A0}")
        }
        switch week.nextStep {
        case nil: return language.text("Your week is complete, so Health grows every day, rest days too.")
        case .activeDays(1): return language.text("One more active day this week would lift Health the most.")
        case .activeDays(let days): return kept("%d more active days this week would lift Health the most.", days)
        case .minutes(1): return language.text("One more active minute this week would lift Health the most.")
        case .minutes(let minutes): return kept("%d more active minutes this week would lift Health the most.", minutes)
        case .strengthDays(1): return language.text("One more strength day this week would lift Health the most.")
        case .strengthDays(let days): return kept("%d more strength days this week would lift Health the most.", days)
        }
    }

    private func navigate(for stat: AvatarStat) {
        if stat.key == "joint" { recoveryTarget = .joint }
        else if stat.key == "flexibility" { recoveryTarget = .flexibility }
        else {
            let destination: PortalDestination
            if stat.key == "health" { destination = .nutrition }
            else if stat.key == "endurance" { destination = .orbit }
            else { destination = .mainPhase }
            if session.portalDestinationIsAllowed(destination) {
                session.openPortalDestination(destination)
            } else {
                session.openPortalDestination(.coachPlan)
            }
        }
    }

    private func isWithinDays(_ dateKey: String, days: Int) -> Bool {
        guard let date = ISO8601DateFormatter.apexDateOnly.date(from: dateKey),
              let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: .now) else { return false }
        return date >= cutoff
    }

    private func indexScore(_ overall: Double) -> some View {
        Text("\(AvatarIndex.shown(overall))").font(APEXFont.mono(66, weight: .bold, cap: 150)).fixedSize()
    }

    private func indexWords(_ overall: Double, cap: CGFloat = 40) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            WholeWordText(text: language.text(bodyIndexTitle(overall))).font(APEXFont.display(23, cap: cap))
                .lineLimit(textSize < .xxxLarge ? 2 : nil)
            if let strongest {
                WholeWordText(text: language.format("Your strongest signal is %@ at %d.", language.text(strongest.name), Int(strongest.value.rounded())))
                    .font(APEXFont.body(11, weight: .medium)).foregroundStyle(.white.opacity(0.63))
            }
        }
    }

    /// The choice of days beside a heading, or below it where a word of the heading would break.
    private func periodHeader(dark: Bool, @ViewBuilder title: () -> some View) -> some View {
        let heading = title()
        return ViewThatFits(in: .horizontal) {
            HStack { heading; Spacer(); periodPicker(dark: dark) }
            VStack(alignment: .leading, spacing: 10) { heading; periodPicker(dark: dark) }
        }
    }

    private func periodPicker(dark: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach([30, 90], id: \.self) { days in
                Button { trendDays = days } label: {
                    Text(language.text("\(days)D")).font(APEXFont.mono(9))
                        .foregroundStyle(trendDays == days ? (dark ? APEXColor.ink : .white) : (dark ? .white.opacity(0.48) : APEXColor.secondaryInk))
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(trendDays == days ? APEXColor.green : .clear, in: Capsule())
                }.buttonStyle(.plain)
            }
        }.padding(3).background(dark ? .white.opacity(0.08) : APEXColor.ink.opacity(0.05), in: Capsule())
            .fixedSize()
    }

    private func changeTitle(_ days: Int) -> String {
        days == 1 ? language.text("1-DAY CHANGE") : language.format("%d-DAY CHANGE", days)
    }

    private func darkMetric(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WholeWordText(text: language.text(title)).font(APEXFont.mono(7)).tracking(1).foregroundStyle(.white.opacity(0.45))
            Text(value).font(APEXFont.mono(16)).foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func darkDataRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(language.text(title)).font(APEXFont.body(10, weight: .medium)).foregroundStyle(.white.opacity(0.46))
            Text(value).font(APEXFont.mono(15))
        }
    }

    private func darkPill(_ text: String, _ color: Color) -> some View {
        Text(text).font(APEXFont.body(10, weight: .bold, cap: 23)).foregroundStyle(.white)
            .padding(.horizontal, 11).padding(.vertical, 8).background(color.opacity(0.18), in: Capsule())
    }

    private func evidenceRow(_ text: String, date: String?, color: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Circle().fill(color.gradient).frame(width: 10, height: 10).padding(.top, 5)
            StackingRow(alignment: .top, spacing: 11) {
                Text(text).font(APEXFont.body(13, weight: .semibold, cap: 30)).frame(maxWidth: .infinity, alignment: .leading)
                if let date { Text(shortDate(date)).font(APEXFont.mono(9)).foregroundStyle(APEXColor.secondaryInk) }
            }
        }.padding(13).background(.white.opacity(0.48), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func assessmentBlock(_ title: String, lines: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(language.text(title)).font(APEXFont.mono(9)).tracking(1.3).foregroundStyle(tint)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .top, spacing: 8) {
                    Text(title == "WHAT IS WORKING" ? "✓" : "\(index + 1).")
                    Text(line).frame(maxWidth: .infinity, alignment: .leading)
                }.font(APEXFont.body(12, weight: .medium, cap: 27)).foregroundStyle(APEXColor.secondaryInk)
            }
        }.padding(16).background(tint.opacity(0.055), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func jointSlider(_ title: String, subtitle: String, value: Binding<Double>) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text(language.text(title)).font(APEXFont.display(17)).foregroundStyle(.white)
                Text(language.text(subtitle)).font(APEXFont.body(9, weight: .medium)).foregroundStyle(.white.opacity(0.43))
                Slider(value: value, in: 0...10, step: 1).tint(APEXColor.cyan)
                    .accessibilityLabel(language.text(title))
                    .accessibilityValue("\(Int(value.wrappedValue)) / 10")
            }
            Text("\(Int(value.wrappedValue))").font(APEXFont.mono(18, cap: 36)).foregroundStyle(APEXColor.ink)
                .frame(width: 53, height: 53).background(APEXColor.green, in: Circle())
        }.padding(14).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func loadJointCheck() {
        guard let latest = StrengthProgress.checkins(from: session.data.settings?.addons)
            .max(by: { $0.date < $1.date }) else { return }
        jointArms = Double(latest.arms)
        jointCore = Double(latest.core)
        jointLegs = Double(latest.legs)
        jointSaved = latest.date == session.data.accountDay()
    }

    private func saveJointCheck() {
        guard let operation = session.accountOperationLease() else { return }
        let checkin = StrengthProgress.JointCheckin(
            date: session.data.accountDay(), arms: Int(jointArms), core: Int(jointCore), legs: Int(jointLegs)
        )
        Task {
            do {
                // The list the briefing and the morning verdict read, in the shape the web writes.
                try await session.updateSettings({
                    $0.addons["joint_checkins"] = .array(StrengthProgress.checkinRows($0.addons, adding: checkin))
                }, operation: operation)
                guard session.accountOperationIsCurrent(operation) else { return }
                jointSaved = true
            } catch is CancellationError {
                return
            } catch {
                guard session.accountOperationIsCurrent(operation) else { return }
                session.showAlert(for: error)
            }
        }
    }

    private func shortDate(_ value: String) -> String {
        guard let date = ISO8601DateFormatter.apexDateOnly.date(from: value) else { return value }
        return date.formatted(.dateTime.day().month(.abbreviated).gregorian(language.language.locale))
    }

    private func signed(_ value: Double) -> String { language.decimal(abs(value) < 0.05 ? "0.0" : String(format: "%+.1f", value)) }
}

private struct AvatarStat: Identifiable {
    let key: String
    let name: String
    let value: Double
    let previous: Double?
    let color: Color
    let icon: String
    var id: String { key }
    var delta: Double? { previous.map { value - $0 } }
}

private struct AvatarEvidence: Identifiable {
    let id: String
    let text: String
    let date: String?
    let color: Color
}

/// The figures on the body index card and the home tile, computed once so they cannot disagree.
enum AvatarIndex {
    /// The whole-number score every surface prints.
    static func shown(_ overall: Double) -> Int {
        Int(min(100, max(0, overall)).rounded())
    }

    /// The next multiple of five above the printed score.
    static func nextUnlock(after overall: Double) -> Int {
        min(100, (shown(overall) / 5 + 1) * 5)
    }

    /// How far the printed score is into its current five-point step.
    static func stepProgress(_ overall: Double) -> Double {
        shown(overall) >= 100 ? 1 : Double(shown(overall) % 5) / 5
    }

    /// The best score reached after day zero, which only holds the chosen or default starting point.
    static func personalBest(_ history: [Double]) -> Double? {
        history.dropFirst().max() ?? history.last
    }

    /// The earlier snapshot a change is measured from, oldest first, and the days it really spans.
    /// A young account has no snapshot a full window back, so it is measured from its first day.
    static func comparison(in snapshots: [RPGSnapshot], window: Int) -> (snapshot: RPGSnapshot, days: Int)? {
        guard let latest = snapshots.last, let first = snapshots.first, first.date < latest.date else { return nil }
        if let earlier = baseline(in: snapshots, onOrBefore: FBDate.addDays(latest.date, -window)) { return (earlier, window) }
        return (first, FBDate.daysBetween(first.date, latest.date))
    }

    /// The last snapshot on or before a day, oldest first: where the screen and the report both start a change.
    static func baseline(in snapshots: [RPGSnapshot], onOrBefore cutoff: String) -> RPGSnapshot? {
        snapshots.last { $0.date <= cutoff }
    }

    /// The strongest and the limiting signal, or nil while every signal prints the same number.
    static func leaderAndLimiter(_ values: [Double]) -> (leader: Int, limiter: Int)? {
        guard Set(values.map { Int($0.rounded()) }).count > 1,
              let leader = values.indices.max(by: { values[$0] < values[$1] }),
              let limiter = values.indices.min(by: { values[$0] < values[$1] }) else { return nil }
        return (leader, limiter)
    }
}

struct MetabolicRhythm {
    let mealCount: Int
    let daysWithMeals: Int
    let timingVariation: Double?
    let score: Double?

    init(data: DashboardData, days: Int, now: Date = .now) {
        let zone = data.settings?.addons["time_zone"]?.stringValue.flatMap(TimeZone.init(identifier:)) ?? .current
        let today = MealTimingEngine.daylineDateKey(for: now, timeZone: zone.identifier)
        let first = FBDate.addDays(today, -(max(1, days) - 1))
        let owner = data.profile?.userID
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let whole = ISO8601DateFormatter()
        let meals = data.loggedMeals.filter { meal in
            guard meal.userID == owner, (first...today).contains(meal.localDate),
                  let at = fractional.date(from: meal.loggedAt) ?? whole.date(from: meal.loggedAt),
                  at <= now else { return false }
            return MealTimingEngine.daylineDateKey(for: at, timeZone: zone.identifier) == meal.localDate
        }
        mealCount = meals.count
        daysWithMeals = Set(meals.map(\.localDate)).count
        if let variation = MealTimingEngine.typicalTimingVariation(meals, timeZone: zone.identifier) {
            timingVariation = variation
            // A new account is judged on the days it has existed, not on the whole window.
            let joined = max(first, data.profile?.baselineDate ?? first)
            let window = min(max(1, days), max(1, FBDate.daysBetween(joined, today) + 1))
            let coverage = min(1, Double(daysWithMeals) / Double(window))
            let consistency = max(0, 1 - (timingVariation ?? 180) / 240)
            score = min(100, max(0, coverage * 70 + consistency * 30))
        } else {
            timingVariation = nil
            score = nil
        }
    }
}

private struct AvatarStatRow: View {
    @State private var language = LanguageState.shared
    @State private var fillFraction: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    let stat: AvatarStat

    private var targetFillFraction: CGFloat {
        CGFloat(min(max(stat.value / 100, 0.025), 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StackingRow {
                Label(language.text(stat.name), systemImage: stat.icon).font(APEXFont.body(13, weight: .bold, cap: 29))
                if !textSize.isAccessibilitySize { Spacer() }
                HStack {
                    Text("\(Int(stat.value.rounded()))").font(APEXFont.mono(13)).foregroundStyle(stat.color)
                    if let delta = stat.delta, abs(delta) >= 0.05 {
                        Text(language.decimal(String(format: "%@ %.1f", delta >= 0 ? "▲" : "▼", abs(delta))))
                            .font(APEXFont.mono(9)).foregroundStyle(delta >= 0 ? APEXColor.green : APEXColor.danger)
                    }
                }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(APEXColor.ink.opacity(0.07))
                    Capsule().fill(stat.color.gradient)
                        .frame(width: proxy.size.width * fillFraction)
                        .shadow(color: stat.color.opacity(0.3), radius: 8)
                }
            }.frame(height: 10)
        }
        .onAppear {
            if accessibilityReduceMotion {
                fillFraction = targetFillFraction
            } else {
                fillFraction = 0
                withAnimation(.easeOut(duration: 0.55)) {
                    fillFraction = targetFillFraction
                }
            }
        }
        .onChange(of: stat.value) { _, _ in
            if accessibilityReduceMotion {
                fillFraction = targetFillFraction
            } else {
                withAnimation(.easeOut(duration: 0.4)) {
                    fillFraction = targetFillFraction
                }
            }
        }
    }
}

/// The points a person chose at the start, in the drawing the Avatar page uses.
struct AvatarPointsChart: View {
    let points: [String: Int]

    var body: some View {
        AvatarRadarChart(stats: AvatarStartingPoints.domains.map { key, name in
            AvatarStat(key: key, name: name, value: Double(points[key, default: 0]), previous: nil, color: APEXColor.violet, icon: "")
        })
    }
}

private struct AvatarRadarChart: View {
    @State private var language = LanguageState.shared
    let stats: [AvatarStat]

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height) * 0.64
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let radius = size / 2
            Canvas { context, _ in
                guard stats.count > 2 else { return }
                for ring in 1...4 {
                    let scale = CGFloat(ring) / 4
                    var path = Path()
                    for index in stats.indices {
                        let point = radarPoint(index: index, count: stats.count, radius: radius * scale, center: center)
                        index == stats.startIndex ? path.move(to: point) : path.addLine(to: point)
                    }
                    path.closeSubpath()
                    /* Grid in ink rather than pale cyan. A cyan line at 15% on
                       a near-white card is invisible, which left the shape
                       floating with nothing to measure it against. The outer
                       ring is drawn hardest because it is the 100 mark. */
                    context.stroke(
                        path,
                        with: .color(APEXColor.ink.opacity(ring == 4 ? 0.22 : 0.10)),
                        lineWidth: ring == 4 ? 1.4 : 1
                    )
                }
                for index in stats.indices {
                    var spoke = Path(); spoke.move(to: center)
                    spoke.addLine(to: radarPoint(index: index, count: stats.count, radius: radius, center: center))
                    context.stroke(spoke, with: .color(APEXColor.ink.opacity(0.12)), lineWidth: 1)
                }
                var data = Path()
                for index in stats.indices {
                    let point = radarPoint(index: index, count: stats.count, radius: radius * CGFloat(min(1, max(0.02, stats[index].value / 100))), center: center)
                    index == stats.startIndex ? data.move(to: point) : data.addLine(to: point)
                }
                data.closeSubpath()
                context.fill(
                    data,
                    with: .linearGradient(
                        Gradient(colors: [APEXColor.violet.opacity(0.42), APEXColor.cyan.opacity(0.32)]),
                        startPoint: CGPoint(x: center.x, y: center.y - radius),
                        endPoint: CGPoint(x: center.x, y: center.y + radius)
                    )
                )
                context.stroke(data, with: .color(APEXColor.violet), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                /* A dot on each vertex, so a value can be read off the shape
                   instead of guessed from where the outline bends. */
                for index in stats.indices {
                    let point = radarPoint(
                        index: index, count: stats.count,
                        radius: radius * CGFloat(min(1, max(0.02, stats[index].value / 100))),
                        center: center
                    )
                    let dot = CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)
                    context.fill(Circle().path(in: dot), with: .color(.white))
                    context.stroke(Circle().path(in: dot), with: .color(APEXColor.violet), lineWidth: 2)
                }
            }
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                let point = radarPoint(index: index, count: stats.count, radius: radius + 34, center: center)
                VStack(spacing: 2) {
                    // The names keep their place around the shape, so a long one takes a smaller size. 76 points stay inside a 375 point phone's card.
                    ViewThatFits(in: .horizontal) {
                        ForEach([CGFloat(16), 12, 8], id: \.self) { cap in
                            WholeWordText(text: language.text(shortName(stat.name)))
                                .font(APEXFont.mono(8, weight: .semibold, cap: cap))
                        }
                    }
                    .tracking(0.4)
                    .foregroundStyle(APEXColor.secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    /* The number is the point of the chart, so it is the size
                       of something meant to be read at arm's length. */
                    Text("\(Int(stat.value.rounded()))")
                        .font(APEXFont.mono(14, weight: .bold, cap: 40))
                        .foregroundStyle(APEXColor.ink)
                }
                .frame(width: 76)
                // At the sides a long name stands below its corner, not on it.
                .position(x: point.x, y: point.y + (abs(point.y - center.y) < radius / 2 ? 12 : 0))
            }
        }
    }

    private func radarPoint(index: Int, count: Int, radius: CGFloat, center: CGPoint) -> CGPoint {
        let angle = -Double.pi / 2 + (Double(index) / Double(count)) * Double.pi * 2
        return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    private func shortName(_ name: String) -> String {
        switch name {
        case "Joint Health Balance": "JOINTS"
        case "Body Flexibility": "MOBILITY"
        case "Endurance & VO₂ max": "ENDURANCE"
        case "Upper Body Strength": "UPPER BODY"
        case "Core Strength": "CORE"
        case "Lower Body Strength": "LOWER BODY"
        default: name.uppercased()
        }
    }
}

private struct TrainingProfileCard: View {
    let profile: TrainingProfile90
    let unit: WeightUnit
    @State private var language = LanguageState.shared
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GlassCard(radius: 32, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("90-day training profile")).font(APEXFont.body(14, weight: .bold, cap: 38))
                Text(language.text(profile.category)).font(APEXFont.display(25, cap: 37))
                Text(language.dateRange(profile.from, profile.to))
                    .font(APEXFont.mono(11)).foregroundStyle(APEXColor.secondaryInk)
                ForEach(profile.metrics(language: language), id: \.key) { metric in
                    fact(metric.key, metric.value)
                        .font(APEXFont.body(14, weight: .medium, cap: 36))
                }
                if let note = profile.note {
                    Text(language.text(note)).font(APEXFont.body(12)).foregroundStyle(APEXColor.secondaryInk)
                }
                if let comparison = profile.matchedLoad {
                    Divider()
                    Text(language.text("Matched working load")).font(APEXFont.body(15, weight: .bold, cap: 42))
                    Text(language.text(comparison.exercise) + " · " + language.count(comparison.reps, one: "1 rep", many: "%d reps"))
                        .font(APEXFont.body(14, weight: .semibold, cap: 38))
                    fact("Previous 45 days", language.decimal(unit.format(kilograms: comparison.earlierKG)))
                    fact("Last 45 days", language.decimal(unit.format(kilograms: comparison.recentKG)))
                    Text(language.text("Median session-best load at the same rep count."))
                        .font(APEXFont.body(12, cap: 35)).foregroundStyle(APEXColor.secondaryInk)
                }
            }
        }
        .accessibilityIdentifier("avatar.training-profile")
    }

    /// The value below its name at the accessibility sizes, where the two leave no room for a whole word side by side.
    @ViewBuilder private func fact(_ name: String, _ value: String) -> some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(language.text(name))
                Text(value).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            LabeledContent(language.text(name), value: value)
        }
    }
}

private struct StrengthHistoryCard: View {
    @State private var language = LanguageState.shared
    @State private var selectedExercise = ""
    @State private var showAll = false
    @State private var regionFilter: StrengthProgress.BodyRegion?
    let families: [StrengthProgress.RankedFamily]
    let unit: WeightUnit

    var body: some View {
        let visible = families.filter { regionFilter == nil || $0.region == regionFilter }
        let loaded = families.flatMap(\.variants).filter { !$0.workingLoads.isEmpty }
        let active = loaded.first { $0.key == selectedExercise } ?? loaded.first
        GlassCard(radius: 32, padding: 20) {
            VStack(alignment: .leading, spacing: 15) {
                Text(language.text("STRENGTH HISTORY")).font(APEXFont.mono(10)).tracking(2).foregroundStyle(APEXColor.violet)
                // "Belastungssteigerung" takes a smaller size instead of breaking.
                ViewThatFits(in: .horizontal) {
                    ForEach([CGFloat(40), 29], id: \.self) { cap in
                        WholeWordText(text: language.text("Progressive overload")).font(APEXFont.display(25, cap: cap))
                    }
                }
                if let active {
                    Text(language.text("Heaviest recorded working load in each completed session."))
                        .font(APEXFont.body(12, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                    Menu {
                        Picker(language.text("Exercise"), selection: Binding(
                            get: { active.key }, set: { selectedExercise = $0 }
                        )) {
                            ForEach(StrengthProgress.BodyRegion.allCases, id: \.self) { region in
                                let options = loaded.filter { $0.region == region }
                                if !options.isEmpty {
                                    Section(language.text(region.rawValue)) {
                                        ForEach(options, id: \.key) { Text(loadTitle($0)).tag($0.key) }
                                    }
                                }
                            }
                        }
                    } label: {
                        // A label of its own: the one of a menu picker cuts a name of several lines.
                        HStack(spacing: 8) {
                            Text(loadTitle(active)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 44)
                    }
                    .tint(APEXColor.ink)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .accessibilityLabel(language.text("Exercise"))
                    .accessibilityValue(loadTitle(active))
                    .accessibilityIdentifier("avatar.load-picker")
                    let loads = active.workingLoads
                    TileRow(spacing: 10) {
                        historyMetric("First load", formattedLoad(loads.first?.kg))
                        historyMetric("Latest load", formattedLoad(loads.last?.kg))
                        historyMetric("Best working load", formattedLoad(
                            StrengthProgress.recordIndex(loads.map { ($0.kg, $0.reps) }).map { loads[$0].kg }))
                    }
                    loadChart(loads)
                } else {
                    Text(language.text("Record a working load in a completed workout to see your progress."))
                        .font(APEXFont.body(13, weight: .medium, cap: 38)).foregroundStyle(APEXColor.secondaryInk)
                }
                Divider()
                Text(language.text("Most performed exercises")).font(APEXFont.display(20))
                Text(language.text("Each completed workout counts once per exercise family."))
                    .font(APEXFont.body(12, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                if !families.isEmpty {
                    Picker(language.text("Most performed exercises"), selection: $regionFilter) {
                        Text(language.text("All")).tag(nil as StrengthProgress.BodyRegion?)
                        Text(language.text("Lower body")).tag(Optional(StrengthProgress.BodyRegion.lower))
                        Text(language.text("Upper body")).tag(Optional(StrengthProgress.BodyRegion.upper))
                    }
                    .pickerStyle(.menu).tint(APEXColor.ink)
                    .onChange(of: regionFilter) { _, _ in showAll = false }
                }
                if visible.isEmpty {
                    Text(language.text(regionFilter == nil ? "No recorded exercises yet." : "No recorded exercises in this group."))
                        .font(APEXFont.body(13, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
                } else {
                    HStack {
                        Text(language.text("Exercise")); Spacer(); Text(language.text("Sessions"))
                    }
                    .font(APEXFont.mono(10)).foregroundStyle(APEXColor.secondaryInk)
                    ForEach(visible.prefix(showAll ? visible.count : 5), id: \.key) { family in
                        if family.showsVariants {
                            DisclosureGroup {
                                ForEach(family.variants, id: \.key) { variant in
                                    rankingRow(variant.name, sessions: variant.sessionCount)
                                        .padding(.leading, 12).foregroundStyle(APEXColor.secondaryInk)
                                }
                            } label: {
                                rankingRow(family.name, sessions: family.sessionCount)
                            }
                        } else {
                            rankingRow(family.name, sessions: family.sessionCount)
                        }
                    }
                    if visible.count > 5 {
                        Button(language.text(showAll ? "Show fewer exercises" : "Show all exercises")) { showAll.toggle() }
                            .font(APEXFont.body(13, weight: .semibold))
                    }
                }
            }
        }
    }

    private func rankingRow(_ name: String, sessions: Int) -> some View {
        HStack {
            Text(language.text(name))
            Spacer()
            Text(sessions.formatted()).monospacedDigit()
        }
        .font(APEXFont.body(13, weight: .medium, cap: 27))
        .accessibilityElement(children: .combine)
    }

    private func formattedLoad(_ value: Double?) -> String {
        value.map { language.decimal(unit.format(kilograms: $0)) } ?? "—"
    }

    private func loadTitle(_ item: StrengthProgress.ExerciseHistory) -> String {
        let title = item.titleParts(language)
        return [title.main, title.variation, String(item.sessionCount)].compactMap { $0 }.joined(separator: " · ")
    }

    private var loadAxisTitle: String {
        language.text(unit == .kilograms ? "Working load (kg)" : "Working load (lb)")
    }

    @ViewBuilder
    private func loadChart(_ points: [StrengthProgress.WorkingLoad]) -> some View {
        if let first = points.first, let last = points.last,
           let axis = WorkoutChartCalendar(from: first.date, to: last.date, intervals: 3) {
            Chart(points, id: \.sessionID) { point in
                if let date = APEXDateMath.date(from: point.date) {
                    AreaMark(x: .value("Date", axis.position(date)),
                             y: .value(loadAxisTitle, unit.value(fromKilograms: point.kg)))
                        .foregroundStyle(LinearGradient(colors: [APEXColor.violet.opacity(0.22), .clear],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Date", axis.position(date)),
                             y: .value(loadAxisTitle, unit.value(fromKilograms: point.kg)))
                        .lineStyle(StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(APEXColor.violet)
                    PointMark(x: .value("Date", axis.position(date)),
                              y: .value(loadAxisTitle, unit.value(fromKilograms: point.kg)))
                        .symbolSize(point.sessionID == last.sessionID ? 42 : 16)
                        .foregroundStyle(APEXColor.violet)
                }
            }
            .chartXScale(domain: 0...1)
            .chartXAxis {
                AxisMarks(values: axis.ticks.map(axis.position)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
                    if axis.ticks.indices.contains(value.index) {
                        AxisValueLabel { Text(verbatim: axis.label(axis.ticks[value.index], locale: language.language.locale)) }
                    }
                }
            }
            .chartYAxisLabel(loadAxisTitle)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(height: 180)
            // iOS 27 merges the marks of a point and speaks its place on the axis, "0.5 to 0.6", instead of its day.
            .accessibilityRepresentation {
                HStack(spacing: 0) {
                    ForEach(points, id: \.sessionID) { point in
                        Text(language.dateKey(point.date))
                            .accessibilityValue(formattedLoad(point.kg))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
    }

    private func historyMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            WholeWordText(text: language.text(title)).font(APEXFont.body(8, weight: .medium)).foregroundStyle(APEXColor.secondaryInk)
            Text(value)
                .font(APEXFont.mono(11))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct AvatarHero: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    let profile: Profile?
    @State private var pulse = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 40, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.03, green: 0.04, blue: 0.10), Color(red: 0.11, green: 0.05, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().stroke(APEXColor.violet.opacity(0.35), lineWidth: 1).frame(width: pulse ? 245 : 215).opacity(pulse ? 0.15 : 0.7)
            Circle().fill(APEXColor.violet.opacity(0.16)).frame(width: 205, height: 205).blur(radius: 20)
            AccountPortrait(profile: profile)
                .scaledToFit().frame(height: 285).mask(RoundedRectangle(cornerRadius: 38, style: .continuous))
            VStack {
                Spacer()
                HStack {
                    /* The name only. The overall score has its own card
                       directly underneath, and printing it twice made the
                       second one look like a different number. */
                    Text(profile?.shownName ?? "FITR MAX")
                        .font(APEXFont.display(24))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(); Image(systemName: "waveform.path.ecg").font(.system(size: 27, weight: .semibold))
                }.foregroundStyle(.white).padding(20).background(.black.opacity(0.26))
            }
        }
        .frame(height: 330).clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
        .shadow(color: APEXColor.violet.opacity(0.22), radius: 30, y: 14)
        /* Never settles, so Reduce Motion turns it off entirely rather than
           shortening it. */
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

struct AvatarStartingPointsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var entries: [String: String]
    @FocusState private var editing: String?
    private var points: [String: Int] {
        entries.compactMapValues { text in
            guard let value = Int(typed: text), (0...100).contains(value) else { return nil }
            return value
        }
    }
    @State private var saving = false
    @State private var errorMessage: String?
    let save: ([String: Int]) async throws -> Void

    let onSignOut: (() -> Void)?

    init(initial: [String: Int]?, onSignOut: (() -> Void)? = nil, save: @escaping ([String: Int]) async throws -> Void) {
        _entries = State(initialValue: (initial ?? AvatarStartingPoints.balanced).mapValues { String($0) })
        self.save = save
        self.onSignOut = onSignOut
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(language.text("Distribute 300 points across six Avatar stats. These are game scores you choose. Logged activity changes them over time."))
                    Text(language.text("You can save your starting points once."))
                    Text(language.format("%d / 300 points", points.values.reduce(0, +)))
                        .font(.headline.monospacedDigit())
                }
                ForEach(AvatarStartingPoints.domains, id: \.0) { key, title in
                    VStack(alignment: .leading) {
                        StackingRow {
                            Text(language.text(title)).dynamicTypeSize(...DynamicTypeSize.accessibility2)
                            if !textSize.isAccessibilitySize { Spacer() }
                            HStack {
                                if editing == key { HideKeyboardButton { editing = nil } }
                                TextField("0–100", text: Binding(
                                    get: { entries[key] ?? "" }, set: { entries[key] = $0 }
                                ))
                                .keyboardType(.numberPad)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: textSize.isAccessibilitySize ? 190 : 76)
                                .focused($editing, equals: key)
                                .accessibilityLabel(language.text(title))
                                .accessibilityIdentifier("avatar.points." + key)
                            }
                        }
                        Slider(value: Binding(get: { Double(points[key] ?? 0) }, set: { entries[key] = String(Int($0)) }),
                               in: 0...100, step: 1)
                            .accessibilityLabel(language.text(title))
                    }
                }
                if let errorMessage { Text(language.text(errorMessage)).foregroundStyle(.red) }
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(saving)
            .safeAreaInset(edge: .bottom) {
                // The points are saved once, so this stays away from the number pad.
                if editing == nil {
                    Button {
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                try await save(points)
                                dismiss()
                            } catch is CancellationError { dismiss() }
                            catch { errorMessage = AuthFailureCopy.key(for: error) }
                        }
                    } label: {
                        Text(language.text("Save starting points")).font(APEXFont.body(17, weight: .bold, cap: 48))
                    }
                    .buttonStyle(APEXPrimaryButtonStyle())
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
                    .disabled(AvatarStartingPoints.stats(points) == nil || saving)
                    .accessibilityIdentifier("avatar.starting-points.save")
                }
            }
            .navigationTitle(language.text("Choose starting points"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if let onSignOut {
                        Button(language.text("Sign out"), action: onSignOut).disabled(saving)
                    } else {
                        Button(language.text("Cancel")) { dismiss() }.disabled(saving)
                    }
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }
}

private struct AvatarReportExportControl: View {
    let account: AccountOperationLease
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var showingPeriods = false
    @State private var period: AvatarReportPeriod = .allTime
    @State private var includeAwards = true
    @State private var customFrom = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var customTo = Date.now

    var body: some View {
        Button {
            customTo = session.data.accountCalendarDate()
            customFrom = Calendar.current.date(byAdding: .month, value: -1, to: customTo) ?? customTo
            showingPeriods = true
        } label: {
            Label(language.text("Share Avatar report"), systemImage: "square.and.arrow.up")
                .labelStyle(.iconOnly)
                .font(.system(size: 17))
                .frame(width: 44, height: 44)
                .background(APEXColor.green.opacity(0.1), in: Circle())
        }
        .foregroundStyle(APEXColor.green)
        .accessibilityIdentifier("avatar.share-report")
        .sheet(isPresented: $showingPeriods) {
            NavigationStack {
                Form {
                    Picker(language.text("Report period"), selection: $period) {
                        ForEach(AvatarReportPeriod.allCases) { option in
                            Text(language.text(option.rawValue)).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .accessibilityIdentifier("avatar.report-period")
                    if period == .custom {
                        let end = session.data.accountCalendarDate()
                        DatePicker(language.text("From"), selection: $customFrom, in: ...min(customTo, end), displayedComponents: .date)
                        DatePicker(language.text("To"), selection: $customTo, in: min(customFrom, end)...end, displayedComponents: .date)
                    }
                    if session.accountOperationIsCurrent(account) {
                        let today = session.data.accountDay()
                        let earliest = period == .allTime ? AvatarReport.earliestDate(in: session.data, owner: account.ownerID, today: today) : today
                        if let dates = period.resolve(today: today, earliest: earliest, customFrom: customFrom.apexDateKey,
                                                      customTo: customTo.apexDateKey) {
                            Text(language.dateRange(dates.lowerBound, dates.upperBound))
                            Toggle(language.text("Include awards and quests"), isOn: $includeAwards)
                                .tint(APEXColor.green)
                                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                                .accessibilityIdentifier("avatar.report-awards")
                            let report = AvatarReport.scoped(ownerID: account.ownerID, data: session.data,
                                partialScores: session.avatarDomainScores, period: period, dates: dates, today: today,
                                includeAwards: includeAwards, events: session.brainSynergies)
                            ShareLink(item: report, preview: SharePreview(report.fileName)) {
                                Label(language.text("Share Avatar report"), systemImage: "square.and.arrow.up")
                            }
                            .id(includeAwards)
                            .accessibilityIdentifier("avatar.share-selected-report")
                        }
                    }
                }
                .navigationTitle(language.text("Share Avatar report"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(language.text("Cancel")) { showingPeriods = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}
