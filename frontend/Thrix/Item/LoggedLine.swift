import Foundation

/// When an item was logged, as its page says it: "Logged today", "Logged yesterday", or
/// the date in the phone's own format, such as "Logged 6 Dec 2026".
enum LoggedLine {
    static func text(
        for date: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Logged today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "Logged yesterday"
        }
        let style = Date.FormatStyle(
            locale: calendar.locale ?? .autoupdatingCurrent, calendar: calendar,
            timeZone: calendar.timeZone
        )
        .day().month(.abbreviated).year()
        return "Logged \(date.formatted(style))"
    }
}
