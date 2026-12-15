import Foundation

/// The Map tab: a pin for each of your places, and the hauls behind the one tapped.
@MainActor @Observable
final class ThriftMap {
    let collection: ItemCollection

    init(collection: ItemCollection) {
        self.collection = collection
    }

    /// One per place that has a haul with items on the phone, most recently used first.
    /// Hauls with only a name aren't on the map.
    var pins: [MapPin] {
        var order: [Place] = []
        var hauls: [UUID: [RecentHaul]] = [:]
        for row in collection.recentHauls {
            guard let place = row.haul.place else { continue }
            if hauls[place.id] == nil { order.append(place) }
            hauls[place.id, default: []].append(row)
        }
        return order.map { MapPin(place: $0, hauls: hauls[$0.id] ?? []) }
    }

    /// Such as "6 places · 15 hauls": the pins and the hauls on them. Nil with no pins.
    var cardLine: String? {
        let pins = pins
        guard !pins.isEmpty else { return nil }
        return "\(counted(pins.count, "place")) · \(counted(pins.map(\.hauls.count).reduce(0, +), "haul"))"
    }

    /// Whether to say there are no places yet: only once the collection has loaded.
    var showsNoPlaces: Bool { collection.isLoaded && pins.isEmpty }

    // MARK: The sheet

    /// The place whose pin was tapped last, while its sheet is open.
    private var openPlace: UUID?

    /// The pin whose sheet is open, as it is now. Nil once its place has no hauls left:
    /// then call `close()`, so the sheet doesn't open again if the place comes back.
    var openPin: MapPin? {
        guard let openPlace else { return nil }
        return pins.first { $0.id == openPlace }
    }

    /// Opens a place's sheet, or closes it if it's the one open.
    func tap(_ place: UUID) {
        openPlace = openPin?.id == place ? nil : place
    }

    func close() {
        openPlace = nil
    }

    // MARK: Zooming to fit

    /// Goes up each time the map should zoom to fit every pin.
    private(set) var fitCount = 0
    /// Whether it has zoomed to fit since the app opened.
    private var hasFitted = false

    /// Zooms to fit the pins the first time there are any. New or removed pins never move
    /// the map after that.
    func fitIfFirst() {
        guard !hasFitted, !pins.isEmpty else { return }
        hasFitted = true
        fitCount += 1
    }

    /// Map tapped while on it: closes the sheet and zooms back to fit every pin.
    func tabTappedAgain() {
        close()
        hasFitted = hasFitted || !pins.isEmpty
        fitCount += 1
    }

    // MARK: Offline

    /// Whether the phone is online. Offline the map may be blank, but pins still open.
    var isOnline = true

    /// Whether to say the map can't load: offline, with pins and no sheet open.
    var showsOfflineChip: Bool { !isOnline && openPin == nil && !pins.isEmpty }

    /// Follows whether the phone is online, until the connection stops saying.
    func watch(_ connection: Connection) async {
        for await online in connection.updates() { isOnline = online }
    }
}

/// One of your places on the map, with its hauls, newest haul date first.
struct MapPin: Identifiable, Equatable {
    let place: Place
    let hauls: [RecentHaul]

    var id: UUID { place.id }

    /// How many hauls it has, on the pin: "99+" past 99.
    var countLabel: String { hauls.count > 99 ? "99+" : "\(hauls.count)" }

    /// Under the name on its sheet, such as "Brunswick · 4 hauls", or "4 hauls" with no area.
    var header: String {
        let area = place.area.trimmed
        return [area.isEmpty ? nil : area, counted(hauls.count, "haul")].compactMap(\.self).joined(separator: " · ")
    }

    /// What VoiceOver says for it, such as "Savers Brunswick, 4 hauls".
    var spokenLabel: String { "\(place.name), \(counted(hauls.count, "haul"))" }
}

extension RecentHaul {
    /// Under the date in its row on a pin's sheet, such as "4 items".
    var itemsLine: String { counted(haul.itemCount, "item") }

    /// What VoiceOver says for its row on a pin's sheet, such as "Savers Brunswick, Sat 12
    /// Dec, 4 items", and "prettifying" if any photo the row shows is.
    func spokenOnMap(today: HaulDate) -> String {
        let prettifying = firstItems.contains(where: \.isPrettifying) ? ", prettifying" : ""
        return "\(haul.name), \(haul.date.label(today: today)), \(itemsLine)\(prettifying)"
    }
}
