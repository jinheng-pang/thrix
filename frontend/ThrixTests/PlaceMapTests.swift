import Foundation
import Testing
@testable import Thrix

/// The map strip on place search: which places get pins, the area it shows, and picking a pin.
@MainActor
struct PlaceMapTests {
    private let location = FakeLocation()
    private let map = FakeMapSearch()
    /// Where the phone is: Sydney Road, Brunswick.
    private static let here = PlaceTests.savers

    /// A spot this far north and east of here.
    private static func spot(north: Double, east: Double = 0) -> Spot {
        Spot(latitude: here.latitude + north / 111_195, longitude: here.longitude + east / 88_000)
    }

    private static func yours(_ name: String, at spot: Spot) -> YourPlace {
        YourPlace(place: PlaceTests.yours(name, at: spot, area: "Brunswick", source: .apple), haulCount: 1)
    }

    private static func found(_ name: String, at spot: Spot) -> MapPlace {
        MapPlace(name: name, spot: spot, area: "Brunswick", appleId: nil)
    }

    private func open(_ places: [YourPlace] = []) async -> PlaceSearch {
        let search = PlaceSearch(
            places: places, location: location.stand, mapSearch: map.stand, usesMiles: false, pause: {})
        await search.open()
        return search
    }

    // MARK: Pins

    @Test func everyPlaceInTheListGetsAPin() async {
        let savers = Self.yours("Savers Brunswick", at: Self.spot(north: 1_100))
        // Far away, but still one of yours in the list.
        let market = Self.yours("Camberwell Sunday Market", at: Self.spot(north: -9_800))
        map.found["op shop"] = [Self.found("Salvos Stores", at: Self.spot(north: 600))]
        map.found["thrift store"] = [Self.found("Vinnies", at: Self.spot(north: 900))]

        let search = await open([savers, market])

        #expect(search.pins.map(\.name) == ["Savers Brunswick", "Camberwell Sunday Market", "Salvos Stores", "Vinnies"])
        #expect(search.pins.map(\.spot) == [
            Self.spot(north: 1_100), Self.spot(north: -9_800), Self.spot(north: 600), Self.spot(north: 900),
        ])
    }

    @Test func afterASearchThePinsAreTheResults() async {
        map.found["savers"] = [Self.found("Savers Coburg", at: Self.spot(north: 3_400))]
        let search = await open([
            Self.yours("Savers Brunswick", at: Self.spot(north: 1_100)),
            Self.yours("Red Cross", at: Self.spot(north: 200)),
        ])

        await search.type("savers")

        #expect(search.pins.map(\.name) == ["Savers Brunswick", "Savers Coburg"])
    }

    @Test func aPlaceFoundTwiceGetsOnePin() async {
        let coburg = Self.found("Savers Coburg", at: Self.spot(north: 3_400))
        map.found["savers"] = [coburg, coburg]
        let search = await open()

        await search.type("savers")

        #expect(search.pins.map(\.name) == ["Savers Coburg"])
    }

    @Test func theOldPinsStayWhileSearching() async {
        map.found["op shop"] = [Self.found("Salvos Stores", at: Self.spot(north: 600))]
        map.found["savers"] = [Self.found("Savers Coburg", at: Self.spot(north: 3_400))]
        let search = await open([Self.yours("Red Cross", at: Self.spot(north: 200))])
        var whileSearching: [String] = []
        map.whileSearching = { whileSearching = search.pins.map(\.name) }

        await search.type("savers")

        #expect(whileSearching == ["Red Cross", "Salvos Stores"])
        #expect(search.pins.map(\.name) == ["Savers Coburg"])
    }

    @Test func nothingFoundOrOfflineLeavesNoPins() async {
        map.found["op shop"] = [Self.found("Salvos Stores", at: Self.spot(north: 600))]
        let search = await open()

        await search.type("kilo sale")
        #expect(search.pins.isEmpty)

        map.isOffline = true
        await search.type("savers")
        #expect(search.pins.isEmpty)
    }

    // MARK: Selecting a pin

    @Test func tappingAPinSelectsItsPlace() async throws {
        map.found["op shop"] = [
            Self.found("Salvos Stores", at: Self.spot(north: 600)),
            Self.found("Vinnies", at: Self.spot(north: 900)),
        ]
        let search = await open()
        #expect(search.selected == nil)

        let salvos = try #require(search.pins.first)
        search.select(salvos.id)

        #expect(search.selected == salvos.id)
        #expect(search.selectedRow?.name == "Salvos Stores")
        // Its button picks it, as its row does.
        #expect(search.pick(try #require(search.selectedRow)).name == "Salvos Stores")
    }

    @Test func tappingAnotherPinOrTheMapChangesOrClearsIt() async throws {
        map.found["op shop"] = [
            Self.found("Salvos Stores", at: Self.spot(north: 600)),
            Self.found("Vinnies", at: Self.spot(north: 900)),
        ]
        let search = await open()
        search.select(search.pins[0].id)

        search.select(search.pins[1].id)
        #expect(search.selectedRow?.name == "Vinnies")

        search.select(nil)
        #expect(search.selected == nil)
        #expect(search.selectedRow == nil)
    }

    @Test func typingClearsTheSelectionOnceItsRowIsGone() async {
        map.found["op shop"] = [Self.found("Salvos Stores", at: Self.spot(north: 600))]
        map.found["savers"] = [Self.found("Savers Coburg", at: Self.spot(north: 3_400))]
        let search = await open()
        search.select(search.pins.first?.id)
        var whileSearching: PlaceRow.Target?? = .none
        map.whileSearching = { whileSearching = .some(search.selected) }

        await search.type("savers")

        // Its row went as soon as Near you made way for the search, so its button did too.
        #expect(whileSearching == .some(nil))
        #expect(search.selected == nil)
    }

    @Test func aSearchThatStillHasTheSelectedPlaceKeepsIt() async {
        let savers = Self.yours("Savers Brunswick", at: Self.spot(north: 1_100))
        map.found["savers"] = [Self.found("Savers Coburg", at: Self.spot(north: 3_400))]
        let search = await open([savers])
        search.select(.yours(savers.place))

        await search.type("savers")

        #expect(search.selectedRow?.name == "Savers Brunswick")
    }

    // MARK: VoiceOver

    @Test func theMapSaysWhatsOnIt() async {
        map.found["op shop"] = (1...4).map { Self.found("Shop \($0)", at: Self.spot(north: Double($0) * 100)) }
        let search = await open()
        #expect(search.mapLabel == "Map: you, with 4 places around you")

        map.found["savers"] = [Self.found("Savers Coburg", at: Self.spot(north: 3_400))]
        await search.type("savers")
        #expect(search.mapLabel == "Map: you, with 1 place around you")

        await search.type("kilo sale")
        #expect(search.mapLabel == "Map: you")
    }

    @Test func withLocationOffTheMapSaysJustThePlaces() async {
        location.access = .off
        let search = await open([
            Self.yours("Savers Brunswick", at: Self.spot(north: 1_100)),
            Self.yours("Red Cross", at: Self.spot(north: 200)),
        ])
        #expect(search.mapLabel == "Map: 2 places")

        await search.type("kilo sale")
        #expect(search.mapLabel == "Map: no places")
    }

    // MARK: The area

    @Test func opensOnYouAndThePlacesNearYou() async {
        map.found["op shop"] = [
            Self.found("Salvos Stores", at: Self.spot(north: 600, east: -300)),
            Self.found("Vinnies", at: Self.spot(north: -2_000, east: 1_000)),
        ]

        let search = await open([Self.yours("Camberwell Sunday Market", at: Self.spot(north: -9_800, east: 9_000))])

        // Centred on you, reaching the furthest place each way: 2 km south and 1 km east,
        // half as much again. Your place far away is off the map.
        let area = search.area
        #expect(area?.centre == Self.here)
        #expect(abs((area?.latitudeSpan ?? 0) - 2 * 2_000 / 111_195 * 1.5) < 1e-9)
        #expect(abs((area?.longitudeSpan ?? 0) - 2 * 1_000 / 88_000 * 1.5) < 1e-9)
    }

    @Test func opensOnYouAloneWhenNothingsNearYou() async {
        let search = await open()
        #expect(search.area == MapArea(centre: Self.here, latitudeSpan: 0.02, longitudeSpan: 0.02))
    }

    @Test func withLocationOffItOpensOnYourMostRecentPlace() async {
        location.access = .off
        let recent = Self.spot(north: 1_100)

        let search = await open([
            Self.yours("Savers Brunswick", at: recent),
            Self.yours("Red Cross", at: Self.spot(north: 3_000)),
        ])

        #expect(search.area == MapArea(centre: recent, latitudeSpan: 0.02, longitudeSpan: 0.02))
        #expect(search.here == nil)
    }

    @Test func withLocationOffAndNoPlacesThereIsNoAreaToShow() async {
        location.access = .off
        let search = await open()
        #expect(search.area == nil)
    }

    @Test func afterASearchItFitsEveryResult() async {
        map.found["savers"] = [
            Self.found("Savers Coburg", at: Self.spot(north: 3_400)),
            Self.found("Savers Preston", at: Self.spot(north: 5_200, east: 4_000)),
        ]
        let search = await open([Self.yours("Savers Brunswick", at: Self.spot(north: 1_100))])

        await search.type("savers")

        #expect(search.area == MapArea.fitting([
            Self.spot(north: 1_100), Self.spot(north: 3_400), Self.spot(north: 5_200, east: 4_000),
        ]))
    }

    @Test func whenASearchFindsNothingTheMapStaysPut() async {
        map.found["savers"] = [Self.found("Savers Coburg", at: Self.spot(north: 3_400))]
        let search = await open()
        await search.type("savers")
        let before = search.area

        await search.type("kilo sale")

        #expect(search.area == before)
    }

    @Test func clearingTheSearchGoesBackToYou() async {
        map.found["savers"] = [Self.found("Savers Coburg", at: Self.spot(north: 3_400))]
        let search = await open()
        let opened = search.area
        await search.type("savers")

        await search.type("")

        #expect(search.area == opened)
    }

    @Test func oneSpotIsShownAboutTwoKilometresAcross() throws {
        let area = try #require(MapArea.fitting([Self.here]))

        #expect(area.centre == Self.here)
        #expect(area.latitudeSpan == 0.02)
        #expect(area.longitudeSpan == 0.02)
    }

    @Test func spotsFarApartAreAllShownWithRoomAround() throws {
        let area = try #require(MapArea.fitting([
            Spot(latitude: -37.80, longitude: 144.90),
            Spot(latitude: -37.70, longitude: 145.10),
            Spot(latitude: -37.75, longitude: 145.00),
        ]))

        #expect(abs(area.centre.latitude - -37.75) < 1e-9)
        #expect(abs(area.centre.longitude - 145.00) < 1e-9)
        // Half as much again as the spots cover.
        #expect(abs(area.latitudeSpan - 0.15) < 1e-9)
        #expect(abs(area.longitudeSpan - 0.30) < 1e-9)
    }

    @Test func noSpotsHaveNoArea() {
        #expect(MapArea.fitting([]) == nil)
    }
}
