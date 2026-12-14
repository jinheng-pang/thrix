import Foundation

/// The items got on one day from one place, such as a shop or a market, or from somewhere
/// with only a name, such as "Vinted". Every item is in one.
struct Haul: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let date: HaulDate
    /// How many items it has. A haul with none left is removed.
    let itemCount: Int
}

/// The haul a batch is going into: one already saved, or a new one made on this phone,
/// which is only saved with the batch.
struct ChosenHaul: Equatable, Sendable {
    let haul: Haul
    let isNew: Bool
}

extension Haul {
    /// The same haul with another count.
    func with(itemCount: Int) -> Haul {
        Haul(id: id, name: name, date: date, itemCount: itemCount)
    }

    /// Such as "Sat 12 Dec · 3 items", or "… 3 items so far" while more are being added.
    func summary(today: HaulDate, soFar: Bool = false) -> String {
        "\(date.label(today: today)) · \(counted(itemCount, "item"))\(soFar ? " so far" : "")"
    }
}

extension ChosenHaul {
    /// Where a batch is going, such as "Today · 3 items so far", or "Today · New".
    func summary(today: HaulDate) -> String {
        isNew ? "\(haul.date.label(today: today)) · New" : haul.summary(today: today, soFar: true)
    }
}

/// Such as "1 item" or "3 items".
func counted(_ count: Int, _ thing: String) -> String {
    count == 1 ? "1 \(thing)" : "\(count) \(thing)s"
}
