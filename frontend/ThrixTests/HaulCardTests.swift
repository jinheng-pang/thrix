import Foundation
import SwiftUI
import Testing
@testable import Thrix

/// A haul's card in the Hauls view, at each of its three sizes.
struct HaulCardTests {
    private let today = HaulDate(year: 2026, month: 12, day: 14)

    private func items(_ count: Int) -> [Item] {
        (0..<count).map { _ in Item(id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: .now) }
    }

    /// A haul with this many items, of which the first three (at most) stand for it.
    private func haul(_ count: Int, place: Place? = nil, firstItems: [Item]? = nil) -> RecentHaul {
        let date = HaulDate(year: 2026, month: 12, day: 13)
        let haul =
            if let place { Haul(id: UUID(), place: place, date: date, itemCount: count) }
            else { Haul(id: UUID(), name: "Vinted", date: date, itemCount: count) }
        return RecentHaul(haul: haul, firstItems: firstItems ?? items(min(count, RecentHaul.shownCount)))
    }

    @Test func theMosaicShowsUpToThreePhotosInItemsOrder() {
        for count in 1...3 {
            let row = haul(count)
            #expect(row.mosaic == HaulMosaic(items: row.firstItems, more: 0))
        }
    }

    @Test func theMosaicCountsTheItemsItDoesntShow() {
        let first = items(3)
        #expect(haul(4, firstItems: first).mosaic == HaulMosaic(items: first, more: 1))
        #expect(haul(8, firstItems: first).mosaic == HaulMosaic(items: first, more: 5))
    }

    @Test func showsThePlacesAreaOnlyIfThereIsOne() {
        #expect(haul(2, place: .savers).haul.area == "Brunswick")
        #expect(haul(2, place: .pin).haul.area == nil)
        #expect(haul(2).haul.area == nil)
    }

    @Test func theCompactListPutsTheAreaBeforeTheDate() {
        #expect(haul(2, place: .savers).haul.summaryWithArea(today: today) == "Brunswick · Yesterday · 2 items")
        #expect(haul(1, place: .pin).haul.summaryWithArea(today: today) == "Yesterday · 1 item")
        #expect(haul(3).haul.summaryWithArea(today: today) == "Yesterday · 3 items")
    }

    @Test func pinchingInShowsMoreHaulsAndPinchingOutGoesBack() {
        #expect(HaulZoom.mosaic.pinched(0.6) == .pairs)
        #expect(HaulZoom.pairs.pinched(0.6) == .list)
        #expect(HaulZoom.list.pinched(1.6) == .pairs)
        #expect(HaulZoom.pairs.pinched(1.6) == .mosaic)
    }

    @Test func zoomingStopsAtBothEnds() {
        #expect(HaulZoom.list.pinched(0.4) == .list)
        #expect(HaulZoom.mosaic.pinched(2) == .mosaic)
    }

    @Test func aSmallPinchStaysAtTheSameSize() {
        #expect(HaulZoom.pairs.pinched(0.95) == .pairs)
        #expect(HaulZoom.pairs.pinched(1.05) == .pairs)
    }

    @Test func theCardsFollowTheFingersPartOfTheWay() {
        #expect(HaulZoom.pairs.shownScale(1) == 1)
        #expect(HaulZoom.pairs.shownScale(0.9) == 0.95)
        #expect(HaulZoom.pairs.shownScale(1.1) == 1.05)
    }

    @Test func theCardsOnlyStretchALittleAtEitherEnd() {
        #expect(HaulZoom.list.shownScale(0.5) > 0.95)
        #expect(HaulZoom.list.shownScale(0.5) < 1)
        #expect(HaulZoom.mosaic.shownScale(3) < 1.1)
        #expect(HaulZoom.mosaic.shownScale(3) > 1)
        // Going the other way still follows the fingers.
        #expect(HaulZoom.list.shownScale(1.1) == 1.05)
    }

    @Test @MainActor func theSizeIsRememberedApartFromTheItemsGrids() throws {
        let settings = try #require(UserDefaults(suiteName: UUID().uuidString))
        let items = AppStorage(wrappedValue: ZoomLevel.three, ZoomLevel.savedKey, store: settings)
        let hauls = AppStorage(wrappedValue: HaulZoom.mosaic, HaulZoom.savedKey, store: settings)

        hauls.wrappedValue = .list
        #expect(items.wrappedValue == .three)
        items.wrappedValue = .five

        let reopened = AppStorage(wrappedValue: HaulZoom.mosaic, HaulZoom.savedKey, store: settings)
        #expect(reopened.wrappedValue == .list)
        let reopenedItems = AppStorage(wrappedValue: ZoomLevel.three, ZoomLevel.savedKey, store: settings)
        #expect(reopenedItems.wrappedValue == .five)
    }

    @Test func eachHaulIsReadAsOneAtEverySize() {
        let row = haul(8, place: .savers)
        for zoom in HaulZoom.allCases {
            #expect(row.spokenLabel(today: today, zoom: zoom) == "Savers Brunswick, Brunswick, Yesterday, 8 items")
        }
        #expect(haul(1).spokenLabel(today: today, zoom: .list) == "Vinted, Yesterday, 1 item")
        #expect(haul(2, place: .pin).spokenLabel(today: today, zoom: .mosaic) == "Kilo sale, Yesterday, 2 items")
    }

    @Test func saysPrettifyingIfAnyPhotoShownIs() {
        var first = items(3)
        first[1].isPrettifying = true
        let row = haul(5, firstItems: first)
        // Only the mosaic shows the second photo.
        #expect(row.spokenLabel(today: today, zoom: .mosaic) == "Vinted, Yesterday, 5 items, prettifying")
        #expect(row.spokenLabel(today: today, zoom: .pairs) == "Vinted, Yesterday, 5 items")
        #expect(row.spokenLabel(today: today, zoom: .list) == "Vinted, Yesterday, 5 items")

        first[0].isPrettifying = true
        let newest = haul(5, firstItems: first)
        #expect(newest.spokenLabel(today: today, zoom: .pairs) == "Vinted, Yesterday, 5 items, prettifying")
        #expect(newest.spokenLabel(today: today, zoom: .list) == "Vinted, Yesterday, 5 items, prettifying")
    }
}
