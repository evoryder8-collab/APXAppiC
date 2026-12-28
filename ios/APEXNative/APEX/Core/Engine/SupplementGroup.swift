import Foundation

/// The supplements a person takes together on one day, at the time the app asks for them.
struct SupplementGroup {
    let label: String
    let items: [Supplement]
    /// Minutes after midnight in the account's time zone.
    let minute: Int
    /// Only a part of the day is known, not a time.
    let isLoose: Bool

    /// `trains` is false on a rest day, when supplements for training days are left out.
    static func all(ownerID: UUID, data: DashboardData, trains: Bool) -> [SupplementGroup] {
        let training = DayClock.trainingMinute(data)
        let waking = DayClock.waking(ownerID: ownerID, data: data)
        /// Supplements added from the catalogue have no clock of their own, only a part of the day as their group.
        func time(_ supplement: Supplement) -> (minute: Int, isLoose: Bool) {
            if let clock = supplement.clockTime.flatMap(DayClock.minutes) { return (clock, false) }
            if let offset = supplement.offsetMinutes, offset != 0 { return (training + offset, false) }
            return switch supplement.groupLabel {
            case "Morning", "Any time", "With food": (waking.lowerBound, true)
            case "Evening", "Before bed": (min(waking.upperBound, 1_440) - 60, true)
            default: (training, false)
            }
        }
        let due = data.supplements.filter { $0.userID == ownerID && !$0.archived && (trains || !$0.trainingDaysOnly) }
        return Dictionary(grouping: due, by: \.groupLabel).flatMap { label, items in
            // One label can hold a morning and an evening dose: more than an hour later is a time of its own.
            var parts: [[(item: Supplement, minute: Int, isLoose: Bool)]] = []
            for next in items.map({ (item: $0, minute: time($0).minute, isLoose: time($0).isLoose) }).sorted(by: { $0.minute < $1.minute }) {
                if let first = parts.last?.first, next.minute - first.minute <= 60 { parts[parts.count - 1].append(next) }
                else { parts.append([next]) }
            }
            return parts.map { part in
                SupplementGroup(
                    label: label, items: part.map(\.item).sorted { $0.sortOrder < $1.sortOrder },
                    minute: min(1_439, max(0, part[0].minute)), isLoose: part.contains(where: \.isLoose)
                )
            }
        }
    }
}

/// The fixed points of a person's day, in minutes after midnight in the account's time zone.
enum DayClock {
    static func trainingMinute(_ data: DashboardData) -> Int {
        minutes(data.profile?.trainingTime ?? "") ?? 19 * 60
    }

    /// The hours the water reminder of this account counts as awake.
    static func waking(ownerID: UUID, data: DashboardData) -> ClosedRange<Int> {
        let stored = data.hydrationPreferences.flatMap { $0.userID == ownerID ? $0 : nil }
        let wake = stored?.quietHoursEndMinutes ?? WatchHydrationPreferences.default.quietHoursEndMinutes
        let sleep = stored?.quietHoursStartMinutes ?? WatchHydrationPreferences.default.quietHoursStartMinutes
        return wake...(sleep > wake ? sleep : sleep + 1_440)
    }

    static func minutes(_ clock: String) -> Int? {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }
}
