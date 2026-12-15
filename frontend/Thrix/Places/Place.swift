import CoreLocation

/// A shop or market that hauls are from, picked from Apple Maps or dropped as a pin. It
/// can't be edited: picking the same Apple Maps shop again reuses it, as it was.
struct Place: Codable, Hashable, Identifiable, Sendable {
    /// Where it came from.
    enum Source: String, Codable, Sendable {
        case apple
        /// A custom pin, dropped and named by hand.
        case pin
    }

    /// Made on the phone.
    let id: UUID
    /// Trimmed, up to 100 characters.
    let name: String
    let latitude: Double
    let longitude: Double
    /// Such as "Camberwell". Can be empty.
    let area: String
    let source: Source
    /// Apple's own ID for it, where the phone has one: only iOS 18 and later give it.
    let appleId: String?

    static let nameCharacters = 100
    static let areaCharacters = 100
    static let appleIdCharacters = 200

    var spot: Spot { Spot(latitude: latitude, longitude: longitude) }
}

extension Place {
    /// A new place, from a shop or market found on Apple Maps. Its name and area are cut
    /// to what can be saved.
    init(_ found: MapPlace) {
        self.init(
            id: UUID(), name: Self.oneLine(found.name, cutTo: Self.nameCharacters),
            latitude: found.spot.latitude, longitude: found.spot.longitude,
            area: Self.oneLine(found.area, cutTo: Self.areaCharacters), source: .apple,
            appleId: found.appleId.flatMap { $0.isEmpty || $0.count > Self.appleIdCharacters ? nil : $0 })
    }

    /// A new custom pin, dropped at `spot` and named by hand. Its name and area are cut to
    /// what can be saved.
    init(pin name: String, at spot: Spot, area: String) {
        self.init(
            id: UUID(), name: Self.oneLine(name, cutTo: Self.nameCharacters),
            latitude: spot.latitude, longitude: spot.longitude,
            area: Self.oneLine(area, cutTo: Self.areaCharacters), source: .pin, appleId: nil)
    }

    /// Text on one line, trimmed and cut to `limit` characters, each emoji counting as one.
    private static func oneLine(_ text: String, cutTo limit: Int) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return String(line.trimmed.prefix(limit)).trimmed
    }
}

/// A shop or market as Apple Maps has it, found by place search. Picking it makes a new
/// place, unless it's one of yours already.
struct MapPlace: Hashable, Sendable {
    let name: String
    let spot: Spot
    /// Such as "Camberwell". Can be empty.
    let area: String
    /// Apple's own ID for it, from iOS 18.
    let appleId: String?

    /// How far apart two finds of the same shop can be and still be the same place.
    static let sameSpot: CLLocationDistance = 50

    /// The area Apple gives a place: its sub-locality, such as "Brunswick East", else its
    /// locality, such as "Camberwell", else nothing.
    static func area(subLocality: String?, locality: String?) -> String {
        [subLocality, locality].lazy.compactMap { $0?.trimmed }.first { !$0.isEmpty } ?? ""
    }

    /// The one of your places it is, if any: one from Apple Maps (never a custom pin) with
    /// the same name, ignoring case, accents and spaces at the ends, within 50 m.
    func match(in places: [Place]) -> Place? {
        places.first { $0.source == .apple && isSame(name: $0.name, spot: $0.spot) }
    }

    /// Whether two finds are the same shop: the same name, ignoring case, accents and
    /// spaces at the ends, within 50 m.
    func isSame(_ other: MapPlace) -> Bool {
        isSame(name: other.name, spot: other.spot)
    }

    private func isSame(name other: String, spot place: Spot) -> Bool {
        Self.key(name) == Self.key(other) && spot.distance(to: place) <= Self.sameSpot
    }

    private static func key(_ name: String) -> String {
        name.trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// A spot on the map.
struct Spot: Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    /// In metres, along the ground.
    func distance(to other: Spot) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

extension String {
    /// Without spaces or line breaks at either end.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
