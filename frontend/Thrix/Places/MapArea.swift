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

    var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: centre.latitude, longitude: centre.longitude),
            span: MKCoordinateSpan(latitudeDelta: latitudeSpan, longitudeDelta: longitudeSpan))
    }
}
