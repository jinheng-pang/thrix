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
    private var here: Spot?
    /// What Near you found, once it's searched.
    private var nearby: Found?
    /// What On the map found for what's typed.
    private var typed = Found.searching
    /// Whether it's opened, and knows where the phone is if it can.
    private var isOpen = false

    /// Most recently used first.
    private let places: [YourPlace]
    private let location: Location
    private let mapSearch: MapSearch
    private let usesMiles: Bool
    /// The pause after typing before Apple Maps is searched. Throws if typing starts again.
    private let pause: @MainActor () async throws -> Void

    init(
        places: [YourPlace], location: Location, mapSearch: MapSearch,
        usesMiles: Bool = Locale.current.measurementSystem != .metric,
        pause: @escaping @MainActor () async throws -> Void = { try await Task.sleep(for: .seconds(0.3)) }
    ) {
        self.places = places
        self.location = location
        self.mapSearch = mapSearch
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

    /// Apple's finds, without any that are your places listed above, up to 10.
    private func mapRows(_ found: [MapPlace]) -> [PlaceRow] {
        let listed = shownPlaces.map(\.place)
        return found.filter { $0.match(in: listed) == nil }.prefix(Self.mostRows).map { place in
            PlaceRow(
                name: place.name,
                detail: PlaceText.detail(hauls: nil, area: place.area, distance: distance(to: place.spot)),
                target: .map(place))
        }
    }

    private func distance(to spot: Spot) -> String? {
        here.map { PlaceText.distance($0.distance(to: spot), usesMiles: usesMiles) }
    }

    // MARK: What it does

    /// When the page opens: asks for location if it's never been asked, the first time
    /// only, then searches near you.
    func open() async {
        access = location.access()
        if access == .notAsked { access = await location.ask() }
        await findHere()
        isOpen = true
        if query.isEmpty { await searchNearby() }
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
    }

    /// Filters your places straight away, and searches Apple Maps after a pause. Typing
    /// again before then cancels this one.
    func type(_ text: String) async {
        self.text = text
        let query = query
        if query.isEmpty {
            // Near you, if it was skipped while typing, or tried again if it didn't work.
            if isOpen, nearby == nil || nearby == .failed { await searchNearby() }
            return
        }
        typed = .searching
        do { try await pause() } catch { return }
        if Task.isCancelled { return }
        await searchMap(for: query)
    }

    /// The place a row stands for. One on the map that's one of your places is that place,
    /// so one map pin holds every visit.
    func pick(_ row: PlaceRow) -> Place {
        switch row.target {
        case .yours(let place): place
        case .map(let found): found.match(in: places.map(\.place)) ?? Place(found)
        }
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

/// A row in place search: one of your places, or one Apple Maps found.
struct PlaceRow: Equatable {
    enum Target: Equatable {
        case yours(Place)
        case map(MapPlace)
    }

    let name: String
    /// Such as "3 hauls · 1.1 km", or "Brunswick · 600 m".
    let detail: String
    let target: Target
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
