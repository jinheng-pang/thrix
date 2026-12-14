import Foundation
import Testing
@testable import Thrix

/// Places: how one is made from an Apple Maps result, and when a result is one of yours.
struct PlaceTests {
    /// Savers Brunswick, on Sydney Road.
    static let savers = Spot(latitude: -37.7679, longitude: 144.9614)

    static func yours(
        _ name: String, at spot: Spot = savers, area: String = "Brunswick", source: Place.Source = .apple
    ) -> Place {
        Place(
            id: UUID(), name: name, latitude: spot.latitude, longitude: spot.longitude, area: area,
            source: source, appleId: nil)
    }

    static func onTheMap(_ name: String, at spot: Spot = savers, area: String = "Brunswick") -> MapPlace {
        MapPlace(name: name, spot: spot, area: area, appleId: nil)
    }

    // MARK: Making a place

    @Test func aPlaceFromAppleMapsKeepsItsDetails() {
        let found = MapPlace(name: "  Savers Brunswick ", spot: Self.savers, area: "Brunswick", appleId: "I123")

        let place = Place(found)

        #expect(place.name == "Savers Brunswick")
        #expect(place.spot == Self.savers)
        #expect(place.area == "Brunswick")
        #expect(place.source == .apple)
        #expect(place.appleId == "I123")
    }

    @Test func eachPlaceFromAppleMapsGetsItsOwnID() {
        let found = Self.onTheMap("Savers Brunswick")
        #expect(Place(found).id != Place(found).id)
    }

    @Test func aLongAppleNameIsCutTo100Characters() {
        // An emoji such as 👍🏽 counts as one, as the backend counts them.
        let long = String(repeating: "👍🏽", count: 99) + " Op Shop"

        let place = Place(Self.onTheMap(long))

        #expect(place.name.count == 99)
        #expect(place.name == String(repeating: "👍🏽", count: 99))
    }

    @Test func anAreaIsOneLineOfUpTo100Characters() {
        let place = Place(Self.onTheMap("Savers", area: " Brunswick\nEast " + String(repeating: "x", count: 200)))
        #expect(place.area.count == 100)
        #expect(place.area.hasPrefix("Brunswick East x"))
    }

    @Test func anAppleIDTooLongToSaveIsLeftOut() {
        let found = MapPlace(name: "Savers", spot: Self.savers, area: "", appleId: String(repeating: "x", count: 201))
        #expect(Place(found).appleId == nil)
    }

    @Test func theAreaIsTheSubLocalityElseTheLocality() {
        #expect(MapPlace.area(subLocality: "Brunswick East", locality: "Melbourne") == "Brunswick East")
        #expect(MapPlace.area(subLocality: nil, locality: "Camberwell") == "Camberwell")
        #expect(MapPlace.area(subLocality: " ", locality: "Camberwell") == "Camberwell")
        #expect(MapPlace.area(subLocality: nil, locality: nil) == "")
    }

    // MARK: The same place, picked twice

    @Test func matchesYourPlaceWithTheSameNameIgnoringCaseAccentsAndSpaces() {
        let yours = Self.yours("Café Op Shop")
        #expect(Self.onTheMap("  cafe op SHOP ").match(in: [yours]) == yours)
    }

    @Test func aDifferentNameDoesntMatch() {
        #expect(Self.onTheMap("Savers Coburg").match(in: [Self.yours("Savers Brunswick")]) == nil)
    }

    @Test func matchesWithin50MetresOnly() {
        let yours = Self.yours("Savers")
        // About 44 m and 56 m north.
        let near = Spot(latitude: Self.savers.latitude + 0.0004, longitude: Self.savers.longitude)
        let far = Spot(latitude: Self.savers.latitude + 0.0005, longitude: Self.savers.longitude)

        #expect(Self.onTheMap("Savers", at: near).match(in: [yours]) == yours)
        #expect(Self.onTheMap("Savers", at: far).match(in: [yours]) == nil)
    }

    @Test func aCustomPinNeverMatches() {
        let pin = Self.yours("Savers", source: .pin)
        #expect(Self.onTheMap("Savers").match(in: [pin]) == nil)
    }

    @Test func distancesAreInMetres() {
        let north = Spot(latitude: Self.savers.latitude + 0.01, longitude: Self.savers.longitude)
        #expect(abs(Self.savers.distance(to: north) - 1112) < 5)
    }
}
