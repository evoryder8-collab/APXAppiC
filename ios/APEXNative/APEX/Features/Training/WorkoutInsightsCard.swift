import SwiftUI

private enum WorkoutInsightRangeMode: String, CaseIterable, Identifiable {
    case day
    case week
    case year
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .year: "Year"
        case .custom: "Custom"
        }
    }
}

private struct WorkoutInsightMetric: Identifiable {
    let id: String
    let label: String
    let value: String
}

struct WorkoutInsightsCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var mode: WorkoutInsightRangeMode = .week
    @State private var customFrom = Calendar.apexGregorian.date(byAdding: .year, value: -1, to: .now) ?? .now
    @State private var customTo = Date.now
    @State private var rendered: (url: URL, summary: WorkoutInsights.Summary)?
    @State private var rendering = false
    @State private var errorMessage: String?
    @State private var expanded: Bool

    let anchorDate: String
    let accent: Color
    let collapsedInitially: Bool

    init(anchorDate: String, accent: Color = APEXColor.violet, collapsedInitially: Bool = false) {
        self.anchorDate = anchorDate
        self.accent = accent
        self.collapsedInitially = collapsedInitially
        _expanded = State(initialValue: !collapsedInitially)
    }

    private var ownerID: UUID? {
        session.profile?.userID ?? session.data.settings?.userID
    }

    private var range: (from: String, to: String) {
        switch mode {
        case .day:
            return (anchorDate, anchorDate)
        case .week:
            return (APEXDateMath.adding(days: -6, to: anchorDate), anchorDate)
        case .year:
            return (movingAnchorByYears(-1), anchorDate)
        case .custom:
            return (min(customFrom.apexDateKey, customTo.apexDateKey), max(customFrom.apexDateKey, customTo.apexDateKey))
        }
    }

    private var summary: WorkoutInsights.Summary {
        guard let ownerID else {
            return WorkoutInsights.summarize(
                ownerID: UUID(), from: range.from, to: range.to,
                sessions: [], logs: [], importedActivities: []
            )
        }
        return WorkoutInsights.summarize(
            ownerID: ownerID,
            from: range.from,
            to: range.to,
            sessions: session.data.workoutSessions,
            logs: session.data.workoutLogs,
            importedActivities: session.data.importedActivities,
            orbitRuns: session.data.orbitRuns,
            exercises: session.data.exercises,
            separations: WearableWorkoutLinking.separations(in: session.data.settings, ownerID: ownerID),
            bodyKG: { WorkoutReceipt.bodyKG(ownerID: ownerID, data: session.data, on: $0) }
        )
    }

    private func metrics(_ summary: WorkoutInsights.Summary) -> [WorkoutInsightMetric] {
        [
            .init(id: "workouts", label: language.text("Workouts"), value: integer(summary.workouts)),
            .init(id: "days", label: language.text("Active days"), value: integer(summary.activeDays)),
            .init(id: "time", label: language.text("Recorded time"), value: duration(summary.durationMinutes)),
            .init(id: "energy", label: language.text("Active energy"), value: optional(summary.activeEnergyKcal, unit: "kcal")),
            .init(id: "reps", label: language.text("Reps"), value: integer(summary.reps)),
            .init(id: "sets", label: language.text("Sets / efforts"), value: integer(summary.sets)),
            .init(id: "volume", label: language.text("Recorded volume"), value: optional(summary.volumeKG, unit: "kg") + summary.volumeMarker),
            .init(id: "distance", label: language.text("Distance"), value: optional(summary.distanceKM, unit: "km", digits: 2)),
        ] + (summary.bodyweightWorkKG.map {
            [WorkoutInsightMetric(id: "bodyweight", label: language.text("Bodyweight work"), value: "≈ " + optional($0, unit: "kg"))]
        } ?? [])
    }

    var body: some View {
        GlassCard(radius: 28, padding: 18) {
            VStack(alignment: .leading, spacing: expanded ? 14 : 0) {
                Button(action: toggleExpanded) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(language.text("FITR MAX WORKOUT INSIGHTS"))
                                .font(APEXFont.mono(9, weight: .bold))
                                .tracking(1.5)
                                .foregroundStyle(accent)
                            Text(language.text("Workout insights"))
                                .font(APEXFont.display(20, cap: 33))
                                .foregroundStyle(APEXColor.ink)
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout-insights-toggle")
                .accessibilityLabel(language.text("Workout insights"))
                .accessibilityValue(language.text(expanded ? "Expanded" : "Collapsed"))

                if expanded {
                let summary = self.summary
                StackingRow(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(summary.localizedRange(locale: language.language.locale))
                            .font(APEXFont.body(11, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !textSize.isAccessibilitySize { Spacer(minLength: 4) }
                    if let rendered, rendered.summary == summary {
                        ShareLink(item: rendered.url) {
                            Label(language.shortText("Share PNG"), systemImage: "square.and.arrow.up")
                                .font(APEXFont.body(11, weight: .bold))
                                .frame(minHeight: 42)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .accessibilityIdentifier("workout-insights-share")
                    } else {
                        Button {
                            renderPNG(summary)
                        } label: {
                            if rendering {
                                ProgressView().tint(.white)
                            } else {
                                Label(language.shortText("Export PNG"), systemImage: "photo.on.rectangle.angled")
                                    .font(APEXFont.body(11, weight: .bold))
                            }
                        }
                        .frame(minHeight: 42)
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .disabled(rendering)
                        .accessibilityIdentifier("workout-insights-export")
                    }
                }

                TileRow(spacing: 4) {
                    ForEach(WorkoutInsightRangeMode.allCases) { option in
                        rangeButton(option)
                    }
                }
                .padding(4)
                .background(APEXColor.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
                .accessibilityElement(children: .contain)

                if mode == .custom {
                    HStack(spacing: 10) {
                        customDatePicker("From", selection: $customFrom, range: Date.distantPast...customTo)
                        customDatePicker("To", selection: $customTo, range: customFrom...Date.now)
                    }
                }

                if let years = summary.anniversaryYears {
                    Text("\(years) \(language.text(years == 1 ? "YEAR ANNIVERSARY" : "YEARS ANNIVERSARY"))")
                        .font(APEXFont.mono(11, weight: .bold))
                        .tracking(1.1)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .foregroundStyle(.white)
                        .background(accent.gradient, in: RoundedRectangle(cornerRadius: 15))
                        .accessibilityIdentifier("workout-insights-anniversary")
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: textSize >= .xxxLarge ? 1 : 2), spacing: 9) {
                    ForEach(metrics(summary)) { metric in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(metric.label.uppercased(with: language.language.locale))
                                .font(APEXFont.mono(8, weight: .bold))
                                .tracking(0.7)
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(metric.value)
                                .font(APEXFont.display(18))
                                .foregroundStyle(APEXColor.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .padding(12)
                        .background(.white.opacity(0.58), in: RoundedRectangle(cornerRadius: 17))
                    }
                }

                Text(language.text(summary.noteKey))
                    .font(APEXFont.body(10, weight: .semibold))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)

                if summary.countsBeyondTyped {
                    Text(language.text("Each dumbbell and each side counts."))
                        .font(APEXFont.body(10, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(APEXFont.body(11, weight: .semibold))
                        .foregroundStyle(APEXColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout-insights-card")
        .onAppear(perform: useOldestEvidenceForCustomRange)
        .onChange(of: ownerID) { _, _ in
            rendered = nil
            expanded = !collapsedInitially
        }
    }

    private func toggleExpanded() {
        if reduceMotion {
            expanded.toggle()
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
        }
    }

    private func rangeButton(_ option: WorkoutInsightRangeMode) -> some View {
        let isSelected = mode == option
        let foreground = isSelected ? Color.white : APEXColor.secondaryInk
        return Button {
            mode = option
        } label: {
            Text(language.shortText(option.title))
                .font(APEXFont.body(10, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(foreground)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(accent.gradient)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityIdentifier("workout-insights-range-\(option.rawValue)")
    }

    private func customDatePicker(_ title: String, selection: Binding<Date>, range: ClosedRange<Date>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(language.text(title))
                .font(APEXFont.mono(8, weight: .bold))
                .foregroundStyle(APEXColor.secondaryInk)
            DatePicker(language.text(title), selection: selection, in: range, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
                .environment(\.locale, language.language.locale)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func movingAnchorByYears(_ years: Int) -> String {
        guard let date = ISO8601DateFormatter.apexDateOnly.date(from: anchorDate),
              let moved = Calendar.apexGregorian.date(byAdding: .year, value: years, to: date) else { return anchorDate }
        return moved.apexDateKey
    }

    private func useOldestEvidenceForCustomRange() {
        guard let ownerID else { return }
        let dates = session.data.workoutSessions
            .filter { $0.userID == ownerID && $0.completed }
            .map(\.date)
            + session.data.importedActivities
                .filter { $0.userID == ownerID && $0.hiddenAt == nil }
                .map(\.date)
        if let oldest = dates.min(), let date = ISO8601DateFormatter.apexDateOnly.date(from: oldest) {
            customFrom = date
        }
        if let date = ISO8601DateFormatter.apexDateOnly.date(from: anchorDate) { customTo = date }
    }

    private func integer(_ value: Int) -> String {
        value.formatted(.number.locale(language.language.locale))
    }

    private func optional(_ value: Double?, unit: String, digits: Int = 0) -> String {
        guard let value else { return "—" }
        return "\(Self.figure(value, digits: digits, locale: language.language.locale)) \(unit)"
    }

    /// Halves round up, as `rounded()` does on the share poster and the receipt, so 112.5 kg reads 113 everywhere.
    static func figure(_ value: Double, digits: Int = 0, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).rounded(rule: .toNearestOrAwayFromZero).locale(locale))
    }

    private func duration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        let hourUnit = language.shortText("h")
        let minuteUnit = language.shortText("min")
        if hours == 0 { return "\(integer(remainder)) \(minuteUnit)" }
        if remainder == 0 { return "\(integer(hours)) \(hourUnit)" }
        return "\(integer(hours)) \(hourUnit) \(integer(remainder)) \(minuteUnit)"
    }

    @MainActor
    private func renderPNG(_ summary: WorkoutInsights.Summary) {
        rendering = true
        defer { rendering = false }
        do {
            let url = try WorkoutInsightsPoster.render(
                summary: summary,
                athleteName: PersonName.shown(session.profile?.displayName),
                rangeLabel: summary.localizedRange(locale: language.language.locale),
                accent: accent,
                labels: .init(language: language, noteKey: summary.noteKey)
            )
            rendered = (url, summary)
            errorMessage = nil
        } catch {
            errorMessage = language.text("The workout card could not be rendered.")
        }
    }
}

private struct WorkoutInsightsPosterLabels {
    let title: String
    let workouts: String
    let activeDays: String
    let time: String
    let energy: String
    let reps: String
    let sets: String
    let volume: String
    let distance: String
    let anniversary: String
    let oneYear: String
    let years: String
    let locale: Locale
    let verified: String
    let hourUnit: String
    let minuteUnit: String

    @MainActor
    init(language: LanguageState, noteKey: String) {
        title = language.text("Workout insights")
        workouts = language.text("Workouts")
        activeDays = language.text("Active days")
        time = language.text("Recorded time")
        energy = language.text("Active energy")
        reps = language.text("Reps")
        sets = language.text("Sets / efforts")
        volume = language.text("Recorded volume")
        distance = language.text("Distance")
        anniversary = language.text("Anniversary")
        oneYear = language.text("1 year")
        years = language.text("%d years")
        locale = language.language.locale
        verified = language.text(noteKey)
        hourUnit = language.shortText("h")
        minuteUnit = language.shortText("min")
    }
}

private struct WorkoutInsightsArtwork: View {
    let summary: WorkoutInsights.Summary
    let athleteName: String
    let rangeLabel: String
    let accent: Color
    let labels: WorkoutInsightsPosterLabels

    private var values: [(String, String)] {
        [
            (labels.workouts, "\(summary.workouts)"),
            (labels.activeDays, "\(summary.activeDays)"),
            (labels.time, posterDuration(summary.durationMinutes)),
            (labels.energy, summary.activeEnergyKcal.map { "\(Int($0.rounded())) kcal" } ?? "—"),
            (labels.reps, "\(summary.reps)"),
            (labels.sets, "\(summary.sets)"),
            (labels.volume, summary.volumeKG.map { "\(Int($0.rounded())) kg" + summary.volumeMarker } ?? "—"),
            (labels.distance, summary.distanceKM.map { String(format: "%.2f km", locale: labels.locale, $0) } ?? "—"),
        ]
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.998, green: 0.992, blue: 0.972),
                    Color(red: 0.998, green: 0.965, blue: 0.78),
                    Color(red: 0.965, green: 0.925, blue: 1)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color(red: 0.72, green: 0.39, blue: 1).opacity(0.30))
                .frame(width: 270)
                .blur(radius: 58)
                .offset(x: 145, y: -185)
            Circle()
                .fill(Color(red: 1, green: 0.82, blue: 0.15).opacity(0.32))
                .frame(width: 250)
                .blur(radius: 54)
                .offset(x: -150, y: 220)
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("FITR MAX")
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .tracking(3)
                            .foregroundStyle(Color(red: 0.45, green: 0.16, blue: 0.78))
                        Text(labels.title)
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(Color(red: 0.14, green: 0.07, blue: 0.24))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(athleteName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 0.32, green: 0.27, blue: 0.38))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(rangeLabel)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.38, green: 0.33, blue: 0.43))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let years = summary.anniversaryYears {
                        VStack(spacing: 2) {
                            Text((years == 1 ? labels.oneYear : String(format: labels.years, years)).uppercased(with: labels.locale)).font(.system(size: 14, weight: .black, design: .rounded))
                            Text(labels.anniversary.uppercased()).font(.system(size: 6, weight: .black, design: .monospaced)).tracking(0.8)
                        }
                        .foregroundStyle(Color(red: 0.15, green: 0.07, blue: 0.24))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 1, green: 0.88, blue: 0.28), Color(red: 0.72, green: 0.39, blue: 1)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 12)
                        )
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(Array(values.enumerated()), id: \.offset) { index, item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.0.uppercased())
                                .font(.system(size: 6, weight: .black, design: .monospaced))
                                .tracking(0.35)
                                .foregroundStyle(Color(red: 0.35, green: 0.30, blue: 0.40))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(item.1)
                                .font(.system(size: 14, weight: .black, design: .rounded))
                                .foregroundStyle(index < 3 ? Color(red: 0.45, green: 0.16, blue: 0.78) : Color(red: 0.14, green: 0.07, blue: 0.24))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 51, alignment: .leading)
                        .padding(10)
                        .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(red: 0.37, green: 0.19, blue: 0.52).opacity(0.12), lineWidth: 0.7))
                    }
                }
                Spacer(minLength: 0)
                Text(labels.verified)
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(Color(red: 0.35, green: 0.30, blue: 0.40))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(30)
        }
        .padding(6)
        .background(Color(red: 0.998, green: 0.992, blue: 0.972))
        .overlay(
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .strokeBorder(Color(red: 0.37, green: 0.19, blue: 0.52).opacity(0.20), lineWidth: 1)
                .padding(6)
        )
    }

    private func posterDuration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours == 0 { return "\(remainder) \(labels.minuteUnit)" }
        if remainder == 0 { return "\(hours) \(labels.hourUnit)" }
        return "\(hours) \(labels.hourUnit) \(remainder) \(labels.minuteUnit)"
    }
}

private enum WorkoutInsightsPoster {
    @MainActor
    static func render(
        summary: WorkoutInsights.Summary,
        athleteName: String,
        rangeLabel: String,
        accent: Color,
        labels: WorkoutInsightsPosterLabels
    ) throws -> URL {
        let artwork = WorkoutInsightsArtwork(summary: summary, athleteName: athleteName, rangeLabel: rangeLabel, accent: accent, labels: labels)
            .frame(width: 360, height: 500)
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = 3
        guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
        let url = FileManager.default.temporaryDirectory.appending(path: "apex-workout-insights-\(summary.from)-\(summary.to).png")
        try data.write(to: url, options: .atomic)
        return url
    }
}
