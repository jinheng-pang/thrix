import CoreLocation
import Foundation
import Testing
@testable import Thrix

/// The place search page: your places, Near you, On the map, and picking one.
@MainActor
struct PlaceSearchTests {
    private let location = FakeLocation()
    private let map = FakeMapSearch()
    /// Where the phone is: Sydney Road, Brunswick.
    private static let here = PlaceTests.savers

    /// A spot this far north of here.
    private static func north(_ metres: Double) -> Spot {
        Spot(latitude: here.latitude + metres / 111_195, longitude: here.longitude)
    }

    private static func yours(
        _ name: String, metres: Double, area: String = "Brunswick", hauls: Int = 1, source: Place.Source = .apple
    ) -> YourPlace {
        YourPlace(place: PlaceTests.yours(name, at: north(metres), area: area, source: source), haulCount: hauls)
    }

    private static func found(_ name: String, metres: Double, area: String = "Brunswick") -> MapPlace {
        MapPlace(name: name, spot: north(metres), area: area, appleId: nil)
    }

    private func open(_ places: [YourPlace] = [], usesMiles: Bool = false) async -> PlaceSearch {
        let search = PlaceSearch(
            places: places, location: location.stand, mapSearch: map.stand, usesMiles: usesMiles, pause: {})
        await search.open()
        return search
    }

    private func names(_ rows: [PlaceRow]?) -> [String]? { rows?.map(\.name) }

    // MARK: Your places

    @Test func yourPlacesShowTheirHaulsAndHowFarAway() async {
        let search = await open([
            Self.yours("Camberwell Sunday Market", metres: 9_800, area: "Camberwell", hauls: 2),
            Self.yours("Savers Brunswick", metres: 1_100, hauls: 3),
            Self.yours("Red Cross Fitzroy", metres: 600, area: "Fitzroy"),
        ])

        // Most recently used first, as they're given.
        #expect(search.yourRows.map(\.detail) == ["2 hauls · 9.8 km", "3 hauls · 1.1 km", "1 haul · 600 m"])
    }

    @Test func yourPlacesAreHiddenWhenYouHaveNone() async {
        let search = await open()
        #expect(search.yourRows.isEmpty)
    }

    // MARK: Location

    @Test func approximateLocationCountsAsOn() {
        #expect(LocationAccess(.authorizedWhenInUse, accuracy: .reducedAccuracy) == .on)
        #expect(LocationAccess(.authorizedWhenInUse, accuracy: .fullAccuracy) == .on)
        #expect(LocationAccess(.authorizedAlways, accuracy: .reducedAccuracy) == .on)
        #expect(LocationAccess(.denied, accuracy: .fullAccuracy) == .off)
        #expect(LocationAccess(.restricted, accuracy: .fullAccuracy) == .off)
        #expect(LocationAccess(.notDetermined, accuracy: .fullAccuracy) == .notAsked)
    }

    @Test func asksForLocationTheFirstTimeOnly() async {
        location.access = .notAsked
        location.answer = .on

        let search = await open()

        #expect(location.asks == 1)
        #expect(search.access == .on)
        #expect(map.searches.count == 4)

        _ = await open()
        #expect(location.asks == 1)
    }

    @Test func doesntAskOnceTheyveSaidNo() async {
        location.access = .off
        _ = await open()
        #expect(location.asks == 0)
    }

    @Test func locationOffShowsAreasInsteadOfDistancesAndNoNearYou() async {
        location.access = .off

        let search = await open([
            Self.yours("Savers Brunswick", metres: 1_100, hauls: 3),
            Self.yours("Kilo sale", metres: 300, area: "", source: .pin),
        ])

        #expect(search.yourRows.map(\.detail) == ["3 hauls · Brunswick", "1 haul"])
        #expect(search.mapSection == nil)
        #expect(search.showsLocationOff)
        #expect(map.searches.isEmpty)
    }

    @Test func locationOnShowsNoLocationCard() async {
        let search = await open()
        #expect(!search.showsLocationOff)
    }

    @Test func comingBackWithLocationOnRefreshesThePage() async {
        location.access = .off
        let search = await open([Self.yours("Savers Brunswick", metres: 1_100)])
        map.found["op shop"] = [Self.found("Salvos Stores Brunswick", metres: 600)]

        location.access = .on
        await search.refresh()

        #expect(!search.showsLocationOff)
        #expect(search.yourRows.map(\.detail) == ["1 haul · 1.1 km"])
        #expect(names(search.mapSection?.rows) == ["Salvos Stores Brunswick"])
    }

    @Test func comingBackBeforeItsOpenedDoesNothing() async {
        // The location prompt makes the page go inactive and back while it's still opening.
        location.access = .notAsked
        let search = PlaceSearch(
            places: [], location: location.stand, mapSearch: map.stand, usesMiles: false, pause: {})
        location.access = .on

        await search.refresh()

        #expect(map.searches.isEmpty)
    }

    // MARK: Near you

    @Test func nearYouSearchesForOpShopsAroundYou() async {
        _ = await open()

        #expect(map.searches.map(\.query).sorted() == ["charity shop", "op shop", "second hand", "thrift store"])
        #expect(map.searches.allSatisfy { $0.near == Self.here })
    }

    @Test func nearYouMergesTheSearchesNearestFirstUpTo10() async {
        let vinnies = Self.found("Vinnies Sydney Road", metres: 900)
        map.found["op shop"] = [Self.found("Brunswick Vintage Market", metres: 1_300, area: "Brunswick East"), vinnies]
        map.found["thrift store"] = [vinnies, Self.found("Salvos Stores Brunswick", metres: 600)]
        map.found["charity shop"] = (1...10).map { Self.found("Shop \($0)", metres: 2_000 + Double($0) * 100) }
        // Too far to be near.
        map.found["second hand"] = [Self.found("Savers Dandenong", metres: 30_000)]

        let search = await open()

        let section = search.mapSection
        #expect(section?.title == "Near you")
        #expect(names(section?.rows) == [
            "Salvos Stores Brunswick", "Vinnies Sydney Road", "Brunswick Vintage Market",
            "Shop 1", "Shop 2", "Shop 3", "Shop 4", "Shop 5", "Shop 6", "Shop 7",
        ])
        #expect(section?.rows?.first?.detail == "Brunswick · 600 m")
        #expect(section?.rows?[2].detail == "Brunswick East · 1.3 km")
    }

    @Test func nearYouIsHiddenWhenNothingsFound() async {
        let search = await open()
        #expect(search.mapSection == nil)
    }

    @Test func showsALoadingRowWhileSearching() async {
        var whileSearching: [MapSection?] = []
        let search = PlaceSearch(
            places: [], location: location.stand, mapSearch: map.stand, usesMiles: false, pause: {})
        map.whileSearching = { whileSearching.append(search.mapSection) }

        await search.open()
        await search.type("savers")

        #expect(whileSearching.first == MapSection(title: "Near you", content: .searching))
        #expect(whileSearching.last == MapSection(title: "On the map", content: .searching))
    }

    // MARK: Typing

    @Test func typingFiltersYourPlacesByNameOrAreaIgnoringCaseAndAccents() async {
        let search = await open([
            Self.yours("Café Savers", metres: 100, area: "Brunswick"),
            Self.yours("Red Cross", metres: 200, area: "Fitzroy"),
        ])

        await search.type("CAFE")
        #expect(names(search.yourRows) == ["Café Savers"])

        await search.type(" fitz ")
        #expect(names(search.yourRows) == ["Red Cross"])

        await search.type("op shop")
        #expect(search.yourRows.isEmpty)

        await search.type("")
        #expect(search.yourRows.count == 2)
    }

    @Test func typingSearchesTheMapInApplesOrderUpTo10() async {
        map.found["savers"] = (1...12).map { Self.found("Savers \($0)", metres: Double(13 - $0) * 1_000) }
        let search = await open()

        await search.type("savers")

        #expect(map.searches.last?.query == "savers")
        #expect(search.mapSection?.title == "On the map")
        #expect(names(search.mapSection?.rows) == (1...10).map { "Savers \($0)" })
        #expect(search.mapSection?.rows?.first?.detail == "Brunswick · 12 km")
    }

    @Test func typingSearchesNearYourMostRecentPlaceWhenLocationIsOff() async {
        location.access = .off
        let recent = Self.yours("Savers Brunswick", metres: 1_100)
        let search = await open([recent, Self.yours("Red Cross", metres: 3_000)])

        await search.type("market")

        #expect(map.searches.last?.near == recent.place.spot)
    }

    @Test func typingWaitsForAPauseBeforeSearchingTheMap() async {
        let search = PlaceSearch(
            places: [Self.yours("Savers Brunswick", metres: 100), Self.yours("Red Cross", metres: 200)],
            location: location.stand, mapSearch: map.stand, usesMiles: false,
            pause: { try await Task.sleep(for: .seconds(60)) })
        await search.open()
        let before = map.searches.count

        // Typing again before the pause is up starts over, as the page does.
        let typing = Task { await search.type("sav") }
        typing.cancel()
        await typing.value

        #expect(map.searches.count == before)
        // Your places filter straight away.
        #expect(names(search.yourRows) == ["Savers Brunswick"])
    }

    @Test func aSearchCancelledByMoreTypingDoesntSayItFailed() async {
        map.found["savers"] = [Self.found("Savers Brunswick", metres: 600)]
        let search = await open()
        await search.type("savers")
        // Typing again cancels the search underway, which then throws.
        map.whileSearching = { withUnsafeCurrentTask { $0?.cancel() } }

        await Task { await search.type("savers ") }.value

        #expect(search.mapSection?.content != .message("Can't search the map right now."))
    }

    @Test func nothingOnTheMapSaysSo() async {
        let search = await open()

        await search.type("kilo sale")

        #expect(search.mapSection == MapSection(title: "On the map", content: .message("No places on the map match.")))
    }

    // MARK: The same place twice

    @Test func appleResultsThatAreYourPlacesArentListedTwice() async {
        let savers = Self.yours("Savers Brunswick", metres: 1_100)
        map.found["op shop"] = [Self.found("savers brunswick", metres: 1_120), Self.found("Salvos", metres: 600)]
        map.found["savers"] = [Self.found("Savers Brunswick ", metres: 1_090), Self.found("Savers Coburg", metres: 3_400)]
        let search = await open([savers])

        #expect(names(search.mapSection?.rows) == ["Salvos"])

        await search.type("savers")
        #expect(names(search.yourRows) == ["Savers Brunswick"])
        #expect(names(search.mapSection?.rows) == ["Savers Coburg"])
    }

    @Test func pickingAnAppleResultThatsOneOfYourPlacesReusesIt() async throws {
        let savers = Self.yours("Savers Brunswick", metres: 1_100)
        // Apple found it by something other than its name or area, so it isn't hidden.
        map.found["clothes"] = [Self.found("Savers Brunswick", metres: 1_100)]
        let search = await open([savers])
        await search.type("clothes")

        let row = try #require(search.mapSection?.rows?.first)

        #expect(search.pick(row) == savers.place)
    }

    @Test func pickingANewAppleResultMakesANewPlace() async throws {
        map.found["salvos"] = [MapPlace(name: "Salvos Stores", spot: Self.north(600), area: "Brunswick", appleId: "I9")]
        let search = await open([Self.yours("Savers Brunswick", metres: 1_100)])
        await search.type("salvos")

        let place = search.pick(try #require(search.mapSection?.rows?.first))

        #expect(place.name == "Salvos Stores")
        #expect(place.area == "Brunswick")
        #expect(place.source == .apple)
        #expect(place.appleId == "I9")
        #expect(place.spot == Self.north(600))
    }

    @Test func pickingYourPlaceGivesItBack() async throws {
        let savers = Self.yours("Savers Brunswick", metres: 1_100)
        let search = await open([savers])

        #expect(search.pick(try #require(search.yourRows.first)) == savers.place)
    }

    // MARK: Offline

    @Test func offlineYourPlacesStillShowAndTheMapSaysItCantSearch() async {
        map.isOffline = true
        let search = await open([Self.yours("Savers Brunswick", metres: 1_100), Self.yours("Red Cross", metres: 200)])

        #expect(search.mapSection == MapSection(title: "Near you", content: .message("Can't search the map right now.")))

        await search.type("savers")
        #expect(names(search.yourRows) == ["Savers Brunswick"])
        #expect(search.mapSection == MapSection(title: "On the map", content: .message("Can't search the map right now.")))
    }

    @Test func typingAgainRetries() async {
        map.isOffline = true
        map.found["savers"] = [Self.found("Savers Coburg", metres: 3_400)]
        let search = await open()
        await search.type("savers")

        map.isOffline = false
        await search.type("savers ")

        #expect(names(search.mapSection?.rows) == ["Savers Coburg"])
    }

    @Test func clearingTheSearchTriesNearYouAgainIfItFailed() async {
        map.isOffline = true
        let search = await open()
        await search.type("savers")
        map.isOffline = false
        map.found["op shop"] = [Self.found("Salvos", metres: 600)]

        await search.type("")

        #expect(names(search.mapSection?.rows) == ["Salvos"])
    }

    // MARK: Text

    @Test func distancesInMetresAndKilometres() {
        #expect(PlaceText.distance(600, usesMiles: false) == "600 m")
        #expect(PlaceText.distance(42, usesMiles: false) == "40 m")
        #expect(PlaceText.distance(1_100, usesMiles: false) == "1.1 km")
        #expect(PlaceText.distance(998, usesMiles: false) == "1.0 km")
        #expect(PlaceText.distance(9_800, usesMiles: false) == "9.8 km")
        #expect(PlaceText.distance(12_345, usesMiles: false) == "12 km")
    }

    @Test func distancesInFeetAndMiles() {
        #expect(PlaceText.distance(150, usesMiles: true) == "490 ft")
        #expect(PlaceText.distance(640, usesMiles: true) == "0.4 mi")
        #expect(PlaceText.distance(1_609, usesMiles: true) == "1.0 mi")
        #expect(PlaceText.distance(30_000, usesMiles: true) == "19 mi")
    }

    @Test func usesThePhonesUnits() async {
        let search = await open([Self.yours("Savers Brunswick", metres: 1_609)], usesMiles: true)
        #expect(search.yourRows.first?.detail == "1 haul · 1.0 mi")
    }

    @Test func rowDetailsLeaveOutWhatsMissing() {
        #expect(PlaceText.detail(hauls: 2, area: "Camberwell", distance: "9.8 km") == "2 hauls · 9.8 km")
        #expect(PlaceText.detail(hauls: 1, area: "Camberwell", distance: nil) == "1 haul · Camberwell")
        #expect(PlaceText.detail(hauls: 3, area: "", distance: nil) == "3 hauls")
        #expect(PlaceText.detail(hauls: nil, area: "Brunswick", distance: "600 m") == "Brunswick · 600 m")
        #expect(PlaceText.detail(hauls: nil, area: "", distance: "600 m") == "600 m")
        #expect(PlaceText.detail(hauls: nil, area: "Brunswick", distance: nil) == "Brunswick")
    }
}

/// Stands in for where the phone is and whether the app may know.
@MainActor
final class FakeLocation {
    var access = LocationAccess.on
    /// What they answer when they're asked.
    var answer = LocationAccess.on
    var here: Spot? = PlaceTests.savers
    /// Runs while it finds where the phone is, before it answers.
    var whileFinding: (() -> Void)?
    private(set) var asks = 0

    var stand: Location {
        Location(
            access: { self.access },
            ask: {
                self.asks += 1
                self.access = self.answer
                return self.answer
            },
            spot: {
                self.whileFinding?()
                return self.access == .on ? self.here : nil
            })
    }
}

/// Stands in for Apple Maps.
@MainActor
final class FakeMapSearch {
    /// What each search finds, in Apple's order.
    var found: [String: [MapPlace]] = [:]
    var isOffline = false
    /// Runs during each search, before it answers.
    var whileSearching: (() -> Void)?
    private(set) var searches: [(query: String, near: Spot?)] = []

    var stand: MapSearch {
        MapSearch { query, near in
            self.searches.append((query, near))
            self.whileSearching?()
            try Task.checkCancellation()
            if self.isOffline { throw URLError(.notConnectedToInternet) }
            return self.found[query] ?? []
        }
    }
}
