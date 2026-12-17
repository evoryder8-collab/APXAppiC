import Foundation

enum WatchHydrationReminderPolicy {
    static func nextReminderDate(
        now: Date,
        liters: Double,
        lastDrinkAt: Date?,
        preferences: WatchHydrationPreferences,
        calendar: Calendar = .current,
        accountZone: TimeZone? = nil
    ) -> Date? {
        guard preferences.remindersEnabled,
              liters.isFinite,
              liters >= 0,
              liters < preferences.targetLiters
        else { return nil }

        // Today's total can only measure the wearer's pace while the two dates agree.
        func datesAgree(_ instant: Date) -> Bool {
            guard let accountZone else { return true }
            return CompanionDayClock(zoneID: accountZone.identifier).day(at: instant)
                == CompanionDayClock(zoneID: calendar.timeZone.identifier).day(at: instant)
        }
        guard datesAgree(now) else { return nil }

        var dayStart = calendar.startOfDay(for: now)
        // Quiet hours that start after midnight (00:30 until 07:00) end the active day on the next calendar day.
        let quietStartsNextDay = preferences.quietHoursStartMinutes <= preferences.quietHoursEndMinutes
        // Until that quiet start arrives, the active day is still the one that began yesterday.
        if quietStartsNextDay,
           let quietStart = calendar.date(byAdding: .minute, value: preferences.quietHoursStartMinutes, to: dayStart),
           now < quietStart {
            dayStart = calendar.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart
        }
        guard let activeStart = calendar.date(
            byAdding: .minute,
            value: preferences.quietHoursEndMinutes,
            to: dayStart
        ), let activeEnd = calendar.date(
            byAdding: .minute,
            value: preferences.quietHoursStartMinutes + (quietStartsNextDay ? 1_440 : 0),
            to: dayStart
        ), now < activeEnd else { return nil }

        let activeMinutes = activeEnd.timeIntervalSince(activeStart) / 60
        guard activeMinutes > 0 else { return nil }

        let effectiveNow = max(now, activeStart)
        let baselineDrink = max(lastDrinkAt ?? activeStart, activeStart)
        let inactivityDate = calendar.date(
            byAdding: .minute,
            value: preferences.reminderIntervalMinutes,
            to: baselineDrink
        ) ?? baselineDrink
        let earliestVisibleDate = calendar.date(byAdding: .minute, value: 1, to: effectiveNow) ?? effectiveNow

        let paceFraction = min(1, max(0, (liters + 0.25) / preferences.targetLiters))
        let paceDate = activeStart.addingTimeInterval(activeMinutes * paceFraction * 60)
        let candidate = max(earliestVisibleDate, inactivityDate, paceDate)

        return candidate < activeEnd && datesAgree(candidate) ? candidate : nil
    }
}
