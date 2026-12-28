import Foundation

/// What a person got for the answers of the setup: training days, daily numbers, starting points.
/// Every figure is read from the saved plan and the saved profile, never from what was asked for.
struct PlanReveal: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case plan
        /// An operation or a warning sign: nothing here is something to look forward to yet.
        case clearance
        /// The questionnaire was skipped, so there are daily numbers and no plan.
        case targets
    }

    struct Daily: Equatable, Sendable {
        var calories: Int
        var proteinG: Int
        var notes: [NutritionReviewReason]
    }

    var kind: Kind
    var sessions = 0
    /// Monday is 1. The days of the phase that starts now.
    var weekdays: [Int] = []
    var minutes: ClosedRange<Int>?
    var weeks: Int?
    /// The last day the plan still trains.
    var lastDay: String?
    /// What the person asked for, when the plan holds fewer sessions.
    var askedSessions: Int?
    var daily: Daily?
    /// Why the daily numbers are missing.
    var dailyBlocked: [NutritionReviewReason] = []
    /// From a day without training to the training day that asks for the most.
    var water: ClosedRange<Int>
    var points: [String: Int]?

    /// Nil when there is no profile: then no number on the page would be this person's own.
    static func make(from data: DashboardData, today: String, water: ClosedRange<Int>, askedSessions: Int?) -> PlanReveal? {
        guard let profile = data.weighedProfile() else { return nil }
        var reveal = PlanReveal(kind: .targets, water: water, points: profile.avatarStartingPoints)
        if let targets = data.nutritionTargets(on: today) {
            if targets.isPublishable {
                reveal.daily = Daily(calories: targets.targetCalories, proteinG: targets.proteinG, notes: targets.calorieNotes)
            } else {
                reveal.dailyBlocked = targets.reviewReasons.sorted { $0.rawValue < $1.rawValue }
            }
        }
        guard let plan = data.settings?.addons["training_induction"]?.objectValue else { return reveal }
        let ids = Set((plan["transition_day_ids"]?.arrayValue ?? []).compactMap(\.stringValue).compactMap(UUID.init(uuidString:)))
        let days = data.programDays.filter { ids.contains($0.id) }
        reveal.kind = plan["caution"]?.stringValue == "clearance" ? .clearance : .plan
        reveal.weekdays = days.map(\.weekday).sorted()
        reveal.sessions = plan["sessions_per_week"]?.numberValue.map(Int.init) ?? days.count
        let minutes = days.map(\.estimatedMinutes).filter { $0 > 0 }
        if let shortest = minutes.min(), let longest = minutes.max() { reveal.minutes = shortest...longest }
        reveal.weeks = plan["plan_weeks"]?.numberValue.map(Int.init)
        // The stored end is the first day without the plan.
        reveal.lastDay = plan["end_date"]?.stringValue.map { APEXDateMath.adding(days: -1, to: $0) }
        if reveal.kind == .plan, let askedSessions, askedSessions > reveal.sessions { reveal.askedSessions = askedSessions }
        return reveal
    }

    @MainActor func lengthLine(_ language: LanguageState) -> String? {
        guard let weeks, let lastDay, let date = APEXDateMath.date(from: lastDay) else { return nil }
        var style = Date.FormatStyle.dateTime.day().month(.wide).gregorian(language.language.locale)
        style.timeZone = APEXDateMath.calendar.timeZone
        return language.format("%@, until %@", weeks == 26 ? language.text("6 months") : language.format("%d weeks", weeks),
                               date.formatted(style))
    }
}
