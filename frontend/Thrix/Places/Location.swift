import CoreLocation

/// Whether place search may know where the phone is.
enum LocationAccess: Equatable, Sendable {
    /// They haven't been asked yet.
    case notAsked
    /// While using the app. Approximate location counts.
    case on
    /// They said no, or the phone doesn't allow it.
    case off

    init(_ status: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization) {
        switch status {
        case .notDetermined: self = .notAsked
        case .authorizedWhenInUse, .authorizedAlways: self = .on
        default: self = .off
        }
    }
}

/// Where the phone is, for place search. Tests stand in for it.
@MainActor
struct Location {
    /// Whether the app may know, as things are now.
    let access: @MainActor () -> LocationAccess
    /// Asks for it while using the app, and says what they answered.
    let ask: @MainActor () async -> LocationAccess
    /// Where the phone is now, or nil if it can't tell.
    let spot: @MainActor () async -> Spot?
}

extension Location {
    /// The phone's own location.
    static var live: Location {
        let phone = PhoneLocation()
        return Location(access: { phone.access }, ask: { await phone.ask() }, spot: { await phone.spot() })
    }
}

/// Asks iOS where the phone is.
@MainActor
private final class PhoneLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var answers: [CheckedContinuation<LocationAccess, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
    }

    var access: LocationAccess {
        LocationAccess(manager.authorizationStatus, accuracy: manager.accuracyAuthorization)
    }

    func ask() async -> LocationAccess {
        guard access == .notAsked else { return access }
        return await withCheckedContinuation { answer in
            answers.append(answer)
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Gives up after 10 seconds, as indoors it can take a while.
    func spot() async -> Spot? {
        guard access == .on else { return nil }
        return await withTaskGroup(of: Spot?.self) { group in
            group.addTask {
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        if let place = update.location {
                            return Spot(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
                        }
                    }
                } catch {}
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(10))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // iOS calls it on the main thread, where the manager was made.
        MainActor.assumeIsolated {
            guard access != .notAsked else { return }
            let waiting = answers
            answers = []
            for answer in waiting { answer.resume(returning: access) }
        }
    }
}
