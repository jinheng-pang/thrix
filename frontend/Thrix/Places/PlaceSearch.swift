import Foundation
import Observation

/// What the place search page shows: your places, then shops and markets Apple Maps finds
/// near you, or for what's typed. Picking one gives the place a haul is from.
@MainActor @Observable
final class PlaceSearch {
    /// What a search of Apple Maps has found so far.
    private enum Found: Equatable {
        case searching
        case places([MapPlace])
        case failed
    }

    /// What Near you searches Apple Maps for. They can be tuned after trying them out.
    static let nearbyWords = ["op shop", "thrift store", "charity shop", "second hand"]
    /// The most rows Near you or On the map shows.
    static let mostRows = 10

    /// What's typed in the search field.
    private(set) var text = ""
    private(set) var access = LocationAccess.notAsked
    /// Where the phone is, while location is on and it can tell.
    private(set) var here: Spot?
    /// What Near you found, once it's searched.
    private var nearby: Found?
    /// What On the map found for what's typed.
    private var typed = Found.searching
    /// Whether it's opened, and knows where the phone is if it can.
    private var isOpen = false
    /// A pin on the map strip for every place in the list. While Apple Maps is searched,
    /// the pins from before stay until it answers.
    private(set) var pins: [PlaceRow] = []
    /// What the map strip shows. It moves there each time this changes, and stays put
    /// while it's panned. Nil when there's nowhere to show.
    private(set) var area: MapArea?
    /// The place whose pin was tapped, if any.
    private(set) var selected: PlaceRow.Target?

    /// Most recently used first.
    private let places: [YourPlace]
    private let location: Location
    private let mapSearch: MapSearch
    private let areaLookup: AreaLookup
    private let usesMiles: Bool
    /// The pause after typing before Apple Maps is searched. Throws if typing starts again.
    private let pause: @MainActor () async throws -> Void

    init(
        places: [YourPlace], location: Location, mapSearch: MapSearch, areaLookup: AreaLookup = .live,
        usesMiles: Bool = Locale.current.measurementSystem != .metric,
        pause: @escaping @MainActor () async throws -> Void = { try await Task.sleep(for: .seconds(0.3)) }
    ) {
        self.places = places
        self.location = location
        self.mapSearch = mapSearch
        self.areaLookup = areaLookup
        self.usesMiles = usesMiles
        self.pause = pause
    }

    // MARK: What it shows

    /// Your places, or those whose name or area has what's typed in it.
    var yourRows: [PlaceRow] {
        shownPlaces.map { yours in
            PlaceRow(
                name: yours.place.name,
                detail: PlaceText.detail(hauls: yours.haulCount, area: yours.place.area, distance: distance(to: yours.place.spot)),
                target: .yours(yours.place))
        }
    }

    /// Near you, or On the map once something's typed. Nil when it's hidden.
    var mapSection: MapSection? {
        if query.isEmpty {
            guard access != .off else { return nil }
            switch nearby ?? .searching {
            case .searching: return MapSection(title: "Near you", content: .searching)
            case .failed: return MapSection(title: "Near you", content: .message(Self.cantSearch))
            case .places(let found):
                let rows = mapRows(found)
                return rows.isEmpty ? nil : MapSection(title: "Near you", content: .rows(rows))
            }
        }
        switch typed {
        case .searching: return MapSection(title: "On the map", content: .searching)
        case .failed: return MapSection(title: "On the map", content: .message(Self.cantSearch))
        case .places(let found):
            if found.isEmpty { return MapSection(title: "On the map", content: .message("No places on the map match.")) }
            let rows = mapRows(found)
            // Everything it found is one of your places, listed above.
            return rows.isEmpty ? nil : MapSection(title: "On the map", content: .rows(rows))
        }
    }

    /// Whether to say location is off, with a way to Settings.
    var showsLocationOff: Bool { access == .off && query.isEmpty }

    private static let cantSearch = "Can't search the map right now."

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var shownPlaces: [YourPlace] {
        guard !query.isEmpty else { return places }
        return places.filter { has(query, $0.place.name) || has(query, $0.place.area) }
    }

    private func has(_ query: String, _ text: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Apple's finds, without any that are your places listed above or found twice, up to 10.
    private func mapRows(_ found: [MapPlace]) -> [PlaceRow] {
        let listed = shownPlaces.map(\.place)
        var seen = Set<MapPlace>()
        let unique = found.filter { $0.match(in: listed) == nil && seen.insert($0).inserted }
        return unique.prefix(Self.mostRows).map { place in
            PlaceRow(
                name: place.name,
                detail: PlaceText.detail(hauls: nil, area: place.area, distance: distance(to: place.spot)),
                target: .map(place))
        }
    }

    private func distance(to spot: Spot) -> String? {
        here.map { PlaceText.distance($0.distance(to: spot), usesMiles: usesMiles) }
    }

    // MARK: The map strip

    /// The row of the pin that was tapped, if any.
    var selectedRow: PlaceRow? { pins.first { $0.id == selected } }

    /// What VoiceOver says the map shows, such as "Map: you, with 4 places around you".
    var mapLabel: String {
        let count = counted(pins.count, "place")
        guard here != nil else { return "Map: \(pins.isEmpty ? "no places" : count)" }
        return pins.isEmpty ? "Map: you" : "Map: you, with \(count) around you"
    }

    /// When a pin is tapped, or nil when the map is tapped anywhere else.
    func select(_ target: PlaceRow.Target?) {
        selected = target
    }

    /// Brings the map up to date with the list, unless Apple Maps is still being searched.
    /// Then it shows where it was, or you, if it hasn't shown anywhere yet. Either way, a
    /// selection goes as soon as its row leaves the list.
    private func updateMap() {
        let listed = yourRows + (mapSection?.rows ?? [])
        if !listed.contains(where: { $0.id == selected }) { selected = nil }
        guard mapSection?.content != .searching else {
            if area == nil { area = startArea }
            return
        }
        pins = listed
        if query.isEmpty {
            area = startArea ?? area
        } else if let results = MapArea.fitting(pins.map(\.spot)) {
            // Nothing found leaves it where it was.
            area = results
        }
    }

    /// You and the places near you, or your most recent place when location's off. Your
    /// places far away can be off the map.
    private var startArea: MapArea? {
        guard let here else { return places.first.flatMap { MapArea.fitting([$0.place.spot]) } }
        return MapArea.around(here, showing: (mapSection?.rows ?? []).map(\.spot))
    }

    // MARK: What it does

    /// When the page opens: asks for location if it's never been asked, the first time
    /// only, then searches near you.
    func open() async {
        access = location.access()
        if access == .notAsked { access = await location.ask() }
        await findHere()
        isOpen = true
        // Shows you straight away, while Near you is searched.
        updateMap()
        if query.isEmpty { await searchNearby() }
        updateMap()
    }

    /// When the page comes back, as from Settings: if location was turned on or off, it
    /// starts again. Not while it's still opening, which the location prompt can look like.
    func refresh() async {
        guard isOpen else { return }
        let now = location.access()
        guard now != access else { return }
        access = now
        nearby = nil
        await findHere()
        if query.isEmpty { await searchNearby() } else { await searchMap(for: query) }
        updateMap()
    }

    /// Filters your places straight away, and searches Apple Maps after a pause. Typing
    /// again before then cancels this one.
    func type(_ text: String) async {
        self.text = text
        let query = query
        if query.isEmpty {
            // Near you, if it was skipped while typing, or tried again if it didn't work.
            if isOpen, nearby == nil || nearby == .failed { await searchNearby() }
            updateMap()
            return
        }
        typed = .searching
        updateMap()
        do { try await pause() } catch { return }
        if Task.isCancelled { return }
        await searchMap(for: query)
        updateMap()
    }

    /// The place a row stands for. One on the map that's one of your places is that place,
    /// so one map pin holds every visit.
    func pick(_ row: PlaceRow) -> Place {
        switch row.target {
        case .yours(let place): place
        case .map(let found): found.match(in: places.map(\.place)) ?? Place(found)
        }
    }

    /// A new place to drop a pin and name it, starting from nothing each time.
    func customPin() -> CustomPin {
        CustomPin(recent: places.first?.place, location: location, areaLookup: areaLookup)
    }

    private func findHere() async {
        here = access == .on ? await location.spot() : nil
    }

    /// The four Near you searches, merged, nearest first, within about 5 km.
    private func searchNearby() async {
        guard access == .on else { return }
        guard let here else {
            nearby = .failed
            return
        }
        nearby = .searching
        // All at once, then in the order of the words, so the same finds come out the same.
        let search = mapSearch.search
        let results = await withTaskGroup(of: (Int, [MapPlace]?).self) { group in
            for (index, words) in Self.nearbyWords.enumerated() {
                group.addTask { (index, try? await search(words, here)) }
            }
            var results: [(Int, [MapPlace]?)] = []
            for await result in group { results.append(result) }
            return results
        }
        guard !Task.isCancelled else { return }
        let worked = results.sorted { $0.0 < $1.0 }.compactMap(\.1)
        var found: [MapPlace] = []
        for place in worked.joined() where !found.contains(where: place.isSame) { found.append(place) }
        guard !worked.isEmpty else {
            nearby = .failed
            return
        }
        let near = found.map { ($0, here.distance(to: $0.spot)) }.filter { $0.1 <= MapSearch.radius }
        nearby = .places(near.sorted { $0.1 < $1.1 }.map(\.0))
    }

    /// Searches around where the phone is, or your most recent place when location's off.
    private func searchMap(for query: String) async {
        typed = .searching
        let near = here ?? places.first?.place.spot
        let found: Found
        do {
            found = .places(try await mapSearch.search(query, near))
        } catch {
            found = .failed
        }
        // Something else has been typed since, which has its own search.
        guard !Task.isCancelled, query == self.query else { return }
        typed = found
    }
}

/// A row in place search: one of your places, or one Apple Maps found. Each has a pin on
/// the map strip too.
struct PlaceRow: Equatable, Identifiable {
    enum Target: Hashable {
        case yours(Place)
        case map(MapPlace)
    }

    let name: String
    /// Such as "3 hauls · 1.1 km", or "Brunswick · 600 m".
    let detail: String
    let target: Target

    var id: Target { target }

    var spot: Spot {
        switch target {
        case .yours(let place): place.spot
        case .map(let found): found.spot
        }
    }
}

/// Near you or On the map, and what's in it.
struct MapSection: Equatable {
    enum Content: Equatable {
        case searching
        case rows([PlaceRow])
        /// Such as "No places on the map match."
        case message(String)
    }

    let title: String
    let content: Content

    var rows: [PlaceRow]? {
        if case .rows(let rows) = content { rows } else { nil }
    }
}
