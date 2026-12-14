import MapKit

/// Searches Apple Maps for shops and markets. Tests stand in for it.
@MainActor
struct MapSearch {
    /// What Apple Maps finds for the words, points of interest only (a named place, not a
    /// street address), in Apple's order, searching around `near` if there's a spot to
    /// search around. Throws offline, or if Apple's search fails.
    let search: @MainActor @Sendable (_ words: String, _ near: Spot?) async throws -> [MapPlace]
}

extension MapSearch {
    /// How far around a spot to search.
    static let radius: CLLocationDistance = 5_000

    /// Apple Maps itself.
    static var live: MapSearch {
        MapSearch { words, near in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = words
            request.resultTypes = .pointOfInterest
            if let near {
                request.region = MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: near.latitude, longitude: near.longitude),
                    latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
            }
            let search = MKLocalSearch(request: request)
            let response: MKLocalSearch.Response
            do {
                response = try await withTaskCancellationHandler {
                    try await search.start()
                } onCancel: {
                    search.cancel()
                }
            } catch let error as MKError where error.code == .placemarkNotFound {
                // Apple's way of saying it found nothing.
                return []
            }
            return response.mapItems.compactMap(MapPlace.init)
        }
    }
}

extension MapPlace {
    /// A shop or market Apple Maps found, if it has a name that isn't blank.
    fileprivate init?(_ item: MKMapItem) {
        guard let name = item.name, !name.trimmed.isEmpty else { return nil }
        let placemark = item.placemark
        var appleId: String?
        if #available(iOS 18, *) { appleId = item.identifier?.rawValue }
        self.init(
            name: name,
            spot: Spot(latitude: placemark.coordinate.latitude, longitude: placemark.coordinate.longitude),
            area: Self.area(subLocality: placemark.subLocality, locality: placemark.locality),
            appleId: appleId)
    }
}
