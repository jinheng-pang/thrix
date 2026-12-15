import CoreLocation

/// What Apple's reverse geocoding calls the parts of town a spot is in.
struct AreaNames: Equatable, Sendable {
    /// Such as "Brunswick East".
    let subLocality: String?
    /// Such as "Melbourne".
    let locality: String?
}

/// Finds the area a custom pin is in, with Apple's reverse geocoding. Tests stand in for it.
@MainActor
struct AreaLookup {
    /// What Apple calls the parts of town the spot is in, or nil if it has nothing. Throws
    /// offline, or if Apple's lookup fails.
    let names: @MainActor @Sendable (_ spot: Spot) async throws -> AreaNames?
}

extension AreaLookup {
    /// Apple's own reverse geocoding. Stops looking when it's given up on.
    static var live: AreaLookup {
        AreaLookup { spot in
            // Given up on already: the cancel below would come before the lookup starts.
            try Task.checkCancellation()
            let phone = PhoneGeocoder()
            return try await withTaskCancellationHandler {
                try await phone.names(at: spot)
            } onCancel: {
                phone.cancel()
            }
        }
    }
}

/// Asks Apple what a spot is called.
private final class PhoneGeocoder: Sendable {
    // Apple's geocoder can be cancelled from any thread.
    nonisolated(unsafe) private let geocoder = CLGeocoder()

    func names(at spot: Spot) async throws -> AreaNames? {
        try await withCheckedThrowingContinuation { answer in
            geocoder.reverseGeocodeLocation(CLLocation(latitude: spot.latitude, longitude: spot.longitude)) {
                placemarks, error in
                if let placemark = placemarks?.first {
                    answer.resume(returning: AreaNames(subLocality: placemark.subLocality, locality: placemark.locality))
                } else if let error, (error as? CLError)?.code != .geocodeFoundNoResult {
                    answer.resume(throwing: error)
                } else {
                    // Apple's way of saying it found nothing.
                    answer.resume(returning: nil)
                }
            }
        }
    }

    func cancel() {
        geocoder.cancelGeocode()
    }
}
