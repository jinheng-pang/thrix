import Foundation

/// The items got on one day from one place, such as a shop or a market, or from somewhere
/// with only a name, such as "Vinted". Every item is in one.
struct Haul: Hashable, Identifiable, Sendable {
    /// Where a haul is from: a place, whose name it takes, or a name of its own. Never both.
    enum Origin: Hashable, Sendable {
        case place(Place)
        case named(String)
    }

    let id: UUID
    let origin: Origin
    let date: HaulDate
    /// How many items it has. A haul with none left is removed.
    let itemCount: Int

    init(id: UUID, name: String, date: HaulDate, itemCount: Int) {
        self.init(id: id, origin: .named(name), date: date, itemCount: itemCount)
    }

    init(id: UUID, place: Place, date: HaulDate, itemCount: Int) {
        self.init(id: id, origin: .place(place), date: date, itemCount: itemCount)
    }

    init(id: UUID, origin: Origin, date: HaulDate, itemCount: Int) {
        self.id = id
        self.origin = origin
        self.date = date
        self.itemCount = itemCount
    }

    /// What it's called: its place's name, or its own.
    var name: String {
        switch origin {
        case .place(let place): place.name
        case .named(let name): name
        }
    }

    /// The place it's from, if it has one.
    var place: Place? {
        if case .place(let place) = origin { place } else { nil }
    }
}

/// What can change about a haul: where it's from, and the day it was got.
struct HaulDetails: Equatable, Sendable {
    let origin: Haul.Origin
    let date: HaulDate
}

/// A haul as AWS and the phone copy keep it: with its place's ID, not the place itself.
struct HaulRecord: Codable, Equatable, Sendable {
    let id: UUID
    let name: String?
    let place: UUID?
    let date: HaulDate
    let itemCount: Int

    init(_ haul: Haul) {
        id = haul.id
        name = haul.place == nil ? haul.name : nil
        place = haul.place?.id
        date = haul.date
        itemCount = haul.itemCount
    }

    /// The haul, with its place from `places`. Nil if its place isn't there, or it has
    /// neither a place nor a name.
    func haul(places: [Place]) -> Haul? {
        if let place {
            return places.first { $0.id == place }.map { Haul(id: id, place: $0, date: date, itemCount: itemCount) }
        }
        return name.map { Haul(id: id, name: $0, date: date, itemCount: itemCount) }
    }
}

/// The haul a batch or a moved item is going into: one already saved, or a new one made on
/// this phone, which is only saved with the batch or the edit.
struct ChosenHaul: Equatable, Sendable {
    let haul: Haul
    let isNew: Bool

    /// The haul, if it's a new one.
    var newHaul: Haul? { isNew ? haul : nil }

    /// What to say when it turned out to be gone.
    static let removedMessage = "This haul was removed. Choose another one."
}

extension Haul {
    /// The same haul with another count.
    func with(itemCount: Int) -> Haul {
        Haul(id: id, origin: origin, date: date, itemCount: itemCount)
    }

    /// Such as "Sat 12 Dec · 3 items", or "… 3 items so far" while more are being added.
    func summary(today: HaulDate, soFar: Bool = false) -> String {
        "\(date.label(today: today)) · \(counted(itemCount, "item"))\(soFar ? " so far" : "")"
    }

    /// Where its place is, such as "Camberwell". Nil for a haul with no place, or a place
    /// with no area.
    var area: String? {
        place.flatMap { $0.area.allSatisfy(\.isWhitespace) ? nil : $0.area }
    }

    /// Such as "Camberwell · Sat 12 Dec · 3 items", or with no area if it has none.
    func summaryWithArea(today: HaulDate) -> String {
        [area, summary(today: today)].compactMap(\.self).joined(separator: " · ")
    }
}

extension Haul.Origin {
    /// Where a haul being made or edited is from: the place if one's picked, else the name
    /// typed, trimmed. Nil with neither.
    init?(place: Place?, name: String) {
        if let place {
            self = .place(place)
        } else if let name = HaulName.toSave(name) {
            self = .named(name)
        } else {
            return nil
        }
    }
}

extension Haul {
    /// Stands for it on a card: a pin for one with a place, a bag for one without.
    var icon: String { place == nil ? "bag" : "mappin" }

    /// The line under its name on the item page, such as "Haul · Sat 12 Dec · 3 items".
    func cardDetail(today: HaulDate) -> String { "Haul · \(summary(today: today))" }

    /// What VoiceOver says for its card on the item page, such as "Haul: Savers Brunswick,
    /// Sat 12 Dec, 3 items".
    func spokenCard(today: HaulDate) -> String {
        "Haul: \(name), \(date.label(today: today)), \(counted(itemCount, "item"))"
    }
}

extension ChosenHaul {
    /// A new one, at a place or with a name, which is trimmed.
    static func made(_ origin: Haul.Origin, on date: HaulDate) -> ChosenHaul {
        let origin: Haul.Origin = if case .named(let name) = origin { .named(HaulName.toSave(name) ?? name) } else { origin }
        return ChosenHaul(haul: Haul(id: UUID(), origin: origin, date: date, itemCount: 0), isNew: true)
    }

    /// Where a batch is going, such as "Today · 3 items so far", or "Today · New". Where no
    /// more are being added, just "Today · 3 items".
    func summary(today: HaulDate, soFar: Bool = true) -> String {
        isNew ? "\(haul.date.label(today: today)) · New" : haul.summary(today: today, soFar: soFar)
    }
}

/// Such as "1 item" or "3 items".
func counted(_ count: Int, _ thing: String) -> String {
    count == 1 ? "1 \(thing)" : "\(count) \(thing)s"
}
