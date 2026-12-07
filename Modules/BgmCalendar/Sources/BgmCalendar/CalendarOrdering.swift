// BgmCalendar
// Helpers for ordering calendar days starting from a given weekday.

import Foundation

/// Orders `CalendarDay` entries starting from the current system weekday.
public enum CalendarOrdering {
    /// Converts a `Date` to Bangumi's weekday numbering (`1` = Monday ... `7` = Sunday).
    public static func bangumiWeekday(for date: Date = Date(), calendar: Calendar = .current) -> Int {
        // Foundation weekday: 1 = Sunday, 2 = Monday, ..., 7 = Saturday.
        let foundationWeekday = calendar.component(.weekday, from: date)
        return foundationWeekday == 1 ? 7 : foundationWeekday - 1
    }

    /// Returns `days` sorted starting from the weekday of `date` (for example,
    /// Thursday -> Thu, Fri, Sat, Sun, Mon, Tue, Wed).
    public static func orderedDays(
        _ days: [CalendarDay],
        startingFrom date: Date = Date(),
        calendar: Calendar = .current
    ) -> [CalendarDay] {
        orderedDays(days, startingWeekday: bangumiWeekday(for: date, calendar: calendar))
    }

    /// Returns `days` sorted starting from a Bangumi weekday ID (`1` = Monday ... `7` = Sunday).
    public static func orderedDays(_ days: [CalendarDay], startingWeekday: Int) -> [CalendarDay] {
        days.sorted { lhs, rhs in
            offset(of: lhs.weekday.id, from: startingWeekday)
                < offset(of: rhs.weekday.id, from: startingWeekday)
        }
    }

    private static func offset(of weekdayID: Int, from startingWeekday: Int) -> Int {
        let remainder = (weekdayID - startingWeekday) % 7
        return remainder >= 0 ? remainder : remainder + 7
    }
}
