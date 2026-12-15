import Foundation
import SwiftUI
import Testing
@testable import Thrix

/// The Map tab: which places get pins, the card over the map, a pin's sheet, and when the
/// map moves. MapKit and the network monitor are behind stand-ins.
@MainActor
struct ThriftMapTests {
    private let store = MapBackend()
    private let folder = FileManager.default.temporaryDirectory.appending(path: "ThriftMap \(UUID().uuidString)")
    private static let today = HaulDate(year: 2026, month: 12, day: 14)

    /// The collection, loaded, as the Map tab reads it.
    private func open() async -> ThriftMap {
        let collection = ItemCollection(
            copy: PhoneCopy(folder: folder),
            fullPhotos: FullPhotos(folder: folder.appending(path: "Full")),
            fetchItems: store.fetch, fetchItem: { _ in nil },
            saveItems: { _, _ in throw NotBuiltYet() }, editItem: { _, _ in nil },
            deleteItem: store.delete, editHaul: { _, _ in nil }, deleteHaul: { _ in },
            downloadPhoto: { _ in throw NotBuiltYet() }, downloadFullPhoto: { _ in throw NotBuiltYet() },
            isSignedIn: { true }, now: { Date(timeIntervalSince1970: 1_797_250_000) })
        await collection.load()
        return ThriftMap(collection: collection)
    }

    private static func place(_ name: String, area: String = "Brunswick", north: Double = 0) -> Place {
        Place(
            id: UUID(), name: name, latitude: -37.7679 + north / 111_195, longitude: 144.9614, area: area,
            source: .apple, appleId: nil)
    }

    // MARK: Pins

    @Test func eachPlaceWithAHaulGetsOnePin() async {
        let savers = Self.place("Savers Brunswick")
        let salvos = Self.place("Salvos Northcote", area: "Northcote")
        store.add(at: savers, day: 12, items: 2)
        store.add(at: savers, day: 5, items: 1)
        store.add(at: salvos, day: 10, items: 1)
        // Hauls with only a name stay off the map.
        store.add(named: "Vinted", day: 13, items: 3)

        let map = await open()

        #expect(map.pins.map(\.place) == [savers, salvos])
        #expect(map.pins.map { $0.hauls.count } == [2, 1])
    }

    @Test func aHaulWithNoItemsOnThePhoneIsntOnTheMap() async {
        let savers = Self.place("Savers Brunswick")
        store.add(at: Self.place("Salvos Northcote"), day: 10, items: 1)
        // Listed, but none of its items are.
        store.hauls.append(Haul(id: UUID(), place: savers, date: Self.today, itemCount: 2))
        store.listsHaulsWithNoItems = true

        let map = await open()

        #expect(map.pins.map(\.place.name) == ["Salvos Northcote"])
    }

    @Test func aClosedSheetStaysClosedWhenItsPlaceComesBack() async throws {
        let savers = Self.place("Savers Brunswick")
        let haul = store.add(at: savers, day: 12, items: 1)
        let map = await open()
        map.tap(savers.id)
        let last = try #require(map.collection.items(in: haul.id).first)
        try await map.collection.delete(last)
        // As the Map does once the open pin is gone.
        #expect(map.openPin == nil)
        map.close()

        store.add(at: savers, day: 13, items: 1)
        await map.collection.load()

        #expect(map.pins.count == 1)
        #expect(map.openPin == nil)
    }

    // MARK: The card

    @Test func theCardCountsPinsAndTheHaulsOnThem() async {
        let savers = Self.place("Savers Brunswick")
        store.add(at: savers, day: 12, items: 2)
        store.add(at: savers, day: 5, items: 1)
        store.add(at: Self.place("Salvos Northcote"), day: 10, items: 1)
        store.add(named: "Vinted", day: 13, items: 3)

        let map = await open()

        #expect(map.cardLine == "2 places · 3 hauls")
    }

    @Test func theCardSaysOnePlaceAndOneHaul() async {
        store.add(at: Self.place("Savers Brunswick"), day: 12, items: 4)

        #expect(await open().cardLine == "1 place · 1 haul")
    }

    @Test func theCardHasNoLineWithNoPlaces() async {
        store.add(named: "Vinted", day: 13, items: 3)

        let map = await open()

        #expect(map.cardLine == nil)
        #expect(map.showsNoPlaces)
    }

    @Test func aFailedFirstLoadDoesntSayThereAreNoPlaces() async {
        store.add(at: Self.place("Savers Brunswick"), day: 12, items: 4)
        store.isOffline = true

        let map = await open()

        #expect(map.pins.isEmpty)
        #expect(map.cardLine == nil)
        #expect(!map.showsNoPlaces)
        // Pins show once it loads.
        store.isOffline = false
        await map.collection.load()
        #expect(map.pins.count == 1)
    }

    @Test func pinsAndHaulsCountedOnThemShowWhatChanged() async throws {
        let savers = Self.place("Savers Brunswick")
        let older = store.add(at: savers, day: 5, items: 1)
        store.add(at: savers, day: 12, items: 2)
        let map = await open()

        let gone = try #require(map.collection.items(in: older.id).first)
        try await map.collection.delete(gone)

        #expect(map.cardLine == "1 place · 1 haul")
        #expect(map.pins.first?.countLabel == "1")
    }

    @Test func aPinShowsItsHaulCountUpTo99() {
        let pin = { (count: Int) in
            MapPin(place: Self.place("Savers Brunswick"), hauls: (0..<count).map { _ in
                RecentHaul(
                    haul: Haul(id: UUID(), place: .savers, date: Self.today, itemCount: 1), firstItems: [])
            })
        }
        #expect(pin(1).countLabel == "1")
        #expect(pin(99).countLabel == "99")
        #expect(pin(100).countLabel == "99+")
    }

    // MARK: A pin's sheet

    @Test func theSheetSaysTheAreaAndHowManyHauls() async {
        let savers = Self.place("Savers Brunswick")
        store.add(at: savers, day: 12, items: 2)
        store.add(at: savers, day: 5, items: 1)
        store.add(at: Self.place("Kilo sale", area: " "), day: 10, items: 1)

        let pins = await open().pins

        #expect(pins.map(\.header) == ["Brunswick · 2 hauls", "1 haul"])
        #expect(pins.map(\.spokenLabel) == ["Savers Brunswick, 2 hauls", "Kilo sale, 1 haul"])
    }

    @Test func theSheetListsNewestHaulDateFirstThenTheMostRecentlyLogged() async {
        let savers = Self.place("Savers Brunswick")
        let oldest = store.add(at: savers, day: 3, items: 1)
        let newest = store.add(at: savers, day: 12, items: 1)
        // Logged before the next, on the same day.
        let sameDayLoggedFirst = store.add(at: savers, day: 10, items: 1)
        let sameDayLoggedLast = store.add(at: savers, day: 10, items: 1)

        let rows = await open().pins.first?.hauls.map(\.id)

        #expect(rows == [newest.id, sameDayLoggedLast.id, sameDayLoggedFirst.id, oldest.id])
    }

    @Test func aRowShowsTheDateTheItemsAndTheFirstThreePhotos() async throws {
        let haul = store.add(at: Self.place("Savers Brunswick"), day: 12, items: 4)
        let map = await open()

        let row = try #require(map.pins.first?.hauls.first)

        #expect(row.haul.date.label(today: Self.today) == "Sat 12 Dec")
        #expect(row.itemsLine == "4 items")
        #expect(row.firstItems == Array(map.collection.items(in: haul.id).prefix(3)))
    }

    @Test func aRowIsReadWithItsPlaceDateAndItems() {
        var first = [Item(id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: .now)]
        let haul = Haul(id: UUID(), place: .savers, date: HaulDate(year: 2026, month: 12, day: 12), itemCount: 1)

        #expect(RecentHaul(haul: haul, firstItems: first).spokenOnMap(today: Self.today)
            == "Savers Brunswick, Sat 12 Dec, 1 item")
        first[0].isPrettifying = true
        #expect(RecentHaul(haul: haul, firstItems: first).spokenOnMap(today: Self.today)
            == "Savers Brunswick, Sat 12 Dec, 1 item, prettifying")
    }

    // MARK: Tapping pins

    @Test func tappingAPinOpensItsSheetAndAnotherSwitches() async {
        let savers = Self.place("Savers Brunswick"), salvos = Self.place("Salvos Northcote")
        store.add(at: savers, day: 12, items: 1)
        store.add(at: salvos, day: 10, items: 1)
        let map = await open()
        #expect(map.openPin == nil)

        map.tap(savers.id)
        #expect(map.openPin?.place == savers)

        map.tap(salvos.id)
        #expect(map.openPin?.place == salvos)
    }

    @Test func tappingTheSamePinAgainOrClosingClosesTheSheet() async {
        let savers = Self.place("Savers Brunswick")
        store.add(at: savers, day: 12, items: 1)
        let map = await open()

        map.tap(savers.id)
        map.tap(savers.id)
        #expect(map.openPin == nil)

        map.tap(savers.id)
        map.close()
        #expect(map.openPin == nil)
    }

    @Test func theSheetClosesWhenItsPlaceLosesItsLastHaul() async throws {
        let savers = Self.place("Savers Brunswick")
        let haul = store.add(at: savers, day: 12, items: 1)
        store.add(at: Self.place("Salvos Northcote"), day: 10, items: 1)
        let map = await open()
        map.tap(savers.id)

        let last = try #require(map.collection.items(in: haul.id).first)
        try await map.collection.delete(last)

        #expect(map.openPin == nil)
        #expect(map.pins.map(\.place.name) == ["Salvos Northcote"])
    }

    @Test func theSheetShowsItsHaulsAsTheyAreNow() async throws {
        let savers = Self.place("Savers Brunswick")
        let older = store.add(at: savers, day: 5, items: 1)
        let newer = store.add(at: savers, day: 12, items: 2)
        let map = await open()
        map.tap(savers.id)

        let gone = try #require(map.collection.items(in: older.id).first)
        try await map.collection.delete(gone)

        #expect(map.openPin?.hauls.map(\.id) == [newer.id])
        #expect(map.openPin?.header == "Brunswick · 1 haul")
    }

    @Test func aHaulWhosePlaceChangesMovesToTheOtherPin() async {
        let savers = Self.place("Savers Brunswick"), salvos = Self.place("Salvos Northcote")
        let moving = store.add(at: savers, day: 12, items: 1)
        store.add(at: savers, day: 5, items: 1)
        store.add(at: salvos, day: 10, items: 1)
        let map = await open()

        // Edited on another phone.
        store.hauls = store.hauls.map {
            $0.id == moving.id ? Haul(id: $0.id, place: salvos, date: $0.date, itemCount: $0.itemCount) : $0
        }
        await map.collection.load()

        #expect(map.pins.map(\.place) == [salvos, savers])
        #expect(map.pins.map { $0.hauls.count } == [2, 1])
    }

    // MARK: Zooming to fit

    /// A phone-sized map, with the card over its top and the nav bar over its bottom.
    private static let size = CGSize(width: 390, height: 844)
    private static let covered = EdgeInsets(top: 200, leading: 30, bottom: 120, trailing: 30)

    /// Where a spot shows on the map, in points from its top left.
    private static func point(of spot: Spot, in area: MapArea) -> CGPoint {
        let east: CGFloat = (spot.longitude - area.centre.longitude) / area.longitudeSpan
        let north: CGFloat = (spot.latitude - area.centre.latitude) / area.latitudeSpan
        return CGPoint(x: size.width / 2 + east * size.width, y: size.height / 2 - north * size.height)
    }

    @Test func manyPlacesFitClearOfTheCardAndTheNavBar() throws {
        let spots = [
            Spot(latitude: -37.76, longitude: 144.96), Spot(latitude: -37.84, longitude: 145.06),
            Spot(latitude: -37.80, longitude: 144.98),
        ]

        let area = try #require(MapArea.fittingPins(spots, in: Self.size, clearOf: Self.covered))

        for spot in spots {
            let point = Self.point(of: spot, in: area)
            #expect(point.y > Self.covered.top && point.y < Self.size.height - Self.covered.bottom)
            #expect(point.x > Self.covered.leading && point.x < Self.size.width - Self.covered.trailing)
        }
        // Not zoomed out further than it needs: the pins reach across most of what's clear,
        // one way or the other.
        let points = spots.map { Self.point(of: $0, in: area) }
        let tall = points.map(\.y).max()! - points.map(\.y).min()!
        let wide = points.map(\.x).max()! - points.map(\.x).min()!
        #expect(tall > (844 - 320) / 2 || wide > (390 - 60) / 2)
    }

    @Test func onePlaceShowsTheStreetsAroundIt() throws {
        let savers = PlaceTests.savers

        let area = try #require(MapArea.fittingPins([savers], in: Self.size, clearOf: Self.covered))

        let point = Self.point(of: savers, in: area)
        // In the middle of what's clear.
        let middle: CGFloat = (200 + 844 - 120) / 2
        #expect(abs(point.y - middle) < 1)
        #expect(abs(point.x - 195) < 1)
        // About 500 m from side to side.
        let across: Double = area.longitudeSpan * 111_320 * cos(savers.latitude * .pi / 180)
        #expect(across > 300 && across < 1_000)
    }

    @Test func noPlacesHaveNoAreaToFit() {
        #expect(MapArea.fittingPins([], in: Self.size, clearOf: Self.covered) == nil)
    }

    @Test func itZoomsToFitTheFirstTimePinsShowThenStaysPut() async {
        store.add(at: Self.place("Savers Brunswick"), day: 12, items: 1)
        store.isOffline = true
        let map = await open()

        map.fitIfFirst()
        #expect(map.fitCount == 0)

        store.isOffline = false
        await map.collection.load()
        map.fitIfFirst()
        #expect(map.fitCount == 1)

        // A new pin doesn't move the map.
        store.add(at: Self.place("Salvos Northcote", north: 2_000), day: 13, items: 1)
        await map.collection.load()
        map.fitIfFirst()
        #expect(map.fitCount == 1)
    }

    @Test func tappingMapAgainClosesTheSheetAndZoomsToFit() async {
        let savers = Self.place("Savers Brunswick")
        store.add(at: savers, day: 12, items: 1)
        let map = await open()
        map.fitIfFirst()
        map.tap(savers.id)

        map.tabTappedAgain()

        #expect(map.openPin == nil)
        #expect(map.fitCount == 2)
    }

    // MARK: Sliding up for the sheet

    @Test func aPinUnderTheSheetSlidesUpToSitJustAboveIt() {
        #expect(PlaceSheet.slide(pinAt: 700, sheetTop: 500) == 700 - 500 + PlaceSheet.pinGap)
        #expect(PlaceSheet.slide(pinAt: 500 - PlaceSheet.pinGap, sheetTop: 500) == 0)
        // Clear of it already: the map stays where it is.
        #expect(PlaceSheet.slide(pinAt: 300, sheetTop: 500) == 0)
    }

    // MARK: Offline

    @Test func theOfflineChipShowsOnlyWithPinsAndNoSheet() async {
        let savers = Self.place("Savers Brunswick")
        store.add(at: savers, day: 12, items: 1)
        let map = await open()
        #expect(!map.showsOfflineChip)

        map.isOnline = false
        #expect(map.showsOfflineChip)

        map.tap(savers.id)
        #expect(!map.showsOfflineChip)
        map.close()
        #expect(map.showsOfflineChip)
    }

    @Test func theOfflineChipIsHiddenWithNoPlaces() async {
        store.add(named: "Vinted", day: 12, items: 1)
        let map = await open()

        map.isOnline = false

        #expect(!map.showsOfflineChip)
    }

    @Test func followsTheNetworkMonitor() async {
        let (updates, monitor) = AsyncStream.makeStream(of: Bool.self)
        let map = await open()
        let watching = Task { await map.watch(Connection(updates: { updates })) }

        monitor.yield(false)
        for _ in 0..<10 { await Task.yield() }
        #expect(!map.isOnline)
        monitor.yield(true)
        for _ in 0..<10 { await Task.yield() }
        #expect(map.isOnline)

        monitor.finish()
        await watching.value
    }
}

/// Where the collection is kept on AWS, for the Map tab's tests.
@MainActor
final class MapBackend {
    var items: [SavedItem] = []
    var hauls: [Haul] = []
    var isOffline = false
    /// Lists hauls none of whose items are listed, which AWS never does.
    var listsHaulsWithNoItems = false
    /// When the next haul's items were logged, going up with each.
    private var loggedAt = Date(timeIntervalSince1970: 1_797_000_000)

    @discardableResult
    func add(at place: Place, day: Int, items count: Int) -> Haul {
        add(Haul(id: UUID(), place: place, date: HaulDate(year: 2026, month: 12, day: day), itemCount: count))
    }

    @discardableResult
    func add(named name: String, day: Int, items count: Int) -> Haul {
        add(Haul(id: UUID(), name: name, date: HaulDate(year: 2026, month: 12, day: day), itemCount: count))
    }

    /// A haul and its items, logged after every other.
    @discardableResult
    func add(_ haul: Haul) -> Haul {
        hauls.append(haul)
        loggedAt += 3600
        let batch = UUID()
        items += (0..<haul.itemCount).map { position in
            SavedItem(
                id: UUID(), batch: batch, haul: haul.id, loggedAt: loggedAt, position: position,
                mainPhoto: UUID(), smallPhoto: nil, extraPhotos: [], notes: "")
        }
        return haul
    }

    func fetch() async throws -> CollectionOnAWS {
        if isOffline { throw URLError(.notConnectedToInternet) }
        return CollectionOnAWS(
            items: items,
            hauls: hauls.compactMap { haul in
                let count = items.count { $0.haul == haul.id }
                return count == 0 && !listsHaulsWithNoItems ? nil : haul.with(itemCount: count)
            })
    }

    func delete(_ id: UUID) async throws {
        if isOffline { throw URLError(.notConnectedToInternet) }
        items.removeAll { $0.id == id }
    }
}
