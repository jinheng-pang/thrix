import Foundation
import Testing
@testable import Thrix

/// The haul on an item's page, and moving between the two.
@MainActor
struct ItemHaulTests {
    private let today = HaulDate(year: 2026, month: 12, day: 14)
    private let saturday = HaulDate(year: 2026, month: 12, day: 12)

    // MARK: The card

    @Test func theCardSaysTheDayAndHowManyItems() {
        let haul = Haul(id: UUID(), name: "Vinted", date: saturday, itemCount: 3)

        #expect(haul.cardDetail(today: today) == "Haul · Sat 12 Dec · 3 items")
        #expect(haul.with(itemCount: 1).cardDetail(today: today) == "Haul · Sat 12 Dec · 1 item")
        #expect(
            Haul(id: UUID(), name: "Vinted", date: HaulDate(year: 2025, month: 11, day: 29), itemCount: 2)
                .cardDetail(today: today) == "Haul · Sat 29 Nov 2025 · 2 items")
    }

    @Test func theCardHasAPinForAPlaceAndABagWithout() {
        #expect(Haul(id: UUID(), place: .savers, date: today, itemCount: 1).icon == "mappin")
        #expect(Haul(id: UUID(), name: "Vinted", date: today, itemCount: 1).icon == "bag")
    }

    @Test func voiceOverSaysTheWholeCard() {
        let haul = Haul(id: UUID(), place: .savers, date: today, itemCount: 1)

        #expect(haul.spokenCard(today: today) == "Haul: Savers Brunswick, Today, 1 item")
    }

    // MARK: Opening it

    private let item = Item(id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: .now)
    private let other = Item(id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: .now)

    @Test func openingTheHaulPushesItsPage() {
        #expect([Page.item(item)].openingHaul(item.haul) == [.item(item), .haul(item.haul)])
    }

    @Test func openingTheHaulItCameFromGoesBack() {
        let pages = [Page.haul(item.haul), .item(item)]

        #expect(pages.openingHaul(item.haul) == [.haul(item.haul)])
    }

    @Test func openingAnotherHaulThanItCameFromPushesIt() {
        // Moved since it was opened from its old haul's page.
        let old = UUID()

        #expect(
            [Page.haul(old), .item(item)].openingHaul(item.haul)
                == [.haul(old), .item(item), .haul(item.haul)])
    }

    // MARK: A haul the move removed

    @Test func anOldHaulsPageIsTakenOutFromUnderTheItem() {
        #expect([Page.haul(item.haul), .item(item)].removing(haul: item.haul) == [.item(item)])
        #expect([Page.item(item)].removing(haul: item.haul) == [.item(item)])
        #expect(
            [Page.item(other), .haul(other.haul), .item(item)].removing(haul: UUID())
                == [.item(other), .haul(other.haul), .item(item)])
    }

    @Test func theSameItemIsntLeftTwiceInARow() {
        // Item, its haul, then the same item again from the haul's page.
        let pages = [Page.item(item), .haul(item.haul), .item(item)]

        #expect(pages.removing(haul: item.haul) == [.item(item)])
        #expect([.haul(other.haul)] + pages.removing(haul: item.haul) == [.haul(other.haul), .item(item)])
    }

    // MARK: Deleting an item further down

    @Test func deletingAnItemTakesOutItsEarlierPageToo() {
        // Item, its haul, then the same item again from the haul's page.
        let pages = [Page.item(item), .haul(item.haul), .item(item)]

        #expect(pages.afterDeleting { _ in true } == AfterDeleting(pages: [.haul(item.haul)], toast: .haulPage))
    }

    @Test func deletingAnotherItemOfItsHaulKeepsTheItemUnderneath() {
        let pages = [Page.item(item), .haul(item.haul), .item(other)]

        #expect(
            pages.afterDeleting { _ in true }
                == AfterDeleting(pages: [.item(item), .haul(item.haul)], toast: .haulPage))
    }
}
