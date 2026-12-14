import Foundation

/// The day a haul was got: a plain calendar day as the phone saw it, with no time or
/// time zone, such as 2026-12-14.
struct HaulDate: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    static func < (a: HaulDate, b: HaulDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// How it's shown: "Today", "Yesterday", or the day.
    func label(today: HaulDate) -> String {
        if self == today { return "Today" }
        if self == today.adding(days: -1) { return "Yesterday" }
        return formatted(withYear: year != today.year)
    }

    /// Under the label where it's picked: the day in full when that's today or yesterday,
    /// or how long ago it was.
    func detail(today: HaulDate) -> String {
        if self >= today.adding(days: -1) { return formatted(withYear: true) }
        let days = Self.calendar.dateComponents([.day], from: start, to: today.start).day!
        return "\(days) days ago"
    }

    /// Such as "Sat 12 Dec", or "Sat 12 Dec 2026".
    func formatted(withYear: Bool) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Self.calendar
        format.timeZone = Self.calendar.timeZone
        format.dateFormat = withYear ? "EEE d MMM yyyy" : "EEE d MMM"
        return format.string(from: start)
    }

    func adding(days: Int) -> HaulDate {
        HaulDate(Self.calendar.date(byAdding: .day, value: days, to: start)!, in: Self.calendar.timeZone)
    }

    /// The start of the day, on the calendar these are counted with.
    private var start: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// Days are counted the same everywhere, so only the phone's own day decides "today".
    private static let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// The day it is, or was, at that moment where the phone is.
    init(_ moment: Date, in timeZone: TimeZone = .current) {
        var calendar = Self.calendar
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: moment)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }
}

extension HaulDate: Codable {
    /// As AWS keeps it, such as "2026-12-14".
    var text: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// From text such as "2026-12-14", if it's a real day.
    init?(text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
            text.count == 10
        else { return nil }
        let date = HaulDate(year: year, month: month, day: day)
        // A day that doesn't exist, such as 30 February, comes out as another one.
        guard date.adding(days: 0) == date else { return nil }
        self = date
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let date = HaulDate(text: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a day: \(text)")
        }
        self = date
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}
