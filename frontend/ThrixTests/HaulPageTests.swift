import Foundation
import Testing
@testable import Thrix

@MainActor
struct HaulPageTests {
    private let today = HaulDate(year: 2026, month: 12, day: 14)

    private func haul(_ name: String = "Savers Brunswick", day: HaulDate, items: Int) -> Haul {
        Haul(id: UUID(), name: name, date: day, itemCount: items)
    }

    // MARK: The header

    @Test func theHeaderSaysTheNameTheDayAndHowManyItems() {
        let header = HaulHeader(haul: haul(day: HaulDate(year: 2026, month: 12, day: 12), items: 8), today: today)

        #expect(header.name == "Savers Brunswick")
        #expect(header.detail == "Sat 12 Dec · 8 items")
    }

    @Test func theHeaderSaysTodayYesterdayAndTheYearIfItIsntThisYear() {
        #expect(HaulHeader(haul: haul(day: today, items: 2), today: today).detail == "Today · 2 items")
        #expect(
            HaulHeader(haul: haul(day: HaulDate(year: 2026, month: 12, day: 13), items: 2), today: today).detail
                == "Yesterday · 2 items")
        #expect(
            HaulHeader(haul: haul(day: HaulDate(year: 2025, month: 11, day: 29), items: 2), today: today).detail
                == "Sat 29 Nov 2025 · 2 items")
    }

    @Test func oneItemIsSingular() {
        #expect(HaulHeader(haul: haul(day: today, items: 1), today: today).detail == "Today · 1 item")
    }

    @Test func aHaulAtAPlaceHasThePlacesNameAndArea() {
        let header = HaulHeader(haul: Haul(id: UUID(), place: .savers, date: today, itemCount: 2), today: today)

        #expect(header.name == "Savers Brunswick")
        #expect(header.area == "Brunswick")
    }

    @Test func theAreaLineIsHiddenWithNoPlaceOrNoArea() {
        let gift = haul("Gift from Mum", day: today, items: 2)
        let pin = Haul(id: UUID(), place: .pin, date: today, itemCount: 2)

        #expect(HaulHeader(haul: gift, today: today).area == nil)
        #expect(HaulHeader(haul: pin, today: today).area == nil)
    }

    // MARK: Deleting an item

    private let item = Item(id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: .now)

    @Test func deletingAnItemOpenedFromTheCollectionGoesBackThere() {
        let after = [Page.item(item)].afterDeleting { _ in true }

        #expect(after == AfterDeleting(pages: [], toast: .collection))
    }

    @Test func deletingAnItemStaysOnItsHaulPage() {
        let after = [Page.haul(item.haul), .item(item)].afterDeleting { $0 == item.haul }

        #expect(after == AfterDeleting(pages: [.haul(item.haul)], toast: .haulPage))
    }

    @Test func deletingAHaulsLastItemGoesBackToTheCollection() {
        let after = [Page.haul(item.haul), .item(item)].afterDeleting { _ in false }

        #expect(after == AfterDeleting(pages: [], toast: .collection))
    }

    // MARK: Its tiles

    @Test func aTileSaysWhenItWasLoggedNotItsHaul() throws {
        let loggedAt = try Date("2026-12-12T10:00:00Z", strategy: .iso8601)
        var item = Item(
            id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: loggedAt,
            haulName: "Savers Brunswick", haulDate: HaulDate(year: 2026, month: 12, day: 12))

        let label = item.loggedLabel
        #expect(label.hasPrefix("Item logged "))
        #expect(label.contains("2026"))
        #expect(!label.contains("Savers"))

        item.isPrettifying = true
        #expect(item.loggedLabel == label + ", prettifying")
    }
}
