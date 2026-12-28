import SwiftUI

/// The first look at the own plan, after the questions and before any permission. One page, one button.
struct PlanRevealView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var hasLanded = false
    @State private var guide: Guide?
    let reveal: PlanReveal
    let onContinue: () -> Void

    private struct Guide: Identifiable {
        let id = UUID()
        let briefing: TrainingInduction.PlanBriefing
    }

    /// Nothing arrives with a bounce for a person who waits for a clinician.
    private var isCalm: Bool { reduceMotion || reveal.kind == .clearance }

    var body: some View {
        ZStack {
            AuroraField(animated: !reduceMotion).ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(language.text(title))
                            .font(APEXFont.display(30, cap: 38))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("reveal-title")
                        if reveal.kind == .clearance { clinicianNote }
                        if reveal.kind == .targets {
                            Text(language.text("Build a plan when you want one"))
                                .font(APEXFont.body(16))
                                .foregroundStyle(APEXColor.secondaryInk)
                        } else {
                            week.scaleEffect(hasLanded || isCalm ? 1 : 0.92)
                        }
                        daily
                        if let points = reveal.points { avatar(points) }
                        if reveal.kind != .targets {
                            Button { openGuide() } label: {
                                Text(language.text("Plan guide"))
                                    .font(APEXFont.body(14, weight: .semibold))
                                    .foregroundStyle(APEXColor.violet)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("reveal-plan-guide")
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
                }
                .scrollBounceBehavior(.basedOnSize)
                // Otherwise the page scrolls through the clock.
                .clipped()
                Button(action: onContinue) {
                    HStack {
                        Text(language.text("Continue"))
                        Image(systemName: "arrow.right")
                    }
                }
                .buttonStyle(APEXPrimaryButtonStyle())
                .accessibilityIdentifier("reveal-continue")
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
        }
        .opacity(hasLanded ? 1 : 0)
        .onAppear { withAnimation(isCalm ? APEXMotion.calm : APEXMotion.land) { hasLanded = true } }
        .fullScreenCover(item: $guide) { guide in
            PlanBriefingDeck(briefing: guide.briefing, onDismiss: { self.guide = nil }, onOpenPlan: { self.guide = nil })
        }
    }

    private var title: String {
        switch reveal.kind {
        case .plan: "Your plan is ready"
        case .clearance: "Your plan waits for your clinician."
        case .targets: "Your targets are ready"
        }
    }

    private var clinicianNote: some View {
        Label(
            language.text("Your plan will stay in clearance mode until a qualified clinician says loaded training is appropriate."),
            systemImage: "cross.case.fill"
        )
        .font(APEXFont.body(14, weight: .semibold, cap: 34))
        .foregroundStyle(.red)
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("reveal-clinician")
    }

    // MARK: - The week

    private var week: some View {
        GlassCard(radius: 26, padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text(language.format(reveal.kind == .clearance ? "%d easy sessions a week" : "%d sessions a week", reveal.sessions))
                    .font(APEXFont.display(26, cap: 38))
                    .fixedSize(horizontal: false, vertical: true)
                if !textSize.isAccessibilitySize { dayCircles }
                VStack(alignment: .leading, spacing: 4) {
                    Text(dayNames).font(APEXFont.body(16, weight: .semibold)).accessibilityIdentifier("reveal-days")
                    Group {
                        if let minutes = minutesLine { Text(minutes) }
                        if let length = reveal.lengthLine(language) { Text(length) }
                    }
                    .font(APEXFont.body(15))
                    .foregroundStyle(APEXColor.secondaryInk)
                }
                .fixedSize(horizontal: false, vertical: true)
                if let asked = reveal.askedSessions {
                    Text(language.format("You selected %d days. Your recovery answers currently set the starting plan to %d.", asked, reveal.sessions))
                        .font(APEXFont.body(13, weight: .semibold))
                        .foregroundStyle(APEXColor.amberDeep)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("reveal-fewer-sessions")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reveal-week")
    }

    private var dayCircles: some View {
        HStack(spacing: 0) {
            ForEach(1...7, id: \.self) { day in
                let trains = reveal.weekdays.contains(day)
                Text(symbols(\.veryShortStandaloneWeekdaySymbols)[day % 7])
                    .font(APEXFont.body(15, weight: .bold, cap: 22))
                    .foregroundStyle(trains ? APEXColor.ink : APEXColor.secondaryInk)
                    .frame(width: 38, height: 38)
                    .background(trains ? APEXColor.amber : APEXColor.ink.opacity(0.06), in: Circle())
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private var dayNames: String {
        reveal.weekdays.map { symbols(\.standaloneWeekdaySymbols)[$0 % 7] }
            .formatted(.list(type: .and, width: .narrow).locale(language.language.locale))
    }

    /// Sunday first, as Foundation has them.
    private func symbols(_ kind: KeyPath<Calendar, [String]>) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = language.language.locale
        return calendar[keyPath: kind]
    }

    private var minutesLine: String? {
        reveal.minutes.map {
            $0.lowerBound == $0.upperBound
                ? language.format("About %d minutes each", $0.lowerBound)
                : language.format("About %d to %d minutes each", $0.lowerBound, $0.upperBound)
        }
    }

    // MARK: - The day

    private var daily: some View {
        GlassCard(radius: 26, padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text(language.text("Daily targets")).font(APEXFont.body(15, weight: .bold))
                TileRow(spacing: 14) {
                    if let daily = reveal.daily {
                        figure(language.format("%d kcal", daily.calories), "Calories")
                        figure(language.format("%d g", daily.proteinG), "Protein")
                    }
                    figure(litres(reveal.water.lowerBound), "Water")
                }
                if reveal.water.upperBound > reveal.water.lowerBound {
                    Text(language.format("More water on training days, up to %@", litres(reveal.water.upperBound).unbroken))
                        .font(APEXFont.body(13))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(reveal.daily?.notes ?? reveal.dailyBlocked, id: \.self) { reason in
                    Text(language.text(reason.message))
                        .font(APEXFont.body(13))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reveal-daily")
    }

    /// Two places, as on the water page: a goal goes in steps of 50 mL.
    private func litres(_ ml: Int) -> String { language.format("%.2f L", Double(ml) / 1_000) }

    private func figure(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // The no-break space keeps the figure with its unit.
            Text(value.replacing(" ", with: "\u{00A0}")).font(APEXFont.display(20, cap: 38)).monospacedDigit()
            Text(language.text(name)).font(APEXFont.body(13)).foregroundStyle(APEXColor.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - The Avatar

    private func avatar(_ points: [String: Int]) -> some View {
        GlassCard(radius: 26, padding: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(language.text("Avatar")).font(APEXFont.body(15, weight: .bold))
                Text(language.text("You start with the points you chose"))
                    .font(APEXFont.body(14))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                if textSize.isAccessibilitySize {
                    ForEach(AvatarStartingPoints.domains, id: \.0) { key, title in
                        StackingRow {
                            Text(language.text(title)).font(APEXFont.body(15, cap: 34))
                            Text(String(points[key, default: 0])).font(APEXFont.body(15, weight: .bold))
                        }
                    }
                } else {
                    AvatarPointsChart(points: points).frame(height: 250).padding(.top, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reveal-avatar")
    }

    private func openGuide() {
        guard let plan = session.data.settings?.addons["training_induction"]?.objectValue else { return }
        guide = Guide(briefing: TrainingInductionPanel.briefing(
            for: TrainingInduction.input(from: plan, fallbackStartDate: Date().apexDateKey), session: session, language: language
        ))
    }
}
