import Foundation

/// One month of the calendar haul dates are picked from.
struct HaulMonth: Equatable {
    let year: Int
    let month: Int

    init(containing date: HaulDate) {
        year = date.year
        month = date.month
    }

    private init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    /// Such as "December 2026".
    var title: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "LLLL yyyy"
        return format.string(from: Calendar(identifier: .gregorian).date(from: first)!)
    }

    /// Its days in weeks from Monday, with nil for the gaps before the 1st and after the last.
    var days: [HaulDate?] {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: first)!
        let count = calendar.range(of: .day, in: .month, for: start)!.count
        // Sunday is 1 to iOS, so Monday comes out as 0.
        let gap = (calendar.component(.weekday, from: start) + 5) % 7
        let days = (1...count).map { HaulDate(year: year, month: month, day: $0) }
        let cells: [HaulDate?] = Array(repeating: nil, count: gap) + days
        return cells + Array(repeating: nil, count: (7 - cells.count % 7) % 7)
    }

    var previous: HaulMonth {
        month == 1 ? HaulMonth(year: year - 1, month: 12) : HaulMonth(year: year, month: month - 1)
    }

    /// The month after, unless that's after today's.
    func next(today: HaulDate) -> HaulMonth? {
        let next = month == 12 ? HaulMonth(year: year + 1, month: 1) : HaulMonth(year: year, month: month + 1)
        return (next.year, next.month) <= (today.year, today.month) ? next : nil
    }

    private var first: DateComponents { DateComponents(year: year, month: month, day: 1) }
}

extension HaulDate {
    /// Only days up to today: a haul can't be got in the future.
    func canBePicked(today: HaulDate) -> Bool { self <= today }
}
