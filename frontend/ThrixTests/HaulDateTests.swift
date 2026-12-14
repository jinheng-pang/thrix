import Foundation
import Testing
@testable import Thrix

/// A haul's date: a plain day, as the phone sees it.
struct HaulDateTests {
    private let today = HaulDate(year: 2026, month: 12, day: 14)

    @Test func namesTodayAndYesterday() {
        #expect(today.label(today: today) == "Today")
        #expect(HaulDate(year: 2026, month: 12, day: 13).label(today: today) == "Yesterday")
    }

    @Test func namesOtherDaysWithTheYearOnlyIfItIsntThisYear() {
        #expect(HaulDate(year: 2026, month: 12, day: 12).label(today: today) == "Sat 12 Dec")
        #expect(HaulDate(year: 2025, month: 12, day: 31).label(today: today) == "Wed 31 Dec 2025")
        // Yesterday is still yesterday across a new year.
        let newYear = HaulDate(year: 2027, month: 1, day: 1)
        #expect(HaulDate(year: 2026, month: 12, day: 31).label(today: newYear) == "Yesterday")
    }

    @Test func isTheDayWhereThePhoneIs() throws {
        // 1:30 pm in London is already the next day in Sydney.
        let moment = try Date("2026-12-14T13:30:00Z", strategy: .iso8601)
        let sydney = try #require(TimeZone(identifier: "Australia/Sydney"))
        let london = try #require(TimeZone(identifier: "Europe/London"))

        #expect(HaulDate(moment, in: sydney) == HaulDate(year: 2026, month: 12, day: 15))
        #expect(HaulDate(moment, in: london) == today)
    }

    @Test func todayAndMonthsAreThePlainDayWhereverThePhoneIs() throws {
        // 11 pm on New Year's Eve in London is already 1 pm on New Year's Day on Kiritimati.
        let moment = try Date("2026-12-31T23:00:00Z", strategy: .iso8601)
        let today = HaulDate(moment, in: try #require(TimeZone(identifier: "Pacific/Kiritimati")))
        let newYear = HaulDate(year: 2027, month: 1, day: 1)

        #expect(newYear.label(today: today) == "Today")
        #expect(HaulDate(year: 2026, month: 12, day: 31).label(today: today) == "Yesterday")
        #expect(HaulDate(year: 2026, month: 12, day: 12).label(today: today) == "Sat 12 Dec 2026")
        #expect(HaulMonth(containing: newYear).title == "January 2027")
        #expect(HaulMonth(containing: HaulDate(year: 2026, month: 12, day: 31)).title == "December 2026")
    }

    @Test func aTileSaysItsHaulAndHaulDate() {
        let item = Item(
            id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: .now,
            haulName: "Savers Brunswick", haulDate: HaulDate(year: 2026, month: 12, day: 12))
        #expect(item.spokenLabel(today: today) == "Item from Savers Brunswick, Sat 12 Dec")

        var prettifying = item
        prettifying.isPrettifying = true
        #expect(prettifying.spokenLabel(today: today) == "Item from Savers Brunswick, Sat 12 Dec, prettifying")
    }

    @Test func aHaulCardIsReadAsOne() {
        let haul = { (count: Int) in
            Haul(id: UUID(), name: "Vinted", date: HaulDate(year: 2026, month: 12, day: 13), itemCount: count)
        }
        var item = Item(id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: .now)

        #expect(RecentHaul(haul: haul(1), firstItems: [item]).spokenLabel(today: today) == "Vinted, Yesterday, 1 item")
        item.isPrettifying = true
        #expect(
            RecentHaul(haul: haul(4), firstItems: [item]).spokenLabel(today: today)
                == "Vinted, Yesterday, 4 items, prettifying")
    }

    @Test func saysTheDayInFullOrHowLongAgo() {
        #expect(today.detail(today: today) == "Mon 14 Dec 2026")
        #expect(HaulDate(year: 2026, month: 12, day: 13).detail(today: today) == "Sun 13 Dec 2026")
        #expect(HaulDate(year: 2026, month: 12, day: 9).detail(today: today) == "5 days ago")
    }

    @Test func aHaulSaysWhenAndHowBig() {
        let haul = { (count: Int) in
            Haul(id: UUID(), name: "Vinted", date: HaulDate(year: 2026, month: 12, day: 12), itemCount: count)
        }
        #expect(haul(1).summary(today: today) == "Sat 12 Dec · 1 item")
        #expect(haul(3).summary(today: today, soFar: true) == "Sat 12 Dec · 3 items so far")
        #expect(ChosenHaul(haul: haul(0), isNew: true).summary(today: today) == "Sat 12 Dec · New")
        #expect(ChosenHaul(haul: haul(2), isNew: false).summary(today: today) == "Sat 12 Dec · 2 items so far")
    }

    @Test func aMonthIsLaidOutInWeeksFromMonday() {
        let december = HaulMonth(containing: today)

        #expect(december.title == "December 2026")
        // 1 December 2026 is a Tuesday.
        #expect(december.days.prefix(2) == [nil, HaulDate(year: 2026, month: 12, day: 1)])
        #expect(december.days.compactMap { $0 }.count == 31)
        #expect(december.days.count % 7 == 0)
    }

    @Test func noDayAfterTodayCanBePicked() {
        #expect(today.canBePicked(today: today))
        #expect(HaulDate(year: 2020, month: 1, day: 1).canBePicked(today: today))
        #expect(!HaulDate(year: 2026, month: 12, day: 15).canBePicked(today: today))
    }

    @Test func goesBackAnyNumberOfMonthsButNotPastThisOne() throws {
        let december = HaulMonth(containing: today)
        #expect(december.next(today: today) == nil)

        let january = HaulMonth(containing: HaulDate(year: 2026, month: 1, day: 20))
        #expect(january.previous.title == "December 2025")
        #expect(try #require(january.previous.next(today: today)) == january)
    }

    @Test func isSavedAsPlainText() throws {
        let march = HaulDate(year: 2026, month: 3, day: 7)
        #expect(String(decoding: try JSONEncoder().encode([march]), as: UTF8.self) == #"["2026-03-07"]"#)
        #expect(try JSONDecoder().decode([HaulDate].self, from: Data(#"["2026-03-07"]"#.utf8)) == [march])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([HaulDate].self, from: Data(#"["2026-02-30"]"#.utf8))
        }
    }
}
