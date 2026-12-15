import MapKit
import SwiftUI

/// The part of the map the map strip shows: a centre and how far it reaches, in degrees.
struct MapArea: Equatable, Sendable {
    let centre: Spot
    let latitudeSpan: Double
    let longitudeSpan: Double

    /// The least it shows, about 2 km across, so one spot isn't zoomed right in.
    static let smallestSpan = 0.02
    /// How much more than the spots it shows, so pins at the edges aren't cut off.
    static let margin = 1.5

    /// The area that shows every spot with room around them, or nil if there are none.
    static func fitting(_ spots: [Spot]) -> MapArea? {
        guard let first = spots.first else { return nil }
        var south = first.latitude, north = first.latitude, west = first.longitude, east = first.longitude
        for spot in spots.dropFirst() {
            south = min(south, spot.latitude)
            north = max(north, spot.latitude)
            west = min(west, spot.longitude)
            east = max(east, spot.longitude)
        }
        return MapArea(
            centre: Spot(latitude: (south + north) / 2, longitude: (west + east) / 2),
            latitudeSpan: max((north - south) * margin, smallestSpan),
            longitudeSpan: max((east - west) * margin, smallestSpan))
    }

    /// The area centred on `centre` that also shows every spot, with room around them.
    static func around(_ centre: Spot, showing spots: [Spot]) -> MapArea {
        let latitudeReach = spots.map { abs($0.latitude - centre.latitude) }.max() ?? 0
        let longitudeReach = spots.map { abs($0.longitude - centre.longitude) }.max() ?? 0
        return MapArea(
            centre: centre,
            latitudeSpan: max(latitudeReach * 2 * margin, smallestSpan),
            longitudeSpan: max(longitudeReach * 2 * margin, smallestSpan))
    }

    /// The least the Map tab shows across, in metres, so one place shows the streets around it.
    static let streetLevel: CLLocationDistance = 500

    /// The area of a map `size` points big that shows every spot with room around them,
    /// in the part not covered by `covered`, such as a card over its top. Spots that are
    /// close show at least about street level. Nil if there are none.
    static func fittingPins(_ spots: [Spot], in size: CGSize, clearOf covered: EdgeInsets) -> MapArea? {
        guard let first = spots.first, size.width > 0, size.height > 0 else { return nil }
        var south = first.latitude, north = first.latitude, west = first.longitude, east = first.longitude
        for spot in spots.dropFirst() {
            south = min(south, spot.latitude)
            north = max(north, spot.latitude)
            west = min(west, spot.longitude)
            east = max(east, spot.longitude)
        }
        let middle = Spot(latitude: (south + north) / 2, longitude: (west + east) / 2)
        // How much narrower a degree of longitude is than one of latitude, here.
        let narrowing = cos(middle.latitude * .pi / 180)
        let metresPerDegree = 111_195.0
        let latitudeNeeded = max((north - south) * margin, streetLevel / metresPerDegree)
        let longitudeNeeded = max((east - west) * margin, streetLevel / (metresPerDegree * narrowing))

        let clearWidth = max(size.width - covered.leading - covered.trailing, 1)
        let clearHeight = max(size.height - covered.top - covered.bottom, 1)
        // Degrees of latitude per point, enough for both ways. Longitude is wider per point.
        let perPoint = max(latitudeNeeded / clearHeight, longitudeNeeded * narrowing / clearWidth)
        let longitudePerPoint = perPoint / narrowing
        return MapArea(
            centre: Spot(
                latitude: middle.latitude - (covered.bottom - covered.top) / 2 * perPoint,
                longitude: middle.longitude - (covered.leading - covered.trailing) / 2 * longitudePerPoint),
            latitudeSpan: perPoint * size.height,
            longitudeSpan: longitudePerPoint * size.width)
    }

    /// How far above a pin's sheet its point sits, once the map has slid up for it.
    static let aboveSheet: CGFloat = 24

    /// How far to slide the map up, in points, so a pin whose point is at `pin` sits just
    /// above a sheet whose top is at `sheetTop`. 0 if it's clear of it already.
    static func slide(pinAt pin: CGFloat, sheetTop: CGFloat) -> CGFloat {
        max(0, pin - (sheetTop - aboveSheet))
    }

    var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: centre.coordinate,
            span: MKCoordinateSpan(latitudeDelta: latitudeSpan, longitudeDelta: longitudeSpan))
    }
}
