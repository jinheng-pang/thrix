import MapKit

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

    /// About half a kilometre across, centred on the spot, so streets can be told apart.
    static func street(around spot: Spot) -> MapArea {
        MapArea(centre: spot, latitudeSpan: 0.004, longitudeSpan: 0.004)
    }

    var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: centre.coordinate,
            span: MKCoordinateSpan(latitudeDelta: latitudeSpan, longitudeDelta: longitudeSpan))
    }
}
