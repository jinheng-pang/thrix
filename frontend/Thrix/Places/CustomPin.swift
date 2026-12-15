import Foundation
import Observation

/// What the New place page shows: a map with a pin fixed in the middle, which they move
/// the map under, and a name for the place. Using it makes a new custom pin place.
@MainActor @Observable
final class CustomPin {
    /// What's typed in the name field: one line, up to 60 characters.
    private(set) var name = ""
    private(set) var access = LocationAccess.notAsked
    /// Where the phone is, once it's known, while location is on.
    private(set) var here: Spot?
    /// What the map shows. It moves there each time this changes, and stays put while it's
    /// moved by hand. Nil for the map's own default view, for the phone's region.
    private(set) var shown: MapArea?
    /// Whether they've moved the map themselves.
    private(set) var hasMoved = false
    /// While **Use this place** looks up the area the pin is in.
    private(set) var isFindingArea = false
    /// Whether it's opened, and knows where the phone is if it can.
    private var isOpen = false

    /// Your most recent place, if you have one.
    private let recent: Place?
    private let location: Location
    private let areaLookup: AreaLookup
    /// How long to wait for the area before going on without it. Returns when it's time.
    private let giveUp: @MainActor @Sendable () async -> Void

    init(
        recent: Place?, location: Location, areaLookup: AreaLookup,
        giveUp: @escaping @MainActor @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(3)) }
    ) {
        self.recent = recent
        self.location = location
        self.areaLookup = areaLookup
        self.giveUp = giveUp
    }

    /// Whether **Use this place** can be tapped: once there's a name, not just spaces.
    /// Not while it's already being used.
    var canUse: Bool { HaulName.toSave(name) != nil && !isFindingArea }

    /// The words over the map until it's moved, about where it starts.
    var hint: String? {
        guard !hasMoved else { return nil }
        if access == .on { return "Move the map to put the pin on the spot" }
        guard let recent else { return "Location is off · move the map to the spot" }
        return "Location is off · starting at \(recent.name)"
    }

    /// When the page opens: on your most recent place, then on you once it knows where
    /// you are, unless the map's been moved by then.
    func open() async {
        access = location.access()
        shown = startArea
        await findHere()
        isOpen = true
    }

    /// Whether there's a button to go back to you: only while location is on.
    var showsLocate: Bool { access == .on }

    /// When the page comes back, as from Settings: if location was turned on or off, it
    /// finds you again, or goes back to your most recent place. Not while it's still
    /// opening, which the location prompt can look like.
    func refresh() async {
        guard isOpen else { return }
        let now = location.access()
        guard now != access else { return }
        access = now
        here = nil
        if !hasMoved { shown = startArea }
        await findHere()
    }

    /// When they move the map themselves.
    func moveMap() {
        hasMoved = true
    }

    /// Where the locate button goes: you, at street level, or nil if it can't tell where
    /// you are.
    func locate() async -> MapArea? {
        if here == nil { await findHere() }
        return here.map(MapArea.street(around:))
    }

    /// Keeps the name to one line and 60 characters, cutting short what was just typed or
    /// pasted.
    func type(_ text: String) {
        name = HaulName.cut(text, was: name)
    }

    /// Makes a new place where the pin's tip is, with the name and the area it's in. The
    /// area is left empty if it can't be found within 3 seconds. Nil if it can't be used yet.
    func use(at spot: Spot) async -> Place? {
        guard canUse, let name = HaulName.toSave(name) else { return nil }
        isFindingArea = true
        defer { isFindingArea = false }
        let area = await findArea(at: spot)
        return Place(pin: name, at: spot, area: area)
    }

    /// The neighbourhood, else the suburb or town, as for places on Apple Maps. Empty if
    /// the lookup fails, finds nothing or is given up on.
    private func findArea(at spot: Spot) async -> String {
        let lookup = areaLookup.names
        let giveUp = giveUp
        let names = await withTaskGroup(of: AreaNames?.self) { group in
            group.addTask { try? await lookup(spot) }
            group.addTask {
                await giveUp()
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        return names.map { MapPlace.area(subLocality: $0.subLocality, locality: $0.locality) } ?? ""
    }

    /// Your most recent place, as if location were off, or nil for the map's default view.
    private var startArea: MapArea? {
        recent.map { MapArea.street(around: $0.spot) }
    }

    private func findHere() async {
        guard access == .on else { return }
        here = await location.spot()
        if let here, !hasMoved { shown = MapArea.street(around: here) }
    }
}
