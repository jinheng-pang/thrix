import Foundation
import Testing
@testable import Thrix

/// Dropping a custom pin: its name, where the map starts, and the place it makes.
@MainActor
struct CustomPinTests {
    private let location = FakeLocation()
    private let lookup = FakeAreaLookup()

    /// The area lookup is never given up on, unless the test says to.
    private func open(
        recent: Place? = nil,
        giveUp: @escaping @MainActor @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(60)) }
    ) async -> CustomPin {
        let pin = CustomPin(recent: recent, location: location.stand, areaLookup: lookup.stand, giveUp: giveUp)
        await pin.open()
        return pin
    }

    // MARK: The name

    @Test func useThisPlaceWaitsForAName() async {
        let pin = await open()
        #expect(!pin.canUse)

        pin.type("Brunswick St stall")
        #expect(pin.canUse)
    }

    @Test func spacesOnlyArentAName() async {
        let pin = await open()
        pin.type("   ")
        #expect(!pin.canUse)
    }

    @Test func aNameIsCutTo60Characters() async {
        let pin = await open()
        pin.type(String(repeating: "a", count: 59))

        // Pasting past the limit cuts short what was pasted.
        pin.type(String(repeating: "a", count: 59) + "bcd")

        #expect(pin.name == String(repeating: "a", count: 59) + "b")
    }

    // MARK: Where the map starts

    /// Your most recent place, a little north of where the phone is.
    private static let savers = PlaceTests.yours(
        "Savers Brunswick", at: Spot(latitude: -37.7600, longitude: 144.9614))

    @Test func withLocationOnItStartsOnYouAtStreetLevel() async {
        let pin = await open(recent: Self.savers)

        #expect(pin.shown?.centre == PlaceTests.savers)
        // About half a kilometre across, so streets can be told apart.
        #expect(pin.shown.map { $0.latitudeSpan < 0.01 && $0.longitudeSpan < 0.01 } == true)
        #expect(pin.hint == "Move the map to put the pin on the spot")
    }

    @Test func withLocationOffItStartsOnYourMostRecentPlace() async {
        location.access = .off

        let pin = await open(recent: Self.savers)

        #expect(pin.shown?.centre == Self.savers.spot)
        #expect(pin.shown.map { $0.latitudeSpan < 0.01 && $0.longitudeSpan < 0.01 } == true)
        #expect(pin.hint == "Location is off · starting at Savers Brunswick")
    }

    @Test func withLocationOffAndNoPlacesItShowsTheMapsDefaultView() async {
        location.access = .off

        let pin = await open()

        #expect(pin.shown == nil)
        #expect(pin.hint == "Location is off · move the map to the spot")
    }

    @Test func approximateLocationCountsAsOn() async {
        // Approximate location is still `.on`, as place search has it.
        location.access = LocationAccess(.authorizedWhenInUse, accuracy: .reducedAccuracy)

        let pin = await open(recent: Self.savers)

        #expect(pin.shown?.centre == PlaceTests.savers)
    }

    @Test func untilYourPositionIsKnownItStartsAsIfLocationWereOff() async {
        let pin = CustomPin(recent: Self.savers, location: location.stand, areaLookup: lookup.stand, giveUp: {})
        var whileFinding: MapArea?
        location.whileFinding = { whileFinding = pin.shown }

        await pin.open()

        #expect(whileFinding?.centre == Self.savers.spot)
        // Then it jumps to you.
        #expect(pin.shown?.centre == PlaceTests.savers)
    }

    @Test func itDoesntJumpToYouOnceTheMapIsMoved() async {
        let pin = CustomPin(recent: Self.savers, location: location.stand, areaLookup: lookup.stand, giveUp: {})
        location.whileFinding = { pin.moveMap() }

        await pin.open()

        #expect(pin.shown?.centre == Self.savers.spot)
    }

    @Test func movingTheMapHidesTheHint() async {
        let pin = await open(recent: Self.savers)
        pin.moveMap()
        #expect(pin.hint == nil)

        location.access = .off
        let off = await open(recent: Self.savers)
        off.moveMap()
        #expect(off.hint == nil)
    }

    // MARK: The locate button

    @Test func theLocateButtonGoesBackToYou() async {
        let pin = await open(recent: Self.savers)
        pin.moveMap()

        #expect(pin.showsLocate)
        #expect(await pin.locate()?.centre == PlaceTests.savers)
    }

    @Test func theLocateButtonIsHiddenWhenLocationIsOff() async {
        location.access = .off
        let pin = await open(recent: Self.savers)
        #expect(!pin.showsLocate)
    }

    @Test func turningLocationOnInSettingsShowsTheLocateButtonAndGoesToYou() async {
        location.access = .off
        let pin = await open(recent: Self.savers)

        location.access = .on
        await pin.refresh()

        #expect(pin.showsLocate)
        #expect(pin.shown?.centre == PlaceTests.savers)
        #expect(pin.hint == "Move the map to put the pin on the spot")
    }

    @Test func turningLocationOffInSettingsHidesTheLocateButton() async {
        let pin = await open(recent: Self.savers)

        location.access = .off
        await pin.refresh()

        #expect(!pin.showsLocate)
        #expect(pin.here == nil)
        // Back where the hint says it starts.
        #expect(pin.shown?.centre == Self.savers.spot)
        #expect(pin.hint == "Location is off · starting at Savers Brunswick")
    }

    @Test func turningLocationOffAfterMovingTheMapLeavesItWhereItIs() async {
        let pin = await open(recent: Self.savers)
        pin.moveMap()

        location.access = .off
        await pin.refresh()

        #expect(pin.shown?.centre == PlaceTests.savers)
    }

    @Test func comingBackWhileItsStillOpeningChangesNothing() async {
        let pin = CustomPin(recent: Self.savers, location: location.stand, areaLookup: lookup.stand)
        var finds = 0
        location.whileFinding = { finds += 1 }

        // As when the location prompt makes the page look like it's come back.
        await pin.refresh()
        await pin.open()

        #expect(finds == 1)
    }

    // MARK: Use this place

    /// Where the pin's tip is when it's used: Brunswick St, Fitzroy.
    private static let stall = Spot(latitude: -37.7985, longitude: 144.9787)

    private func use(_ name: String = "  Brunswick St stall ", givingUp: Bool = false) async -> Place? {
        let pin = givingUp ? await open(recent: Self.savers, giveUp: {}) : await open(recent: Self.savers)
        pin.type(name)
        return await pin.use(at: Self.stall)
    }

    @Test func itMakesACustomPinPlaceWhereThePinIs() async {
        let place = await use()

        #expect(place?.name == "Brunswick St stall")
        #expect(place?.spot == Self.stall)
        #expect(place?.area == "Brunswick East")
        #expect(place?.source == .pin)
        #expect(place?.appleId == nil)
        #expect(lookup.spots == [Self.stall])
    }

    @Test func eachCustomPinIsANewPlaceEvenAtTheSameSpotWithTheSameName() async {
        let first = await use()
        let second = await use()
        #expect(first != nil && second != nil && first?.id != second?.id)
    }

    @Test func theAreaIsTheNeighbourhoodElseTheSuburbOrTown() async {
        lookup.names = AreaNames(subLocality: " ", locality: "Fitzroy")
        #expect(await use()?.area == "Fitzroy")

        lookup.names = AreaNames(subLocality: nil, locality: nil)
        #expect(await use()?.area == "")
    }

    @Test func whenTheLookupFindsNothingThereIsNoArea() async {
        lookup.names = nil
        #expect(await use()?.area == "")
    }

    @Test func whenTheLookupFailsThereIsNoArea() async {
        lookup.isOffline = true
        #expect(await use()?.area == "")
    }

    @Test func whenTheLookupTakesTooLongItGoesOnWithNoArea() async {
        // It gives up straight away here, rather than after 3 seconds.
        lookup.hangs = true
        #expect(await use(givingUp: true)?.area == "")
    }

    @Test func itCantBeUsedAgainWhileTheAreaIsLookedUp() async {
        let pin = await open()
        pin.type("Brunswick St stall")
        var whileLooking: (isFinding: Bool, canUse: Bool)?
        lookup.whileLooking = { whileLooking = (pin.isFindingArea, pin.canUse) }

        _ = await pin.use(at: Self.stall)

        #expect(whileLooking?.isFinding == true)
        #expect(whileLooking?.canUse == false)
        #expect(!pin.isFindingArea)
    }

    @Test func itCantBeUsedWithoutAName() async {
        let pin = await open()
        pin.type("   ")
        #expect(await pin.use(at: Self.stall) == nil)
        #expect(lookup.spots.isEmpty)
    }
}

/// Stands in for Apple's reverse geocoding.
@MainActor
final class FakeAreaLookup {
    /// What Apple has for each spot it's asked about.
    var names: AreaNames? = AreaNames(subLocality: "Brunswick East", locality: "Melbourne")
    var isOffline = false
    /// Never answers, until the lookup is given up on.
    var hangs = false
    /// Runs during each lookup, before it answers.
    var whileLooking: (() -> Void)?
    private(set) var spots: [Spot] = []

    var stand: AreaLookup {
        AreaLookup { spot in
            self.spots.append(spot)
            self.whileLooking?()
            if self.hangs { try await Task.sleep(for: .seconds(60)) }
            if self.isOffline { throw URLError(.notConnectedToInternet) }
            return self.names
        }
    }
}
